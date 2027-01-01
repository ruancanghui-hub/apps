// Snapshots of individual posts. References inform structure only and never enter product claims.
extension SocialPlatform {
    var reference: CampaignReference? {
        switch self {
        case .facebook:
            CampaignReference(
                url: "https://www.newswhip.com/wp-content/uploads/2020/04/Facebook-Publishing-Q1-2020.pdf#page=16",
                likes: 1_339_933,
                pattern: "用一个动词点明日常小事能怎样变轻松，接着给出读者今天就能照着做的小窍门。只有资料确实列出多项时才用数量。",
                metric: "点赞 · NewsWhip 2020 Q1")
        case .douyin:
            CampaignReference(
                url: "https://www.douyin.com/video/7348363381407010063", likes: 2_560_000,
                pattern: "第一镜先交代成品，点出第一次上手的顾虑。接一句关键操作，用结果回应开场，只留一个值得收藏的细节。",
                metric: "点赞（约）")
        case .youtube:
            CampaignReference(
                url: "https://www.youtube.com/watch?v=6Ms6E2IdlzE", likes: 709_000,
                pattern: "标题点明产品和一个容易错过的用法，短句逐项揭晓，画面紧跟操作。只用资料能支持的细节，不编造隐藏功能。",
                metric: "点赞（约）")
        case .kuaishou:
            CampaignReference(
                url:
                    "https://semlp-partner.kuaishou.com/dynamic?query=%E6%89%8B%E6%9C%BAapp%E6%8E%A8%E8%8D%90%E7%AC%AC%E5%85%AD%E6%9C%9F%EF%BC%88%E5%90%8E%E6%9C%9F%E5%89%AA%E8%BE%91%E7%AF%87%EF%BC%89&product=nebula&yangshi=3",
                likes: 311_063,
                pattern: "从一个具体用途切入，像给熟人推荐工具那样演示关键动作，结尾问大家平时用什么办法做同一件事。",
                metric: "点赞 · 作品 44579933705")
        case .rednote, .bilibili, .x: nil
        }
    }
}
