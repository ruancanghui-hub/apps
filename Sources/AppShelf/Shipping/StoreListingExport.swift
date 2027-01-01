import Darwin
import Foundation

extension StoreListing {
    fileprivate static let productPattern = #"^[a-zA-Z0-9_.-]{1,100}$"#
    private static let versionPattern = #"^[0-9]+(?:\.[0-9]+){0,2}$"#

    // Field limits and the byte budgets differ for the app and its products.
    // https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information/
    // https://developer.apple.com/help/app-store-connect/reference/in-app-purchases-and-subscriptions/in-app-purchase-information/
    func issues() -> [String] {
        var result = [String]()
        if bundleID.range(of: #"^[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+$"#, options: .regularExpression) == nil {
            result.append("请核对正式目标的 Bundle ID")
        }
        if version.range(of: Self.versionPattern, options: .regularExpression) == nil {
            result.append("请填写有效版本号")
        }
        if build.range(of: Self.versionPattern, options: .regularExpression) == nil {
            result.append("请填写有效构建号")
        }
        if !isUpdate || !sku.isEmpty {
            if sku.range(of: #"^[A-Za-z0-9][A-Za-z0-9_.-]*$"#, options: .regularExpression) == nil {
                result.append("请核对应用 SKU")
            }
        }
        if category.trimmed.isEmpty { result.append("请填写主要类别") }
        if copyright.trimmed.isEmpty { result.append("请填写版权年份与权利人") }
        if reviewNotes.utf8.count > 4000 { result.append("审核备注超过 4000 字节") }
        if !marketingURL.isEmpty && PublicPage.url(marketingURL) == nil { result.append("营销链接无效") }
        if containsSensitiveContent { result.append("资料包含疑似凭据或私有路径，请移除后再导出") }
        for (locale, info) in [("中文", zh), ("英文", en)] {
            if !(2...30).contains(info.name.trimmed.count) { result.append("\(locale)名称应有 2 到 30 个字符") }
            if info.subtitle.count > 30 { result.append("\(locale)副标题超过 30 个字符") }
            if info.promotionalText.count > 170 { result.append("\(locale)推广文本超过 170 个字符") }
            if !(1...4000).contains(info.description.trimmed.count) {
                result.append("\(locale)描述应有 1 到 4000 个字符")
            }
            if info.keywords.trimmed.isEmpty || info.keywords.utf8.count > 100 {
                result.append("\(locale)关键词不能为空，总计不超过 100 字节")
            }
            if isUpdate && !(1...4000).contains(info.whatsNew.trimmed.count) {
                result.append("更新版本需要\(locale)新增内容，最多 4000 个字符")
            }
            for (label, url) in [
                ("技术支持", info.supportURL), ("隐私政策", info.privacyURL), ("用户协议", info.termsURL),
            ] where PublicPage.url(url) == nil {
                result.append("\(locale)\(label)缺少有效的公开 HTTPS 地址")
            }
        }
        if !commerceConfirmed {
            result.append(products.isEmpty ? "请核对是否有内购或会员" : "请核对待上架的商品、类型和审核截图")
        }
        var known = Set<String>()
        var attached = Set<String>()
        for (i, item) in products.enumerated() {
            let prefix = "商品 \(i + 1)"
            if !item.validID {
                result.append("\(prefix) ID 需要 1 到 100 个字母、数字、点、下划线或连字符")
            } else if !known.insert(item.productID.lowercased()).inserted {
                result.append("\(prefix) ID 重复")
            }
            if !(1...64).contains(item.referenceName.trimmed.count) {
                result.append("\(prefix)参考名称应有 1 到 64 个字符")
            }
            for (locale, name, desc) in [
                ("中文", item.zhName, item.zhDescription), ("英文", item.enName, item.enDescription),
            ] {
                if !(2...30).contains(name.trimmed.count) {
                    result.append("\(prefix)\(locale)名称应有 2 到 30 个字符")
                }
                if !(1...45).contains(desc.trimmed.count) {
                    result.append("\(prefix)\(locale)描述应有 1 到 45 个字符")
                }
            }
            if item.reviewNotes.count > 4000 { result.append("\(prefix)审核备注超过 4000 个字符") }
            if item.screenshotPath.isEmpty {
                result.append("\(prefix)缺少审核截图")
            } else {
                do {
                    guard let image = try item.sourceImage() else {
                        result.append("\(prefix)原审核截图已移动或删除，请重新选择")
                        continue
                    }
                    try StoreMedia.validateReviewScreenshot(image)
                    if !attached.insert(image.resolvingSymlinksInPath().path).inserted {
                        result.append("\(prefix)与其他商品共用同一审核截图，请逐件选择实际购买界面的截图")
                    }
                } catch {
                    result.append("\(prefix)审核截图不可用，请选择符合商店规格的 PNG 或 JPEG")
                }
            }
        }
        return result
    }

