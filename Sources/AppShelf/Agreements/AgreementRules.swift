import Foundation

enum PageResult {
    static let success = "可达"
    static let redirected = "重定向"
    static let failed = "失败"
    static let unknown = "无法判断"
}

struct AgreementGroup: Hashable, Identifiable {
    var language: String
    var version: String
    var id: Self { self }
    var title: String { language + " · " + (version.isEmpty ? "通用" : version) }

    static let initial = Self(language: "简体中文", version: "")

    static func choices(in records: [Agreement]) -> [Self] {
        let unique = Set(records.map(\.group))
        if unique.isEmpty { return [.initial] }
        return unique.sorted { a, b in
            if a.language != b.language {
                if a.language == initial.language { return true }
                if b.language == initial.language { return false }
                return a.language.localizedStandardCompare(b.language) == .orderedAscending
            }
            return a.version.localizedStandardCompare(b.version) == .orderedDescending
        }
    }
}

extension Agreement {
    static let standardKinds = ["隐私政策", "用户协议", "技术支持"]

    var group: AgreementGroup { AgreementGroup(language: language, version: version) }
    var isReady: Bool {
        applicable && confirmedAt != nil && check?.status != PageResult.failed && PublicPage.url(url) != nil
    }
    var needsAttention: Bool { applicable && !isReady }

    var reason: String? {
        guard applicable else { return nil }
        if url.isEmpty { return "缺少网址" }
        if PublicPage.url(url) == nil { return "网址无效" }
        if check?.status == PageResult.failed { return "检查失败" }
        if isReady { return nil }
        return check?.status == PageResult.redirected ? "跳转待核对" : "待核对"
    }

    // A successful HTTP check never confirms ownership. Preserve the last usable
    // result when offline, but don't reuse a confirmation for a changed destination.
    mutating func record(_ result: LinkCheck) {
        if result.status == PageResult.unknown {
            let newTarget =
                !result.finalURL.isEmpty && result.finalURL != check?.finalURL
                && result.finalURL != PublicPage.url(url)?.absoluteString
            let accessRestricted = [401, 403, 407].contains(result.code ?? 0)
            if newTarget || accessRestricted { confirmedAt = nil }
            if !newTarget && check != nil {
                lastAttempt = result
                return
            }
        }
        if result.status == PageResult.failed
            || (result.status == PageResult.redirected && check?.finalURL != result.finalURL)
            || (check?.status == PageResult.redirected && result.status == PageResult.success)
        {
            confirmedAt = nil
        }
        check = result
        lastAttempt = nil
    }

    /// Changing only the publishing note doesn't invalidate a previously confirmed URL.
    mutating func prepareForSave(previous: Agreement?) {
        revision = UUID()
        guard let previous, previous.url == url, previous.group == group,
            previous.kind == kind, previous.applicable == applicable,
            previous.sourceRoot == sourceRoot, previous.sourceFile == sourceFile,
            previous.repoWeb == repoWeb
        else {
            confirmedAt = nil
            check = nil
            lastAttempt = nil
            return
        }
        confirmedAt = previous.confirmedAt
        check = previous.check
        lastAttempt = previous.lastAttempt
    }

    func validationError(in records: [Agreement]) -> String? {
        if language.isEmpty { return "请填写语言。" }
        if records.contains(where: { $0.id != id && $0.kind == kind && $0.group == group }) {
            return "该语言和版本已经有\(kind)，请编辑已有记录。"
        }
        if !url.isEmpty && PublicPage.url(url) == nil {
            return "请输入无登录凭据的 HTTPS 公网网址，也可以先留空。"
        }
        if !repoWeb.isEmpty && PublicPage.url(repoWeb) == nil {
            return "仓库网页需使用无登录凭据的 HTTPS 公网网址。"
        }
        if !sourceFile.isEmpty && sourceURL == nil {
            return "源文件必须位于选定的协议目录内，请重新选择。"
        }
        return nil
    }

    var sourceURL: URL? {
        guard sourceRoot.hasPrefix("/"), !sourceFile.isEmpty, !sourceFile.hasPrefix("/"),
            !sourceFile.split(separator: "/").contains("..")
        else { return nil }
        let base = URL(fileURLWithPath: sourceRoot, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
        let file = base.appendingPathComponent(sourceFile).standardizedFileURL.resolvingSymlinksInPath()
        guard file.pathComponents.starts(with: base.pathComponents),
            file.pathComponents.count > base.pathComponents.count
        else { return nil }
        return file
    }
}

struct AgreementSlot: Identifiable {
    let kind: String
    let group: AgreementGroup
    let record: Agreement?

    var id: String { kind }
    var inherited: Bool { record.map { $0.group != group } ?? false }
    var problem: String? {
        guard let record else { return "缺少资料" }
        return record.reason
    }
}

struct ReleaseBundle: Identifiable {
    var id: AgreementGroup { group }
    let group: AgreementGroup
    let appName: String
    let slots: [AgreementSlot]

    init(product: Product, group: AgreementGroup) {
        self.group = group
        appName = product.name
        let sameLanguage = product.agreements.filter { $0.language == group.language }
        slots = Agreement.standardKinds.map { kind in
            let matches = sameLanguage.filter { $0.kind == kind }
            let record = matches.first { $0.version == group.version } ?? matches.first { $0.version.isEmpty }
            return AgreementSlot(kind: kind, group: group, record: record)
        }
    }

    var applicable: [Agreement] { slots.compactMap(\.record).filter(\.applicable) }
    var problems: [String] { slots.compactMap { s in s.problem.map { "\(s.kind) · \($0)" } } }
    var text: String? {
        guard problems.isEmpty, !applicable.isEmpty else { return nil }
        let lines = slots.compactMap { slot -> String? in
            guard let record = slot.record, record.isReady else { return nil }
            let label = slot.kind + (slot.inherited ? "（通用）" : "")
            return label + "　" + record.url
        }
        return (["\(appName) · \(group.title)"] + lines).joined(separator: "\n")
    }
}

extension Product {
    var agreementIssues: Int {
        // A universal record reused by multiple versions only needs fixing once.
        var counted: Set<UUID> = []
        var count = 0
        for group in AgreementGroup.choices(in: agreements) {
            for slot in ReleaseBundle(product: self, group: group).slots {
                // A count needs no failure message or URL parsing for unconfirmed records.
                if let record = slot.record, !record.needsAttention { continue }
                if let existing = slot.record, !counted.insert(existing.id).inserted { continue }
                count += 1
            }
        }
        return count
    }
}
