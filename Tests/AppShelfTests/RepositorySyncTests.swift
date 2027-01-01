import XCTest

@testable import AppShelf

final class RepositorySyncTests: XCTestCase {
    private var root: URL!
    private var project: String { root.appendingPathComponent("App").path }
    private var libraryURL: URL { root.appendingPathComponent("Library") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("仓库同步 \(UUID().uuidString)")
        try FileManager.default.createDirectory(atPath: project, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    private func git(_ arguments: String...) async throws {
        _ = try await GitCommand.output(at: project, arguments)
    }

    private func card(_ path: String) -> Product {
        let space = Workspace(path: path, label: "工作区", identity: PathTools.identity(path), nextStep: "手写进度")
        return Product(name: "原卡片", workspaces: [space], selectedWorkspaceID: space.id)
    }

    @MainActor private func waitForRefresh(_ store: LibraryStore) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while store.refreshing, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertFalse(store.refreshing)
    }

    @MainActor func testNewGitRootIsSavedWithoutReplacingTheWorkspaceOrDiscardingADraft() async throws {
        var app = card(project)
        app.workspaces[0].remoteWeb = "https://example.org/custom/url"
        try Database(folder: libraryURL).write(Catalog(products: [app]))
        let store = LibraryStore(folder: libraryURL)
        defer { store.stopRefresh() }
        let space = try XCTUnwrap(app.active)
        store.refreshAll()
        try await waitForRefresh(store)
        XCTAssertEqual(store.cardGit(space.id)?.error, "未关联 Git")
        let resume = ResumeSession(store: store, product: app)
        resume.draft.nextStep = "未保存的草稿"
        resume.suspend()
        try await git("init", "-b", "feature/local")
        try await git("remote", "add", "origin", "git@github.com:example/new-app.git")
        store.refreshAll()
        try await waitForRefresh(store)

        let synced = try XCTUnwrap(store.products.first)
        var expected = app
        expected.workspaces[0].root = project
        XCTAssertEqual(synced, expected)
        XCTAssertEqual(LibraryStore(folder: libraryURL).products.first, expected)
        XCTAssertEqual(store.cardGit(space.id)?.branch, "feature/local")
        XCTAssertEqual(space.web(store.workspaceGit(space.id)), space.remoteWeb)
        XCTAssertEqual(ResumeSession(store: store, product: synced).draft.nextStep, "未保存的草稿")
        XCTAssertEqual(try HandoffTarget(synced), try HandoffTarget(app))
    }

    @MainActor func testCachedUnselectedCardTracksInitRemoteBranchAndRemovalWithoutReadingOtherCards() async throws {
        let other = root.appendingPathComponent("Other").path
        try FileManager.default.createDirectory(atPath: other, withIntermediateDirectories: true)
        let selected = card(other)
        let app = card(project)
        let space = try XCTUnwrap(app.active)
        let selectedID = try XCTUnwrap(selected.active?.id)
        try Database(folder: libraryURL).write(Catalog(products: [selected, app]))
        let store = LibraryStore(folder: libraryURL)
        defer { store.stopRefresh() }
        store.refreshAll(priority: selectedID)
        try await waitForRefresh(store)
        let before = store.workspaceGit(selectedID)
        XCTAssertEqual(store.cardGit(space.id)?.error, "未关联 Git")
        try await git("init", "-b", "feature/second")
        store.refreshIfNeeded(priority: selectedID)
        await store.refreshChangedRepositories()
        try await waitForRefresh(store)
        XCTAssertEqual(store.cardGit(space.id)?.branch, "feature/second")
        func search(_ text: String) -> [UUID] {
            store.index.select(LibraryQuery(text: text), store.queryGit).map(\.id)
        }
        XCTAssertEqual(search("feature/second"), [app.id])
        try await git("remote", "add", "origin", "git@github.com:example/new-app.git")
        await store.refreshChangedRepositories()
        try await waitForRefresh(store)
        XCTAssertEqual(space.web(store.workspaceGit(space.id)), "https://github.com/example/new-app")
        XCTAssertEqual(search("new-app"), [app.id])
        try await git("remote", "remove", "origin")
        await store.refreshChangedRepositories()
        try await waitForRefresh(store)
        XCTAssertTrue(space.web(store.workspaceGit(space.id)).isEmpty)
        XCTAssertTrue(search("new-app").isEmpty)
        try await git("symbolic-ref", "HEAD", "refs/heads/feature/switched")
        await store.refreshChangedRepositories()
        try await waitForRefresh(store)
        XCTAssertEqual(store.branchReference(space.id)?.branch, "feature/second")
        XCTAssertTrue(search("feature/second").isEmpty)
        XCTAssertEqual(search("feature/switched"), [app.id])
        XCTAssertEqual(store.workspaceGit(selectedID), before)
        let unchanged = store.snapshots
        await store.refreshChangedRepositories()
        try await waitForRefresh(store)
        XCTAssertEqual(store.snapshots, unchanged)
    }

    func testIdlePassRechecksOnlyOneOldRepositoryForInPlaceEdits() async throws {
        try await git("init", "-b", "main")
        let older = try XCTUnwrap(card(project).active).location
        let newer = try XCTUnwrap(card(project).active).location
        let now = Date()
        var a = await GitReader.snapshot(for: older)
        var b = await GitReader.snapshot(for: newer)
        a.checkedAt = now.addingTimeInterval(-240)
        b.checkedAt = now.addingTimeInterval(-130)
        let targets: Set<Workspace.Location> = [older, newer]
        let first = await RepositoryStamp.changed(targets, since: [older.id: a, newer.id: b], scanRoots: [:], now: now)
        XCTAssertEqual(first, [older])
        a.checkedAt = now
        let second = await RepositoryStamp.changed(
            targets, since: [older.id: a, newer.id: b], scanRoots: [:], now: now)
        XCTAssertEqual(second, [newer])
        b.checkedAt = now
        let recent = await RepositoryStamp.changed(
            targets, since: [older.id: a, newer.id: b], scanRoots: [:], now: now)
        XCTAssertTrue(recent.isEmpty)
    }

    @MainActor func testExplicitlyLinkingTheSameFolderRefreshesImmediately() async throws {
        var app = card(project)
        try Database(folder: libraryURL).write(Catalog(products: [app]))
        let store = LibraryStore(folder: libraryURL)
        defer { store.stopRefresh() }
        let id = try XCTUnwrap(app.active?.id)
        store.refreshAll()
        try await waitForRefresh(store)
        XCTAssertEqual(store.workspaceGit(id)?.error, "未关联 Git")
        try await git("init", "-b", "new")
        app.workspaces[0].root = project
        XCTAssertTrue(store.replaceLibrary(products: [app], roots: [], ignored: []))
        try await waitForRefresh(store)
        XCTAssertEqual(store.workspaceGit(id)?.branch, "new")
    }

    @MainActor func testNestedIOSWorkspaceAdoptsParentGitInsideSavedScanRootOnly() async throws {
        let sub = project + "/ios"
        try FileManager.default.createDirectory(atPath: sub, withIntermediateDirectories: true)
        let app = card(sub)
        let space = try XCTUnwrap(app.active)
        let db = try Database(folder: libraryURL)
        try db.write(Catalog(products: [app], roots: [root.path]))
        let store = LibraryStore(folder: libraryURL)
        defer { store.stopRefresh() }
        store.refreshAll()
        try await waitForRefresh(store)
        XCTAssertEqual(store.cardGit(space.id)?.error, "未关联 Git")
        try await git("init", "-b", "feature/parent")
        try await git("remote", "add", "origin", "https://github.com/example/enclosing.git")
        await store.refreshChangedRepositories()
        try await waitForRefresh(store)
        var expected = app
        expected.workspaces[0].root = project
        XCTAssertEqual(store.products, [expected])
        XCTAssertEqual(store.products.first?.active?.target, sub)
        XCTAssertEqual(store.cardGit(space.id)?.branch, "feature/parent")
        XCTAssertEqual(store.index.select(LibraryQuery(text: "enclosing"), store.queryGit), [expected])
        XCTAssertEqual(LibraryStore(folder: libraryURL).products, [expected])
        let snapshot = store.workspaceGit(space.id)
        await store.refreshChangedRepositories()
        try await waitForRefresh(store)
        XCTAssertEqual(store.workspaceGit(space.id), snapshot)

        let otherURL = root.appending(path: "Limited")
        try Database(folder: otherURL).write(Catalog(products: [app], roots: [sub, project + "-sibling"]))
        let limited = LibraryStore(folder: otherURL)
        limited.refreshAll()
        try await waitForRefresh(limited)
        XCTAssertEqual(limited.cardGit(space.id)?.error, "未关联 Git")
        XCTAssertEqual(limited.products, [app])
    }

    @MainActor func testParentLookupRetainsPrivateTmpSpelling() async throws {
        let folder = "/private/tmp/AppShelf-\(UUID().uuidString)"
        let sub = folder + "/ios"
        try FileManager.default.createDirectory(atPath: sub, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        _ = try await GitCommand.output(at: folder, ["init", "-b", "new-parent"])
        let app = card(sub)
        try Database(folder: libraryURL).write(Catalog(products: [app], roots: [folder]))
        let store = LibraryStore(folder: libraryURL)
        let snapshot = await store.refresh(try XCTUnwrap(app.active))
        XCTAssertEqual(snapshot.branch, "new-parent")
        XCTAssertEqual(store.products.first?.active?.root, folder)
    }

    @MainActor func testForegroundObserverRejectsAReplacementEvenIfTheNewDirectoryHasGit() async throws {
        let app = card(project)
        try Database(folder: libraryURL).write(Catalog(products: [app]))
        let store = LibraryStore(folder: libraryURL)
        defer { store.stopRefresh() }
        let id = try XCTUnwrap(app.active?.id)
        store.refreshAll()
        try await waitForRefresh(store)
        try FileManager.default.moveItem(atPath: project, toPath: project + ".old")
        try FileManager.default.createDirectory(atPath: project, withIntermediateDirectories: true)
        try await git("init", "-b", "replacement")
        let observer = Task { await store.followRepositoryChanges() }
        defer { observer.cancel() }
        let deadline = ContinuousClock.now + .seconds(4)
        while store.workspaceGit(id)?.directoryUnavailable != true, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(store.workspaceGit(id)?.directoryUnavailable, true)
        XCTAssertEqual(store.products, [app])
        XCTAssertEqual(LibraryStore(folder: libraryURL).products, [app])
        XCTAssertTrue(store.index.select(LibraryQuery(text: "replacement"), store.queryGit).isEmpty)
    }

    func testRescanLinksNewParentRepositoryOnlyWhenExplicitlyAttachedToTheSameDirectory() async throws {
        let sub = project + "/app"
        try FileManager.default.createDirectory(atPath: sub + "/Sources", withIntermediateDirectories: true)
        try Data().write(to: URL(fileURLWithPath: sub + "/Package.swift"))
        let app = card(sub)
        try await git("init", "-b", "main")
        let snapshot = await GitReader.snapshot(for: try XCTUnwrap(app.active).location)
        XCTAssertEqual(snapshot.error, "未关联 Git")
        let scan = await ProjectScanner.scan(roots: [project])
        var plan = ImportPlan()
        plan.reload(scan, products: [app], ignored: [])
        XCTAssertEqual(try plan.applying(to: [app], ignored: []).products, [app])
        let index = try XCTUnwrap(plan.items.firstIndex { $0.candidate.path == sub })
        plan.items[index].action = .attach(app.id)
        var expected = app
        expected.workspaces[0].root = project
        XCTAssertEqual(try plan.applying(to: [app], ignored: []).products, [expected])
        var replaced = app
        replaced.workspaces[0].identity = "old:directory"
        XCTAssertEqual(try plan.applying(to: [replaced], ignored: []).products, [replaced])
    }
}