    var containsSensitiveContent: Bool {
        let values =
            [bundleID, version, build, sku, category, copyright, reviewNotes, marketingURL]
            + diagnostics + zh.values + en.values + products.flatMap(\.values)
        return values.contains(where: Self.privateText)
    }

    static func privateText(_ input: String) -> Bool {
        ToolInstallation.containsSensitiveText(input)
            || input.range(
                of:
                    #"(?:/Users/|/Volumes/|/private/|file://|\b[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{15,}\.[A-Za-z0-9_-]{15,}\b|(?:登录密码|验证码|测试密码|账号密码|passcode|oauth|api[-_ ]?key|secret)\s*[=:：])"#,
                options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Export only stand-alone deliverables. A partial draft is useful, but an ambiguous or unsafe
    /// product ID must never become a path, and absolute paths must never enter the exported JSON.
    func export(to directory: URL, submission: ShippingSubmission? = nil, verifiedLinks: Bool = false) throws {
        try submission?.validate()
        let fm = FileManager.default
        guard directory.isFileURL, !containsSensitiveContent else {
            throw PromoFailure("请移除上架资料中的疑似凭据与私有路径后再导出。")
        }
        let folder = directory.standardizedFileURL
        guard !folder.path.isEmpty, folder.path != "/", folder.path != NSHomeDirectory(),
            (try? folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true
        else { throw PromoFailure("请选择独立、可写的空目录。") }
        if fm.fileExists(atPath: folder.path), !(try fm.contentsOfDirectory(atPath: folder.path)).isEmpty {
            throw PromoFailure("上架目录已有文件。请保留原资料并新建一个空目录。")
        }
        let parent = folder.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let staging = parent.appending(path: ".listing-\(UUID().uuidString)")
        try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: staging) }
        let problems = issues() + (submission?.issues(for: self) ?? [])
        // Keep an invalid URL in the editable draft, never in a portable listing.
        var copy = withPublicLinks()
        var keys = Set<String>()
        for (i, item) in products.enumerated() {
            try Task.checkCancellation()
            copy.products[i].screenshotPath = ""
            guard !item.screenshotPath.isEmpty, item.validID,
                keys.insert(item.productID.lowercased()).inserted
            else { continue }
            guard let source = try item.sourceImage() else { continue }
            let relative = "iap/\(item.productID).\(source.pathExtension.lowercased())"
            let target = staging.appending(path: relative)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: source, to: target)
            guard (try target.resourceValues(forKeys: [.isSymbolicLinkKey])).isSymbolicLink == false
            else { throw PromoFailure("请使用本地审核截图原图。") }
            try StoreMedia.validateReviewScreenshot(target)
            copy.products[i].screenshotPath = relative
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(copy).write(to: staging.appending(path: "listing.json"), options: .withoutOverwriting)
        let md = submission.map { copy.submissionMarkdown($0, problems: problems, verifiedLinks: verifiedLinks) }
            ?? copy.renderFields(problems: problems)
        if submission != nil {
            for (locale, english) in [("en-US", true), ("zh-Hans", false)] {
                let document = copy.storefrontMarkdown(english: english)
                try Data(document.utf8).write(to: staging.appending(path: "AppStore-\(locale).md"), options: .withoutOverwriting)
            }
        }
        try Data(md.utf8).write(to: staging.appending(path: "上架AppStore填写资料.md"), options: .withoutOverwriting)
        try Task.checkCancellation()
        if !fm.fileExists(atPath: folder.path) {
            try fm.moveItem(at: staging, to: folder)
            return
        }
        // A caller may have created an empty package directory in advance.
        guard try fm.contentsOfDirectory(atPath: folder.path).isEmpty else { throw PromoFailure("目录内容已变化，请重试。") }
        for child in try fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil) {
            try fm.moveItem(at: child, to: folder.appending(path: child.lastPathComponent))
        }
    }

