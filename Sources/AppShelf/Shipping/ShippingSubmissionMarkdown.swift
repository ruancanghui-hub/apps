import Foundation

extension StoreListing {
    /// Private review packet. Never use this text for Pages, the public description or a model prompt.
    func submissionMarkdown(_ info: ShippingSubmission, problems: [String], verifiedLinks: Bool = false) -> String {
        guard !containsSensitiveContent, (try? info.validate()) != nil else {
            return "# App Store 上架资料\n\n## 待补资料\n\n- [ ] 请核实审核信息并移除凭据或私有路径后重新生成。\n"
        }
        return SubmissionWriter(listing: withPublicLinks(), info: info).render(problems, verifiedLinks: verifiedLinks)
    }

    /// These two handoff files contain only localized storefront copy.
    func storefrontMarkdown(english: Bool) -> String {
        guard !containsSensitiveContent else { return "" }
        return SubmissionWriter(listing: self, info: ShippingSubmission()).storefront(english: english)
    }
}

private struct SubmissionWriter {
    let listing: StoreListing
    let info: ShippingSubmission

    func render(_ problems: [String], verifiedLinks: Bool) -> String {
        let name = listing.en.name.trimmed.nonEmpty ?? listing.zh.name.trimmed.nonEmpty ?? "App"
        var blocks = [
            "# \(plain(name)) · App Store 上架资料",
            "\(listing.isUpdate ? "版本更新" : "首次上架") · \(plain(listing.version))（\(plain(listing.build))）· 本机填写稿",
            "英文（美国）在前，简体中文在后。破折号表示缺少依据或此项不适用。本文件含审核信息，请勿公开或上传至协议仓库。",
            verifiedLinks ? "生成时已验证双语协议和技术支持网址。" : "协议和技术支持网址尚未验证，请在确认页面已公开且可访问后再填写。",
            localized(english: true),
            localized(english: false),
            checklist,
            questionnaire("年龄分级问卷", info.ageRating, note: "根据当前版本内容填写。最终分级以 Apple 根据问卷生成的各地区结果为准。"),
            questionnaire("App 隐私标签", info.privacy, note: "请核对发版构建、第三方组件和服务端实际保存的数据。"),
            questionnaire("协议发布与支持", info.agreements),
            questionnaire("应用定价与发布", info.release, note: "应用与内购的价格、销售地区需分别核对。"),
            commerce,
        ]
        var seen = Set<String>()
        for (title, values, prefix) in [("待补资料", problems, "- [ ] "), ("预填来源和核对提示", listing.diagnostics, "- ")] {
            let lines = values.compactMap { raw -> String? in
                guard !StoreListing.privateText(raw) else { return nil }
                let value = plain(raw)
                guard !value.isEmpty, seen.insert(value).inserted else { return nil }
                return prefix + value
            }
            if !lines.isEmpty { blocks += ["## " + title, lines.joined(separator: "\n")] }
        }
        return blocks.joined(separator: "\n\n") + "\n"
    }

