# 应用架互推站点 · 腾讯云部署

固定入口为 **`https://aigrowpark.com/v1/`**。只有这个路径交给互推服务，原网站继续由现有 Nginx 配置提供。以下步骤适用于已托管该域名的 Linux 单机。安装包可以独立上传，服务器无需拉取应用架代码，也无需安装 Node、Swift 或数据库。

| 内容 | 所在位置 |
|---|---|
| 服务器程序与 Nginx 片段 | `/opt/appshelf-promo/` |
| 专用服务账号 | `appshelf-promo`，无登录权限 |
| 服务配置 | `/etc/systemd/system/appshelf-promo.service` |
| 服务器独立生成的令牌 | `/etc/appshelf-promo/write-token` |
| H5、版本指针与发布资源 | `/var/lib/appshelf-promo/v1/` |
| 仅本机可访问的源站 | `http://127.0.0.1:8788/v1/` |

部署包的 `v1/` 下仅有 `index.html`、`style.css`、`app.js`。首次发布前没有 `current.json`，也没有商店链接、图标和作品清单。请保留该包以便检查线上文件是否与 Mac 匹配。

## 1. 上线前核对

- 核对域名已指向目标腾讯云服务器，现有 HTTPS 证书覆盖 `aigrowpark.com`。APP 与网页均使用不带 www 的固定地址。确认没有站点级跳转、鉴权或错误页拦截此路径。
- 先备份现有 Nginx 站点配置。确认当前网站未使用 `/v1/`，包括同名 API 和更长的子路径。若已占用，请先解决路径冲突，避免现有服务受到影响。
- 以下步骤使用系统自带的 `/usr/bin/python3` 3.9 及以上、systemd、Nginx、Bash、unzip、GNU coreutils 和 useradd。确认 `127.0.0.1:8788` 空闲。使用已有的 HTTPS 443 入口，腾讯云安全组与主机防火墙均无需开放 8788。
- 如使用腾讯云 CDN、WAF 或其他代理，为 `/v1/` 保留 GET、HEAD、PUT、POST 及必要请求头。初次接入建议整个前缀绕过缓存，关闭 HTML/JS/CSS 压缩改写、图片转换、404 回填和重定向。核对访问日志政策、商店合规、发行主体与图标授权。
- 统计需要 Python 标准库 sqlite3。`POST /v1/events` 仅接受当前清单允许的来源和目标，按 UTC 日期累加到站点目录内的 `.traffic.sqlite`，写入和采样时清理超过 30 天的数据。数据库文件不可经 HTTP 读取，禁止将此目录另行静态映射。`GET /v1/metrics` 使用发布令牌，匿名应返回 401。升级需同步替换源站、Nginx 片段和三个前端文件，停服备份数据库。建议在代理层为 events 配置限速，浏览器上报会受网络和重复访问影响。

### 流量覆盖与版本兼容

源站在每个 UTC 日内每 5 分钟检查一次可用的来源和目标，按来源保留采样次数及最后一个时间段。这个检查不生成访问量，也不请求客户端。一天内 288 个时间段均有有效采样时，次日的访问行会带 `covered: true`。只有这样的日期允许明确记录零访问。旧服务的历史数字仍可显示，缺少覆盖记录时应用架不会推断访问增幅。切换源站后需积累两个完整的 7 日窗口才可能出现增长提示。这个指标不能证明外部代理及终端网络持续可用。

升级时保留现有数据库与线上内容，停机备份后同步替换 `promo_origin.py` 与 `check.py`，再按文末说明核验。采样表按需创建。未运行过新版服务的日期不回填。部署包不含应用清单、运营资料、演示记录、访问令牌或真实统计。

## 2. 上传并准备文件

用 SSH 文件传输工具将整个 ZIP 放进服务器上独立的非网站目录，可在传输时将文件改名为 `appshelf-promo.zip`。以常规用户登录，进入 ZIP 所在目录。每次解压使用空目录。

```sh
mkdir appshelf-first-install
unzip appshelf-promo.zip -d appshelf-first-install
cd appshelf-first-install/appshelf-promo-aigrowpark.com
sha256sum -c SHA256SUMS
/usr/bin/python3 --version
```

检查 `prepare.sh`、`appshelf-promo.service` 与 `nginx-v1.conf`。下面的准备脚本只适用于首次安装。它会新建独立账号和目录，复制三个 H5 文件、源站脚本、配置片段和服务单元，并在服务器内生成令牌。遇到同名账号、目录、服务单元或端口冲突时停止。不会编辑原网站、启用服务、创建首个推荐版本或输出令牌。

```sh
sudo bash ./prepare.sh
sudo systemctl daemon-reload
sudo systemctl enable --now appshelf-promo.service
sudo systemctl status appshelf-promo.service --no-pager
/usr/bin/python3 -I -B check.py
```

