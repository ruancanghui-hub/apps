import Foundation

extension StoreListing {
    /// Prefer dedicated files, then recognized listing fields. Never copy an entire Markdown file
    /// or its contact, signing, login and pre-submission instructions.
    mutating func importMetadata(_ files: ListingProject) throws {
        var sources = Set<String>()
        for prefix in ["ios/fastlane/metadata", "fastlane/metadata", "store", "docs/store"] {
            for (locale, key) in [("zh-Hans", \Self.zh), ("zh-CN", \Self.zh), ("en-US", \Self.en)] {
                for (name, field) in ListingField.fastlane {
                    let path = "\(prefix)/\(locale)/\(name).txt"
                    guard let value = files.text(path), !Self.privateText(value),
                        self[keyPath: key][keyPath: field].isEmpty
                    else { continue }
                    self[keyPath: key][keyPath: field] = value
                    sources.insert("\(prefix)/\(locale)")
                }
            }
            if let value = files.text("\(prefix)/copyright.txt"), copyright.isEmpty, !Self.privateText(value) {
                copyright = value
            }
            if let value = files.text("\(prefix)/primary_category.txt"), category.isEmpty, !Self.privateText(value) {
                category = value
            }
        }
        for (locale, key) in [("zh-Hans", \Self.zh), ("en-US", \Self.en)] {
            let name = "docs/app_store_connect/\(locale).txt"
            if let text = files.text(name) {
                try absorb(text, defaultLocale: key)
                sources.insert(name)
            }
        }
        let known = [
            "上架appstore填写资料", "上架appstore资料", "中英文上架资料", "商店文案", "app_store_listing",
            "appstore-listing", "app_store_metadata", "app-store-submission", "appstore提审",
            "app-store-connect-submission", "appstore-en-us", "appstore-zh-hans",
        ]
        let folders =
            ["", "store"]
            + files.children("").filter { $0.lowercased() == "docs" }.flatMap {
                [$0, $0 + "/store", $0 + "/release"]
            }
        for directory in folders {
            for name in files.children(directory) where name.lowercased().hasSuffix(".md") {
                let stem = String(name.dropLast(3)).lowercased()
                let localized =
                    (directory.lowercased() == "docs/store" || directory == "store")
                    && ["en-us", "zh-hans"].contains(stem)
                guard localized || known.contains(stem) else { continue }
                let path = directory.isEmpty ? name : directory + "/" + name
                guard let text = files.text(path) else { continue }
                let locale: WritableKeyPath<Self, Copy>? =
                    stem.hasSuffix("zh-hans")
                    ? \Self.zh
                    : stem.hasSuffix("en-us") ? \Self.en : nil
                try absorb(text, defaultLocale: locale)
                sources.insert(path)
            }
        }
        let note = "文案来源 · " + sources.sorted().joined(separator: "、") + "。请按本版实际功能核对。"
        if !sources.isEmpty, !diagnostics.contains(note) { diagnostics.append(note) }
    }

