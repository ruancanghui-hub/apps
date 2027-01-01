#!/usr/bin/env bash
# Build a fresh, deterministic production package from a closed list of inputs.
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
bash -n Deploy/aigrowpark.com/prepare.sh
python3 -I -B - <<'PY'
from hashlib import sha256
from pathlib import Path
from tempfile import NamedTemporaryFile
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

output = Path("dist/应用架-互推站点-aigrowpark.com.zip")
package = "appshelf-promo-aigrowpark.com/"
config = Path("Deploy/aigrowpark.com")
site = Path("Sources/AppShelf/PromoSite")
inputs = {
    "README.md": config / "README.md",
    "prepare.sh": config / "prepare.sh",
    "check.py": config / "check.py",
    "nginx-v1.conf": config / "nginx-v1.conf",
    "appshelf-promo.service": config / "appshelf-promo.service",
    "promo_origin.py": Path("script/promo_origin.py"),
    "v1/index.html": site / "index.html",
    "v1/style.css": site / "style.css",
    "v1/app.js": site / "app.js",
}
contents = {}
for name, source in inputs.items():
    if not source.is_file() or source.is_symlink() or source.resolve() != Path.cwd() / source:
        raise SystemExit(f"拒绝打包不存在或经过符号链接的文件 {source}")
    data = source.read_bytes()
    text = data.decode("utf-8")
    if not text.strip() or any(part in text for part in ("/Users/", "-----BEGIN PRIVATE KEY-----", "github_pat_")):
        raise SystemExit(f"文件为空或疑似包含本机资料 {source}")
    if name.endswith(".py"):
        compile(text, name, "exec")
    contents[name] = data
contents["SHA256SUMS"] = "".join(
    f"{sha256(data).hexdigest()}  {name}\n" for name, data in sorted(contents.items())
).encode("ascii")

output.parent.mkdir(parents=True, exist_ok=True)
with NamedTemporaryFile(dir=output.parent, delete=False) as partial:
    staged = Path(partial.name)
try:
    with ZipFile(staged, "w", compression=ZIP_DEFLATED) as archive:
        for name, data in sorted(contents.items()):
            entry = ZipInfo(package + name)
            entry.create_system = 3
            entry.compress_type = ZIP_DEFLATED
            entry.external_attr = (0o100755 if name in ("prepare.sh", "check.py") else 0o100644) << 16
            archive.writestr(entry, data)
    with ZipFile(staged) as archive:
        if archive.testzip() or set(archive.namelist()) != {package + name for name in contents}:
            raise SystemExit("部署包完整性检查未通过。")
    staged.replace(output)
finally:
    staged.unlink(missing_ok=True)
print(output)
print("SHA-256", sha256(output.read_bytes()).hexdigest())
PY
