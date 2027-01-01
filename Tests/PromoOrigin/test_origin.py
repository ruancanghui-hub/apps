import http.client
import json
import os
import secrets
import sys
import tempfile
import threading
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "script"))
from promo_origin import PromoOrigin


class OriginTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name) / "data"
        self.token = self.root.parent / "token"
        secret = secrets.token_hex(32)
        self.token.write_text(secret)
        os.chmod(self.token, 0o600)
        self.auth = {"Authorization": "Bearer " + secret}
        self.create = {**self.auth, "If-None-Match": "*"}
        self.server = PromoOrigin(self.root, self.token, port=0)
        self.addCleanup(self.server.server_close)
        self.thread = threading.Thread(target=self.server.serve_forever, args=(0.02,))
        self.thread.start()
        self.addCleanup(self.thread.join)
        self.addCleanup(self.server.shutdown)

    def send(self, verb, path, body=None, headers=None):
        conn = http.client.HTTPConnection("127.0.0.1", self.server.server_port, timeout=4)
        try:
            conn.request(verb, "/v1/" + path, body, headers or {})
            response = conn.getresponse()
            return response.status, response.headers, response.read()
        finally:
            conn.close()

    def test_private_aggregate_and_public_route_validation(self):
        pointer = {"version": "r1", "blockedItems": ["b/ios-main"], "blockedSources": []}
        catalog = {"views": {"a/ios-main": [{"items": ["a", "b", "c"]}]}}
        self.send("PUT", "current.json", json.dumps(pointer), self.create)
        self.send("PUT", "releases/r1/catalog.json", json.dumps(catalog), self.create)
        def record(target):
            data = json.dumps({"key": "a/ios-main", "target": target})
            return self.send("POST", "events", data, {"Content-Type": "application/json"})[0]
        for target in ("a", "b", "unknown", None):
            self.assertEqual(record(target), 400)
        for target in ("", "", "c"):
            self.assertEqual(record(target), 204)
        self.assertEqual(self.send("GET", "metrics")[0], 401)
        self.assertEqual(self.send("GET", ".traffic.sqlite")[0], 404)
        status, headers, data = self.send("GET", "metrics", headers=self.auth)
        self.assertEqual((status, headers["Cache-Control"]), (200, "no-store"))
        self.assertEqual({row["target"]: row["total"] for row in json.loads(data)}, {"": 2, "c": 1})

    def test_store_immutable_files_and_read_index(self):
        for path, content_type in [
            ("index.html", "text/html"), ("app.js", "text/javascript"), ("style.css", "text/css"),
            ("releases/r1/catalog.json", "application/json"), ("releases/r1/icons/a.png", "image/png"),
        ]:
            self.assertEqual(self.send("PUT", path, b"file", self.create)[0], 201)
            status, headers, data = self.send("GET", path)
            self.assertEqual((status, data), (200, b"file"))
            self.assertEqual(headers.get_content_type(), content_type)
            self.assertEqual("immutable" in headers["Cache-Control"], path.startswith("releases/"))
            self.assertEqual(self.send("PUT", path, b"replacement", self.create)[0], 412)
            overwrite = {**self.auth, "If-Match": headers["ETag"]}
            self.assertEqual(self.send("PUT", path, b"replacement", overwrite)[0], 412)
        self.assertEqual(self.send("GET", "")[2], b"file")
        self.assertEqual(self.send("HEAD", "")[2], b"")

    def test_concurrent_pointer_replacements_have_one_winner(self):
        path = "current.json"
        self.assertEqual(self.send("GET", path)[0], 404)
        self.assertEqual(self.send("PUT", path, b"one", self.auth)[0], 412)
        self.assertEqual(self.send("PUT", path, b"one", self.create)[0], 201)
        _, headers, _ = self.send("GET", path)
        self.assertEqual(headers["Cache-Control"], "no-store")
        match = {**self.auth, "If-Match": headers["ETag"]}
        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(lambda data: self.send("PUT", path, data, match)[0], [b"two", b"three"]))
        self.assertEqual(sorted(results), [204, 412])
        self.assertEqual(self.send("GET", path)[2], [b"two", b"three"][results.index(204)])
        self.assertEqual(self.send("PUT", path, b"stale", match)[0], 412)

    def test_auth_and_path_boundaries(self):
        self.assertEqual(self.send("PUT", "current.json", b"bad")[0], 401)
        self.assertEqual(self.send("PUT", "x", b"bad", {"Authorization": "Bearer wrong"})[0], 401)
        (self.root / "app.js").symlink_to(self.token)
        for path in ["../token", "app.js", "releases/r1/icons/../../token", "release.zip", "current.json?key=x"]:
            self.assertEqual(self.send("PUT", path, b"bad", self.create)[0], 404)
            self.assertEqual(self.send("GET", path)[0], 404)
        self.assertEqual(self.send("GET", "current.json")[2], b"")

    def test_single_writer_and_private_token(self):
        with self.assertRaises(BlockingIOError):
            PromoOrigin(self.root, self.token, port=0)
        with self.assertRaises(ValueError):
            PromoOrigin(self.root.parent, self.token, port=0)
        self.token.chmod(0o644)
        with self.assertRaises(ValueError):
            PromoOrigin(self.root, self.token, port=0)


if __name__ == "__main__":
    unittest.main()
