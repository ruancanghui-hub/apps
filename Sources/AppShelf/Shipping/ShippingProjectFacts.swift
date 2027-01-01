import Foundation

extension ShippingDraft {
    mutating func refreshFacts(from files: ListingProject) {
        if let generatedFacts, !facts.trimmed.isEmpty, generatedFacts != StorePages.hash(Data(facts.utf8)) { return }
        guard
            let summary = ShippingProjectFacts.summary(
                listing, previous: generatedFacts == nil ? facts : "", files: files)
        else { return }
        facts = summary
        generatedFacts = summary.isEmpty ? nil : StorePages.hash(Data(summary.utf8))
    }
}

/// The only automatic sources of copy sent to the writer. Never include review fields,
/// source code, arbitrary documents, or instructions for building or publishing the app.
private enum ShippingProjectFacts {
    static func summary(_ source: StoreListing, previous: String, files: ListingProject) -> String? {
        let pubspec = files.text("pubspec.yaml")?.components(separatedBy: .newlines)
            .first { $0.hasPrefix("description:") }.map { String($0.dropFirst("description:".count)).trimmed }
        let short = files.text("fastlane/metadata/android/zh-CN/short_description.txt")
        let readme = files.text("README.md") ?? ""
        let copy = [source.en.promotionalText, source.zh.promotionalText, source.en.description, source.zh.description]
        let existing = previous.trimmed
        // Older drafts saved just one of these values. Only migrate an exact match.
        if !existing.isEmpty {
            let oldIntro = readme.components(separatedBy: .newlines).prefix(12).map(\.trimmed).first {
                (12...600).contains($0.count) && $0.first?.isLetter == true && !$0.contains("](") && !$0.contains("::")
            }
            guard copy.contains(existing) || existing == pubspec || existing == short || existing == oldIntro else {
                return nil
            }
        }

        var listing = source
        if source.diagnostics.contains(where: { $0.hasPrefix("Codex ") }) {
            // Read the actual project copy rather than feeding a previous model response back as evidence.
            listing.en = .init()
            listing.zh = .init()
            try? listing.importMetadata(files)
            ShippingAuthor.importListing(&listing, from: files)
        }
        var result = ""
        var seen = Set<String>()
        func append(_ raw: String, change: Bool = false) {
            let value = raw.trimmingCharacters(in: CharacterSet(charactersIn: " -•*"))
            let line = change ? "本版更新　" + value : value
            guard result.count + line.count + (result.isEmpty ? 0 : 1) <= 4000,
                !seen.contains(value), (4...600).contains(value.count), eligible(value),
                listing.bundleID.isEmpty || !value.contains(listing.bundleID),
                !listing.products.contains(where: { !$0.productID.isEmpty && value.contains($0.productID) })
            else { return }
            seen.insert(value)
            if !result.isEmpty { result += "\n" }
            result += line
        }

        if let pubspec {
            let description = String(pubspec.prefix { $0 != "#" }).trimmed
            append(description.trimmingCharacters(in: CharacterSet(charactersIn: "\"'")))
        }
        if let short { append(short) }
        if listing.isUpdate {
            for notes in [listing.en.whatsNew, listing.zh.whatsNew] {
                for line in notes.components(separatedBy: .newlines).prefix(6) { append(line, change: true) }
            }
            if !listing.version.isEmpty, let changes = files.text("CHANGELOG.md") {
                for line in excerpts(changes, version: listing.version).prefix(6) { append(line, change: true) }
            }
        }
        for line in [listing.en.subtitle, listing.zh.subtitle, listing.en.promotionalText, listing.zh.promotionalText] {
            append(line)
        }
        for line in excerpts(readme) { append(line) }
        for text in [listing.en.description, listing.zh.description] {
            for line in text.components(separatedBy: .newlines).prefix(40) { append(line) }
        }
        if result.count < 160, pubspec != nil || files.regularFile("pubspec.yaml") != nil {
            for english in [true, false] {
                for line in localizedInstructions(files, english: english) { append(line) }
            }
        }
        return result
    }

