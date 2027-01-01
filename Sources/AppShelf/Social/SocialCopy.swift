import Foundation

enum SocialCopy {
    static func codex(
        _ brief: SocialBrief, imageCount: Int = 0, executable: URL? = SocialCodex.executable,
        retry: @MainActor @Sendable () -> Void = {}
    ) async throws -> [SocialPlatform: SocialPost] {
        guard let executable else { throw SocialCodex.Failure.unavailable }
        return try await SocialCodex.generate(brief, executable: executable, imageCount: imageCount, retry: retry)
    }

    static func local(_ brief: SocialBrief, imageCount: Int = 0) -> [SocialPlatform: SocialPost] {
        let name = brief.name.trimmed
        let summary = SocialLanguage.containsHan(brief.summary) ? brief.summary.trimmed : ""
        let audience = SocialLanguage.containsHan(brief.audience) ? brief.audience.trimmed : ""
        let features = unique(brief.highlights).filter { $0 != summary && SocialLanguage.containsHan($0) }
        let focus = features.first ?? summary
        let subject = focus.isEmpty ? "界面速览" : focus
        let appTag = tag(name)
        let intro = summary.isEmpty ? "这次带大家看看《\(name)》的实际界面。" : summary
        let rednote = SocialPost(
            title: "\(name)｜\(subject)",
            body: paragraphs([
                audience.isEmpty ? "" : "分享给\(audience) 👋", intro,
                features.map { "✓ " + $0 }.joined(separator: "\n"),
                features.count > 1 ? "哪一项最适合你的日常？" : "你会在什么场景用它？",
            ]),
            tags: [appTag, "应用分享", "App体验"],
            captions: [subject] + features + [summary, "看看实际界面", "你会怎么用？"])
        let chapters = features.enumerated().map { index, feature in "\(index + 1). \(feature)" }
        let bilibili = SocialPost(
            title: "【\(name)】" + (focus.isEmpty ? "应用界面速览" : "\(focus) · 界面速览"),
            body: paragraphs([
                intro, audience.isEmpty ? "" : "适合\(audience)观看。",
                chapters.isEmpty ? "" : "本期看点\n" + chapters.joined(separator: "\n"),
                "还想看哪些操作？欢迎在评论区留言。",
            ]),
            tags: [appTag, "软件分享", "应用演示"],
            captions: ["快速上手 · \(name)"] + features + [summary, "实际界面一览", "下期想看什么？"])
        let hook = (features.last ?? summary).trimmingCharacters(in: CharacterSet(charactersIn: "。！？!?. \n"))
        let second = features.dropFirst().first
        let douyin = SocialPost(
            title: hook.isEmpty ? "第一次打开《\(name)》，你会点哪儿？" : "\(short(hook, limit: 15))，从哪一步开始？",
            body: paragraphs([
                "《\(name)》" + (summary.isEmpty ? "" : "\n" + summary), features.joined(separator: " → "),
                second.map { "想看「\(short(focus, limit: 12))」还是「\(short($0, limit: 12))」的详细操作？" }
                    ?? "哪个细节值得单独拍一期？",
            ]),
            tags: [appTag, "手机应用"],
            captions: [subject] + features + [summary, "打开《\(name)》", "你想看哪一步？"])
        let kuaishou = SocialPost(
            title: "一起看看《\(name)》" + (features.first.map { "里的「\($0)」" } ?? ""),
            body: paragraphs([
                audience.isEmpty ? summary : "给\(audience)分享《\(name)》。\n" + summary,
                features.first.map { "先看「\($0)」。" } ?? "",
                features.dropFirst().joined(separator: "\n"),
                hook.isEmpty ? "要是换成你，最想拿它做什么？" : "平时要「\(short(hook, limit: 14))」，你用的是什么办法？",
            ]),
            tags: [appTag, "一起聊软件"],
            captions: ["一起看看《\(name)》"] + features + [summary, "留意这个细节", "说说你的用法"])
        var posts: [SocialPlatform: SocialPost] = [
            .rednote: finish(rednote, for: .rednote, link: brief.link),
            .bilibili: finish(bilibili, for: .bilibili, link: brief.link),
            .douyin: finish(douyin, for: .douyin, link: brief.link),
            .kuaishou: finish(kuaishou, for: .kuaishou, link: brief.link),
        ]
        for platform in SocialPlatform.allCases where platform.isEnglish {
            posts[platform] = englishPost(brief, for: platform, imageCount: imageCount)
        }
        // A list of highlights matching the gallery is also a shot-by-shot script.
        if imageCount >= 2, features.count == imageCount {
            for platform in SocialPlatform.allCases where !platform.isEnglish {
                posts[platform]?.captions = features.map { short($0, limit: 24) }
            }
        }
        return posts
    }

