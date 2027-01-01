#!/usr/bin/env bash
# First install only. Never edit an existing web server, start a service or reset a token.
set -euo pipefail
cd -- "$(dirname -- "$0")"
umask 077
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
die() { printf '%s\n' "$*" >&2; exit 1; }

[[ "$(uname -s)" == Linux && "$EUID" == 0 ]] || die '请在目标 Linux 服务器上按说明执行首次准备。'
[[ -d /run/systemd/system ]] || die '需要已启动的 systemd。'
for cmd in sha256sum cmp install getent useradd; do
    command -v "$cmd" >/dev/null || die "缺少 $cmd。"
done
sha256sum -c SHA256SUMS
/usr/bin/python3 -I -B -c 'import sys; sys.exit(sys.version_info < (3, 9))' || die '需要 /usr/bin/python3 3.9 或更高版本。'
account=appshelf-promo
opt=/opt/appshelf-promo
etc=/etc/appshelf-promo
state=/var/lib/appshelf-promo
unit=/etc/systemd/system/appshelf-promo.service
for path in "$opt" "$etc" "$state" "$unit" /usr/lib/systemd/system/appshelf-promo.service /lib/systemd/system/appshelf-promo.service; do
    [[ ! -e "$path" && ! -L "$path" ]] || die "已有 $path，拒绝覆盖。升级或修复时请按 README.md 操作。"
done
if getent passwd "$account" >/dev/null || getent group "$account" >/dev/null; then
    die '已存在同名系统账号或用户组，拒绝复用。'
fi
shell="$(command -v nologin)" || die '需要 nologin。'
/usr/bin/python3 -I -B -c 'import socket
with socket.socket() as probe:
    probe.bind(("127.0.0.1", 8788))' || die '回环端口 8788 已被占用。'

useradd --system --user-group --no-create-home --home-dir /nonexistent --shell "$shell" "$account"
install -d -m 0755 -o root -g root "$opt"
install -d -m 0750 -o root -g "$account" "$etc" "$state"
install -d -m 0700 -o "$account" -g "$account" "$state/v1"
install -m 0644 -o root -g root promo_origin.py nginx-v1.conf "$opt/"
install -m 0644 -o root -g root appshelf-promo.service "$unit"
for file in index.html app.js style.css; do
    install -m 0644 -o root -g root "v1/$file" "$state/v1/$file"
    cmp "v1/$file" "$state/v1/$file"
done

# Generate on this machine. Neither the shell arguments nor stdout contain the secret.
/usr/bin/python3 -I -B - <<'PY'
import os, pwd, secrets
account = pwd.getpwnam("appshelf-promo")
with open("/etc/appshelf-promo/write-token", "x", encoding="ascii") as stream:
    stream.write(secrets.token_hex(32) + "\n")
    stream.flush()
    os.fsync(stream.fileno())
    os.fchmod(stream.fileno(), 0o400)
    os.fchown(stream.fileno(), account.pw_uid, account.pw_gid)
PY

printf '%s\n' '站点文件与专用账号已就绪。未修改 Nginx、启动服务或发布作品。请按 README.md 启动、核验并接入。'
