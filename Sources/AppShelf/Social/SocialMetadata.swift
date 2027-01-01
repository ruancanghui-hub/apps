import Darwin
import Foundation
import NaturalLanguage

enum SocialMetadata {
    static func brief(for product: Product, resource: PromoResource?) async -> SocialBrief {
        var brief = SocialBrief(name: product.name, summary: "", highlights: [], audience: "", link: "")
        if let resource, resource.id == product.id, resource.authorized {
            brief.summary = publicLine(resource.summary, limit: 170) ?? ""
            let android = product.platforms.first?.lowercased() == "android"
            let channels: [PromoChannel] = android ? [.android, .ios] : [.ios, .android]
            for channel in channels {
                let listing = resource[channel]
                if listing.verifiedAt != nil, listing.destination(channel) != nil {
                    brief.link = listing.storeURL
                    break
                }
            }
        }
        guard !Task.isCancelled, let workspace = product.active, let store = readStore(in: workspace, locale: .chinese)
        else {
            return brief
        }
        if brief.summary.isEmpty { brief.summary = store.promotion ?? store.subtitle ?? "" }
        brief.highlights = store.features(excluding: [brief.name, brief.summary], limit: 4)
        brief.english = await english(in: workspace)
        return brief
    }

    static func english(in workspace: Workspace) async -> SocialEnglish? {
        guard !Task.isCancelled, let store = readStore(in: workspace, locale: .english) else { return nil }
        let name = store.name ?? ""
        let summary = store.promotion ?? store.subtitle ?? ""
        let highlights = store.features(excluding: [name, summary], limit: 6)
        guard !name.isEmpty || !summary.isEmpty || !highlights.isEmpty else { return nil }
        return SocialEnglish(name: name, summary: summary, highlights: highlights)
    }

    private enum StoreLocale: String {
        case chinese = "zh-Hans"
        case english = "en-US"
    }

    private struct Store {
        var name: String?
        var promotion: String?
        var subtitle: String?
        var highlights: [String] = []

        func features(excluding reserved: Set<String>, limit: Int) -> [String] {
            var seen = reserved
            let candidates = [subtitle].compactMap { $0 } + highlights
            return Array(candidates.filter { seen.insert($0).inserted }.prefix(limit))
        }
    }

