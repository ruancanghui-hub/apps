import AppKit
import Observation

enum PromoPage: String, CaseIterable {
    case resources = "资源库"
    case plan = "推荐方案"
    case publish = "预览与发布"
    var icon: String {
        switch self {
        case .resources: "square.grid.2x2"
        case .plan: "slider.horizontal.3"
        case .publish: "paperplane"
        }
    }
}

@MainActor @Observable final class PromoStudio {
    let main: PromoWorkspace
    let sample: PromoWorkspace
    var demo = false
    var current: PromoWorkspace { demo ? sample : main }
    var page = PromoPage.resources
    var growthSelection: UUID?
    var growthPage = 0
    var setup = false
    var review = false
    var request = UUID()

    init(directory: URL? = nil) {
        let base = directory ?? URL.applicationSupportDirectory.appending(path: "AppShelf")
        main = PromoWorkspace(folder: base.appending(path: "Promotion"))
        sample = PromoWorkspace(
            folder: FileManager.default.temporaryDirectory.appending(path: "AppShelf-demo-" + UUID().uuidString),
            demo: true)
    }

    func present(_ page: PromoPage, product: Product? = nil) {
        if current.busy { return }
        setup = false
        review = false
        demo = false
        self.page = page
        if let product {
            main.selection = product.id
            request = UUID()
        }
    }
}

@MainActor @Observable final class PromoWorkspace {
    let files: PromoFiles
    let traffic: TrafficDashboard
    let matching = StoreMatcher()
    let demo: Bool
    var book = PromoNotebook() { didSet { if ready { save() } } }
    var ready = false
    var loading = false
    var error = ""
    var storageError = ""
    var busy = false
    var message = ""
    var available: Set<String> = []
    var selection: UUID?
    var channel = PromoChannel.ios
    var source = ""
    var scope = "game"
    var active: Set<UUID> = []
    var sampleProducts: [Product] = []
    var proof = false
    var revision = 0
    @ObservationIgnored private var toastJob: Task<Void, Never>?
    @ObservationIgnored private let queue = DispatchQueue(label: "AppShelf.Promo.Save", qos: .utility)
    @ObservationIgnored private var saveJob: DispatchWorkItem?

    init(folder: URL, demo: Bool = false) {
        traffic = TrafficDashboard(folder: folder)
        files = PromoFiles(folder: folder)
        self.demo = demo
    }

    func load() async {
        guard !ready, !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let paths = files
            let result = try await Task.detached { try paths.prepare() }.value
            book = result.0
            available = result.1
            if demo { try seed() }
            ready = true
            if !demo { await traffic.loadCache() }
            error = ""
        } catch { self.error = error.localizedDescription }
    }

    private func save() {
        guard !demo else { return }
        let snapshot = book
        let url = files.data
        saveJob?.cancel()
        let work = DispatchWorkItem { [weak self] in
            do {
                try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
                Task { @MainActor [weak self] in self?.storageError = "" }
            } catch {
                let text = error.localizedDescription
                Task { @MainActor [weak self] in self?.storageError = "草稿未能保存 · " + text }
            }
        }
        saveJob = work
        queue.async(execute: work)
    }
    func flush() { queue.sync {} }
    func retrySave() { save() }

    func toast(_ text: String) {
        toastJob?.cancel()
        message = text
        toastJob = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { message = "" }
        }
    }

    func copy(_ value: String) {
        NSPasteboard.general.clearContents()
        toast(NSPasteboard.general.setString(value, forType: .string) ? "已复制到剪贴板" : "写入剪贴板失败")
    }

    func setIcon(_ url: URL, id: UUID) {
        let paths = files
        perform {
            let name = try await Task.detached { try paths.importIcon(url) }.value
            guard let i = self.book.draft.resources.firstIndex(where: { $0.id == id }) else { return }
            self.available.insert(name)
            self.book.draft.resources[i].icon = name
            self.toast("已生成 256 像素的展示副本")
        }
    }

    var build: PromoBuild {
        book.draft.compile(version: "draft", availableIcons: available, activeProductIDs: active)
    }

    func perform(_ block: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await block() } catch { self.error = error.localizedDescription }
        }
    }

    func service(write: Bool) async throws -> PromoPublisher {
        var root = files.local
        var token = ""
        if book.online {
            guard !demo, let destination = PromoNotebook.site(book.address) else {
                throw PromoFailure("请先填写专用的 HTTPS 站点，路径以 /v1/ 结尾。")
            }
            root = destination
            if write {
                token = try await Task.detached { try PromoKeychain.read(destination) }.value
                guard !token.isEmpty else { throw PromoFailure("请先在站点设置中保存发布令牌。") }
            }
        }
        return try PromoPublisher(root: root, token: token, site: PromoFiles.site, icons: files.icons)
    }

    func publish(_ candidate: PromoCatalog, restore: Bool) {
        let baseline = book.latest
        perform {
            guard self.storageError.isEmpty, self.build.issues.isEmpty,
                !candidate.views.isEmpty, !self.book.online || self.book.consentedSite == self.book.address
            else { throw PromoFailure("请先完成草稿和托管检查。") }
            let service = try await self.service(write: true)
            var catalog = candidate
            catalog.version = "r" + UUID().uuidString.lowercased().prefix(12)
            let receipt = try await service.publish(catalog, expected: baseline?.pointer)
            self.record(receipt, catalog: catalog, action: restore ? "回滚" : "发布")
        }
    }

    func restrict(_ key: String, source: Bool, pause: Bool) {
        guard let current = book.latest else { return }
        perform {
            var targets = Set(current.pointer.blockedItems)
            var sources = Set(current.pointer.blockedSources)
            if !pause {
                let draft = self.build.catalog
                let code = String(key.prefix(while: { $0 != "/" }))
                let channel = String(key.split(separator: "/").last ?? "")
                let eligible =
                    source
                    ? draft.views[key] != nil
                    : draft.items[code]?.destinations[channel] != nil
                        && draft.items[code] == current.catalog.items[code]
                // Relaxation must never expose old unreviewed content under stale rules.
                let consistent =
                    draft.views == current.catalog.views && draft.items == current.catalog.items
                    && draft.developer == current.catalog.developer
                guard eligible, consistent, self.build.issues.isEmpty else {
                    throw PromoFailure("当前草稿与已发布内容不同或尚未核验，请先发布核验后的草稿，再恢复。")
                }
            }
            if source {
                if pause { sources.insert(key) } else { sources.remove(key) }
            } else {
                if pause { targets.insert(key) } else { targets.remove(key) }
            }
            let service = try await self.service(write: true)
            let receipt = try await service.updateBlocks(
                items: targets.sorted(), sources: sources.sorted(), expected: current.pointer)
            self.record(
                receipt, catalog: current.catalog,
                action: (pause ? "暂停" : "恢复") + (source ? "入口" : "推荐") + " · " + self.book.draft.label(key))
        }
    }

    private func record(_ receipt: PromoReceipt, catalog: PromoCatalog, action: String) {
        let old = book.latest
        let diffs = catalog.applying(receipt.pointer).changes(from: old?.catalog.applying(old?.pointer)).map {
            book.draft.label($0.id) + " · " + $0.summary
        }
        let entry = PromoRecord(
            endpoint: book.endpoint, action: action, catalog: catalog, pointer: receipt.pointer,
            verified: receipt.verified, detail: receipt.detail, differences: diffs)
        book.releases.insert(entry, at: 0)
        proof = true
        revision += 1
        toast(receipt.verified ? (book.online ? "线上已核验" : "本地站点已核验") : "等待核验，请重新读取站点")
    }

    func sync() {
        perform {
            let service = try await self.service(write: false)
            guard let pointer = try await service.current() else {
                let endpoint = self.book.endpoint
                if let record = self.book.latest, !record.verified,
                    !self.book.releases.contains(where: { $0.endpoint == endpoint && $0.verified })
                {
                    for index in self.book.releases.indices where self.book.releases[index].endpoint == endpoint {
                        self.book.releases[index].didNotActivate = true
                    }
                    self.proof = false
                    self.toast("首发未生效。已保留记录，可重新发布。")
                    return
                }
                throw PromoFailure("此站点暂无发布记录，请检查站点地址。")
            }
            let catalog = try await service.verify(pointer)
            try await service.downloadIcons(catalog)
            self.available = try self.files.imageNames()
            if let latest = self.book.latest, latest.pointer == pointer, latest.catalog == catalog,
                let index = self.book.releases.firstIndex(where: { $0.id == latest.id })
            {
                self.book.releases[index].verified = true
                self.book.releases[index].detail = "已重新读取并核验站点"
                self.toast("站点与记录一致")
            } else {
                self.record(
                    PromoReceipt(pointer: pointer, verified: true, detail: "从站点读取"), catalog: catalog, action: "同步站点")
            }
        }
    }
}
