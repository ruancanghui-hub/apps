# 应用架互推资源库 · 依据

- 访问日期：2026-12-30（按工作机日期）
- 调研范围：同一开发者作品页、跨应用推广边界、官方商店链接、归因和托管限制。

## 1. 来源表

| 页面标题 | URL | 来源类型 | 访问日期 | 支持的结论 |
|---|---|---|---|---|
| S1 · Create or update your Developer Profile | [Google Play 开发者资料页](https://support.google.com/googleplay/android-developer/answer/9873827?hl=en-GB_in) | 官方产品帮助 | 2026-12-30 | 开发者可以介绍品牌、突出一款产品、展示其他已发布作品。有已发布应用才能创建资料页。 |
| S2 · App Review Guidelines | [Apple 审核指南](https://developer.apple.com/app-store/review/guidelines/) | 平台规范 | 2026-12-30 | 3.2.1(i) 允许在有自身核心价值的 App 中推广自己的其他应用。3.2.2(i) 限制仿商店式第三方集合。1.3 涉及儿童类别的外链。2.5.18 涉及广告与年龄适配。5.1.2(iv) 涉及营销目的的安装情况收集。 |
| S3 · Prepare your app for review | [Google Play 广告申报示例](https://support.google.com/googleplay/android-developer/answer/9859455) | 平台规范 | 2026-12-30 | 自家推广横幅、插屏、广告墙等有申报示例。仅通过主菜单清晰进入且不干扰游戏的自家作品入口有不同示例，须结合所有广告形式判断。 |
| S4 · App Promotion | [Google Play 推广规则](https://support.google.com/googleplay/android-developer/answer/9899004?hl=en) | 平台规范 | 2026-12-30 | 推广须透明，避免误导或未由用户知情操作触发的商店跳转与安装。 |
| S5 · Linking to Google Play | [Android 开发者文档](https://developer.android.com/distribute/marketing-tools/linking-to-google-play) | 平台技术资料 | 2026-12-30 | 可用目标应用的包名构建商店详情链接。链接格式正确仍要核对实际发布主体和地区。 |
| S6 · Campaign links | [App Store Connect 营销活动链接](https://developer.apple.com/help/app-store-connect-analytics/acquisition/campaign-links) | 平台技术资料 | 2026-12-30 | 可按营销活动分析首次下载。存在可用条件、时间窗口、最小展示阈值，低流量渠道可能没有可见数据。 |
| S7 · GitHub Pages limits | [GitHub Pages 使用限制](https://docs.github.com/en/pages/getting-started-with-github-pages/github-pages-limits) | 托管条款与容量 | 2026-12-30 | 对线上业务、以促成商业交易为主的网站、商业 SaaS 等有限制，也有带宽软上限。正式托管需另审用途。 |
| L1 · 应用架产品与工作区模型 | [Models.swift](../../../Sources/AppShelf/Models/Models.swift) | 工程源码 | 2026-12-30 | 产品含名称、图标引用、平台、工作区、协议信息。尚无专门的互推上架资料或商店渠道模型。 |
| L2 · 当前资料库 | [本地存储实现](../../../Sources/AppShelf/Stores/Database.swift) | 本机只读盘点 | 2026-12-30 | 40 款产品、51 个工作区、40 条图标路径。33 款带 iOS 标记，21 款带 Android 标记，有重叠。盘点结果来自本机数据，源码只解释存储结构。 |
| L3 · 需求对话 | 本次用户提供 | 用户需求 | 2026-12-30 | 在游戏与应用中布置明显入口，通过 H5 互相引流，在 Mac 配置类别和顺序，新增产品可接入。 |

## 2. 竞品自述与独立事实边界

S1 为可替代的官方作品页，用于建立功能基线。未核实其转化率、算法或跨商店能力。
S2 至 S4 说明平台边界。上线时需要核对发布主体、年龄分级、页面和原有广告形式，本文不承诺过审。
S6 的点击归因依赖商店侧数据。文档中的试点门槛均为规划假设。
S7 未对本项目作出单独裁定。已有的协议页按现状维护。

## 3. 未核实信息

- 各产品上线地区、发行主体、年龄受众、商店 ID 和可访问性尚未逐款确认；示例中的渠道状态是模拟值。
- 尚未确认开发者拥有的独立域名、托管合同、目标市场、现有统计与隐私授权。生产上线前逐项确定。
- 未研究中国大陆各安卓商店、其他分发渠道或儿童产品的完整准入流程，首版未核验渠道默认关闭。
- 本轮未核验同一个人控制的不同发行主体能否视为同一开发者，默认不跨主体推广。

## 4. 研究停止条件

官方资料足以支撑自有作品页、主动入口和商店跳转的方案比较。面向具体应用的审核和转化证据留给试点，不用行业均值替代。
