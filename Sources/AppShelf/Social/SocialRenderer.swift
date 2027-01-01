import Foundation

/// The offline editor uses the same camera and lighting as a scripted campaign. Preserve the
/// 12-second timeline and export one still per source, even if there are more captions than images.
enum SocialRenderer {
    static func render(
        platform: SocialPlatform, appName: String, post: SocialPost, screenshots: [URL], icon: URL?, into folder: URL,
        typography: Set<Int> = []
    ) async throws {
        try Task.checkCancellation()
        guard (1...6).contains(screenshots.count) else { throw PromoFailure("请选择 1 至 6 张应用截图。") }
        try await renderAssets(
            platform: platform, appName: appName, post: post, screenshots: screenshots, icon: icon, into: folder,
            typography: typography)
    }

    static func renderPosters(
        platform: SocialPlatform, appName: String, post: SocialPost, icon: URL?, into folder: URL
    ) async throws {
        try await renderAssets(
            platform: platform, appName: appName, post: post, screenshots: [], icon: icon, into: folder)
    }

    private static func renderAssets(
        platform: SocialPlatform, appName: String, post: SocialPost, screenshots: [URL], icon: URL?, into folder: URL,
        typography: Set<Int> = []
    ) async throws {
        var captions = Array(post.captions.map(\.trimmed).filter { !$0.isEmpty }.prefix(6))
        if screenshots.isEmpty && captions.count < 3 {
            for line in ([post.title] + post.body.components(separatedBy: .newlines) + [appName]).map(\.trimmed)
            where !line.isEmpty && !line.contains("://") && !captions.contains(line) {
                captions.append(line)
                if captions.count == 3 { break }
            }
        }
        let count = screenshots.isEmpty ? 3 : max(screenshots.count, captions.count)
        let scenes = (0..<count).map { index in
            CampaignScene(
                headline: index < captions.count ? captions[index] : post.title, detail: "",
                layout: index == 0 ? .hero : index == count - 1 ? .finale : .focus,
                asset: index % max(1, screenshots.count))
        }
        let style: CampaignStyle =
            switch platform {
            case .rednote, .facebook: .calm
            case .x, .douyin: .night
            case .kuaishou, .bilibili: .vivid
            case .youtube: .minimal
            }
        try await CampaignRenderer.renderLocal(
            platform: platform, name: appName, icon: icon, plan: CampaignPlan(style: style, scenes: scenes),
            visuals: screenshots.map { CampaignVisual(url: $0, isArtwork: false) }, into: folder, typography: typography
        )
    }
}
