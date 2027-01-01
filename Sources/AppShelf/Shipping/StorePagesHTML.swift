import Foundation

extension StorePages {
    static func template(privacy: Bool, english: Bool) -> String {
        switch (privacy, english) {
        case (true, false):
            return """
                生效日期【填写确认后的日期】

                收集与用途
                【列出实际处理的数据、来源、功能与使用目的，说明本机保存和联网传输的区别】

                服务商与共享
                【逐项核实 SDK、广告、分析、支付和客服的接收方、用途及保护措施】

                保存与删除
                【说明各类数据的保存期限、备份、删除和安全措施】

                你的选择
                【说明权限、撤回同意、查询、更正、删除账号与数据的方法，以及未成年人相关安排】
                """
        case (true, true):
            return """
                Effective date [Enter the confirmed date]

                Data and purposes
                [List each data type, source, feature and purpose. Distinguish on-device use from transmission.]

                Providers and sharing
                [Describe recipients, purposes and safeguards for SDKs, ads, analytics, payments and support.]

                Retention and deletion
                [Describe retention, backups, security measures and deletion for each type of data.]

                Your choices
                [Explain permissions, withdrawal of consent, access, correction, account deletion and protections for minors.]
                """
        case (false, false):
            return """
                生效日期【填写确认后的日期】

                产品与许可
                【说明真实功能、服务主体、适用范围与使用许可】

                使用规则
                【说明账号与内容责任、使用限制、知识产权与未成年人安排】

                费用与权益
                【核对广告、收费、内购、订阅期限、续费、取消及恢复购买的实际规则】

                服务变更与争议
                【列出变更通知、停止服务、责任范围与争议处理渠道】
                """
        case (false, true):
            return """
                Effective date [Enter the confirmed date]

                Product and license
                [Describe actual features, the provider, availability and the scope of authorized use.]

                User responsibilities
                [Explain accounts, content, restrictions, intellectual property and provisions for minors.]

                Fees and entitlements
                [Verify ads, charges, purchases, subscription periods, renewal, cancellation and restoration.]

                Changes and disputes
                [Explain notices, termination, liability and the process for resolving disputes.]
                """
        }
    }

