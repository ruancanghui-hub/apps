#!/usr/bin/env python3
"""Single-node origin for the promotion site. Put a TLS reverse proxy in front.

Only /v1/ objects can be accessed. Readers use the same URLs as the publisher.
The only mutable object is current.json. See docs/互推部署.md.
"""
import argparse
from datetime import datetime, timezone
import fcntl
import hashlib
import hmac
import json
import sqlite3
from contextlib import closing
import os
import re
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

OBJECT = re.compile(
    r"/v1/(index\.html|style\.css|app\.js|current\.json|"
    r"releases/[a-z0-9-]{1,64}/(?:catalog\.json|icons/[a-z0-9-]{1,96}\.png))"
)
MIME = {
    ".html": "text/html; charset=utf-8",
    ".css": "text/css; charset=utf-8",
    ".js": "text/javascript; charset=utf-8",
    ".json": "application/json",
    ".png": "image/png",
}
MAX_BYTES = 2 * 1024 * 1024
SLOT_SECONDS = 300
SLOTS_PER_DAY = 86400 // SLOT_SECONDS


def destinations(root):
    """Read the same visible routes for counting and coverage, never the private draft."""
    pointer = json.loads((root / "current.json").read_bytes())
    version = pointer["version"]
    if not re.fullmatch(r"[a-z0-9-]{1,64}", version):
        raise ValueError("Invalid pointer")
    catalog = json.loads((root / "releases" / version / "catalog.json").read_bytes())
    if catalog.get("version", version) != version:
        raise ValueError("Catalog version mismatch")
    for key, sections in catalog["views"].items():
        if not re.fullmatch(r"[a-z0-9-]{1,64}/(?:ios|android)-main", key) or key in pointer["blockedSources"]:
            continue
        source, channel = key.split("/")
        eligible = {code for section in sections for code in section["items"]
                    if code != source and code + "/" + channel not in pointer["blockedItems"]}
        if eligible:
            yield key, eligible


def tag(data):
    return '"' + hashlib.sha256(data).hexdigest() + '"'


