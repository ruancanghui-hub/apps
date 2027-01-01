import Foundation

enum SocialPlatform: String, CaseIterable, Codable, Sendable, Identifiable {
    case rednote, bilibili, x, facebook, douyin, kuaishou, youtube
    var id: String { rawValue }
    var isEnglish: Bool { self == .x || self == .facebook || self == .youtube }
    var language: String { isEnglish ? "英文" : "中文" }
    var title: String {
        switch self {
        case .rednote: "小红书"
        case .bilibili: "哔哩哔哩"
        case .x: "X"
        case .facebook: "Facebook"
        case .douyin: "抖音"
        case .kuaishou: "快手"
        case .youtube: "YouTube"
        }
    }

    var titleLimit: Int {
        switch self {
        case .rednote: 20
        case .bilibili: 64
        case .x: 50
        case .facebook: 80
        case .douyin, .kuaishou: 30
        case .youtube: 90
        }
    }
}

struct CampaignReference: Codable, Equatable, Sendable {
    let url: String
    let likes: Int
    let pattern: String
    var live = false
    var metric = "点赞"

    // A locally edited draft cannot turn a source button into an arbitrary external action.
    var sourceURL: URL? {
        guard url.hasPrefix("https://"),
            SocialPlatform.allCases.contains(where: { live ? $0.isPostURL(url) : $0.reference?.url == url })
        else { return nil }
        return URL(string: url)
    }
}

struct SocialPost: Codable, Equatable, Sendable {
    var title: String
    var body: String
    var tags: [String]
    var captions: [String]
    var plan: CampaignPlan?
    var reference: CampaignReference?

    var text: String {
        let hashtags = tags.map { "#" + $0 }.joined(separator: " ")
        return [title, body, hashtags].map(\.trimmed).filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}

struct SocialBrief: Codable, Equatable, Sendable {
    var name: String
    var summary: String
    var highlights: [String]
    var audience: String
    var link: String
    var english: SocialEnglish?
}

struct SocialEnglish: Codable, Equatable, Sendable {
    var name = ""
    var summary = ""
    var highlights: [String] = []
}

enum SocialLanguage {
    static func containsHan(_ text: String) -> Bool {
        text.range(of: #"\p{Han}"#, options: .regularExpression) != nil
    }

    static func isEnglish(_ text: String) -> Bool {
        text.range(of: #"\p{Latin}"#, options: .regularExpression) != nil
            && text.range(of: #"[\p{L}&&[^\p{Latin}]]"#, options: .regularExpression) == nil
    }

    static func englishName(_ brief: SocialBrief) -> String {
        for name in [brief.english?.name ?? "", brief.name] where isEnglish(name) { return name.trimmed }
        let latin = brief.name.split(whereSeparator: \.isWhitespace).filter { isEnglish(String($0)) }
        if !latin.isEmpty { return latin.joined(separator: " ") }
        if let romanized = brief.name.applyingTransform(.toLatin, reverse: false)?
            .applyingTransform(.stripDiacritics, reverse: false), isEnglish(romanized)
        {
            return romanized.trimmed.capitalized
        }
        return "App preview"
    }
}
