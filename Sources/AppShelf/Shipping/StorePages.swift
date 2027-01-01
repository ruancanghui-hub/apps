import CryptoKit
import Foundation

struct StorePagesInput: Codable, Equatable, Sendable {
    var owner = ""
    var repository = ""
    var developer = ""
    var email = ""
    var privacyZH = ""
    var privacyEN = ""
    var termsZH = ""
    var termsEN = ""
    // A hint for the editor before the package exists. prepare() independently
    // checks all six bindings against the current library.
    var existingSiteKey: String?
    var unboundPrivacyURL: String?
    // Private review notes are never part of the HTML. A change to either
    // language invalidates approval, including after a draft is reopened.
    var policyChecks: String?
    var reviewedBody: String?
    var bodyDigest: String {
        let texts = [privacyEN, privacyZH, termsEN, termsZH]
        return StorePages.hash(Data(texts.map { String($0.utf8.count) + ":" + $0 }.joined().utf8))
    }
    var needsReview: Bool { reviewedBody != nil && reviewedBody != bodyDigest }
    var editableSharedSite: Bool { isShared && !usesBoundSite && unboundPrivacyURL == nil }

    mutating func confirmBody(_ confirmed: Bool) {
        reviewedBody = confirmed ? bodyDigest : ""
    }
    var usesBoundSite: Bool {
        existingSiteKey == (owner.trimmed + "/" + repository.trimmed).lowercased()
    }
    var digest: String {
        var values = [owner, repository, developer, email, privacyZH, privacyEN, termsZH, termsEN]
        if let unboundPrivacyURL { values.append(unboundPrivacyURL) }
        if let reviewedBody { values += [reviewedBody, policyChecks ?? ""] }
        return StorePages.hash(Data(values.map { String($0.utf8.count) + ":" + $0 }.joined().utf8))
    }
}

struct StorePagesPlan: Codable, Equatable, Sendable {
    let owner: String
    let repository: String
    let directory: URL
    let issues: [String]
    let agreements: [Agreement]
    var verified = false
    var reusesExisting = false
    var repoURL: URL? {
        guard StorePages.validSite(owner, repository) else { return nil }
        return URL(string: "https://github.com/\(owner)/\(repository)")
    }
    var previewURL: URL { directory.appending(path: "index.html") }
    // Bind the confirmation to the exact HTML rendered in the app. Never enumerate and
    // push the source project, the output folder, or even the full Pages directory.
    let bundleID: String
    let digests: [String: String]
    let inputDigest: String
}

