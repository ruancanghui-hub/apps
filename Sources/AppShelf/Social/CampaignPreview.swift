import Foundation

enum CampaignPreview {
    private struct Track: Encodable {
        let title: String
        let english: Bool
        let ratio: String
        let chapters: [String]
    }

    private struct Preview: Encodable {
        let name: String
        let posts: [String: String]
        let tracks: [Track]
        let slides: Int
        let seconds: Int
    }

    // Render from exported text files, including any changes made after generation.
    static func write(in folder: URL, name: String, pack: SocialPack? = nil) throws {
        let template = try String(contentsOf: CampaignResources.folder.appending(path: "preview.html"), encoding: .utf8)
        var posts = [String: String]()
        let tracks = try (pack?.platforms ?? SocialPlatform.allCases).map { platform in
            posts[platform.title] = try String(
                contentsOf: folder.appending(path: platform.title + "/文案.txt"), encoding: .utf8)
            let ratio =
                platform == .rednote ? "3:4" : platform.videoSize.width > platform.videoSize.height ? "16:9" : "9:16"
            return Track(
                title: platform.title, english: platform.isEnglish, ratio: ratio,
                chapters: pack?.plans?[platform.rawValue]?.scenes.map(\.headline) ?? [])
        }
        let data = try JSONEncoder().encode(
            Preview(
                name: name, posts: posts, tracks: tracks, slides: pack?.slideCount ?? 4,
                seconds: pack?.plans == nil ? 12 : 18))
        let payload = String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "<", with: "\\u003c")
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
        try template.replacingOccurrences(of: "__PAYLOAD__", with: payload)
            .write(to: folder.appending(path: "index.html"), atomically: true, encoding: .utf8)
    }
}
