import Observation
import XCTest

@testable import AppShelf

final class RefreshTests: XCTestCase {
    func testHomeVolumeRenumberingPreservesExistingFoldersButRejectsReplacements() async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: base, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: base) }
        let home = base.resolvingSymlinksInPath().path
        var workspaces = try ["first", "second", "replaced"].map { name in
            let path = home + "/" + name
            try fm.createDirectory(atPath: path, withIntermediateDirectories: false)
            let inode = try XCTUnwrap(PathTools.identity(path).split(separator: ":").last)
            return Workspace(path: path, root: path, identity: "123:\(inode)")
        }
        _ = try await GitCommand.output(at: workspaces[0].path, ["init", "-b", "feature/notes"])
        try fm.moveItem(atPath: workspaces[2].path, toPath: home + "/original")
        try fm.createDirectory(atPath: workspaces[2].path, withIntermediateDirectories: false)
        let link = home + "/link"
        try fm.createSymbolicLink(atPath: link, withDestinationPath: workspaces[0].path)
        workspaces.append(Workspace(path: link, identity: workspaces[0].identity))

        var catalog = Catalog(products: [Product(name: "测试", workspaces: workspaces)])
        catalog.reconcileHomeVolume(home: home)
        let spaces = catalog.products[0].workspaces
        XCTAssertEqual(spaces[0].identity, PathTools.identity(spaces[0].path))
        XCTAssertEqual(spaces[1].identity, PathTools.identity(spaces[1].path))
        XCTAssertEqual(spaces[2], workspaces[2])
        XCTAssertEqual(spaces[3], workspaces[3])
        let git = await GitReader.snapshot(for: spaces[0].location)
        XCTAssertEqual(git.branch, "feature/notes")
        XCTAssertNoThrow(try HandoffTarget(catalog.products[0]))
        let replaced = await GitReader.snapshot(for: spaces[2].location)
        XCTAssertTrue(replaced.directoryUnavailable)

        var single = Catalog(products: [Product(name: "单一目录", workspaces: [workspaces[0]])])
        single.reconcileHomeVolume(home: home)
        XCTAssertEqual(single.products[0].active, workspaces[0])
    }

    func testIdentityKeepsStoredFormatAndFollowsDirectoryLinks() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let link = folder.appendingPathComponent("项目链接")
        try fm.createSymbolicLink(at: link, withDestinationURL: folder)
        let attributes = try fm.attributesOfItem(atPath: folder.resolvingSymlinksInPath().path)
        let volume = try XCTUnwrap(attributes[.systemNumber] as? NSNumber)
        let inode = try XCTUnwrap(attributes[.systemFileNumber] as? NSNumber)
        let previous = "\(volume):\(inode)"
        XCTAssertEqual(PathTools.identity(folder.path), previous)
        XCTAssertEqual(PathTools.identity(link.path), previous)
        let file = folder.appendingPathComponent("file")
        try Data().write(to: file)
        XCTAssertEqual(PathTools.identity(file.path), "")
        XCTAssertEqual(PathTools.identity(folder.path + "\0suffix"), "")
    }

    @MainActor private func fixture(count: Int = 1) throws -> LibraryStore {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        let products = try (0..<count).map { index in
            let path = root.appendingPathComponent("工作区 \(index)").path
            try fm.createDirectory(atPath: path, withIntermediateDirectories: true)
            let space = Workspace(path: path, identity: PathTools.identity(path))
            return Product(name: "App \(index)", workspaces: [space], selectedWorkspaceID: space.id)
        }
        // Seed the catalog without triggering replaceLibrary's automatic first refresh.
        let db = root.appendingPathComponent("db")
        try Database(folder: db).write(Catalog(products: products, roots: [root.path]))
        let store = LibraryStore(folder: db)
        XCTAssertEqual(store.products.count, count, store.fatalMessage)
        return store
    }

    @MainActor private func finish(_ store: LibraryStore) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while store.refreshing && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertFalse(store.refreshing, "Refresh did not finish")
    }

    @MainActor private final class SnapshotCounter {
        enum Target: Sendable {
            case all
            case card(UUID)
            case workspace(UUID)
            case search
        }

        var publications = 0

        func observe(_ store: LibraryStore, _ target: Target = .all) {
            withObservationTracking {
                switch target {
                case .all: _ = store.snapshots
                case .card(let id): _ = store.cardGit(id)
                case .workspace(let id): _ = store.workspaceGit(id)
                case .search: _ = store.queryGit
                }
            } onChange: { [weak self, weak store] in
                // LibraryStore writes on the main actor. Re-arm synchronously
                // so multiple writes in a single run-loop turn are counted.
                MainActor.assumeIsolated {
                    guard let self, let store else { return }
                    self.publications += 1
                    self.observe(store, target)
                }
            }
        }
    }

    @MainActor func testFiftyOneWorkspacesPublishInBatchesWithoutDroppingTail() async throws {
        let store = try fixture(count: 51)
        defer { store.stopRefresh() }
        let ids = store.products.compactMap { $0.active?.id }
        let counter = SnapshotCounter()
        counter.observe(store)
        store.refreshIfNeeded(priority: try XCTUnwrap(ids.last))
        try await finish(store)
        XCTAssertEqual(Set(store.snapshots.keys), Set(ids))
        XCTAssertEqual(store.snapshots.count, 51)
        XCTAssertTrue(store.snapshots.values.allSatisfy { $0.error == "未关联 Git" && !$0.directoryUnavailable })
        XCTAssertGreaterThan(counter.publications, 0)
        XCTAssertLessThanOrEqual(counter.publications, 8)
    }

    @MainActor func testRecentCompletionSkipsAutomaticRefreshUntilExpiry() async throws {
        let store = try fixture()
        defer { store.stopRefresh() }
        store.refreshIfNeeded()
        try await finish(store)
        let previous = store.snapshots
        XCTAssertEqual(previous.count, 1)
        let completed = Date.now
        store.refreshIfNeeded(now: completed.addingTimeInterval(119))
        XCTAssertFalse(store.refreshing)
        XCTAssertEqual(store.snapshots, previous)
        store.refreshIfNeeded(now: completed.addingTimeInterval(121))
        XCTAssertTrue(store.refreshing)
        try await finish(store)
        XCTAssertNotEqual(store.snapshots, previous)
    }

    @MainActor func testReactivationRefreshesOnlyThePriorityWorkspaceInsideFullCacheWindow() async throws {
        let store = try fixture(count: 3)
        defer { store.stopRefresh() }
        let focus = try XCTUnwrap(store.products.last?.active)
        store.refreshIfNeeded(priority: focus.id)
        try await finish(store)
        let original = store.snapshots
        let completed = Date.now
        let counter = SnapshotCounter()
        counter.observe(store)
        store.refreshIfNeeded(priority: focus.id, now: completed.addingTimeInterval(25))
        XCTAssertFalse(store.refreshing)
        XCTAssertEqual(store.snapshots, original)
        for _ in 0..<5 {
            store.refreshIfNeeded(priority: focus.id, now: completed.addingTimeInterval(31))
        }
        try await finish(store)
        XCTAssertEqual(counter.publications, 1)
        XCTAssertNotEqual(store.snapshots[focus.id], original[focus.id])
        for id in original.keys where id != focus.id {
            XCTAssertEqual(store.snapshots[id], original[id])
        }
    }

    @MainActor func testRecheckingOneWorkspaceDoesNotRedrawOtherCardsOrTheSearchIndex() async throws {
        let store = try fixture(count: 2)
        let first = try XCTUnwrap(store.products.first?.active)
        let second = try XCTUnwrap(store.products.last?.active)
        let card = SnapshotCounter()
        let detail = SnapshotCounter()
        let search = SnapshotCounter()
        card.observe(store, .card(first.id))
        detail.observe(store, .workspace(first.id))
        search.observe(store, .search)

        await store.refresh(second)
        XCTAssertEqual(card.publications, 0)
        XCTAssertEqual(detail.publications, 0)
        await store.refresh(first)
        XCTAssertEqual(card.publications, 1)
        XCTAssertEqual(detail.publications, 1)
        let latest = await store.refresh(first)
        XCTAssertEqual(card.publications, 1)
        XCTAssertEqual(detail.publications, 2)
        XCTAssertEqual(store.cardGit(first.id), latest)
        XCTAssertEqual(store.workspaceGit(first.id), latest)

        try FileManager.default.removeItem(atPath: first.path)
        await store.refresh(first)
        XCTAssertEqual(card.publications, 2)
        XCTAssertEqual(store.cardGit(first.id)?.directoryUnavailable, true)
        XCTAssertEqual(search.publications, 0, "Non-Git directories have no searchable Git fields")
    }

    func testSearchAndCardOnlyCompareDisplayedFields() {
        let original = GitSnapshot(root: "/repo", branch: "main", changes: 1, fingerprint: "original")
        var next = original
        next.checkedAt = original.checkedAt.addingTimeInterval(10)
        next.fingerprint = "another file with the same change count"
        XCTAssertEqual(next.cardStatus, original.cardStatus)
        XCTAssertTrue(next.matchesQueryFields(of: original))
        next.changes = 2
        XCTAssertNotEqual(next.cardStatus, original.cardStatus)
        XCTAssertTrue(next.matchesQueryFields(of: original))
        next.changes = 0
        XCTAssertFalse(next.matchesQueryFields(of: original))
        next = original
        next.remotes["origin"] = "https://example.org/team/project"
        XCTAssertFalse(next.matchesQueryFields(of: original))
        XCTAssertEqual(next.cardStatus, original.cardStatus)
    }

    @MainActor func testMetadataReplacementPreservesWorkspaceSubscriptionsAndSnapshots() async throws {
        let store = try fixture()
        defer { store.stopRefresh() }
        let product = try XCTUnwrap(store.products.first)
        let w = try XCTUnwrap(product.active)
        XCTAssertEqual(store.index.select(LibraryQuery(text: product.name), [:]).first?.id, product.id)
        store.refreshAll()
        try await finish(store)
        let before = try XCTUnwrap(store.cardGit(w.id))
        let card = SnapshotCounter()
        card.observe(store, .card(w.id))
        var renamed = product
        renamed.name = "Renamed"
        XCTAssertTrue(store.replaceLibrary(products: [renamed], roots: store.roots, ignored: ["ignored"]))
        XCTAssertEqual(store.index.select(LibraryQuery(text: "Renamed"), [:]).first?.id, product.id)
        XCTAssertFalse(store.refreshing)
        XCTAssertEqual(store.cardGit(w.id), before)
        XCTAssertEqual(card.publications, 0)
        XCTAssertTrue(store.remove(product.id))
        XCTAssertEqual(store.index.count(.all, [:]), 0)
        XCTAssertNil(store.workspaceGit(w.id))
        XCTAssertNil(store.cardGit(w.id))
        XCTAssertNil(store.snapshots[w.id])
        XCTAssertEqual(card.publications, 1)
    }

    @MainActor func testManualRefreshDetectsReplacedDirectoryInsideCacheWindow() async throws {
        let store = try fixture()
        defer { store.stopRefresh() }
        let w = try XCTUnwrap(store.products.first?.active)
        store.refreshIfNeeded()
        try await finish(store)
        XCTAssertEqual(store.snapshots[w.id]?.directoryUnavailable, false)
        let fm = FileManager.default
        try fm.moveItem(atPath: w.path, toPath: w.path + "-original")
        try fm.createDirectory(atPath: w.path, withIntermediateDirectories: false)
        store.refreshAll(priority: w.id)
        try await finish(store)
        XCTAssertEqual(store.snapshots[w.id]?.directoryUnavailable, true)
        XCTAssertEqual(store.products.first?.active?.identity, w.identity)
    }

    @MainActor func testWorkspaceChangeInvalidatesCacheEvenWithSameID() async throws {
        let store = try fixture()
        defer { store.stopRefresh() }
        let product = try XCTUnwrap(store.products.first)
        let w = try XCTUnwrap(product.active)
        store.refreshIfNeeded()
        try await finish(store)
        XCTAssertTrue(store.update(product.id) { $0.workspaces[0].path = w.path + "-missing" })
        store.refreshIfNeeded()
        try await finish(store)
        XCTAssertEqual(store.snapshots[w.id]?.directoryUnavailable, true)
    }

    @MainActor func testStoppedRefreshCannotPublishOrWarmCache() async throws {
        let store = try fixture(count: 51)
        defer { store.stopRefresh() }
        store.refreshAll()
        XCTAssertTrue(store.refreshing)
        store.stopRefresh()
        XCTAssertFalse(store.refreshing)
        // Yield the main actor to the cancelled task before inspecting its output.
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(store.snapshots.isEmpty)
        store.refreshIfNeeded()
        try await finish(store)
        XCTAssertEqual(store.snapshots.count, 51)
    }

    @MainActor func testManualReadWinsOverAlreadyScheduledBatch() async throws {
        let store = try fixture(count: 20)
        defer { store.stopRefresh() }
        let last = try XCTUnwrap(store.products.last?.active)
        store.refreshAll()
        let manual = await store.refresh(last)
        try await finish(store)
        XCTAssertEqual(store.snapshots.count, 20)
        XCTAssertEqual(store.snapshots[last.id]?.checkedAt, manual.checkedAt)
    }

    func testQueryObservesGitOnlyForDependentScopesOrSearch() {
        XCTAssertFalse(LibraryQuery().needsSnapshots)
        XCTAssertFalse(LibraryQuery(scope: .pending).needsSnapshots)
        XCTAssertTrue(LibraryQuery(scope: .modified).needsSnapshots)
        XCTAssertTrue(LibraryQuery(scope: .shared).needsSnapshots)
        XCTAssertTrue(LibraryQuery(scope: .independent).needsSnapshots)
        XCTAssertTrue(LibraryQuery(text: "feature/ios").needsSnapshots)
    }
}