首次核对预期显示“尚无当前版本，等待 Mac 首次发布”。运行 `check.py` 时请保留旁边的 `v1/` 文件夹。源站启动失败先看 `sudo journalctl -u appshelf-promo.service -n 50 --no-pager`。排查 Python 版本、端口占用、目录权限与系统访问控制，保留系统原有防护设置。

## 3. 只接入 Nginx 的一个路径

在现有 `aigrowpark.com` 的 HTTPS `server { ... }` 内，添加下面这一行。与已有 `location` 并列，不要放入另一个 `location`。若通过面板管理 Nginx，使用该站点的 HTTPS 自定义配置区。不要把片段加入全局 `http` 块或其他域名。

```nginx
include /opt/appshelf-promo/nginx-v1.conf;
```

该文件只定义 `location ^~ /v1/`。其中 `proxy_pass` 地址末尾不带斜杠，使源站收到完整的 `/v1/` 路径。先检查语法，再平滑重载。若由面板管理，请使用面板对应的 Nginx 检查与重载操作。

```sh
sudo nginx -t && sudo systemctl reload nginx
/usr/bin/python3 -I -B check.py --public
```

公网检查只读访问固定的 HTTPS 站点，校对三个文件和目录首页。首次没有当前版本时 404 仅应出现在 `current.json`。同步抽查原网站首页和既有功能正常。出现 502 时检查回环监听、代理端口及站点进程权限，出现 301、302 或首页内容不符时先检查域名跳转和 CDN 规则。

## 4. 在 Mac 应用架完成首次发布

1. 通过受信任的 SSH 会话读取服务器上的 `/etc/appshelf-promo/write-token`。令牌只在服务器初装时生成。可在 Mac 终端将下列示例中的 SSH 别名换成实际已配置的主机别名，用管道复制到本机剪贴板。
2. 打开「互推中心 → 站点设置」，填写公开发行主体、目标市场、反馈邮箱，选择「HTTPS 正式站点」，固定地址填 `https://aigrowpark.com/v1/`。粘贴令牌本身，不带 `Bearer ` 前缀。确认托管政策后保存到本机钥匙串。随后清空剪贴板，避免令牌进入聊天记录或截图。
3. 核对正式资料、上架地区与商店目标，预览两个入口。首次确认发布时，应用架上传版本化图标和清单，核验后才写入 `current.json`。若已有版本，先读取站点并比较变化。
4. 在原解压目录运行发布后的只读检查。用应用架生成的完整来源链接在实际客户端检查展示和返回。直接打开不带来源参数的 `/v1/` 会提示无法识别入口，这是预期保护行为。

```sh
# 在 Mac 终端复制，替换 tencent-host 为实际 SSH 别名。未开启免密 sudo 时请改用私有 SSH 会话手动读取。
ssh tencent-host 'sudo -n cat /etc/appshelf-promo/write-token' | tr -d '\r\n' | pbcopy
# 保存后在 Mac 清空剪贴板
pbcopy < /dev/null
```

```sh
# 在服务器的解压目录检查正式发布
/usr/bin/python3 -I -B check.py --public --published
```

## 5. 日常维护与恢复

- **更新推荐**　通过 Mac 修改资源与顺序，预览后重新发布。日常无需上传 ZIP 或重新启动服务。遇到基线冲突先同步最新版本。
- **紧急暂停**　在 Mac 使用「暂停与恢复」，验证旧卡片无法继续跳转。回滚历史顺序仍会保留禁用列表。暂停不等于删除历史对象，涉及素材撤权时还需清理对应历史文件和 CDN 缓存。
- **出现 401、403、412**　分别检查令牌和 Authorization 转发、代理及 WAF 对路径和 PUT 的限制、当前基线与 ETag 是否一致。配置错误时不要关闭条件写入。
- **升级程序或 H5**　保留全部 `current.json`、`releases/` 与令牌，先备份 `/var/lib/appshelf-promo/v1/` 和配置。在维护窗口使用兼容旧入口的新版源站与三个匹配的 H5 文件替换原程序和页面。再次核验预览、暂停和回滚。首装脚本会阻止覆盖既有部署。
- **更换令牌**　在服务器私有目录生成新的随机令牌并原子替换，保留服务用户所有权与 `0400` 权限。重启 `appshelf-promo.service`，更新 Mac 钥匙串。不要把令牌放入网站目录、日志或 URL。
- **撤销接入**　移除步骤 3 中新增的一行，复核 `nginx -t` 后平滑重载。若需关闭源站，再执行 `sudo systemctl disable --now appshelf-promo.service`。保留站点文件和令牌以便恢复。已接入的旧客户端将暂时无法加载推荐。