    private static func englishPost(_ brief: SocialBrief, for platform: SocialPlatform, imageCount: Int) -> SocialPost {
        let name = SocialLanguage.englishName(brief)
        let localized = brief.english ?? SocialEnglish()
        let summary = [localized.summary, brief.summary].first(where: SocialLanguage.isEnglish)?.trimmed
        let features = unique(localized.highlights + brief.highlights).filter(SocialLanguage.isEnglish)
        let description: String
        if let summary {
            description = summary
        } else if !features.isEmpty {
            description = features.joined(separator: " · ")
        } else if imageCount > 0 {
            description = "Take a quick look around. Which screen would you explore first?"
        } else {
            description = "What would you like to see in a quick walkthrough of \(name)?"
        }

        var scenes = features
        if scenes.isEmpty, let summary {
            scenes = summary.split(whereSeparator: { ".!?".contains($0) }).map { String($0).trimmed }
                .filter(SocialLanguage.isEnglish)
        }
        var post = SocialPost(title: name, body: description, tags: [tag(name).nonEmpty ?? "AppPreview"], captions: [])
        switch platform {
        case .facebook:
            post.title = features.first.map { "\($0) with \(name)" } ?? "Who would you share \(name) with?"
            post.body = paragraphs([
                description, summary == nil ? "" : features.joined(separator: "\n"),
                summary != nil || !features.isEmpty ? "Who comes to mind when you try this?" : "",
            ])
            if scenes.isEmpty { scenes = ["A first look at \(name)", "Who comes to mind?"] }
        case .youtube:
            post.title = name + " | " + (features.first ?? "A First Look Inside the App")
            post.body = paragraphs([
                summary ?? (features.isEmpty ? description : ""),
                features.map { "• " + $0 }.joined(separator: "\n"),
                summary != nil || !features.isEmpty ? "Which part should we cover in depth next?" : "",
            ])
            if scenes.isEmpty { scenes = ["Inside \(name)", "Explore the layout"] }
        default: break
        }
        if scenes.count < (imageCount >= 2 ? imageCount : 3) {
            scenes += [
                "A first look", "Inside the app", "A closer look", "The little details", "One more screen",
                "What would you try first?",
            ]
        }
        let count = imageCount >= 2 ? imageCount : max(3, min(6, scenes.count))
        post.captions = Array(unique(scenes).prefix(count))
        return finish(post, for: platform, link: brief.link)
    }

    // Keep the original destination intact. The model never needs this URL.
    static func finish(_ post: SocialPost, for platform: SocialPlatform, link: String) -> SocialPost {
        var post = post
        post.reference = platform.reference
        post.title = short(post.title, limit: platform.titleLimit, words: platform.isEnglish)
        post.tags = Array(unique(post.tags.map(tag)).prefix(3))
        post.captions = Array(
            unique(
                post.captions.map {
                    short($0, limit: platform.isEnglish ? 34 : 24, words: platform.isEnglish)
                }
            ).prefix(6))
        let destination = link.trimmed
        if platform == .x {
            post.tags = Array(post.tags.prefix(2))
            // Reserve space for the title, hashtag separators and optional link.
            let used = post.title.count + post.tags.joined().count + post.tags.count * 2
            post.body = short(post.body, limit: 255 - used - (destination.isEmpty ? 0 : 25), words: true)
        }
        post.body = paragraphs([post.body, destination])
        return post
    }

    private static func paragraphs(_ values: [String]) -> String {
        values.map(\.trimmed).filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    private static func tag(_ text: String) -> String {
        String(text.filter { $0.isLetter || $0.isNumber || $0 == "_" }.prefix(32))
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.map(\.trimmed).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private static func short(_ text: String, limit: Int, words: Bool = false) -> String {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if line.count <= limit { return line }
        let prefix = line.prefix(limit - 1)
        if words, let space = prefix.lastIndex(of: " "), !line[prefix.endIndex].isWhitespace {
            return String(prefix[..<space]) + "…"
        }
        return String(prefix).trimmed + "…"
    }
}