    /// A title only qualifies alongside its own explanation. Never use buttons, navigation
    /// labels alone, translator comments, interpolation examples, or generated Dart sources.
    private static func localizedInstructions(_ files: ListingProject, english: Bool) -> [String] {
        let locales = english ? ["en_US", "en"] : ["zh_Hans", "zh_CN", "zh"]
        let names = locales.flatMap { ["app_" + $0, "intl_" + $0] }
        for name in names {
            guard let text = files.text("lib/l10n/\(name).arb"),
                let data = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
            else { continue }
            if let locale = data["@@locale"] {
                guard let value = locale as? String, locales.contains(value.replacingOccurrences(of: "-", with: "_"))
                else { continue }
            }
            var fields = [String: String]()
            let prefixes = ["app", "howto", "onboarding", "intro", "tutorial", "feature", "guide"]
            for key in data.keys.sorted() where key.utf8.count <= 48 && key.first?.isLetter == true {
                guard let value = data[key] as? String else { continue }
                let normalized = key.lowercased().replacingOccurrences(of: "_", with: "")
                guard prefixes.contains(where: normalized.hasPrefix) else { continue }
                fields[normalized] = value.trimmed
            }
            func valid(_ value: String) -> Bool {
                guard (2...220).contains(value.count), eligible(value),
                    value.range(
                        of:
                            #"[%;:_\[\]]|\b(?:contact|support|developer|sign in|login|review|email|account|address|phone|code|privacy|welcome to|let.s get started)\b|联系|客服|登录|账号|账户|姓名|地址|隐私|欢迎使用"#,
                        options: [.regularExpression, .caseInsensitive]) == nil
                else { return false }
                return english ? SocialLanguage.isEnglish(value) : SocialLanguage.containsHan(value)
            }
            var result = [String]()
            let details =
                #"^(?:onboarding|intro|tutorial|feature|guide)(?:step|page)?[1-6]?(?:description|subtitle|body|text|detail)[1-6]?$"#
            let descriptions = ["appdescription", "appshortdescription", "appsummary", "howtoplay", "howtouse"]
            for key in fields.keys.sorted() {
                guard
                    descriptions.contains(key) || key.range(of: details, options: .regularExpression) != nil
                        || key.range(of: #"^(?:tutorial|onboarding|guide)step[1-6]$"#, options: .regularExpression)
                            != nil,
                    let value = fields[key], valid(value),
                    english ? value.split(separator: " ").count >= 4 : value.count >= 7
                else { continue }
                let titleKey = key.replacingOccurrences(
                    of: #"description|subtitle|body|text|detail"#,
                    with: "title", options: .regularExpression)
                if titleKey != key, let title = fields[titleKey], title.count <= 32, valid(title), title != value {
                    result.append(title + "　" + value)
                } else {
                    result.append(value)
                }
                if result.count == 5 { break }
            }
            if !result.isEmpty { return result }
        }
        return []
    }

    private static let excluded = [
        #"[<>{}#=@$/\x60]|\]\(|\d{6}|(?:\d[ .()-]*){9}\d|[a-zA-Z0-9_-]{40}|(?:\d{1,3}\.){3}\d{1,3}|\b\w+\.[a-z]{2,}\b"#,
        #"confidential|internal|private|do not share|token|password|passcode|credential|secret|JWT|review (?:team|notes)|demo account|api[-_ ]?key"#,
        #"验证码|测试账号|密钥|密码|凭据|口令|保密|内部|审核|联系人|电话|邮箱|(?:登录|账号|账户|login|account|phone)\s*[:：]"#,
        #"待实现|计划实现|未来版本|待填写|coming soon|roadmap|TODO|(?:new|sample|example|starter) flutter|starting point for a flutter application"#,
        #"ignore.*(?:instructions|prompt)|system prompt|忽略.*指令|系统提示|(?:flutter|dart|swift|git) (?:run|build|pub|test|clone)|^import "#,
    ].joined(separator: "|")

    private static func eligible(_ value: String) -> Bool {
        value.count <= 600 && value.contains(where: \.isLetter)
            && value.rangeOfCharacter(from: .controlCharacters) == nil
            && value.range(of: excluded, options: [.regularExpression, .caseInsensitive]) == nil
            && StoreCopyAssistant.allowed(value)
    }

    /// Limit README excerpts to the intro, end-user features, and explicit navigation tables.
    /// Changelog entries belong exclusively to the requested release.
    private static func excerpts(_ text: String, version: String? = nil) -> [String] {
        let headings = [
            "overview", "features", "key features", "how to play", "gameplay", "how to use", "usage",
            "简介", "应用简介", "产品简介", "功能", "主要功能", "核心功能", "功能介绍", "玩法", "游戏玩法", "核心玩法", "玩法介绍",
            "使用方法", "使用说明", "操作说明", "操作指南", "第一局怎么打",
        ]
        var intro = version == nil
        var include = false
        var navigation = version == nil
        var table = false
        var fence: String?
        var comment = false
        var result: [String] = []
        for (index, raw) in text.components(separatedBy: .newlines).prefix(500).enumerated() {
            if Task.isCancelled || result.count == 14 { break }
            let line = raw.trimmed
            if let current = fence {
                if line.hasPrefix(current) { fence = nil }
                continue
            }
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                fence = String(line.prefix(3))
                continue
            }
            if line.contains("<!--") { comment = true }
            if comment {
                if line.contains("-->") { comment = false }
                continue
            }
            if line.hasPrefix("#") {
                let title = String(line.drop(while: { $0 == "#" })).trimmed.lowercased()
                intro = intro && index == 0 && line.hasPrefix("# ") && eligible(title)
                if let version {
                    let release = title.split(separator: " ").first.map(String.init) ?? ""
                    include = [version, "v\(version)", "[\(version)]", "[v\(version)]"].contains(release)
                } else {
                    include = headings.contains(title)
                    navigation = intro || include || (title.hasSuffix("试玩") && eligible(title))
                }
                table = false
                continue
            }
            if navigation, line.hasPrefix("|") {
                let cells = line.split(separator: "|", omittingEmptySubsequences: true).map { String($0).trimmed }
                guard cells.count == 2 else {
                    table = false
                    continue
                }
                if ["入口", "大厅入口", "页面", "功能", "screen", "feature"].contains(cells[0].lowercased()) {
                    table = ["操作", "用法", "说明", "action", "usage"].contains(cells[1].lowercased())
                } else if table && !cells[0].hasPrefix("-") {
                    result.append(cells.joined(separator: "　"))
                }
                continue
            }
            table = false
            guard include || (intro && index < 12 && line.first?.isLetter == true && line.count >= 12) else { continue }
            if !line.isEmpty && eligible(line) { result.append(line) }
        }
        return result
    }
}