    private static func readStore(in workspace: Workspace, locale: StoreLocale) -> Store? {
        // Pin the selected project itself, regardless of the editor's open-root setting.
        let path = workspace.path
        guard !workspace.identity.isEmpty, path.hasPrefix("/"), path != "/",
            path.rangeOfCharacter(from: .controlCharacters) == nil, !path.split(separator: "/").contains("..")
        else { return nil }
        let alias = path.hasPrefix("/var/") || path.hasPrefix("/tmp/")
        let directory = open(alias ? "/private" + path : path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard directory >= 0 else { return nil }
        defer { close(directory) }
        var info = stat()
        guard fstat(directory, &info) == 0, workspace.identity == "\(info.st_dev):\(info.st_ino)" else { return nil }

        func read(_ file: String) -> String? {
            guard !Task.isCancelled else { return nil }
            let descriptor = openat(directory, file, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
            guard descriptor >= 0 else { return nil }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            defer { try? handle.close() }
            var properties = stat()
            guard fstat(descriptor, &properties) == 0, properties.st_mode & S_IFMT == S_IFREG,
                properties.st_nlink == 1, (1...65536).contains(properties.st_size),
                let data = try? handle.read(upToCount: Int(properties.st_size)), data.count == properties.st_size
            else { return nil }
            return String(data: data, encoding: .utf8)
        }

        let english = locale == .english
        let infoTitle = english ? "app information" : "应用信息"
        let promotionTitle = english ? "promotional text" : "推广文本"
        let descriptionTitle = english ? "description" : "描述"
        var store = Store()
        if let text = read("docs/app_store_connect/\(locale.rawValue).txt") {
            var section = ""
            for raw in text.split(whereSeparator: \.isNewline) {
                let line = String(raw).trimmed
                if line.hasPrefix("===") {
                    if section == descriptionTitle { break }
                    section = line.trimmingCharacters(in: CharacterSet(charactersIn: "= ")).lowercased()
                } else if section == infoTitle, let separator = line.firstIndex(where: { $0 == ":" || $0 == "：" }) {
                    let field = String(line[..<separator]).trimmed.lowercased()
                    let value = String(line[line.index(after: separator)...])
                    if english && field == "name" {
                        store.name = publicLine(value, limit: 30, english: true, brand: true)
                    } else if field == (english ? "subtitle" : "副标题") {
                        store.subtitle = publicLine(value, limit: 30, english: english)
                    }
                } else if section == promotionTitle, store.promotion == nil {
                    store.promotion = publicLine(line, limit: 170, english: english)
                } else if section == descriptionTitle, store.highlights.count < 8,
                    let feature = highlight(line, english: english)
                {
                    store.highlights.append(feature)
                }
            }
        }
        for path in ["fastlane/metadata/", "ios/fastlane/metadata/"] {
            let base = path + locale.rawValue + "/"
            if english, store.name == nil, let text = read(base + "name.txt") {
                store.name = publicLine(text, limit: 30, english: true, brand: true)
            }
            if store.promotion == nil, let text = read(base + "promotional_text.txt") {
                store.promotion = publicLine(text, limit: 170, english: english)
            }
            if store.subtitle == nil, let text = read(base + "subtitle.txt") {
                store.subtitle = publicLine(text, limit: 30, english: english)
            }
            if store.highlights.isEmpty, let text = read(base + "description.txt") {
                store.highlights = Array(
                    text.split(whereSeparator: \.isNewline).lazy.compactMap { highlight(String($0), english: english) }
                        .prefix(8))
            }
        }
        return store
    }

    private static func highlight(_ text: String, english: Bool) -> String? {
        let line = text.trimmed
        let bullet = ["•", "·", "- ", "* ", "✓", "✔", "●"].first(where: line.hasPrefix)
        let content = String(line.dropFirst(bullet?.count ?? 0)).trimmed
        guard content.count >= 3, !content.contains("："), !content.contains(":"),
            bullet != nil || content.rangeOfCharacter(from: CharacterSet(charactersIn: "。！？.!?；;")) == nil
        else { return nil }
        let limit = english ? (bullet == nil ? 55 : 90) : (bullet == nil ? 20 : 32)
        return publicLine(content, limit: limit, english: english)
    }

    private static func publicLine(_ line: String, limit: Int, english: Bool = false, brand: Bool = false) -> String? {
        let text = line.trimmed
        guard !text.isEmpty, text.count <= limit, text.rangeOfCharacter(from: .controlCharacters) == nil,
            !ToolInstallation.containsSensitiveText(text),
            text.range(
                of:
                    #"[=@<>]|://|/Users/|/Volumes/|~/|www\.|\d{10}|审核|测试账号|验证码|内部资料|保密|(?:账号|账户|邮箱|手机|密码|联系人|电话|account|login)\s*[:：]"#,
                options: [.regularExpression, .caseInsensitive]) == nil
        else { return nil }
        if english {
            guard SocialLanguage.isEnglish(text),
                text.range(
                    of:
                        #"\b(?:review (?:notes?|team|account)|credentials?|confidential|demo account|passcode|password)\b"#,
                    options: [.regularExpression, .caseInsensitive]) == nil
            else { return nil }
            // A short brand name need not be a dictionary word (e.g. LessDo).
            if !brand {
                let recognizer = NLLanguageRecognizer()
                recognizer.processString(text)
                if recognizer.dominantLanguage != .english,
                    let confidence = recognizer.languageHypotheses(withMaximum: 1).values.first, confidence >= 0.4
                {
                    return nil
                }
            }
        }
        return text
    }
}
