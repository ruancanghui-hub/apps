import XCTest

@testable import AppShelf

final class LibraryTests: XCTestCase {
    private func fixture(_ i: Int) -> Product {
        let root = "/Users/developer/work/专案 \(i)/Tree"
        let space = Workspace(path: root + "/Sources", root: root, remoteWeb: "https://github.com/developer/Repo-\(i)")
        let links = Agreement.standardKinds.enumerated().map { offset, kind in
            Agreement(
                kind: kind, sourceRoot: root, sourceFile: "legal/\(offset).html",
                url: "https://app\(i).example.com/\(offset).html", confirmedAt: .now)
        }
        return Product(
            name: "应用 \(i)", aliases: "Project-\(i)", platform: "macOS", bundleID: "app.shelf.\(i)",
            workspaces: [space], selectedWorkspaceID: space.id, agreements: links)
    }

    func testSearchRanksExactMatchesAndFindsLinksWithoutSwitchingWorktree() throws {
        var a = fixture(1)
        let secondary = Workspace(path: "/other/alternate", root: "/other")
        a.workspaces.append(secondary)
        let apps = [fixture(11), a, fixture(12)]
        for term in ["应用 1", "Project-1", "专案 1/", "Repo-1", "app.shelf.1", "app1.example.com/1.html"] {
            let q = LibraryQuery(text: term)
            XCTAssertEqual(q.select(apps, [:]).first?.id, a.id, term)
        }
        let q = LibraryQuery(text: "ALTERNATE")
        XCTAssertEqual(q.matchingWorkspace(a, [:])?.id, secondary.id)
        XCTAssertNotEqual(a.active?.id, secondary.id)
        XCTAssertEqual(LibraryQuery(text: "app1.example.com/1.html").matchingPage(a), a.agreements[1].id)
        XCTAssertNil(LibraryQuery(text: "app1.example.com").matchingPage(a))
    }

    func testRemoteAndInactiveWorktreeAreIndexedByID() throws {
        var app = fixture(2)
        let w = Workspace(path: "/code/dev")
        app.workspaces.append(w)
        let snapshots = [
            w.id: GitSnapshot(
                branch: "feature/hand-off", changes: 3, remotes: ["origin": "https://example.com/remote2"])
        ]
        for text in ["hand-off", "remote2"] {
            let q = LibraryQuery(text: text)
            XCTAssertEqual(q.select([app], snapshots).count, 1)
            XCTAssertEqual(q.matchingWorkspace(app, snapshots)?.id, w.id)
        }
        XCTAssertTrue(LibraryScope.modified.includes(app, snapshots))
        XCTAssertTrue(LibraryScope.multiple.includes(app, snapshots))
    }

    func testScopeSeparatesArchivedAndProtocolSources() {
        var app = fixture(3)
        XCTAssertTrue(LibraryScope.shared.includes(app, [:]))
        XCTAssertFalse(LibraryScope.independent.includes(app, [:]))
        XCTAssertFalse(LibraryScope.pending.includes(app, [:]))
        app.agreements[0].sourceRoot = "/other"
        app.agreements[0].confirmedAt = nil
        XCTAssertTrue(LibraryScope.independent.includes(app, [:]))
        XCTAssertTrue(LibraryScope.pending.includes(app, [:]))
        app.favorite = true
        app.archived = true
        XCTAssertEqual(LibraryScope.allCases.filter { $0.includes(app, [:]) }, [.archive])
    }

    func testCachedQueriesPreserveFilteringRankingAndBadges() throws {
        var apps = (1...6).map(fixture)
        apps[0].favorite = true
        apps[1].archived = true
        apps[2].lastOpened = .now
        apps[3].agreements[0].confirmedAt = nil
        apps[4].workspaces.append(Workspace(path: "/other/tree"))
        apps[5].agreements[0].sourceRoot = "/independent"
        let index = LibraryIndex(apps)
        let key = try XCTUnwrap(apps[2].active?.id)
        let git = [key: GitSnapshot(branch: "feature/search", changes: 2)]
        for scope in LibraryScope.allCases {
            XCTAssertEqual(index.count(scope, git), apps.filter { scope.includes($0, git) }.count)
            for order in ShelfOrder.allCases {
                for text in ["", "应用", "feature/search", "example.com"] {
                    let q = LibraryQuery(scope: scope, text: text, order: order)
                    XCTAssertEqual(index.select(q, git).map(\.id), q.select(apps, git).map(\.id))
                }
            }
        }
        XCTAssertEqual(index.select(LibraryQuery(text: "feature/search"), git).first?.id, apps[2].id)
        XCTAssertEqual(index.issues[apps[3].id], 1)
    }

