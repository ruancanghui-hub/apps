import AppKit
import Observation

struct ShippingRecord: Codable, Equatable, Sendable {
    var draft: ShippingDraft
    var package: ShippingPackage?
    var ipa: URL?
    var binaryDigest: String?
    var qaConfirmed = false
    var progress: ShippingProgress?

    mutating func replace(with value: ShippingDraft) {
        guard draft != value else { return }
        if draft.listing.bundleID != value.listing.bundleID || draft.listing.version != value.listing.version
            || draft.listing.build != value.listing.build || draft.workspaceID != value.workspaceID
            || draft.identity != value.identity || draft.path != value.path {
            ipa = nil
            binaryDigest = nil
        }
        package = nil
        progress = nil
        qaConfirmed = false
        draft = value
    }

    var blockers: [String] {
        var list = package?.manifest.pending ?? ["请先为当前资料生成上架包。"]
        if package?.pages.verified != true { list.append("需核验公开的双语协议和支持页。") }
        if binaryDigest == nil { list.append("请选择并校验对应的 App Store 分发 IPA。") }
        if !qaConfirmed { list.append("待复核测试、商品、隐私问卷与发行信息。") }
        return list
    }

    static func file(_ base: URL) -> URL { base.appending(path: "draft.json") }

    func save(_ base: URL) throws {
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(self).write(to: Self.file(base), options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.file(base).path)
    }

    static func read(_ base: URL, product: Product) throws -> Self? {
        guard FileManager.default.fileExists(atPath: file(base).path) else { return nil }
        var record = try JSONDecoder().decode(Self.self, from: Data(contentsOf: file(base)))
        guard record.draft.matches(product) else { return nil }
        if record.progress?.active != nil {
            record.progress?.active = nil
            record.progress?.stopped = true
        }
        return record
    }

    static func mergeVerified(_ plan: StorePagesPlan, into product: inout Product) throws {
        guard plan.verified, plan.issues.isEmpty, plan.agreements.count == 6, product.bundleID == plan.bundleID, !product.archived else {
            throw PromoFailure("协议未经核验或应用已变更。")
        }
        guard !plan.isShared || plan.agreements.allSatisfy({ StorePages.isOwnPage($0, bundleID: product.bundleID) }) else {
            throw PromoFailure("协议网址与本应用的目录不匹配。")
        }
        var merged = product.agreements
        for var row in plan.agreements {
            if !plan.reusesExisting { row.confirmedAt = Date() }
            row.check = LinkCheck(status: PageResult.success, code: 200, finalURL: row.url)
            if let i = merged.firstIndex(where: { $0.id == row.id || $0.kind == row.kind && $0.group == row.group }) {
                guard merged[i].url == row.url || merged[i].url.isEmpty else {
                    throw PromoFailure("已有同版本的其他协议，请先在协议管理中核对。")
                }
                // Reading an existing page neither changes its source nor
                // certifies ownership of a previously unconfirmed link.
                if plan.reusesExisting, !merged[i].url.isEmpty { continue }
                if merged[i].url.isEmpty, !merged[i].sourceFile.isEmpty, merged[i].sourceNote != StorePages.sourceNote {
                    row.sourceRoot = merged[i].sourceRoot
                    row.sourceFile = merged[i].sourceFile
                    row.sourceNote = merged[i].sourceNote
                }
                row.id = merged[i].id
                merged[i] = row
            } else {
                merged.append(row)
            }
        }
        product.agreements = merged
    }
}

@MainActor @Observable final class ShippingDesk {
    let root: URL
    var sessions = [UUID: ShippingSession]()

    init(folder: URL? = nil) {
        root = (folder ?? URL.applicationSupportDirectory.appending(path: "AppShelf")).appending(path: "Shipping")
    }

    func session(for id: UUID) -> ShippingSession {
        if let existing = sessions[id] { return existing }
        let session = ShippingSession(base: root.appending(path: id.uuidString))
        sessions[id] = session
        return session
    }
}

@MainActor @Observable final class ShippingSession {
    let base: URL
    var record: ShippingRecord?
    var running = ""
    @ObservationIgnored var operation: Task<Void, Never>?
    var notice = ""
    var problem = ""
    var busy: Bool { !running.isEmpty }
    var draft: ShippingDraft {
        get { record!.draft }
        set {
            guard !busy, var current = record, current.draft != newValue else { return }
            current.replace(with: newValue)
            record = current
            notice = ""
            save()
        }
    }