    private func plain(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmed
            .replacingOccurrences(of: #"[\\\x60*#~\[\]<!>]"#, with: #"\\$0"#, options: .regularExpression)
    }

    // Keep literal values intact, including lines that look like headings or code fences.
    private func field(_ label: String, _ value: String) -> String {
        let heading = "### \(label)\n\n"
        guard !value.trimmed.isEmpty else { return heading + "—" }
        let longest = value.split(whereSeparator: { $0 != "~" }).map(\.count).max() ?? 0
        let fence = String(repeating: "~", count: max(3, longest + 1))
        return heading + "\(fence)text\n\(value)\n\(fence)"
    }

    func storefront(english: Bool) -> String {
        let copy = english ? listing.en : listing.zh
        let locale = english ? "English (U.S.) · en-US" : "简体中文 · zh-Hans"
        var blocks = [
            "# \(plain(copy.name)) · App Store · \(locale)",
            field(english ? "Name" : "应用名称", copy.name),
            field(english ? "Subtitle" : "副标题", copy.subtitle),
            field(english ? "Promotional Text" : "推广文本", copy.promotionalText),
            field(english ? "Description" : "应用描述", copy.description),
            field(english ? "Keywords" : "关键词", copy.keywords),
        ]
        if listing.isUpdate { blocks.append(field(english ? "What’s New" : "此版本的新增内容", copy.whatsNew)) }
        for (index, item) in listing.products.enumerated() {
            blocks += [
                english ? "## In-App Purchase \(index + 1)" : "## 内购商品 \(index + 1)",
                field(english ? "Display Name" : "显示名称", english ? item.enName : item.zhName),
                field(english ? "Description" : "描述", english ? item.enDescription : item.zhDescription),
            ]
        }
        return blocks.joined(separator: "\n\n") + "\n"
    }

    private func localized(english: Bool) -> String {
        let copy = english ? listing.en : listing.zh
        func label(_ en: String, _ zh: String) -> String { english ? en : zh }
        var parts = [
            label("## 一、英文版（直接复制填写 · English (U.S.)）", "## 二、中文对照版（简体中文 · zh-Hans）"),
            label("### 1. App Information & Version Metadata", "### 1. 应用信息与版本字段"),
            field(label("Name", "应用名称"), copy.name),
            field(label("Subtitle", "副标题"), copy.subtitle),
            field(label("Primary Language", "主语言"), info.primaryLanguage),
            field(label("Category", "主类别"), listing.category),
            field(label("Subcategories", "子类别"), info.subcategories),
            field("Apple ID", info.appleID),
            field(label("Bundle ID", "套装 ID"), listing.bundleID),
            field("SKU", listing.sku),
            field(label("Version", "版本"), listing.version),
            field(label("Build", "构建号"), listing.build),
            field(label("Minimum OS", "最低系统版本"), info.minimumOS),
            field(label("Support URL", "技术支持网址"), copy.supportURL),
            field(label("Privacy Policy URL", "隐私政策网址"), copy.privacyURL),
            field(label("Terms of Use URL", "用户协议网址"), copy.termsURL),
            field(label("Marketing URL", "营销网址"), listing.marketingURL),
            field(label("Copyright", "版权"), listing.copyright),
        ]
        if listing.isUpdate { parts.append(field(label("What’s New", "此版本的新增内容"), copy.whatsNew)) }
        let bytes = copy.keywords.utf8.count
        parts += [
            field(label("2. Promotional Text（推广文本）", "2. 推广文本（中文对照）"), copy.promotionalText),
            field(label("3. Description（应用描述）", "3. 应用描述（中文对照）"), copy.description),
            field(label("4. Keywords（关键词，\(bytes) / 100 字节）", "4. 关键词（中文对照，\(bytes) / 100 字节）"), copy.keywords),
            label("### 5. App Review Information（审核信息）", "### 5. 审核备注（中文对照）"),
        ]
        switch info.signIn {
        case "No":
            parts.append(field(label("Sign-in required", "需要登录"), label("No · Unchecked", "否，取消勾选。无需提供演示账号。")))
        case "Yes":
            parts.append(field(label("Sign-in required", "需要登录"), label("Yes · Checked", "是，勾选。仅在 Apple 后台提供演示账号和登录凭据。")))
        default:
            parts.append(field(label("Sign-in required", "需要登录"), "待核实"))
        }
        parts += [
            field(label("Contact Info · First Name", "审核联系人 · 名"), info.firstName),
            field(label("Contact Info · Last Name", "审核联系人 · 姓"), info.lastName),
            field(label("Contact Info · Phone", "审核联系电话"), info.phone),
            field(label("Contact Info · Email", "审核联系邮箱"), info.email),
            field(label("Notes（审核备注）", "审核操作说明"), english ? listing.reviewNotes : info.reviewNotesZH),
        ]
        return parts.joined(separator: "\n\n")
    }

    private var checklist: String {
        var lines = [
            "## 三、提审前快速核对\n",
            "- [ ] 逐项确认 App 名称、Apple ID、Bundle ID、SKU、版本与构建号，核对后台待提交的语言。",
            "- [ ] 按语言、设备检查截图和 App 预览。标题栏及搜索视频需核实创意位资格与规格，勿混入截图栏。",
            "- [ ] 核对应用定价、销售地区、发布方式、许可协议及地区所需的补充材料。",
            "- [ ] 复核年龄分级、内容权利、加密出口合规和隐私问卷。",
            "- [ ] 在浏览器隐私窗口里打开各语言的隐私政策、用户协议和技术支持页，确认访客可访问。",
            "- [ ] 用待提交的构建按审核备注验证所有操作，确认是否需要演示账号。",
            info.hasContact
                ? "- [ ] 确认审核联系人能接收邮件及国际来电。"
                : "- [ ] 补全审核联系人的名、姓、电子邮箱和带国家或地区代码的电话。",
        ]
        if !listing.products.isEmpty { lines.append("- [ ] 确认随本版提交的商品，核对价格、销售地区和每件商品的审核图。") }
        if listing.isUpdate { lines.append("- [ ] 核实更新说明和是否分阶段发布。") }
        return lines.joined(separator: "\n")
    }

    /// A full-width separator keeps commas, URLs and further separators inside each answer intact.
    private func questionnaire(_ title: String, _ text: String, note: String = "") -> String {
        var blocks = ["## " + title]
        if !note.isEmpty { blocks.append(note) }
        let lines = text.split(whereSeparator: \.isNewline).map { String($0).trimmed }.filter { !$0.isEmpty }
        if lines.isEmpty { blocks.append("待核实") }
        for (i, line) in lines.enumerated() {
            let pair = line.split(separator: "｜", maxSplits: 1, omittingEmptySubsequences: false)
            let label = pair.count == 2 ? String(pair[0]).trimmed : ""
            let value = pair.count == 2 ? String(pair[1]).trimmed : line
            let fallback = "核对项 \(i + 1)"
            if StoreListing.privateText(label + "=" + value) {
                blocks.append(field(fallback, "待核实，已隐藏疑似凭据或私有路径。"))
            } else {
                blocks.append(field(plain(label).nonEmpty ?? fallback, value.nonEmpty ?? "待核实"))
            }
        }
        return blocks.joined(separator: "\n\n")
    }

    private var commerce: String {
        var blocks = ["## 内购与会员"]
        if listing.products.isEmpty {
            blocks.append(listing.commerceConfirmed ? "已核对无上架商品。" : "本版是否有需提交的商品仍待核实。")
        } else {
            let count = listing.products.compactMap(\.packagedScreenshot).count
            blocks.append("本版列出 \(listing.products.count) 件商品，已附 \(count) 张审核截图。以下路径相对于本文件。")
            if !listing.commerceConfirmed { blocks.append("商品清单与类型待核实。") }
            let kinds = listing.products.map(\.kind)
            if kinds.contains(.nonConsumable) || kinds.contains(.subscription) {
                blocks.append("- [ ] 验证沙盒购买、重启后权益与恢复购买。")
            }
            if kinds.contains(.subscription) {
                blocks.append("- [ ] 复核订阅群组、本地化名称、周期、级别、续费价和优惠。")
            }
            if kinds.contains(.nonRenewing) { blocks.append("- [ ] 核对非续期订阅期限、到期提示与再次购买流程。") }
            if kinds.contains(.consumable) { blocks.append("- [ ] 验证消耗型商品到账、扣减及重复发放保护。") }
        }
        if !listing.products.isEmpty || !info.commerce.trimmed.isEmpty {
            blocks.append(questionnaire("商品定价与销售范围", info.commerce))
        }
        for (i, item) in listing.products.enumerated() {
            blocks += [
                "## 商品 \(i + 1) · \(item.kind.title)",
                field("Product ID", item.productID),
                field("参考名称", item.referenceName),
                field("English display name", item.enName),
                field("English description", item.enDescription),
                field("中文名称", item.zhName),
                field("中文描述", item.zhDescription),
                field("审核备注", item.reviewNotes),
            ]
            if let path = item.packagedScreenshot {
                blocks.append("审核截图路径　[\(path)](\(path))\n\n![商品 \(i + 1) 审核截图](\(path))")
            } else {
                blocks.append("审核截图待补")
            }
        }
        return blocks.joined(separator: "\n\n")
    }
}