    // Read only an explicitly bound agreement, with no WebKit, script or remote resource loading.
    static func source(_ row: Agreement?) -> String? {
        guard let row, let file = row.sourceURL,
            ["md", "html", "htm", "txt"].contains(file.pathExtension.lowercased()),
            let flags = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
            flags.isRegularFile == true, let bytes = flags.fileSize, bytes < 320_000,
            var raw = try? String(contentsOf: file, encoding: .utf8)
        else { return nil }
        func replace(_ pattern: String, _ value: String) {
            raw = raw.replacingOccurrences(of: pattern, with: value, options: .regularExpression)
        }
        var managedArticle = false
        replace("(?s)<!--.*?-->", "")
        if ["htm", "html"].contains(file.pathExtension.lowercased()) {
            if row.sourceNote == sourceNote,
                let start = raw.range(of: "<article>"), let end = raw.range(of: "</article>"),
                start.upperBound <= end.lowerBound
            {
                raw = String(raw[start.upperBound..<end.lowerBound])
                managedArticle = true
            }
            replace(#"(?is)<(head|script|style|nav|svg|noscript|footer|header)\b[^>]*>.*?</\1\s*>"#, "")
            replace(#"(?i)</?(?:br|p|li|ul|section|h[1-6]|div|article)\b[^>]*>"#, "\n")
            replace(#"(?s)<[^>]+>"#, "")
            // Decode once, after stripping markup. Decode &amp; last so literal entities survive.
            for (key, value) in [
                ("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""),
                ("&#39;", "'"), ("&apos;", "'"), ("&amp;", "&"),
            ] {
                raw = raw.replacingOccurrences(of: key, with: value)
            }
        }
        // Generated articles are escaped plain text with pre-wrap. A second Markdown
        // conversion would double line breaks and remove literal heading markers.
        let original = managedArticle ? raw.trimmed : nil
        replace(#"(?m)^\s*#{1,6}\s+"#, "")
        let normalized = raw.components(separatedBy: .newlines).map(\.trimmed).filter { !$0.isEmpty }.joined(
            separator: "\n\n")
        guard normalized.count >= 80, normalized.utf8.count <= 100_000,
            !ToolInstallation.containsSensitiveText(normalized)
        else { return nil }
        if let original {
            guard original.utf8.count <= 100_000, !ToolInstallation.containsSensitiveText(original) else { return nil }
            return original
        }
        return normalized
    }

    static func unfinished(_ text: String) -> Bool {
        let placeholder =
            #"(?i)【[^】\n]+】|\[[^\]\n]+\](?!\()|\b(?:TODO|TBD|PLACEHOLDER|FIXME|example\.(?:org|net|com|invalid))\b|待填写|待补充|待确认|请替换|待核实|占位符|<[^>\n]+>"#
        return text.trimmed.isEmpty || text.range(of: placeholder, options: .regularExpression) != nil
    }

    static func problems(_ input: StorePagesInput) -> [String] {
        var result = [String]()
        if unfinished(input.developer) || input.developer.count > 160 {
            result.append("请填写真实的服务主体名称。")
        }
        if unfinished(input.email)
            || input.email.trimmed.range(
                of: #"^[a-zA-Z0-9.!_+-]+@[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)*\.[a-zA-Z]{2,}$"#,
                options: .regularExpression) == nil
        {
            result.append("请填写可公开的支持邮箱。")
        }
        let fields = [
            ("中文隐私政策", input.privacyZH), ("英文隐私政策", input.privacyEN),
            ("中文用户协议", input.termsZH), ("英文用户协议", input.termsEN),
        ]
        for (label, content) in fields {
            if unfinished(content) || content.trimmed.count < 80 || content.utf8.count > 100_000 {
                result.append("\(label)需填写完整正文并清除占位内容。")
            } else if content.range(
                of: label.hasPrefix("中文") ? #"\p{Han}"# : #"[A-Za-z]{3,}"#,
                options: .regularExpression) == nil
            {
                result.append("请检查\(label)的语言。")
            }
        }
        if input.privacyZH.trimmed == input.termsZH.trimmed || input.privacyEN.trimmed == input.termsEN.trimmed {
            result.append("隐私政策和用户协议正文相同，请核对。")
        }
        if input.privacyZH.trimmed == input.privacyEN.trimmed || input.termsZH.trimmed == input.termsEN.trimmed {
            result.append("请分别核对中文和英文正文。")
        }
        if (fields.map(\.1) + [input.developer, input.email]).contains(where: ToolInstallation.containsSensitiveText) {
            result.append("协议可能包含密钥或凭据，已阻止公开。")
        }
        return result
    }

    private static func html(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    private static let englishKinds = ["Privacy Policy", "Terms of Use", "Support"]

    private static func frame(_ body: String, title: String, english: Bool) -> String {
        """
        <!doctype html>
        <html lang="\(english ? "en" : "zh-Hans")"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <meta name="referrer" content="no-referrer"><title>\(html(title))</title>
        <style>
        :root{color-scheme:light dark;--link:#155eb0;--hint:#536575;--rule:#d8e1e8}
        @media(prefers-color-scheme:dark){:root{--link:#8fc6ff;--hint:#b8cadd;--rule:#3d4a55}}
        body{max-width:43rem;margin:auto;padding:2rem 1.3rem 4rem;font:1rem/1.75 system-ui,sans-serif;overflow-wrap:anywhere}
        a{color:var(--link);text-underline-offset:.25em}h1{font-size:1.9rem;line-height:1.25}
        nav,footer{display:flex;flex-wrap:wrap;gap:1rem;padding:1rem 0;border-bottom:1px solid var(--rule)}
        footer{border-bottom:0;border-top:1px solid var(--rule)}small,footer{color:var(--hint)}
        article{white-space:pre-wrap;margin:2rem 0}aside{padding:1rem;background:#f1ab3225}
        ul{padding:0;list-style:none}li{padding:.65rem 0;border-bottom:1px solid var(--rule)}
        </style></head><body>\(body)</body></html>
        """
    }

    static func document(
        _ input: StorePagesInput, app: String, version: String, kind: Int, english: Bool,
        draft: Bool
    ) -> String {
        let titles = english ? englishKinds : Agreement.standardKinds
        let title = titles[kind]
        let name = html(app)
        let company = html(input.developer.trimmed)
        let product = [name, html(version.trimmed)].filter { !$0.isEmpty }.joined(separator: " ")
        let byline = [company, product].filter { !$0.isEmpty }.joined(separator: " · ")
        let email = html(input.email.trimmed)
        let contact =
            input.email.trimmed.range(of: #"^[A-Za-z0-9._+!-]+@[A-Za-z0-9.-]+$"#, options: .regularExpression) == nil
            ? email : "<a href=\"mailto:\(email)\">\(email)</a>"
        let text: String
        if kind == 2 {
            let introduction: String
            if email.isEmpty {
                introduction = english
                    ? "This local draft does not yet include a public support email for \(name)."
                    : "这份本机草稿还未填写 \(name) 的公开支持邮箱。"
            } else if company.isEmpty {
                introduction = english
                    ? "For help with \(name), email \(contact)."
                    : "使用 \(name) 时如需帮助，请发邮件至 \(contact)。"
            } else {
                introduction = english
                    ? "For help with \(name), contact \(company) at \(contact)."
                    : "使用 \(name) 时如需帮助，请联系 \(company)，支持邮箱为 \(contact)。"
            }
            let instructions = english
                ? "Please include the app version, device model, operating system version and steps to reproduce the issue. Remove personal details from screenshots. Never send passwords or payment information."
                : "请说明应用版本、设备型号、系统版本和问题复现步骤。发送截图前请遮挡个人信息，请勿提供密码或付款资料。"
            text = introduction + "\n\n" + instructions
        } else {
            let inputText =
                kind == 0 ? (english ? input.privacyEN : input.privacyZH) : (english ? input.termsEN : input.termsZH)
            text = html(inputText.trimmed.isEmpty ? template(privacy: kind == 0, english: english) : inputText)
        }
        let links = names.indices.map { i in
            "<a href=\"\(names[i])-\(english ? "en" : "zh").html\">\(titles[i])</a>"
        }.joined()
        let otherLanguage = english ? "zh-Hans" : "en"
        let language = """
            <a lang="\(otherLanguage)" hreflang="\(otherLanguage)" href="\(names[kind])-\(english ? "zh" : "en").html">\(english ? "简体中文" : "English")</a>
            """
        var notices = [english ? "Draft for review" : "本机草稿，待核对"]
        if company.isEmpty {
            notices.append(english ? "Add the service provider’s name before publishing." : "发布前请填写服务主体名称。")
        }
        if email.isEmpty && kind != 2 {
            notices.append(english ? "Add a public support email before publishing." : "发布前请填写公开支持邮箱。")
        }
        let warning = draft ? "<aside>\(notices.joined(separator: "<br>"))</aside>" : ""
        return frame(
            """
            \(warning)<nav><a href="index.html">\(name)</a>\(language)</nav>
            <main><h1>\(title)</h1><small>\(byline)</small>
            <article>\(text)</article></main>
            <footer>\(links)\(contact)</footer>
            """, title: app + " · " + title, english: english)
    }

    static func indexPage(app: String, agreements: [Agreement], reuse: Bool, issues: [String]) -> String {
        func links(english: Bool) -> String {
            let language = english ? "English" : "简体中文"
            return Agreement.standardKinds.enumerated().map { index, kind in
                let title = english ? englishKinds[index] : kind
                let row = agreements.first { $0.language == language && $0.kind == kind }
                guard let row, let url = (reuse ? row.url : row.sourceFile).trimmed.nonEmpty else {
                    return "<li>\(title) <small>\(english ? "Link pending" : "待补网址")</small></li>"
                }
                return "<li><a href=\"\(html(url))\">\(title)</a></li>"
            }.joined()
        }
        let warning =
            issues.isEmpty ? "" : "<aside>Local draft for review<br><span lang=\"zh-Hans\">本机草稿，待核对<br>"
                + issues.map(html).joined(separator: "<br>") + "</span></aside>"
        return frame(
            """
            \(warning)<main><h1>\(html(app))</h1>
            <section lang="en"><h2>English</h2><ul>\(links(english: true))</ul></section>
            <section lang="zh-Hans"><h2>简体中文</h2><ul>\(links(english: false))</ul></section></main>
            """, title: app, english: true)
    }
}