    init(base: URL) { self.base = base }

    func save() {
        do { try record?.save(base) }
        catch { problem = "本机草稿未保存。\(error.localizedDescription)" }
    }

    func perform(_ title: String, action: @escaping @MainActor () async throws -> String) {
        guard !busy else { return }
        running = title
        notice = ""
        problem = ""
        Task {
            defer { running = "" }
            do {
                notice = try await action()
                try record?.save(base)
            } catch { problem = error.localizedDescription }
        }
    }

    func load(product: Product, library: LibraryStore, resource: PromoResource?, rescan: Bool = false) {
        if busy || (!rescan && record?.draft.matches(product) == true) { return }
        perform("正在读取工程") { [self] in
            let folder = base
            let products = library.products
            if !rescan, var saved = try ShippingRecord.read(folder, product: product) {
                // Keep previous exports accessible even when the next generation
                // will target the shared repository.
                if saved.package?.pages.verified != true {
                    StorePages.align(&saved.draft, product: product, products: products)
                }
                record = saved
                if let package = saved.package, !FileManager.default.fileExists(atPath: package.index.path) {
                    record?.package = nil
                    record?.qaConfirmed = false
                    return "原资料目录已移动，请重新生成。"
                }
                return ""
            }
            let scan = try await Task.detached(priority: .userInitiated) {
                try ShippingDraft.scan(product, products: products, resource: resource)
            }.value
            if FileManager.default.fileExists(atPath: ShippingRecord.file(base).path) {
                try FileManager.default.copyItem(at: ShippingRecord.file(base), to: base.appending(path: "previous-\(UUID()).json"))
            }
            record = ShippingRecord(draft: scan)
            try record?.save(base)
            running = "正在生成首份上架包"
            return try await generate(product: product, products: products, refresh: false)
        }
    }

    func generate(product: Product, products: [Product], refresh: Bool = true) async throws -> String {
        let input = draft
        let directory = base
        let snapshot = try await Task.detached(priority: .userInitiated) {
            guard input.matches(product), let space = product.active else { throw PromoFailure("请先核对工作区。") }
            let project = try ListingProject(space)
            var updated = input
            StorePages.align(&updated, product: product, products: products)
            try AgreementDraft.apply(to: &updated, base: directory, product: product, products: products)
            updated = ShippingAuthor.importLocal(updated)
            if refresh { updated.refreshMedia() }
            try project.checkCurrent()
            return updated
        }.value
        try Task.checkCancellation()
        let package = try await ShippingPackage.prepare(draft: snapshot, product: product, products: products, base: base.appending(path: "Packages"))
        record?.replace(with: snapshot)
        record?.package = package
        record?.progress = nil
        record?.qaConfirmed = false
        return "本机已生成 · " + package.mediaSummary + (package.manifest.pending.isEmpty ? "" : "，\(package.manifest.pending.count) 项待核对。")
    }

    func capture(english: Bool) {
        guard let current = record else { return }
        let locale = english ? "en-US" : "zh-Hans"
        let directory = base.appending(path: "Captures/\(locale)")
        let target = directory.appending(path: UUID().uuidString + ".png")
        perform("正在截取模拟器画面") { [self] in
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try await SocialScreenshots.capture(bundleID: current.draft.listing.bundleID, into: target)
            var updated = current.draft
            let key = english ? \ShippingDraft.english : \.chinese
            updated[keyPath: key].screenshots.append(target.path)
            record?.replace(with: updated)
            return "已添加到 \(locale)。请核对画面与语言，切换页面后可继续截图。"
        }
    }

    /// Explicit local-only alternative to the publishing workflow. Export the new
    /// packet immediately so the reader, editor and saved package refer to one draft.
    func fill(product: Product, library: LibraryStore, resource: PromoResource?) {
        guard !busy, record?.draft.matches(product) == true else { return }
        running = "Codex 正在根据工程补全英文（美国）和简体中文资料"
        notice = ""
        problem = ""
        operation = Task { [self] in
            defer { running = ""; operation = nil }
            do {
                try await prepareListing(product: product, library: library, resource: resource)
            } catch {
                problem = Task.isCancelled ? "已停止生成，保留原资料。" : error.localizedDescription
            }
        }
    }

