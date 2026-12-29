import Foundation
import Observation

@MainActor @Observable
final class LibraryStore {
    private var database: Database?
    private(set) var library = Catalog()
    private(set) var snapshots: [UUID: GitSnapshot] = [:]
    private(set) var notification = ""
    private(set) var messageID = UUID()
    private(set) var fatalMessage = ""
    private(set) var refreshing = false
    @ObservationIgnored private var batchTargets = Set<Workspace.Location>()
    @ObservationIgnored private var completedAt: Date?
    @ObservationIgnored private var latest: [UUID: UInt64] = [:]
    @ObservationIgnored private var serial: UInt64 = 0
    @ObservationIgnored private var libraryGeneration = UUID()
    @ObservationIgnored private var refreshJob: Task<Void, Never>?
    @ObservationIgnored private var toastJob: Task<Void, Never>?

    var products: [Product] { library.products }
    var roots: [String] { library.roots }
    var ignored: [String] { library.ignored }
    var defaultTool: DevTool {
        didSet { UserDefaults.standard.set(defaultTool.rawValue, forKey: "defaultTool") }
    }

    init(folder: URL? = nil) {
        defaultTool = DevTool(rawValue: UserDefaults.standard.string(forKey: "defaultTool") ?? "") ?? .codex
        do {
            let support =
                try folder
                ?? FileManager.default.url(
                    for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
                )
                .appendingPathComponent("AppShelf", isDirectory: true)
            let db = try Database(folder: support)
            library = try db.load()
            database = db
        } catch {
            fatalMessage = "无法读取本地资料库，已暂停写入。\n\(error.localizedDescription)"
        }
    }

    func toast(_ message: String) {
        toastJob?.cancel()
        notification = message
        messageID = UUID()
        toastJob = Task {
            try? await Task.sleep(for: .seconds(3.2))
            if !Task.isCancelled { notification = "" }
        }
    }

    @discardableResult
    func update(_ id: UUID, _ edit: (inout Product) -> Void) -> Bool {
        var changed = library
        guard let index = changed.products.firstIndex(where: { $0.id == id }) else {
            toast("此卡片已移除，请重新选择")
            return false
        }
        edit(&changed.products[index])
        return commit(changed)
    }

    func markOpened(_ productID: UUID) {
        update(productID) { $0.lastOpened = .now }
    }

    @discardableResult
    func replaceLibrary(products: [Product], roots: [String], ignored: [String]) -> Bool {
        var incoming = Catalog(products: products, roots: roots, ignored: ignored)
        for p in incoming.products.indices {
            if incoming.products[p].active == nil {
                incoming.products[p].selectedWorkspaceID = nil
            } else {
                incoming.products[p].selectedWorkspaceID = incoming.products[p].active?.id
            }
            for w in incoming.products[p].workspaces.indices {
                let space = incoming.products[p].workspaces[w]
                if space.identity.isEmpty {
                    incoming.products[p].workspaces[w].identity = PathTools.identity(space.path)
                }
            }
        }
        guard commit(incoming) else { return false }
        libraryGeneration = UUID()
        snapshots.removeAll()
        latest.removeAll()
        refreshAll()
        return true
    }

    @discardableResult
    func remove(_ id: UUID) -> Bool {
        var changed = library
        changed.products.removeAll { $0.id == id }
        return commit(changed)
    }

    private func commit(_ value: Catalog) -> Bool {
        guard let database else {
            toast("本地资料库不可用，未保存")
            return false
        }
        do {
            try database.write(value)
            let previous = Set(products.flatMap(\.workspaces).map(\.location))
            let remaining = Set(value.products.flatMap(\.workspaces).map(\.location))
            let removed = previous.subtracting(remaining)
            if !removed.isEmpty {
                let ids = Set(removed.map(\.id))
                snapshots = snapshots.filter { !ids.contains($0.key) }
                latest = latest.filter { !ids.contains($0.key) }
                completedAt = nil
            }
            library = value
            return true
        } catch {
            toast("未能保存更改，请检查可用磁盘空间与访问权限")
            return false
        }
    }

    func stopRefresh() {
        refreshJob?.cancel()
        refreshJob = nil
        refreshing = false
    }

    func refreshIfNeeded(priority: UUID? = nil, now: Date = .now) {
        guard !refreshing else { return }
        if let completedAt, (0..<30).contains(now.timeIntervalSince(completedAt)) {
            let targets = products.filter { !$0.archived }.flatMap(\.workspaces).map(\.location)
            if batchTargets == Set(targets) { return }
        }
        refreshAll(priority: priority)
    }

    func refreshSelectionIfNeeded(_ workspace: Workspace) async {
        if refreshing && batchTargets.contains(workspace.location) { return }
        if let last = snapshots[workspace.id]?.checkedAt, Date().timeIntervalSince(last) < 12 { return }
        await refresh(workspace)
    }

    func refreshAll(priority: UUID? = nil) {
        stopRefresh()
        completedAt = nil
        let live = products.filter { !$0.archived }
        var spaces = live.compactMap { $0.active?.location }
        let activeIDs = Set(spaces.map(\.id))
        spaces += live.flatMap(\.workspaces).filter { !activeIDs.contains($0.id) }.map(\.location)
        if let i = spaces.firstIndex(where: { $0.id == priority }) { spaces.swapAt(i, 0) }
        batchTargets = Set(spaces)
        guard !spaces.isEmpty else { return }
        // Give the whole pass one token. A later manual read always wins over a delayed batch.
        serial += 1
        let token = serial
        refreshing = true
        refreshJob = Task(priority: .utility) {
            await withTaskGroup(of: (Workspace.Location, GitSnapshot).self) { group in
                var next = spaces.makeIterator()
                for _ in 0..<3 {
                    guard let location = next.next() else { break }
                    _ = group.addTaskUnlessCancelled { (location, await GitReader.snapshot(for: location)) }
                }
                var batch: [(Workspace.Location, GitSnapshot)] = []
                for await result in group {
                    guard !Task.isCancelled else { return }
                    if let location = next.next() {
                        _ = group.addTaskUnlessCancelled { (location, await GitReader.snapshot(for: location)) }
                    }
                    batch.append(result)
                    if result.0.id == priority || batch.count >= 10 {
                        publish(batch, token: token)
                        batch.removeAll(keepingCapacity: true)
                    }
                }
                if !Task.isCancelled && !batch.isEmpty { publish(batch, token: token) }
            }
            guard !Task.isCancelled else { return }
            completedAt = .now
            refreshing = false
            refreshJob = nil
        }
    }

    private func publish(_ batch: [(Workspace.Location, GitSnapshot)], token: UInt64) {
        let current = Set(products.flatMap(\.workspaces).map(\.location))
        var updated = snapshots
        var changed = false
        for (location, state) in batch {
            guard current.contains(location), token > (latest[location.id] ?? 0) else { continue }
            latest[location.id] = token
            updated[location.id] = state
            changed = true
        }
        if changed { snapshots = updated }
    }

    @discardableResult
    func refresh(_ workspace: Workspace) async -> GitSnapshot {
        serial += 1
        let token = serial
        let generation = libraryGeneration
        let state = await GitReader.snapshot(for: workspace.location)
        if !Task.isCancelled && generation == libraryGeneration {
            publish([(workspace.location, state)], token: token)
        }
        return state
    }
}
