import Foundation
import Observation

/// The registry is unobserved. Each view subscribes only to the requested
/// workspace and to the kind of change it can display.
@MainActor @Observable
private final class WorkspaceGitState {
    @ObservationIgnored private var latest: GitSnapshot?
    // Automatic refresh must not erase evidence of a branch switch before opening an editor.
    private(set) var branchReference: GitSnapshot?
    private var cardStatus: GitSnapshot.CardStatus?
    private var revision = 0

    var card: GitSnapshot? {
        _ = cardStatus
        return latest
    }

    var detail: GitSnapshot? {
        _ = revision
        return latest
    }

    func publish(_ state: GitSnapshot?) {
        if state == nil {
            branchReference = nil
        } else if branchReference == nil, state?.error == nil {
            branchReference = state
        }
        latest = state
        if cardStatus != state?.cardStatus { cardStatus = state?.cardStatus }
        revision &+= 1
    }

    func acknowledgeBranch() {
        if latest?.error == nil { branchReference = latest }
    }
}

@MainActor @Observable
final class LibraryStore {
    private var database: Database?
    private(set) var library = Catalog() {
        didSet { index = LibraryIndex(library.products) }
    }
    private(set) var index = LibraryIndex([])
    private(set) var snapshots: [UUID: GitSnapshot] = [:]
    /// Sparse search index. Only the fields used by LibraryQuery are current.
    private(set) var queryGit: [UUID: GitSnapshot] = [:]
    @ObservationIgnored private var workspaceStates: [UUID: WorkspaceGitState] = [:]
    @ObservationIgnored var resumeDrafts: [UUID: ResumeDraft] = [:]
    private(set) var notification = ""
    private(set) var messageID = UUID()
    private(set) var fatalMessage = ""
    private(set) var refreshing = false
    @ObservationIgnored private var batchTargets = Set<Workspace.Location>()
    @ObservationIgnored private var runningTargets = Set<Workspace.Location>()
    @ObservationIgnored private var directReads: [Workspace.Location: UInt64] = [:]
    @ObservationIgnored private var completedAt: Date?
    @ObservationIgnored private var latest: [UUID: UInt64] = [:]
    @ObservationIgnored private var serial: UInt64 = 0
    @ObservationIgnored private var libraryGeneration = UUID()
    @ObservationIgnored private var refreshJob: Task<Void, Never>?
    @ObservationIgnored private var toastJob: Task<Void, Never>?

    var products: [Product] { library.products }
    var roots: [String] { library.roots }
    var ignored: [String] { library.ignored }

    private func gitState(_ id: UUID) -> WorkspaceGitState {
        if let existing = workspaceStates[id] { return existing }
        let state = WorkspaceGitState()
        workspaceStates[id] = state
        return state
    }

    func cardGit(_ id: UUID) -> GitSnapshot? { gitState(id).card }
    func workspaceGit(_ id: UUID) -> GitSnapshot? { gitState(id).detail }
    func branchReference(_ id: UUID) -> GitSnapshot? { gitState(id).branchReference ?? workspaceGit(id) }
    func acknowledgeBranch(_ id: UUID) { gitState(id).acknowledgeBranch() }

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
            var loaded = try db.load()
            loaded.reconcileHomeVolume()
            library = loaded
            index = LibraryIndex(library.products)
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
        // The editor, import sheet and settings also use this path for metadata
        // changes. Keep the snapshots and observers of unchanged workspaces.
        let previous = liveLocations
        let unlinked = Set(self.products.flatMap(\.workspaces).filter { $0.root.isEmpty }.map(\.id))
        guard commit(incoming) else { return false }
        if previous != liveLocations {
            libraryGeneration = UUID()
            directReads.removeAll()
            refreshAll()
        } else if snapshots.isEmpty {
            refreshIfNeeded()
        } else if !unlinked.isEmpty {
            // Linking the project itself keeps the same read boundary. Refresh
            // it immediately when the editor or import sheet confirms the link.
            let linked = self.products.filter { !$0.archived }.flatMap(\.workspaces)
                .filter { unlinked.contains($0.id) && !$0.root.isEmpty }.map(\.location)
            if let first = linked.first {
                if refreshing {
                    refreshAll(priority: first.id)
                } else {
                    schedule(linked, priority: first.id, fullPass: false)
                }
            }
        }
        return true
    }

    private var liveLocations: Set<Workspace.Location> {
        Set(products.lazy.filter { !$0.archived }.flatMap(\.workspaces).map(\.location))
    }

    private var scanBoundaries: [Workspace.Location: String] {
        var result = [Workspace.Location: String]()
        for product in products where !product.archived {
            for space in product.workspaces where space.root.isEmpty && !space.identity.isEmpty {
                result[space.location] = roots.filter { space.path == $0 || space.path.hasPrefix($0 + "/") }
                    .max { $0.count < $1.count }
            }
        }
        return result
    }

    private func invalidate(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        for id in ids {
            resumeDrafts[id] = nil
            workspaceStates.removeValue(forKey: id)?.publish(nil)
            latest[id] = nil
        }
        if !ids.isDisjoint(with: queryGit.keys) {
            queryGit = queryGit.filter { !ids.contains($0.key) }
        }
        snapshots = snapshots.filter { !ids.contains($0.key) }
        completedAt = nil
    }

    @discardableResult
    func remove(_ id: UUID) -> Bool {
        var changed = library
        changed.products.removeAll { $0.id == id }
        return commit(changed)
    }

    private func commit(_ value: Catalog, preserving linked: Set<UUID> = []) -> Bool {
        guard let database else {
            toast("本地资料库不可用，未保存")
            return false
        }
        do {
            try database.write(value)
            let previous = Set(products.flatMap(\.workspaces).map(\.location))
            let remaining = Set(value.products.flatMap(\.workspaces).map(\.location))
            let removed = previous.subtracting(remaining)
            invalidate(Set(removed.map(\.id)).subtracting(linked))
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
        runningTargets.removeAll()
        if refreshing { refreshing = false }
    }

    func refreshIfNeeded(priority: UUID? = nil, now: Date = .now) {
        guard !refreshing else { return }
        if let completedAt, (0..<120).contains(now.timeIntervalSince(completedAt)) {
            let targets = liveLocations
            if batchTargets == targets {
                // Returning from the editor should not launch Git for the entire
                // catalog. A priority read never extends the full-pass deadline.
                if let priority, let focus = targets.first(where: { $0.id == priority }),
                    needsRead(focus, after: 30, now: now)
                {
                    schedule([focus], priority: priority, fullPass: false)
                }
                return
            }
        }
        refreshAll(priority: priority)
    }

    private func needsRead(_ location: Workspace.Location, after interval: TimeInterval, now: Date) -> Bool {
        guard !runningTargets.contains(location), directReads[location] == nil else { return false }
        guard let state = snapshots[location.id] else { return true }
        return !(0..<interval).contains(now.timeIntervalSince(state.checkedAt))
    }

    func refreshSelectionIfNeeded(_ workspace: Workspace, maximumAge: TimeInterval = 12) async {
        guard !Task.isCancelled, needsRead(workspace.location, after: maximumAge, now: .now) else { return }
        await refresh(workspace)
    }

    /// A key window follows just its selection. SwiftUI cancels this task on
    /// deactivation, a change of selection, or window closure.
    func followSelection(_ workspace: Workspace) async {
        do {
            try await Task.sleep(for: .milliseconds(140))
            while !Task.isCancelled {
                await refreshSelectionIfNeeded(workspace, maximumAge: 0.5)
                try await Task.sleep(for: .seconds(12))
            }
        } catch { return }
    }

    func followRepositoryChanges(interval: Duration = .seconds(2)) async {
        while !Task.isCancelled {
            await refreshChangedRepositories()
            do {
                try await Task.sleep(for: interval)
            } catch { return }
        }
    }

    func refreshChangedRepositories() async {
        guard !Task.isCancelled, !refreshing else { return }
        let before = snapshots
        let changed = await RepositoryStamp.changed(liveLocations, since: before, scanRoots: scanBoundaries)
        guard !Task.isCancelled, !refreshing, !changed.isEmpty else { return }
        // A manual read, a full refresh or a catalog edit can win while the
        // filesystem probe is off the main actor. Never restart those reads.
        let current = liveLocations
        let pending = changed.filter {
            current.contains($0) && directReads[$0] == nil && snapshots[$0.id]?.checkedAt == before[$0.id]?.checkedAt
        }
        if !pending.isEmpty { schedule(pending, priority: nil, fullPass: false) }
    }

    func refreshAll(priority: UUID? = nil) {
        let live = products.filter { !$0.archived }
        var spaces = live.compactMap { $0.active?.location }
        let activeIDs = Set(spaces.map(\.id))
        spaces += live.flatMap(\.workspaces).filter { !activeIDs.contains($0.id) }.map(\.location)
        if let i = spaces.firstIndex(where: { $0.id == priority }) { spaces.swapAt(i, 0) }
        schedule(spaces, priority: priority, fullPass: true)
    }

    private func schedule(_ spaces: [Workspace.Location], priority: UUID?, fullPass: Bool) {
        stopRefresh()
        if fullPass { completedAt = nil }
        guard !spaces.isEmpty else { return }
        runningTargets = Set(spaces)
        // Give the whole pass one token. A later manual read always wins over a delayed batch.
        serial += 1
        let token = serial
        refreshing = true
        let boundaries = scanBoundaries
        refreshJob = Task(priority: .utility) {
            await withTaskGroup(of: (Workspace.Location, GitSnapshot).self) { group in
                var next = spaces.makeIterator()
                for _ in 0..<3 {
                    guard let location = next.next() else { break }
                    _ = group.addTaskUnlessCancelled {
                        (location, await GitReader.snapshot(for: location, scanRoot: boundaries[location]))
                    }
                }
                var batch: [(Workspace.Location, GitSnapshot)] = []
                for await result in group {
                    guard !Task.isCancelled else { return }
                    if let location = next.next() {
                        _ = group.addTaskUnlessCancelled {
                            (location, await GitReader.snapshot(for: location, scanRoot: boundaries[location]))
                        }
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
            if fullPass {
                batchTargets = runningTargets
                completedAt = .now
            }
            runningTargets.removeAll()
            refreshing = false
            refreshJob = nil
        }
    }

    private func publish(_ batch: [(Workspace.Location, GitSnapshot)], token: UInt64) {
        let current = Set(products.flatMap(\.workspaces).map(\.location))
        var updated = snapshots
        var search = queryGit
        var changed = false
        var indexChanged = false
        var localRoots = [UUID: String]()
        for (location, state) in batch {
            guard current.contains(location), token > (latest[location.id] ?? 0) else { continue }
            if let resolved = state.repositoryStamp?.root, resolved != location.root {
                guard let allowed = scanBoundaries[location],
                      resolved == allowed || resolved.hasPrefix(allowed + "/") else { continue }
            }
            latest[location.id] = token
            updated[location.id] = state
            gitState(location.id).publish(state)
            if state.error == nil, state.root == state.repositoryStamp?.root, !location.identity.isEmpty {
                localRoots[location.id] = state.root
            }
            if !state.matchesQueryFields(of: search[location.id]) {
                search[location.id] = state.matchesQueryFields(of: nil) ? nil : state
                indexChanged = true
            }
            changed = true
        }
        if indexChanged { queryGit = search }
        if changed { snapshots = updated }
        if !localRoots.isEmpty { saveNewRoots(localRoots) }
    }

    private func saveNewRoots(_ roots: [UUID: String]) {
        var updated = library
        var replacements = [Workspace.Location: Workspace.Location]()
        for (p, product) in library.products.enumerated() where !product.archived {
            for (w, workspace) in product.workspaces.enumerated() where workspace.root.isEmpty {
                guard let root = roots[workspace.id] else { continue }
                updated.products[p].workspaces[w].root = root
                replacements[workspace.location] = updated.products[p].workspaces[w].location
            }
        }
        // Only the Git boundary changed. Keep the just-read snapshot, editor
        // drafts and the cache membership for the same directory and identity.
        guard !replacements.isEmpty, commit(updated, preserving: Set(replacements.keys.map(\.id))) else { return }
        for (old, new) in replacements where old != new {
            if runningTargets.remove(old) != nil { runningTargets.insert(new) }
            if batchTargets.remove(old) != nil { batchTargets.insert(new) }
        }
    }

    @discardableResult
    func refresh(_ workspace: Workspace) async -> GitSnapshot {
        serial += 1
        let token = serial
        let generation = libraryGeneration
        let location = workspace.location
        directReads[location] = token
        defer { if directReads[location] == token { directReads[location] = nil } }
        let state = await GitReader.snapshot(for: location, scanRoot: scanBoundaries[location])
        if !Task.isCancelled && generation == libraryGeneration {
            publish([(location, state)], token: token)
        }
        return state
    }
}

extension Catalog {
    /// macOS can assign a different device number to the data volume after
    /// reboot. Only reconcile a common change corroborated by distinct inodes
    /// at their original, non-symlinked paths on the user's home volume.
    mutating func reconcileHomeVolume(home: String = NSHomeDirectory()) {
        guard let device = PathTools.identity(home).split(separator: ":").first else { return }
        var matches: [Substring: Set<Substring>] = [:]
        var candidates: [(product: Int, space: Int, oldDevice: Substring, identity: String)] = []
        for (p, product) in products.enumerated() {
            for (w, workspace) in product.workspaces.enumerated() {
                let saved = workspace.identity.split(separator: ":", omittingEmptySubsequences: false)
                guard saved.count == 2, saved[0] != device, Int32(saved[0]) != nil,
                    workspace.path.hasPrefix(home + "/"),
                    URL(fileURLWithPath: workspace.path).resolvingSymlinksInPath().path == workspace.path
                else { continue }
                let current = PathTools.identity(workspace.path)
                guard current == "\(device):\(saved[1])" else { continue }
                matches[saved[0], default: []].insert(saved[1])
                candidates.append((p, w, saved[0], current))
            }
        }
        for item in candidates where (matches[item.oldDevice]?.count ?? 0) > 1 {
            products[item.product].workspaces[item.space].identity = item.identity
        }
    }
}