    func withPublicLinks() -> Self {
        var copy = self
        let links: [WritableKeyPath<Self, String>] = [
            \.marketingURL, \.zh.privacyURL, \.zh.termsURL, \.zh.supportURL, \.en.privacyURL, \.en.termsURL, \.en.supportURL,
        ]
        for field in links where PublicPage.url(copy[keyPath: field]) == nil { copy[keyPath: field] = "" }
        return copy
    }

    /// Render an exported listing.json using the package's original validation
    /// results. Packaged screenshot paths are relative and must not be re-read
    /// as absolute input files by issues().
    func markdown(problems: [String]) -> String {
        guard !containsSensitiveContent else {
            return "# App Store 填写资料\n\n## 待补资料\n\n- [ ] 请移除资料中的疑似凭据或私有路径后重新生成。\n"
        }
        return withPublicLinks().renderFields(problems: problems)
    }

    private func renderFields(problems: [String]) -> String {
        var sections = [
            "# App Store 填写资料", isUpdate ? "更新已有版本" : "首次上架",
            "按目标语言复制各字段。破折号表示本机没有填写该项。审核信息仅供提交时使用，请勿公开本文件。",
        ]
        func fields(_ pairs: [(String, String)]) {
            for (name, text) in pairs {
                // Preserve literal copy, including line breaks and Markdown punctuation.
                let longest =
                    text.split(whereSeparator: { $0 != "~" })
                    .map(\.count).max() ?? 0
                let fence = String(repeating: "~", count: max(3, longest + 1))
                sections.append("### \(name)\n\n" + (text.trimmed.isEmpty ? "—" : "\(fence)text\n\(text)\n\(fence)"))
            }
        }
        var seen = Set<String>()
        func notes(_ values: [String], title: String, prefix: String) {
            let lines = values.compactMap { value -> String? in
                let line = value.split(whereSeparator: \.isNewline).joined(separator: " ").trimmed
                guard !line.isEmpty, !Self.privateText(line), seen.insert(line).inserted else { return nil }
                return prefix + line
            }
            if !lines.isEmpty { sections += ["## " + title, lines.joined(separator: "\n")] }
        }
        notes(problems, title: "待补资料", prefix: "- [ ] ")
        notes(diagnostics, title: "预填来源和核对提示", prefix: "- ")
        sections.append("## 应用与版本")
        fields([
            ("Bundle ID", bundleID), ("SKU", sku), ("版本", version), ("构建", build),
            ("主要类别", category), ("版权", copyright), ("营销网址", marketingURL),
        ])
        for (label, value) in [("简体中文 · zh-Hans", zh), ("English · en-US", en)] {
            sections.append("## " + label)
            fields([
                ("名称 · Name", value.name), ("副标题 · Subtitle", value.subtitle),
                ("推广文本 · Promotional Text", value.promotionalText), ("描述 · Description", value.description),
                ("关键词 · Keywords", value.keywords),
            ])
            if isUpdate { fields([("此版本的新增内容 · What’s New", value.whatsNew)]) }
            fields([
                ("隐私政策 · Privacy Policy", value.privacyURL), ("用户协议 · Terms of Use", value.termsURL),
                ("技术支持 · Support", value.supportURL),
            ])
        }
        sections.append("## 内购与会员")
        if products.isEmpty {
            sections.append(commerceConfirmed ? "已核对无上架商品。" : "待确认本版本是否包含需提交审核的商品。")
        } else {
            let count = products.compactMap(\.packagedScreenshot).count
            sections.append("本版列出 \(products.count) 件商品，已附 \(count) 张审核截图。截图路径相对于本文件所在目录。")
            var checks = [
                "- [ ] 在 App Store Connect 逐件核对商品类型、基准价、生效日期、销售地区及已保存的语言。",
                "- [ ] 确认本版需要随 App 提交的商品，核对购买入口、实际权益和每件商品的审核截图。",
            ]
            if products.contains(where: { $0.kind == .subscription }) {
                checks.append("- [ ] 自动续期订阅需核对订阅群组及其本地化名称、周期、级别、续费价格和已配置的优惠。")
            }
            if products.contains(where: { $0.kind == .nonRenewing }) {
                checks.append("- [ ] 非续期订阅需核对权益起止时间、到期提示和再次购买流程。")
            }
            if products.contains(where: { $0.kind == .nonConsumable || $0.kind == .subscription }) {
                checks.append("- [ ] 用沙盒账号验证购买、重启后的权益和恢复购买。")
            }
            if products.contains(where: { $0.kind == .consumable }) {
                checks.append("- [ ] 消耗型商品需验证购买到账、扣减和再次购买，检查是否重复发放。")
            }
            sections.append(checks.joined(separator: "\n"))
        }
        for (i, item) in products.enumerated() {
            sections.append("## 商品 \(i + 1) · \(item.kind.title)")
            fields([
                ("Product ID", item.productID), ("参考名称", item.referenceName), ("中文名称", item.zhName),
                ("中文描述", item.zhDescription), ("English display name", item.enName),
                ("English description", item.enDescription), ("审核备注", item.reviewNotes),
            ])
            if let path = item.packagedScreenshot {
                sections.append("审核截图路径　[\(path)](\(path))\n\n![商品 \(i + 1) 审核截图](\(path))")
            } else {
                sections.append("审核截图待补")
            }
        }
        sections.append("## App 审核信息")
        fields([("App 审核备注", reviewNotes)])
        sections.append(
            """
            - [ ] 在 App Store Connect 填写审核联系人姓名、邮箱和含国家或地区代码的电话。
            - [ ] 核对审核是否需要登录。如需演示账号，仅在 Apple 后台填写凭据。
            - [ ] 按审核备注复现核心操作。如需专用环境、设备或附件，补充测试步骤和材料。
            """)
        sections.append("## 提交前核对")
        var release = [
            "- [ ] 按 Bundle ID 核对 Apple ID 和 SKU，选择与本版版本号、构建号一致的构建。",
            "- [ ] 核对主要语言、类别、年龄分级、内容权利和许可协议。",
            "- [ ] 逐项核对隐私问卷与实际数据处理行为，确认加密出口合规信息。",
            "- [ ] 打开各语言的隐私政策、用户协议和技术支持网址，确认公开可用并能联系开发者。",
            "- [ ] 按语言和设备核对宣传截图、预览视频及海报帧。",
            "- [ ] 核对 App 本身的价格、销售地区和当地所需材料。",
            "- [ ] 确认审核通过后的发布方式和计划时间。",
        ]
        if isUpdate { release.append("- [ ] 确认是否分阶段发布自动更新。") }
        sections.append(release.joined(separator: "\n"))
        return sections.joined(separator: "\n\n") + "\n"
    }
}