def replace(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as output:
        try:
            output.write(data)
            output.flush()
            os.fsync(output.fileno())
            os.replace(output.name, path)
        finally:
            Path(output.name).unlink(missing_ok=True)


class Objects(BaseHTTPRequestHandler):
    timeout = 15

    def log_message(self, *args):
        pass  # Do not retain client addresses, request headers or URLs.

    def respond(self, status, data=b"", path=None):
        self.send_response(status)
        immutable = path and path.parent != self.server.root
        cache = "public, max-age=31536000, immutable" if immutable else "no-store"
        self.send_header("Cache-Control", cache)
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Referrer-Policy", "no-referrer")
        if path:
            self.send_header("Content-Type", MIME[path.suffix])
            self.send_header("ETag", tag(data))
        elif data:
            self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        if self.command != "HEAD" and data:
            self.wfile.write(data)

    def target(self):
        route = self.path
        if route == "/v1/" and self.command in ("GET", "HEAD"):
            route += "index.html"
        found = OBJECT.fullmatch(route)
        if not found:
            return None
        path = self.server.root
        for part in found[1].split("/"):
            path = path / part
            if path.is_symlink():
                return None
        return path

    def do_GET(self):
        if self.path == "/v1/metrics":
            if not self.authorized():
                return self.respond(401)
            try:
                with closing(self.server.metrics()) as db:
                    db.row_factory = sqlite3.Row
                    data = json.dumps(self.server.totals(db)).encode()
            except sqlite3.Error:
                return self.respond(503)
            return self.respond(200, data)
        path = self.target()
        if not path or not path.is_file():
            return self.respond(404)
        try:
            data = path.read_bytes()
        except OSError:
            return self.respond(503)
        self.respond(200, data, path)

    do_HEAD = do_GET

    def authorized(self):
        auth = self.headers.get_all("Authorization", [])
        return len(auth) == 1 and hmac.compare_digest(auth[0].encode(), self.server.auth)

    def do_POST(self):
        if self.path != "/v1/events":
            return self.respond(404)
        lengths = self.headers.get_all("Content-Length", [])
        if ("Transfer-Encoding" in self.headers or len(lengths) != 1
                or not re.fullmatch(r"[0-9]{1,3}", lengths[0])
                or self.headers.get_content_type() != "application/json"):
            return self.respond(400)
        try:
            event = json.loads(self.rfile.read(int(lengths[0])))
            key, target = event["key"], event["target"]
            if (not isinstance(key, str) or not isinstance(target, str)
                    or not re.fullmatch(r"[a-z0-9-]{1,64}/(?:ios|android)-main", key)
                    or not re.fullmatch(r"[a-z0-9-]{0,64}", target)):
                return self.respond(400)
            eligible = next((items for route, items in destinations(self.server.root) if route == key), None)
            if not eligible or (target and target not in eligible):
                return self.respond(400)
            with closing(self.server.metrics()) as db, db:
                db.execute("""INSERT INTO traffic VALUES(date('now'), ?, ?, 1)
                              ON CONFLICT(day,source,target) DO UPDATE SET total=total+1""", (key, target))
                db.execute("DELETE FROM traffic WHERE day < date('now','-29 days')")
        except (ValueError, KeyError, TypeError, AttributeError, RecursionError):
            return self.respond(400)
        except (OSError, sqlite3.Error):
            return self.respond(503)
        self.respond(204)

    def do_PUT(self):
        if not self.authorized():
            return self.respond(401)
        path = self.target()
        if not path:
            return self.respond(404)
        lengths = self.headers.get_all("Content-Length", [])
        if ("Transfer-Encoding" in self.headers or len(lengths) != 1
                or not re.fullmatch(r"[0-9]{1,8}", lengths[0])):
            return self.respond(400)
        size = int(lengths[0])
        if not 0 < size <= MAX_BYTES:
            return self.respond(413)
        data = self.rfile.read(size)
        if len(data) != size:
            return self.respond(400)

        # Serialise both the precondition and the rename, including competing
        # publishers that previously read the same ETag. GET sees one complete file.
        matches = self.headers.get_all("If-Match", [])
        absent = self.headers.get_all("If-None-Match", [])
        try:
            with self.server.writer:
                if path.exists():
                    if (path.name != "current.json" or absent
                            or matches != [tag(path.read_bytes())]):
                        return self.respond(412)
                    code = 204
                else:
                    if matches or absent != ["*"]:
                        return self.respond(412)
                    code = 201
                replace(path, data)
        except OSError:
            return self.respond(503)
        self.respond(code)


class PromoOrigin(ThreadingHTTPServer):
    last_sample = None

    def metrics(self):
        db = sqlite3.connect(self.root / ".traffic.sqlite")
        db.execute("""CREATE TABLE IF NOT EXISTS traffic(
                      day TEXT, source TEXT, target TEXT, total INTEGER,
                      PRIMARY KEY(day, source, target))""")
        db.execute("""CREATE TABLE IF NOT EXISTS coverage(
                      day TEXT, source TEXT, slot INTEGER, samples INTEGER,
                      PRIMARY KEY(day, source))""")
        return db

    def service_actions(self):
        # One server-side sample per five-minute UTC slot. Never fabricate a
        # page visit, and never reconstruct missed samples after a restart.
        now = time.time()
        current = int(now // SLOT_SECONDS)
        if self.last_sample == current or not (self.root / "current.json").exists():
            return
        self.last_sample = current
        try:
            self.sample(now)
        except (OSError, sqlite3.Error, ValueError, KeyError, TypeError, AttributeError):
            # A broken catalog must not kill the origin or mark a day complete.
            return

    def sample(self, timestamp):
        day = datetime.fromtimestamp(timestamp, timezone.utc).date().isoformat()
        slot = int(timestamp // SLOT_SECONDS) % SLOTS_PER_DAY
        routes = list(destinations(self.root))
        with closing(self.metrics()) as db, db:
            db.executemany("""INSERT INTO coverage VALUES(?, ?, ?, 1)
                              ON CONFLICT(day,source) DO UPDATE SET
                              samples=samples+1, slot=excluded.slot WHERE slot < excluded.slot""",
                           ((day, key, slot) for key, _ in routes))
            for table in ("traffic", "coverage"):
                db.execute(f"DELETE FROM {table} WHERE day < date('now','-29 days')")

    @staticmethod
    def totals(db):
        # Zero visits can be represented only if every slot was observed. Keep
        # the original array shape, adding coverage to the visits row only.
        rows = db.execute("""WITH observed AS (
            SELECT day, source FROM coverage WHERE samples=? AND day < date('now')
              AND day >= date('now','-29 days')
        )
        SELECT t.day, t.source, t.target, t.total, observed.day IS NOT NULL
          FROM traffic t LEFT JOIN observed USING(day, source)
          WHERE t.day BETWEEN date('now','-29 days') AND date('now')
        UNION ALL
        SELECT o.day, o.source, '', 0, 1 FROM observed o
          WHERE NOT EXISTS (SELECT 1 FROM traffic t WHERE t.day=o.day AND t.source=o.source AND t.target='')
        ORDER BY 1 DESC""", (SLOTS_PER_DAY,))
        return [dict(day=day, source=source, target=target, total=total,
                     **({} if target else {"covered": bool(covered)}))
                for day, source, target, total, covered in rows]

    def __init__(self, root, token_file, port=8788):
        self.root = Path(root).resolve()
        token = Path(token_file).resolve()
        if self.root == self.root.parent or token.is_relative_to(self.root):
            raise ValueError("请选择独立的站点目录，并将令牌文件保存在目录外。")
        if not token.is_file() or token.stat().st_mode & 0o077:
            raise ValueError("令牌应为仅当前用户可读的文件。")
        secret = token.read_bytes().strip()
        if not re.fullmatch(rb"[a-zA-Z0-9._~-]{32,256}", secret):
            raise ValueError("令牌必须含 32 至 256 个 URL 安全字符。")
        self.auth = b"Bearer " + secret
        self.root.mkdir(parents=True, exist_ok=True)
        allowed = {"index.html", "style.css", "app.js", "current.json", "releases", ".DS_Store"}
        allowed.update({".traffic.sqlite", ".traffic.sqlite-journal"})
        if any(p.name not in allowed or p.is_symlink() for p in self.root.iterdir()):
            raise ValueError("站点目录有无关文件或符号链接，请使用独立空目录。")
        self.writer = threading.Lock()
        self.directory_fd = os.open(self.root, os.O_RDONLY | os.O_DIRECTORY)
        try:
            fcntl.flock(self.directory_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            super().__init__(("127.0.0.1", port), Objects)
        except Exception:
            self.unlock()
            raise

    def unlock(self):
        if self.directory_fd is not None:
            os.close(self.directory_fd)
            self.directory_fd = None

    def server_close(self):
        super().server_close()
        self.unlock()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, required=True)
    parser.add_argument("--token-file", type=Path, required=True)
    parser.add_argument("--port", type=int, default=8788)
    args = parser.parse_args()
    with PromoOrigin(args.root, args.token_file, args.port) as server:
        print(f"互推源站已启动 http://127.0.0.1:{server.server_port}/v1/", flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass
