import Foundation

enum ShippingStage: String, CaseIterable, Codable, Sendable {
    case pages, media, listing
    var title: String {
        switch self {
        case .pages: "双语协议"
        case .media: "宣传图与视频"
        case .listing: "商店资料与内购"
        }
    }
}

struct ShippingProgress: Codable, Equatable, Sendable {
    struct Result: Codable, Equatable, Sendable {
        let detail: String
        let issues: [String]
    }

    var results: [String: Result] = [:]
    var active: ShippingStage?
    var stopped = false
    var warning: String?
    var done: Bool { !stopped && active == nil && results.count == ShippingStage.allCases.count }
    var attention: ShippingStage? {
        ShippingStage.allCases.first { results[$0.rawValue]?.issues.isEmpty == false }
    }
    var count: Int { results.values.reduce(0) { $0 + $1.issues.count } }
    var focus: ShippingStage? { active ?? attention }
    var summary: String {
        if stopped { return "任务已停止，已保留草稿" }
        if let active { return active.title }
        if count > 0 { return "已生成本地资料，\(count) 项待核对" }
        return "三步资料已生成"
    }
}

struct ShippingServices {
    var fill: (ShippingDraft) async throws -> ShippingDraft = { try await ShippingAuthor.writePrepared($0, includePolicies: true) }
    var site: (StorePagesPlan) async throws -> StorePagesPlan = { plan in
        if plan.reusesExisting { return try await StorePages.verify(plan) }
        return try await StorePages.publish(plan, confirmed: true)
    }
}

extension ShippingSession {
    /// Window restoration never invokes this. One job per card survives closing the editor.
    func start(product: Product, library: LibraryStore, studio: PromoStudio,
               services: ShippingServices = ShippingServices()) {
        guard !busy, product.iosCandidate else { return }
        running = "正在读取工程"
        notice = ""
        problem = ""
        operation = Task { [self] in
            defer { running = ""; operation = nil }
            do {
                await studio.main.load()
                while studio.main.loading { try await Task.sleep(for: .milliseconds(100)) }
                try await prepareAll(product: product, library: library, resource: studio.main.book.entry(product.id),
                                     services: services)
            } catch {
                if record?.draft.matches(product) == true {
                    record?.progress?.stopped = true
                    record?.progress?.active = nil
                    save()
                }
                problem = Task.isCancelled ? "已停止，本地草稿和已发布页面会保留。" : error.localizedDescription
            }
        }
    }

    func activeProduct(_ original: Product, _ library: LibraryStore) throws -> Product {
        try Task.checkCancellation()
        guard let current = library.products.first(where: { $0.id == original.id }),
              current.iosCandidate, current.active?.location == original.active?.location,
              current.bundleID == original.bundleID, current.name == original.name, let space = current.active
        else { throw PromoFailure("应用、Bundle ID 或工作区已变更。已停止，请重新读取。") }
        try ListingProject(space).checkCurrent()
        return current
    }

    private func advance(_ stage: ShippingStage, _ detail: String) throws {
        try Task.checkCancellation()
        record?.progress?.active = stage
        running = "第 \(ShippingStage.allCases.firstIndex(of: stage)! + 1) / 3 步 · " + detail
        try record?.save(base)
    }

    private func finish(_ stage: ShippingStage, _ detail: String, issues: [String]) {
        record?.progress?.results[stage.rawValue] = .init(detail: detail, issues: issues)
    }

    /// The manual writer and one-click flow use the same inputs and recovery rules.
    /// A CLI failure must not discard the metadata discovered on disk.
    func authorDraft(_ source: ShippingDraft, original: Product, library: LibraryStore, resource: PromoResource?,
                     author: (ShippingDraft) async throws -> ShippingDraft) async throws -> (ShippingDraft, Product, String?) {
        var routed = source
        let all = library.products
        StorePages.align(&routed, product: original, products: all)
        try AgreementDraft.apply(to: &routed, base: base, product: original, products: all)
        let input = routed
        var value = await Task.detached(priority: .userInitiated) {
            var fresh = ShippingAuthor.importLocal(input)
            fresh.importAppleID(from: resource, product: original)
            fresh.refreshMedia()
            return fresh
        }.value
        try Task.checkCancellation()
        var warning: String?
        _ = try activeProduct(original, library)
        do { value = try await author(value) }
        catch {
            try Task.checkCancellation()
            warning = "已保留本地资料，Codex 未能补全。\(error.localizedDescription)"
        }
        if warning == nil, value.facts.trimmed.isEmpty {
            warning = "未找到可用的项目介绍，请在「商店资料与内购」中补充项目依据。"
        }
        let current = try activeProduct(original, library)
        guard value.matches(current) else { throw PromoFailure("生成的资料与当前工程不符。") }
        StorePages.align(&value, product: current, products: library.products)
        if source.pages.hasOldDraft, value.pages.bodyDigest != source.pages.bodyDigest,
           FileManager.default.fileExists(atPath: ShippingRecord.file(base).path) {
            try FileManager.default.copyItem(at: ShippingRecord.file(base), to: base.appending(path: "previous-\(UUID()).json"))
        }
        return (value, current, warning)
    }

    func prepareAll(product: Product, library: LibraryStore, resource: PromoResource?,
                    services: ShippingServices) async throws {
        let original = try activeProduct(product, library)
        let all = library.products
        if record?.draft.matches(original) != true {
            if let stored = try ShippingRecord.read(base, product: original) {
                record = stored
            } else {
                let scan = try await Task.detached(priority: .userInitiated) {
                    try ShippingDraft.scan(original, products: all, resource: resource)
                }.value
                let existing = ShippingRecord.file(base)
                if FileManager.default.fileExists(atPath: existing.path) {
                    try FileManager.default.copyItem(at: existing, to: base.appending(path: "previous-\(UUID()).json"))
                }
                record = ShippingRecord(draft: scan)
            }
        }
        _ = try activeProduct(original, library)
        record?.progress = ShippingProgress()
        try advance(.pages, "读取协议、应用信息和商品")
        running = "第 1 / 3 步 · Codex 正在根据工程生成英文（美国）和简体中文资料"
        let (value, current, warning) = try await authorDraft(
            draft, original: original, library: library, resource: resource, author: services.fill)
        record?.replace(with: value)
        record?.progress = ShippingProgress(active: .pages, warning: warning)
        try advance(.pages, value.pages.usesBoundSite ? "核验现有协议站" : "准备应用协议目录")
        let package = try await ShippingPackage.prepare(
            draft: value, product: current, products: library.products, base: base.appending(path: "Packages"),
            steps: .init(
                publish: { [self] plan in
                    let verified = try await resolve(plan, original: current, library: library, services: services)
                    try advance(.media, "生成双语提示词、分镜和宣传素材")
                    return verified
                },
                listing: { [self] issues in
                    _ = try activeProduct(current, library)
                    finish(.media, issues.isEmpty ? "双语素材已导出" : "已生成提示词和分镜", issues: issues)
                    try advance(.listing, "生成填写资料与商品审核图")
                }))
        _ = try activeProduct(current, library)
        try await Task.detached { try package.validate() }.value
        var target = try activeProduct(current, library)
        // Do not link the library to a staging directory that could disappear
        // when a later step is cancelled or media generation fails.
        if package.pages.verified {
            guard target.agreements == current.agreements else {
                throw PromoFailure("协议在制作期间被修改，已保留原绑定，请重新核对。")
            }
            try ShippingRecord.mergeVerified(package.pages, into: &target)
            guard target.agreements == current.agreements || library.update(target.id, { $0.agreements = target.agreements }) else {
                throw PromoFailure("网址已核验，应用架保存失败。")
            }
        }
        record?.package = package
        finish(.media, package.mediaSummary, issues: package.mediaIssues)
        record?.qaConfirmed = false
        finish(.listing, "填写资料 · \(value.listing.products.count) 个商品", issues: package.listingIssues)
        record?.progress?.active = nil
        try record?.save(base)
        notice = "商店资料 · \(package.listingIssues.count) 项待核对。\(package.mediaSummary)。未上传、未送审。"
    }

    private func resolve(_ plan: StorePagesPlan, original: Product, library: LibraryStore,
                         services: ShippingServices) async throws -> StorePagesPlan {
        let latest = try activeProduct(original, library)
        guard latest.agreements == original.agreements else { throw PromoFailure("协议绑定已改变，请重新读取。") }
        guard plan.issues.isEmpty else {
            finish(.pages, "本地双语草稿", issues: plan.issues)
            return plan
        }
        guard plan.isShared || plan.reusesExisting else {
            finish(.pages, "保留原协议站点", issues: ["原网址不会重新发布。请在「上线协议」核对已有页面。"])
            return plan
        }
        do {
            if !plan.reusesExisting {
                try await StorePages.checkNewSite(plan, product: latest, products: library.products, version: draft.listing.version)
                guard try activeProduct(original, library).agreements == latest.agreements else {
                    throw PromoFailure("协议绑定已改变，请重新读取。")
                }
            }
            let verified = try await services.site(plan)
            var expected = plan
            expected.verified = true
            guard verified == expected else { throw PromoFailure("页面与本次生成的协议不一致。") }
            _ = try activeProduct(original, library)
            finish(.pages, "6 个网址已验证", issues: [])
            return verified
        } catch {
            _ = try activeProduct(original, library)
            finish(.pages, "待核验公开网址", issues: [error.localizedDescription])
            return plan
        }
    }
}