extension StoreListing.Copy {
    fileprivate var values: [String] {
        [name, subtitle, promotionalText, description, keywords, whatsNew, privacyURL, supportURL, termsURL]
    }
}

extension StoreListing.Item {
    var packagedScreenshot: String? {
        guard validID, ["png", "jpg", "jpeg"].contains(where: { screenshotPath == "iap/\(productID).\($0)" })
        else { return nil }
        return screenshotPath
    }

    fileprivate var values: [String] {
        [productID, referenceName, zhName, enName, zhDescription, enDescription, reviewNotes]
    }

    var validID: Bool {
        productID.range(of: StoreListing.productPattern, options: .regularExpression) != nil
            && productID != "." && productID != ".."
    }

    /// A moved file leaves a blocked draft. Links, traversal and malformed files remain hard errors.
    fileprivate func sourceImage() throws -> URL? {
        let raw = screenshotPath
        let url = URL(fileURLWithPath: raw)
        let failure = PromoFailure("审核截图需要为本地 PNG 或 JPEG 原图。")
        guard raw.hasPrefix("/"), raw.rangeOfCharacter(from: .controlCharacters) == nil,
              !raw.split(separator: "/").contains(".."), ["png", "jpg", "jpeg"].contains(url.pathExtension.lowercased())
        else { throw failure }
        let path = raw.hasPrefix("/tmp/") || raw.hasPrefix("/var/") ? "/private" + raw : raw
        let fd = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
        if fd < 0 {
            if errno == ENOENT { return nil }
            throw failure
        }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              info.st_size > 0, info.st_size <= 50 * 1024 * 1024 else { throw failure }
        return url
    }
}