    private mutating func absorb(_ text: String, defaultLocale: WritableKeyPath<Self, Copy>?) throws {
        typealias Key = WritableKeyPath<StoreListing, Copy>
        let lines = text.components(separatedBy: .newlines)
        var locale = defaultLocale
        var field: WritableKeyPath<Copy, String>?
        var table: [(Int, Key)] = []
        var buffer = [String]()
        var codeBlock = false
        var copyrightSection = false
        var fieldFirst = false
        var languageTitle = false

        func clean(_ line: String) -> String {
            line.trimmingCharacters(in: CharacterSet(charactersIn: "#=*>~ \t" + "`"))
        }
        func normalized(_ value: String) -> String {
            value.lowercased().replacingOccurrences(of: "’", with: "'")
                .replacingOccurrences(of: #"^[一二三四五六七八九十0-9.、 ]+"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: "「」* "))
        }
        func language(_ title: String) -> Key? {
            if title.contains("简体中文") || title.contains("zh-hans") || title.contains("chinese (simplified)")
                || title.hasPrefix("中文") || title.hasPrefix("推荐（中文区")
            {
                return \Self.zh
            }
            if title.contains("english") || title.contains("en-us") || title.hasPrefix("英文") { return \Self.en }
            return nil
        }
        func valid(_ value: String) -> Bool {
            !value.isEmpty && value != "—" && !Self.privateText(value)
                && value.range(
                    of:
                        #"(?i)(?:\b(?:login|demo|test) (?:account|user|password)\b|待填写|待补充|/private/|测试账号|审核账号|(?:内部|保密)资料)"#,
                    options: .regularExpression) == nil
        }
        func assign(_ source: String, to key: Key, at field: WritableKeyPath<Copy, String>) {
            let value = source.trimmed
            guard valid(value), self[keyPath: key][keyPath: field].isEmpty else { return }
            self[keyPath: key][keyPath: field] = value
        }
        func flush() {
            defer { buffer.removeAll() }
            let text = buffer.joined(separator: "\n").trimmed
            if copyrightSection, copyright.isEmpty, valid(text), text.count <= 120 { copyright = text }
            if let field, let locale {
                assign(text, to: locale, at: field)
            } else if codeBlock, field == \Copy.keywords, SocialLanguage.containsHan(text), text.contains(",") {
                assign(text, to: \Self.zh, at: \Copy.keywords)
            }
        }
        for raw in lines {
            try Task.checkCancellation()
            let s = raw.trimmed
            if s.hasPrefix(String(repeating: "`", count: 3)) || s.hasPrefix("~~~") {
                if codeBlock { flush() } else { buffer.removeAll() }
                codeBlock.toggle()
                continue
            }
            if codeBlock {
                if field != nil || copyrightSection { buffer.append(raw) }
                continue
            }
            if s.hasPrefix("|") {
                flush()
                let cells = s.split(separator: "|", omittingEmptySubsequences: false).dropFirst().map {
                    clean(String($0))
                }
                guard cells.count > 1 else { continue }
                if let f = ListingField.field(normalized(cells[0])) {
                    for (i, key) in table where i < cells.count { assign(cells[i], to: key, at: f) }
                    if table.isEmpty, let locale { assign(cells[1], to: locale, at: f) }
                } else if !cells[0].hasPrefix("-") && !cells[0].hasPrefix(":") {
                    let headings = cells.enumerated().compactMap { i, label in
                        language(normalized(label)).map { (i, $0) }
                    }
                    if !headings.isEmpty { table = headings }
                }
                continue
            }
            table = []
            // A bold label followed by text on the same line is one field, not a new section.
            if let locale, s.hasPrefix("**"), let end = s.dropFirst(2).range(of: "**"),
               let target = ListingField.field(normalized(String(s[s.index(s.startIndex, offsetBy: 2)..<end.lowerBound]))),
               let value = String(s[end.upperBound...]).trimmingCharacters(in: CharacterSet.whitespaces.union(
                    CharacterSet(charactersIn: "：:"))).nonEmpty {
                flush()
                field = nil
                copyrightSection = false
                fieldFirst = false
                languageTitle = true
                assign(value, to: locale, at: target)
                continue
            }
            if let locale, s.hasPrefix("- "), let separator = s.firstIndex(of: "　"),
                let target = ListingField.field(normalized(String(s[..<separator].dropFirst(2))))
            {
                // Inline labeled fields start a language section. Do not capture the next
                // language's bullets as the previous translation's description.
                field = nil
                fieldFirst = false
                languageTitle = true
                assign(String(s[s.index(after: separator)...]), to: locale, at: target)
                continue
            }
            let title = normalized(clean(s.hasPrefix("- **") ? String(s.dropFirst(2)) : s))
            if s.hasPrefix("## "), (title.hasPrefix("in-app purchase ") || title.hasPrefix("内购商品 ")) {
                flush()
                return
            }
            if s.hasPrefix("#") || s.hasPrefix("===") || s.hasPrefix("**") || s.hasPrefix("- **")
                || (fieldFirst && title == "英文市场可用：")
            {
                flush()
                copyrightSection = title == "版权" || title == "copyright"
                let newLocale = language(title)
                let newField = ListingField.field(title)
                if let newField {
                    if !languageTitle || fieldFirst { locale = defaultLocale }
                    if let newLocale { locale = newLocale }
                    field = newField
                    fieldFirst = locale == nil
                } else if let newLocale {
                    if !fieldFirst { field = nil }
                    locale = newLocale
                    languageTitle = !fieldFirst
                } else {
                    field = nil
                    if s.hasPrefix("## ") || title.contains("繁體")
                        || (s.hasPrefix("### ") && !["app information & version metadata", "应用信息与版本字段"].contains(title)) {
                        fieldFirst = false
                        languageTitle = false
                        locale = defaultLocale
                    }
                }
                continue
            }
            if field == nil, let sep = s.firstIndex(where: { $0 == ":" || $0 == "：" }) {
                let label = clean(String(s[..<sep])).lowercased()
                let value = clean(String(s[s.index(after: sep)...]))
                guard valid(value) else { continue }
                if label == "sku" && sku.isEmpty { sku = value }
                if ["primary category", "主类别", "主要类别"].contains(label) && category.isEmpty { category = value }
                if ["marketing url", "营销 url"].contains(label) && marketingURL.isEmpty && PublicPage.url(value) != nil {
                    marketingURL = value
                }
                if let locale, let target = ListingField.field(label) { assign(value, to: locale, at: target) }
                continue
            }
            if !s.hasPrefix(">"), s != "---", field != nil || copyrightSection {
                buffer.append(raw)
            }
        }
        flush()
    }
}

private enum ListingField {
    typealias Key = WritableKeyPath<StoreListing.Copy, String>
    static let fastlane: [(String, Key)] = [
        ("name", \.name), ("subtitle", \.subtitle), ("promotional_text", \.promotionalText),
        ("keywords", \.keywords), ("description", \.description), ("release_notes", \.whatsNew),
        ("support_url", \.supportURL), ("privacy_url", \.privacyURL), ("terms_url", \.termsURL),
    ]

    static func field(_ title: String) -> Key? {
        let token = title.prefix { !"（(≤".contains($0) }.trimmingCharacters(in: CharacterSet(charactersIn: "「」* "))
        switch token {
        case "name", "app name", "应用名称", "应用名", "名称", "app 名称": return \.name
        case "subtitle", "副标题": return \.subtitle
        case "promotional text", "宣传文本", "推广文本": return \.promotionalText
        case "keywords", "关键词", "关键字": return \.keywords
        case "description", "english description", "简体中文描述", "中文描述", "描述", "app 描述", "应用描述": return \.description
        case "what's new", "what's new in this version", "此版本的新增内容", "新增内容", "更新说明", "新功能": return \.whatsNew
        case "support url", "支持 url", "技术支持": return \.supportURL
        case "privacy policy url", "隐私政策 url", "privacy url": return \.privacyURL
        case "terms of use url", "用户协议 url": return \.termsURL
        default: return nil
        }
    }
}
