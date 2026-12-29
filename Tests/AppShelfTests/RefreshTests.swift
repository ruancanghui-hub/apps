import Observation
import XCTest

@testable import AppShelf

final class RefreshTests: XCTestCase {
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
        var publications = 0

        func observe(_ store: LibraryStore) {
            withObservationTracking {
                _ = store.snapshots
            } onChange: { [weak self, weak store] in
                // LibraryStore writes on the main actor. Re-arm synchronously
                // so multiple writes in a single run-loop turn are counted.
                MainActor.assumeIsolated {
                    guard let self, let store else { return }
                    self.publications += 1
                    self.observe(store)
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
        store.refreshIfNeeded(now: completed.addingTimeInterval(25))
        XCTAssertFalse(store.refreshing)
        XCTAssertEqual(store.snapshots, previous)
        store.refreshIfNeeded(now: completed.addingTimeInterval(31))
        XCTAssertTrue(store.refreshing)
        try await finish(store)
        XCTAssertNotEqual(store.snapshots, previous)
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
