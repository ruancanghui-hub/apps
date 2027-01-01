# 应用架 · 现网反馈与互推维护记录

2027 年 1 月 1 日 · 已切换至正式 HTTPS 站点。首次安装已完成。后续更新请保留现有网站与历史数据，使用本次线上增量包作为基准，禁止直接覆盖 H5 整站。

## 运营入口

- [新版反馈后台](https://h5.aigrowpark.com/admin/appshelf)沿用原运营账号，支持按应用、语言、类型、时间和关键词筛选并人工归类。旧 [运营后台](https://h5.aigrowpark.com/admin) 及其 WorkHappy 功能保持原样。Mac 1.7.0 在「双语网页反馈」中点击「新版反馈后台」即可直达应用架管理页。
- [LessDo 中文](https://h5.aigrowpark.com/#/feedback?app=lessdo&lang=zh) · [English](https://h5.aigrowpark.com/#/feedback?app=lessdo&lang=en)
- [果园蛇蛇中文](https://h5.aigrowpark.com/#/feedback?app=orchard&lang=zh) · [English](https://h5.aigrowpark.com/#/feedback?app=orchard&lang=en)
- [原有通用反馈](https://h5.aigrowpark.com/#/feedback)继续走原逻辑。新应用应使用带独立应用码的链接。登录、授权、主题、游戏入口及旧后台沿用原资源。
- Mac「应用运营 → 反馈」用原运营账号同步单款精简列表。网页运营口令未写入应用。后台保留旧库中两条无应用码的历史记录，未推断其归属。先核对再归类。
- 「推广与流量」已连接 `https://aigrowpark.com/v1/`，写入凭据存放在服务器及当前 Mac 的钥匙串中。点击「读取互推流量」即可刷新。客户端入口根据清单决定是否显示。站点初装没有首发清单，`current.json` 返回 404 属预期，访问根页面不代表某个应用的推荐入口。
- 首轮试点仍需两款自有应用在同一地区在售、主体和素材授权核实、真机验证与首次发布。LessDo 已在美国区查到，果园蛇蛇仍待核实。没有发布测试推荐、开启真实导流或提交 App Store 新版。

## 服务边界

| 服务 | 监听和路径 | 运行数据 |
|---|---|---|
| appshelf-promo.service | 127.0.0.1:8788，仅主域名 HTTPS /v1/ | /var/lib/appshelf-promo/v1 |
| appshelf-feedback.service | 127.0.0.1:3902，仅精确的新版反馈、名册、归类和受保护的运营路径 | /var/lib/appshelf-feedback |
| 原 H5 API | 127.0.0.1:3900，旧版反馈提交及 WorkHappy 保持原进程 | 原数据目录保持不变 |
| 原身份服务 | 127.0.0.1:3901 | 未修改 |

新版表单从 `/api/feedback/app?app=公开码` 查名，向 `/api/appshelf/feedback` 提交，代理只将这个新路径改写为新进程的 `/api/feedback`。旧提交路径继续指向原进程。新表单按匿名提交处理，公开代理清空用户及运营认证头。原有登录授权链路不变。

新版管理 API 沿用原站 Basic Auth。受保护的 Nginx 路径传递已验证的运营身份和服务器内部网关凭据。服务内另行校验该凭据。原反馈文件只读，手工归类写入新服务的 legacy-assignments.json。旧图和新图分别走原始路径和受保护的 appshelf 上传路径。

## 2027-01-01 11:26 反馈来源兼容更新

仅更新 appshelf-feedback.service 的 prod-server.cjs。旧版 /admin 使用 clientId 作为来源列及筛选值，语言使用 locale。鉴权后的全量列表为新记录提供名册名称及 zh-CN 或 en。保留 appCode 和 language。单应用接口仍只返回精简字段。保留已有旧标识，cvnivo 是多个应用共用的标识，不能据此自动认领，未知来源请在新版后台核实后归类。

原程序与数据已备份在 /root/deploy-backup/20270101-112604-feedback-source/。新程序 SHA-256 为 9d7c4beef7fcdf7d2d8d3990ba4ee8a27516505b7a8fb08daf971ab1e7655bc4。如须回退本次修改，只恢复旧 prod-server.cjs 并重启 appshelf-feedback.service，保留现有数据与网站资源。原始 1.6.0 交付包不含此修复。

## 备份与更新

服务器备份位于 `/root/deploy-backup/20270101-1039-appshelf/`，权限为 0700。before 保存两份原站点配置、H5 首页、原管理页及旧反馈文件和附件。active.sha256 记录本次启用配置的指纹。更新前再次备份两项服务各自的运行目录和密钥，保留新增反馈与互推历史。服务器专用服务账号与密钥不包含在交付包内。

- H5 线上包是增量。index.html 是实测的新旧分流页。assets 中只增加旧站缺失的构建资源。原 JS、CSS、图片、游戏文件和历史入口均需保留。任何同名文件内容不符时应先核对。不要把 apps.json、后端代码或配置文件放进网站根目录。
- admin.html 放在 /opt/appshelf-feedback/ 并经鉴权别名 /admin/appshelf 提供，绝不能覆盖原 admin.html。后端程序和两个代理片段也在 /opt/appshelf-feedback/。运行程序使用独立的 Node 20.19.5 副本，随主机运行时补丁同步维护。服务专用密钥由 /etc/appshelf-feedback/service.env 及 gateway.conf 提供，两处须配套维护，不要打印配置内容。私有 apps.json 合并旧公开码后原子替换，名册按请求读取。
- Nginx 为 /usr/local/nginx/sbin/nginx，当前实例使用自定义安装。两个域名只在各自 HTTPS server 内增加一行 include，分别引用 /opt/appshelf-promo/nginx-v1.conf 和 /opt/appshelf-feedback/nginx-feedback.conf。检查配置后只平滑重载该实例。无需重启 PM2、身份服务、游戏或主站。
- 更新前核对现网已发生的独立改动。先验证新服务和查名路由，再增加资源，最后原子切换对应 HTML。侧边服务须保持单进程写入。部署目录内的生成文件只用于对应版本的更新或恢复。
- 本次重建工具 build-feedback-delta.py 依赖本地工程 APP_H5_ROOT 和脚本目录中的原站 before-index.html、legacy/web/assets、初版构建 h5/ 和经核对的 merged-index.html。先用 merge-feedback-index.py 核对原入口和依赖。工具只在 Vite 编译时重定向新反馈模块的提交地址，针对本次固定版本检查哈希，若源文件有更新须重新核对。后端源代码在 app-h5 的 server 目录。

## 回退

1. 先核对 active.sha256 与当前配置。若期间有其他更新，请只合并撤销对应 include，不能直接覆盖其他人的改动。
2. H5 如需回退，先恢复原入口，保留新增静态资源和两套反馈数据。处理已打开的新版表单后再撤销 H5 新增的 include。如需回退互推，只撤销主站新增的 include。
3. 用 `/usr/local/nginx/sbin/nginx -t` 检查，通过后执行 `/usr/local/nginx/sbin/nginx -s reload`。重新运行备份目录下的 `python3 stage/network-safety.py` 核对受保护入口和原服务。按需停用对应的新服务。不要复写原反馈数据库或清理用户新增信息。