    func testThirtyCardSearchLatency() {
        let apps = (0..<30).map(fixture)
        let queries = ["应用 1", "Repo-23", "专案", "project-2", "app8.example.com/0.html"]
        var times = [Double]()
        for i in 0..<100 {
            let query = LibraryQuery(text: queries[i % queries.count])
            let start = DispatchTime.now().uptimeNanoseconds
            let result = query.select(apps, [:])
            times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
            XCTAssertFalse(result.isEmpty)
        }
        let p95 = times.sorted()[94]
        print("30-card query p95 (selection only): \(p95) ms")
        XCTAssertLessThanOrEqual(p95, 100)
    }

    @MainActor func testRestartAndRemovalNeverDeleteProjectFiles() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = root.appendingPathComponent("db")
        let project = root.appendingPathComponent("工作区 + 中文")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let sentinel = project.appendingPathComponent("README.md")
        try "original".write(to: sentinel, atomically: true, encoding: .utf8)
        let space = Workspace(path: project.path, progress: "保留进度")
        let p = Product(name: "Example", workspaces: [space])
        do {
            let store = LibraryStore(folder: db)
            XCTAssertTrue(store.replaceLibrary(products: [p], roots: [project.path], ignored: []))
            store.stopRefresh()
            store.markOpened(p.id)
            XCTAssertTrue(store.update(p.id) { $0.name = "改名" })
        }
        let loaded = LibraryStore(folder: db)
        let app = try XCTUnwrap(loaded.products.first)
        XCTAssertEqual(app.name, "改名")
        XCTAssertEqual(app.active?.progress, "保留进度")
        XCTAssertTrue(LibraryScope.recent.includes(app, [:]))
        XCTAssertEqual(app.active?.identity, PathTools.identity(project.path))
        XCTAssertFalse(app.active?.identity.isEmpty ?? true)
        XCTAssertTrue(loaded.remove(app.id))
        XCTAssertEqual(try String(contentsOf: sentinel, encoding: .utf8), "original")
        XCTAssertTrue(LibraryStore(folder: db).products.isEmpty)
    }

    @MainActor func testWorkspaceReplacementIsNotSilentlyAdopted() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = root.appendingPathComponent("Project")
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = LibraryStore(folder: root.appendingPathComponent("Library"))
        let app = Product(name: "Demo", workspaces: [Workspace(path: dir.path)])
        store.replaceLibrary(products: [app], roots: [root.path], ignored: [])
        store.stopRefresh()
        let old = try XCTUnwrap(store.products.first?.active)
        try fm.moveItem(at: dir, to: root.appendingPathComponent("Moved"))
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let fresh = await store.refresh(old)
        XCTAssertTrue(fresh.error?.contains("重新定位") == true)
        XCTAssertThrowsError(try HandoffTarget(store.products[0]))
    }

    func testSearchCanFilterIndividualPlatformsInSharedProject() {
        var app = fixture(7)
        app.platform = "iOS / macOS / Android"
        XCTAssertEqual(LibraryQuery(platform: "macOS").select([app], [:]).count, 1)
        XCTAssertEqual(LibraryQuery(platform: "Web").select([app], [:]).count, 0)
    }

    func testLocalDraftSeparatesWorktreesAndExpiresAfterRebindingOrSaving() {
        let drafts = DraftScratchpad()
        var a = Workspace(path: "/Project", identity: "one")
        let b = Workspace(path: "/Project2", identity: "two")
        var edit = HandoffDraft(a)
        edit.nextStep = "new task"
        drafts.remember(edit, for: a)
        XCTAssertEqual(drafts.value(for: a).nextStep, "new task")
        XCTAssertTrue(drafts.value(for: b).nextStep.isEmpty)
        a.identity = "replacement"
        XCTAssertTrue(drafts.value(for: a).nextStep.isEmpty)
        drafts.remember(edit, for: a)
        a.savedAt = .now
        a.nextStep = "other window"
        XCTAssertEqual(drafts.value(for: a).nextStep, "other window")
    }

    func testGitStopsAtSelectedDirectoryBoundary() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root.appendingPathComponent(".git"), withIntermediateDirectories: true)
        let sub = root.appendingPathComponent("OnlyThis")
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        let snapshot = await GitReader.snapshot(at: sub.path, within: sub.path)
        XCTAssertTrue(snapshot.root.isEmpty)
        XCTAssertEqual(snapshot.error, "未关联 Git")
    }
}
