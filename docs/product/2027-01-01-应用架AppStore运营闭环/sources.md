# 应用架 App Store 运营闭环 · 证据与边界

- 访问日期：2027-01-01
- 范围为现有应用架、配套网页、两个客户端和 Apple 官方资料。线上仅查看公开页面与返回类型，没有发送反馈、读取私人反馈或操作商店账号。

## 1. 来源表

| 编号与页面 | 直接链接 | 来源类型 | 访问日期 | 可以支持的决定 |
|---|---|---|---|---|
| A1 · App and submission statuses | [App 与提交状态](https://developer.apple.com/help/app-store-connect/reference/app-information/app-and-submission-statuses/) | Apple 官方帮助 | 2027-01-01 | 商店按国家或地区区分可售状态，提交审核与当地可下载分开表达。 |
| A2 · View ratings and reviews | [查看评分与评论](https://developer.apple.com/help/app-store-connect/monitor-ratings-and-reviews/view-ratings-and-reviews/) | Apple 官方帮助 | 2027-01-01 | 总体评分与文字评论分开，按地区查看，授权角色影响可用能力。 |
| A3 · Ratings, reviews, and responses | [评分与重置](https://developer.apple.com/app-store/ratings-and-reviews/) | Apple 开发者网站 | 2027-01-01 | 总体评分有地区差异，可随版本重置，跨版本趋势需标注变化。 |
| A4 · Campaign links | [活动链接与分析](https://developer.apple.com/help/app-store-connect-analytics/acquisition/campaign-links/) | Apple 官方帮助 | 2027-01-01 | 需先有分析数据。活动在启动至少 24 小时且至少 5 位不同用户首次下载后才可能显示。点击后 24 小时内的首次下载按 Apple 规则归因，多活动以最近一次为准。明细可能被隐藏或合并。 |
| A5 · App Review Guidelines | [审核指南](https://developer.apple.com/app-store/review/guidelines/) | Apple 审核规范 | 2027-01-01 | 3.2.1(i) 支持有独立用途的应用展示自有作品。1.3、2.5.18 和 5.1 提示核对儿童外链、广告适龄及数据处理。需逐款重查。 |
| A6 · List all customer reviews for an app store version | [按版本查询评论](https://developer.apple.com/documentation/appstoreconnectapi/get-v1-appstoreversions-_id_-customerreviews) | Apple API 文档 | 2027-01-01 | 提供指定版本评论列表，可按星级和地区过滤。不能据此推算全部评分分布。 |
| A7 · Apps | [App Store Connect API 资源](https://developer.apple.com/documentation/appstoreconnectapi/apps) | Apple API 文档 | 2027-01-01 | App 资源关联版本和评论。第二阶段单独验证实际账号权限与可读报表。 |
| W1 · 意见与建议 / Feedback | [中文页](https://h5.aigrowpark.com/#/feedback) · [英文示例](https://h5.aigrowpark.com/#/feedback?app=lessdo&lang=en) | 线上公开页面 | 2027-01-01 | 浏览器可见中英文分类、描述、截图、联系与提交控件。未提交，未验证服务端保存应用码。 |
| W2 · 互推入口与指针 | [作品页](https://aigrowpark.com/v1/) · [当前指针](https://aigrowpark.com/v1/current.json) | 公开 HTTPS 只读检查 | 2027-01-01 | 检查时二者均为 HTTP 200、text/html、696 字节。当前指针无法按 JSON 解析，原因待查。 |

### 现有工程证据

下列条目均核对于 2027-01-01。相对链接以本目录为起点，跨项目链接用于本机复核。

| 编号 | 工程材料 | 查到的现状 |
|---|---|---|
| L1 | [卡片](../../../Sources/AppShelf/Views/ShelfCard.swift) · [运营窗口](../../../Sources/AppShelf/PromoUI/GrowthCenter.swift) · [详情区](../../../Sources/AppShelf/PromoUI/GrowthSections.swift) | 卡片有双商店状态和跳转，复制在详情。运营列表按任一商店筛选。离开已上架状态会清掉本地互推开关和核验。 |
| L2 | [运营模型和请求](../../../Sources/AppShelf/Promotion/Growth.swift) · [现有回归用例](../../../Tests/AppShelfTests/GrowthTests.swift) | 公开查询仅解析名称、Bundle ID、商店 ID 与版本。商店最近一页、网页按码读取、重复 ID 跳过和单条改进流转已经存在。 |
| L3 | [资源身份](../../../Sources/AppShelf/Promotion/PromoModels.swift) · [发布规则](../../../Sources/AppShelf/Promotion/PromoRules.swift) | 产品 UUID 关联固定公开码。单市场、排除自身、目标最低适龄不高于来源。现活动参数存于目标与渠道，多个来源会共享。 |
| L4 | [互推网页](../../../Sources/AppShelf/PromoSite/app.js) · [统计服务](../../../script/promo_origin.py) · [部署手册](../../../Deploy/aigrowpark.com/README.md) | 线上模式按作品页访问及跳转点击汇总，维度为 UTC 日、来源及渠道、目标。读取最近 30 天。预览不计，事件不代表下载。 |
| L5 | [运营接入](../../应用运营.md) · [试点指南](../../互推试点.md) · [原互推方案](../2026-12-30-应用架互推资源库/03-MVP范围.md) | 可复用来源设置和既有发布流程。此次将起步规模调整为第一款反馈、第二款互推。 |
| L6 | [表单源码](../../../../41_app_h5/app-h5/src/views/FeedbackView.vue) · [反馈存储与读取](../../../../41_app_h5/app-h5/server/feedbackStore.ts) · [运营列表](../../../../41_app_h5/app-h5/src/ops/OpsApp.vue) | 本机工程能传 app、lang 并按码筛选返回精简字段。运营读取依赖部署层鉴权。本机版本与线上呈现有差异。 |
| L7 | [LessDo 设置](../../../../07_lessdo/lessdo/lib/pages/settings_page.dart) · [LessDo 入口](../../../../07_lessdo/lessdo/lib/widgets/more_works.dart) · [果园蛇蛇反馈](../../../../69_双人贪吃蛇游戏/lib/ui/lobby.dart) · [果园蛇蛇入口](../../../../69_双人贪吃蛇游戏/lib/ui/more_works.dart) | 两个工程均已有构建参数、指定位置和反馈链接。当前机制需构建时传入对应入口，按线上内容动态隐藏需新增。 |
| L8 | [本机数据结构](../../../Sources/AppShelf/Stores/Database.swift) · [备份说明](../../../README.md) | 仅统计本机 Library.store 与 Promotion/Studio.json。40 张未归档卡、40 个不同且非空的包标识，33 张含 iOS、7 张仅 macOS。含 iOS 的有 28 张存在协议记录。5 份运营草稿的 Apple 链接均为空，本机正式站点未启用，发布记录 0。 |

## 2. 竞品自述与独立事实边界

这次在自有工具上补运营流程。以 Apple 官方后台的状态、评价与分析能力作为外部参照，不引入第三方竞品的效果宣称。没有已验证的下载增长、平均转化率或用户规模。样稿全部数字均为虚构样例。

## 3. 未核实信息

- 未将本机包标识批量发送到外部查询。33 款是候选，实际是否在售、地区、主体、评级、不同平台共享销售页等逐款确认。
- 未使用 Apple 密钥。公开接口评分字段可用性、公开评论连续性、编辑后 ID 关系及后台权限，需要用获准的试点应用验证。
- 尚未验证线上反馈写入、后台鉴权与按应用读取。公开页切换语言只能证明界面支持。互推服务的路由、首发资源、统计权限和撤回也需单独联调。
- 目标市场未选定，按该市场的隐私披露、日志保留、删除渠道及商店审核要求核验后再上线。没有在这里作出法律合规结论。

## 4. 检索停止条件

公开资料已支持分版本状态、分区评分、活动归因和自有作品展示边界。余下问题需要授权账号、试点设备或受控环境验证，列入[试点验收](03-MVP范围.md)。