    func prepareListing(product: Product, library: LibraryStore, resource: PromoResource?,
                        author: (ShippingDraft) async throws -> ShippingDraft = {
                            try await ShippingAuthor.writePrepared($0, includePolicies: false)
                        }) async throws {
        let original = try activeProduct(product, library)
        guard let input = record?.draft, input.matches(original) else { throw PromoFailure("请先核对工作区。") }
        let (value, current, warning) = try await authorDraft(
            input, original: original, library: library, resource: resource, author: author)
        running = "正在导出本地填写资料"
        let package = try await ShippingPackage.prepare(draft: value, product: current, products: library.products,
                                                        base: base.appending(path: "Packages"))
        try await Task.detached { try package.validate() }.value
        _ = try activeProduct(current, library)
        guard var updated = record, updated.draft == input else { throw PromoFailure("草稿已变更，请重新生成。") }
        updated.replace(with: value)
        updated.package = package
        updated.progress = nil
        updated.qaConfirmed = false
        try updated.save(base)
        record = updated
        notice = "本机填写资料已更新，商店资料 \(package.listingIssues.count) 项待核对。未发布、未上传。"
        problem = warning ?? ""
    }

    func pages(publish: Bool, library: LibraryStore, id: UUID) {
        guard let package = record?.package else { return }
        perform(publish ? "正在发布 GitHub Pages" : "正在验证六个网址") { [self] in
            guard let product = library.products.first(where: { $0.id == id }), draft.matches(product) else {
                throw PromoFailure("工程已切换，请重新打开。")
            }
            try await Task.detached { try package.validate() }.value
            if publish {
                try await StorePages.checkNewSite(package.pages, product: product, products: library.products, version: draft.listing.version)
            }
            guard library.products.first(where: { $0.id == id }) == product else {
                throw PromoFailure("核对期间应用资料发生变化，请重试。")
            }
            let check = try StorePages.prepare(product: product, products: library.products, version: draft.listing.version,
                                               input: draft.pages, directory: package.folder, listing: draft.listing)
            guard !publish || (package.pages.isShared && !package.pages.reusesExisting),
                  check.reusesExisting == package.pages.reusesExisting, check.site == package.pages.site,
                  check.issues.isEmpty, check.directory == package.pages.directory,
                  check.digests == package.pages.digests, check.agreements.map(\.url) == package.pages.agreements.map(\.url)
            else { throw PromoFailure("协议绑定或目录已变化，请重新准备。") }
            let verified = try await (publish ? StorePages.publish(package.pages, confirmed: true) : StorePages.verify(package.pages))
            guard var current = library.products.first(where: { $0.id == id }), draft.matches(current),
                  current.agreements == product.agreements else {
                throw PromoFailure("工程已切换，请先核对已公开的网址。")
            }
            try ShippingRecord.mergeVerified(verified, into: &current)
            guard current.agreements == product.agreements || library.update(id, { $0.agreements = current.agreements }) else { throw PromoFailure("公开网址已核验，写入应用架失败。") }
            record?.package?.pages = verified
            record?.progress?.results[ShippingStage.pages.rawValue] = .init(detail: "6 个网址已验证", issues: [])
            return "中英文六个页面已核验并关联到当前应用。"
        }
    }

    func selectBinary(_ url: URL) {
        record?.binaryDigest = nil
        record?.ipa = url
        record?.qaConfirmed = false
        save()
        perform("正在核对 IPA 与商店版本") { [self] in
            let listing = draft.listing
            try await StoreBinary.validate(ipa: url, listing: listing)
            record?.binaryDigest = try await Task.detached { try ShippingManifest.digest(url) }.value
            return "主程序签名、描述文件、版本与构建号通过离线检查。"
        }
    }

    func check() {
        guard let record, let package = record.package, let ipa = record.ipa else { return }
        perform("正在复核公开页面和上架包") {
            try await Task.detached { try package.validate() }.value
            _ = try await StorePages.verify(package.pages)
            try await StoreBinary.validate(ipa: ipa, listing: record.draft.listing)
            let digest = try await Task.detached { try ShippingManifest.digest(ipa) }.value
            guard digest == record.binaryDigest else { throw PromoFailure("IPA 已变动，请重新选择并验证。") }
            return "本地文件和网址已复核。尚未通过 SkyDrive 上传。"
        }
    }
}
