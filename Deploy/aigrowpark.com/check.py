#!/usr/bin/env python3
"""Read-only check for the packaged H5 and the first release. No token required."""
import argparse
import http.client
import json
import re
import sys
from pathlib import Path

SITE = Path(__file__).resolve().parent / "v1"


def require(ok, detail):
    if not ok:
        raise ValueError(detail)


def request(path, public):
    connection = (http.client.HTTPSConnection("aigrowpark.com", timeout=10) if public
                  else http.client.HTTPConnection("127.0.0.1", 8788, timeout=10))
    try:
        connection.request("GET", "/v1/" + path, headers={"Cache-Control": "no-cache"})
        response = connection.getresponse()
        data = response.read(2 * 1024 * 1024 + 1)
        require(len(data) <= 2 * 1024 * 1024, "响应过大")
        return response.status, response.headers, data
    finally:
        connection.close()


def check(public, published):
    endpoint = "https://aigrowpark.com/v1/" if public else "http://127.0.0.1:8788/v1/"
    print("正在只读核验", endpoint)
    status, _, _ = request("metrics", public)
    require(status == 401, f"匿名请求 metrics 应为 401，实际 HTTP {status}。请核对 /v1/ 路由与认证。")
    for path, types in [
        ("", {"text/html"}), ("index.html", {"text/html"}),
        ("app.js", {"application/javascript", "text/javascript"}), ("style.css", {"text/css"}),
    ]:
        status, headers, data = request(path, public)
        require(status == 200, f"{endpoint}{path} 返回 HTTP {status}")
        require(headers.get_content_type() in types, f"{path} 响应类型有误")
        require(data == (SITE / (path or "index.html")).read_bytes(), f"{path} 与包内 H5 内容不一致")
    print("页面、脚本、样式和目录首页一致。")
    status, headers, data = request("current.json", public)
    if status == 404 and not published:
        print("PASS · 尚无当前版本，等待 Mac 首次发布。")
        return
    require(status == 200, f"current.json 返回 HTTP {status}")
    require(headers.get_content_type() == "application/json", "current.json 类型异常，请检查网页回退")
    require("no-store" in headers.get("Cache-Control", "").lower(), "current.json 需禁用缓存")
    require(re.fullmatch(r'"[^"\s,]+"', headers.get("ETag", "")), "current.json 缺少强 ETag")
    pointer = json.loads(data)
    require(pointer["schema"] == 1, "指针版本不兼容")
    version = pointer["version"]
    require(re.fullmatch(r"[a-z0-9-]{1,64}", version), "版本号异常")
    prefix = "releases/" + version + "/"
    status, headers, data = request(prefix + "catalog.json", public)
    require(status == 200, f"catalog.json 返回 HTTP {status}")
    require(headers.get_content_type() == "application/json", "catalog.json 类型异常")
    require(re.fullmatch(r'"[^"\s,]+"', headers.get("ETag", "")), "catalog.json 缺少强 ETag")
    catalog = json.loads(data)
    require(catalog["schema"] == 1 and catalog["version"] == version, "清单与指针版本不一致")
    icons = {item["icon"] for item in catalog["items"].values()}
    for icon in icons:
        require(re.fullmatch(r"icons/[a-z0-9-]{1,96}\.png", icon), "非预期图标路径")
        status, headers, data = request(prefix + icon, public)
        require(status == 200 and headers.get_content_type() == "image/png"
                and data.startswith(b"\x89PNG\r\n\x1a\n"), "图标未能正确加载")
    status, _, data = request("current.json", public)
    require(status == 200 and json.loads(data) == pointer, "检查过程中版本已变化，请重试")
    print(f"PASS · 已检查版本 {version}、{len(catalog['views'])} 个入口和 {len(icons)} 张图标。")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="只读核对部署包和远端站点，不使用发布令牌。")
    parser.add_argument("--public", action="store_true", help="使用 aigrowpark.com 的公网 HTTPS 地址")
    parser.add_argument("--published", action="store_true", help="必须已存在首个发布版本")
    args = parser.parse_args()
    try:
        check(args.public, args.published)
    except (OSError, http.client.HTTPException, ValueError, KeyError, TypeError, AttributeError) as exc:
        sys.exit(f"FAIL · {exc}")