enum StorePages {
    static let languages = ["简体中文", "English"]
    static let names = ["privacy", "terms", "support"]
    static let pageFiles = ["index.html"] + names.flatMap { ["\($0)-zh.html", "\($0)-en.html"] }
    static let sourceNote = "应用架 · GitHub Pages"

    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func validSite(_ owner: String, _ name: String) -> Bool {
        owner.range(of: #"^[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,37}[a-zA-Z0-9])?$"#, options: .regularExpression) != nil
            && name.range(of: #"^[a-zA-Z0-9][a-zA-Z0-9._-]{0,99}$"#, options: .regularExpression) != nil
            && !name.lowercased().hasSuffix(".git") && !name.lowercased().hasSuffix(".github.io")
            && !name.contains("..")
    }

    private struct Repo: Hashable {
        let owner: String
        let name: String
        var key: String { (owner + "/" + name).lowercased() }

        init(_ owner: String, _ name: String) {
            self.owner = owner
            self.name = name
        }

        init?(_ value: String) {
            guard let url = PublicPage.url(value), let host = url.host?.lowercased(),
                url.port == nil
            else { return nil }
            let parts = url.pathComponents.dropFirst().filter { $0 != "/" }
            if host == "github.com", parts.count == 2 {
                let repo = parts.last!
                self.init(parts.first!, repo.hasSuffix(".git") ? String(repo.dropLast(4)) : repo)
            } else if host.hasSuffix(".github.io"), let first = parts.first {
                self.init(String(host.dropLast(".github.io".count)), first)
            } else {
                return nil
            }
        }

        func permitted(for product: Product, among products: [Product]) -> Bool {
            guard validSite(owner, name) else { return false }
            let shared = key == sharedKey
            let folder = sharedFolder(for: product.bundleID)
            if shared && folder == nil { return false }
            for item in products + [product] {
                if item.workspaces.contains(where: { Repo($0.remoteWeb)?.key == key }) { return false }
                guard item.id != product.id else { continue }
                if shared {
                    // Two cards must never target the same folder, even after
                    // a Bundle ID edit, an archive, or a change in casing.
                    if sharedFolder(for: item.bundleID) == folder { return false }
                    if item.agreements.contains(where: { row in
                        guard Repo(row.url)?.key == key, let url = PublicPage.url(row.url) else { return false }
                        return url.pathComponents.dropFirst(2).first?.lowercased() == folder
                    }) {
                        return false
                    }
                } else if item.agreements.contains(where: { Repo($0.repoWeb)?.key == key || Repo($0.url)?.key == key })
                {
                    return false
                }
            }
            return true
        }
    }

    private static func slots(_ product: Product, version: String) -> [Agreement?] {
        // A new release must not accidentally switch an existing app to a new site.
        let current = product.agreements.contains {
            ($0.version == version || $0.version.isEmpty) && !$0.url.trimmed.isEmpty
        }
        let previous = product.agreements.filter { !$0.url.trimmed.isEmpty }.map(\.version)
            .max { $0.localizedStandardCompare($1) == .orderedAscending }
        let sourceVersion = current ? version : (previous ?? version)
        return languages.flatMap {
            ReleaseBundle(product: product, group: AgreementGroup(language: $0, version: sourceVersion))
                .slots.map { $0.record?.applicable == true ? $0.record : nil }
        }
    }

    private static func boundSite(_ rows: [Agreement?], product: Product, products: [Product]) -> Repo? {
        guard let first = rows.compactMap({ $0 }).first, let repo = Repo(first.url),
            repo.permitted(for: product, among: products),
            rows.allSatisfy({ row in
                guard let row, let url = PublicPage.url(row.url), url.port == nil,
                    url.host?.lowercased() == repo.owner.lowercased() + ".github.io",
                    url.query == nil, !url.pathComponents.contains(".."),
                    Repo(row.url)?.key == repo.key
                else { return false }
                if repo.key == sharedKey && !isOwnPage(row, bundleID: product.bundleID) { return false }
                return row.repoWeb.isEmpty || Repo(row.repoWeb)?.key == repo.key
            })
        else { return nil }
        return repo
    }

    // Our own verified URLs are written back into Product. Keep them editable
    // on the next pass. Actual write access is checked against the remote tree.
    private static func managed(_ rows: [Agreement?]) -> Bool {
        rows.allSatisfy { $0?.sourceNote == sourceNote }
            && Set(rows.compactMap { $0?.sourceFile }) == Set(pageFiles.dropFirst())
    }

    static func isOwnPage(_ row: Agreement, bundleID: String) -> Bool {
        guard let prefix = sharedSite(for: bundleID),
            let language = languages.firstIndex(of: row.language),
            let kind = Agreement.standardKinds.firstIndex(of: row.kind)
        else { return false }
        return row.url == prefix + names[kind] + (language == 0 ? "-zh.html" : "-en.html")
    }

    static func suggested(product: Product, products: [Product], version: String) -> StorePagesInput {
        let rows = slots(product, version: version)
        let bound = boundSite(rows, product: product, products: products)
        let oldURL = rows.compactMap { $0?.url.nonEmpty }.first
        let repo = bound ?? oldURL.flatMap(Repo.init)
        let shared = repo?.key == sharedKey || oldURL == nil
        let readOnly =
            bound.map { $0.key == sharedKey ? rows.allSatisfy { $0?.isReady == true } : !managed(rows) } ?? false
        return StorePagesInput(
            owner: shared ? sharedOwner : (repo?.owner ?? ""),
            repository: shared ? sharedRepository : (repo?.name ?? ""),
            privacyZH: source(rows[0]) ?? template(privacy: true, english: false),
            privacyEN: source(rows[3]) ?? template(privacy: true, english: true),
            termsZH: source(rows[1]) ?? template(privacy: false, english: false),
            termsEN: source(rows[4]) ?? template(privacy: false, english: true),
            existingSiteKey: readOnly ? bound?.key : nil)
    }

    // Re-evaluate the destination on every action, including drafts saved by
    // older releases. Never replace a user's text or republish an earlier site.
    static func align(_ draft: inout ShippingDraft, product: Product, products: [Product]) {
        let rows = slots(product, version: draft.listing.version)
        if let repo = boundSite(rows, product: product, products: products) {
            draft.pages.owner = repo.owner
            draft.pages.repository = repo.name
            let verified = rows.allSatisfy { $0?.isReady == true }
            draft.pages.existingSiteKey = repo.key != sharedKey || verified ? repo.key : nil
            draft.pages.unboundPrivacyURL = nil
        } else if let first = rows.compactMap({ $0?.url.nonEmpty }).first {
            let repo = Repo(first)
            draft.pages.owner = repo?.owner ?? ""
            draft.pages.repository = repo?.name ?? ""
            draft.pages.existingSiteKey = nil
        } else if !draft.pages.usesBoundSite {
            draft.pages.owner = sharedOwner
            draft.pages.repository = sharedRepository
            draft.pages.existingSiteKey = nil
        }
    }

    private static func matchesSite(_ listing: StoreListing?, owner: String, name: String) -> Bool {
        guard let listing else { return false }
        let base =
            isShared(owner: owner, repository: name)
            ? sharedSite(for: listing.bundleID) ?? "" : "https://\(owner.lowercased()).github.io/\(name)/"
        guard !base.isEmpty else { return false }
        for (lang, copy) in [("zh", listing.zh), ("en", listing.en)] {
            guard copy.privacyURL == base + "privacy-\(lang).html", copy.termsURL == base + "terms-\(lang).html",
                copy.supportURL == base + "support-\(lang).html"
            else { return false }
        }
        return true
    }

    static func prepare(
        product: Product, products: [Product], version: String,
        input: StorePagesInput, directory: URL, listing: StoreListing? = nil, englishName: String? = nil
    ) throws -> StorePagesPlan {
        guard !product.archived, !product.bundleID.isEmpty, !product.name.trimmed.isEmpty,
            directory.isFileURL, directory.path != "/"
        else { throw PromoFailure("请选择有 Bundle ID 的在用应用及其资料目录。") }
        let owner = input.isShared ? sharedOwner : input.owner.trimmed
        let name = input.isShared ? sharedRepository : input.repository.trimmed
        let repo = Repo(owner, name)
        let rows = slots(product, version: version)
        let existing = boundSite(rows, product: product, products: products)
        let allowed = repo.permitted(for: product, among: products)
        let prefix =
            !allowed
            ? ""
            : input.isShared
                ? sharedSite(for: product.bundleID) ?? "" : "https://\(owner.lowercased()).github.io/\(name)/"
        let hasLinks = rows.contains { $0?.url.nonEmpty != nil }
        // A saved hint alone is not a binding. Recheck all six listing fields
        // or read the selected project's actual links for a standalone edit.
        var imported = false
        if allowed, !hasLinks, input.usesBoundSite {
            if let listing {
                imported =
                    listing.bundleID == product.bundleID && listing.version == version
                    && matchesSite(listing, owner: owner, name: name)
            } else if let space = product.active, let files = try? ListingProject(space),
                let site = ShippingAuthor.projectSite(files, bundleID: product.bundleID)
            {
                imported = site.owner == owner && site.repository == name
            }
        }
        let reuse =
            imported || (existing?.key == repo.key && (input.usesBoundSite || (!input.isShared && !managed(rows))))
        let mismatchedListing =
            input.isShared && !hasLinks
            && listing.map { listing in
                for (lang, copy) in [("zh", listing.zh), ("en", listing.en)] {
                    for (kind, field) in ShippingAuthor.siteFields {
                        let url = copy[keyPath: field].trimmed
                        if !url.isEmpty && url != prefix + kind + "-" + lang + ".html" { return true }
                    }
                }
                return false
            } == true
        let migrated =
            input.isShared
            && rows.compactMap { $0 }.contains {
                !$0.url.trimmed.isEmpty && !isOwnPage($0, bundleID: product.bundleID)
            }
        let legacy =
            hasLinks && (migrated || (existing == nil && !input.isShared && (allowed || !validSite(owner, name))))
        let preserveLinks = legacy || mismatchedListing || input.unboundPrivacyURL != nil
        var issues = [String]()
        if !allowed {
            issues.append(
                input.isShared
                    ? "请核对 Bundle ID、重复卡片以及协议目录，不能使用工程仓库或其他应用的目录。"
                    : "原协议站点无法作为独立发布目标，已保留原有网址。")
        }
        if preserveLinks || (input.usesBoundSite && !reuse) {
            issues.append("发现已有协议网址，已保留原站。请在「上线协议」核对缺少的语言或页面。")
        }
        if !reuse && !preserveLinks {
            issues += problems(input)
            if input.needsReview { issues.append("请核对两种语言的协议，确认数据处理和服务条款与发行版本一致。") }
        }
        let web = allowed ? "https://github.com/\(owner)/\(name)" : ""
        let pageNames = rows.indices.map { names[$0 % 3] + ($0 >= 3 ? "-en.html" : "-zh.html") }
        if allowed && !legacy && (!reuse || imported)
            && product.agreements.contains(where: { row in
                guard row.version == version, !row.url.isEmpty,
                    let language = languages.firstIndex(of: row.language),
                    let kind = Agreement.standardKinds.firstIndex(of: row.kind)
                else { return false }
                return row.url != prefix + pageNames[language * 3 + kind]
            })
        {
            issues.append("本版本已有其他协议网址，请先在协议管理中核对。")
        }
        let localized = (listing?.en.name ?? englishName ?? "").trimmed
        let useEnglish = (2...30).contains(localized.count) && StoreCopyAssistant.allowed(localized)
            && !StorePages.unfinished(localized) && !SocialLanguage.containsHan(localized)
        var files: [String: Data] = [:]
        var agreements = [Agreement]()
        for index in rows.indices {
            let english = index >= 3
            let kind = index % 3
            let file = pageNames[index]
            if preserveLinks {
                if let row = rows[index], PublicPage.url(row.url) != nil, Repo(row.url)?.key != sharedKey {
                    agreements.append(row)
                } else {
                    agreements.append(
                        Agreement(
                            kind: Agreement.standardKinds[kind], language: languages[english ? 1 : 0], version: version)
                    )
                }
            } else if imported {
                agreements.append(
                    Agreement(
                        kind: Agreement.standardKinds[kind],
                        language: languages[english ? 1 : 0], version: version,
                        repoWeb: web, sourceNote: "工程中的公开协议站点",
                        url: allowed ? prefix + file : ""))
            } else if reuse, let row = rows[index] {
                agreements.append(row)
            } else {
                let page = document(
                    input, app: english && useEnglish ? localized : product.name, version: version, kind: kind, english: english,
                    draft: !issues.isEmpty)
                files[file] = Data(page.utf8)
                agreements.append(
                    Agreement(
                        kind: Agreement.standardKinds[kind],
                        language: languages[english ? 1 : 0], version: version,
                        sourceFile: file, repoWeb: web, sourceNote: sourceNote,
                        url: allowed ? prefix + file : ""))
            }
        }
        files["index.html"] = Data(
            indexPage(
                app: product.name, agreements: agreements, reuse: reuse || preserveLinks,
                issues: issues
            ).utf8)
        let digests = files.mapValues(hash)
        let folder = try stage(files, at: directory, digests: digests)
        if !reuse && !preserveLinks {
            for index in agreements.indices { agreements[index].sourceRoot = folder.path }
        }
        return StorePagesPlan(
            owner: owner, repository: name, directory: folder, issues: issues,
            agreements: agreements, reusesExisting: reuse, bundleID: product.bundleID,
            digests: digests, inputDigest: input.digest)
    }

    private static func stage(
        _ files: [String: Data], at directory: URL,
        digests: [String: String]
    ) throws -> URL {
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let base = directory.standardizedFileURL.resolvingSymlinksInPath()
        let name = String(hash(Data(digests.values.sorted().joined().utf8)).prefix(16))
        // New drafts never replace files reviewed or edited outside the app.
        for candidate in ["Pages", "Pages-" + name] {
            let folder = base.appending(path: candidate, directoryHint: .isDirectory)
            if manager.fileExists(atPath: folder.path) {
                guard (try? folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false
                else { throw PromoFailure("协议输出目录不能是符号链接。") }
                if files.allSatisfy({ matches(folder.appending(path: $0.key), expected: $0.value) }) { return folder }
                continue
            }
            let scratch = base.appending(path: ".pages-\(UUID().uuidString)")
            try manager.createDirectory(at: scratch, withIntermediateDirectories: false)
            defer { try? manager.removeItem(at: scratch) }
            for (key, content) in files {
                try content.write(to: scratch.appending(path: key), options: .withoutOverwriting)
            }
            try manager.moveItem(at: scratch, to: folder)
            return folder
        }
        throw PromoFailure("本地协议页面已有手动修改，已保留。请先移走修改稿或选择新的导出目录。")
    }

    private static func matches(_ file: URL, expected: Data) -> Bool {
        guard let values = try? file.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey]),
            values.isSymbolicLink == false, values.isRegularFile == true, values.fileSize == expected.count
        else { return false }
        return (try? Data(contentsOf: file)) == expected
    }
}
