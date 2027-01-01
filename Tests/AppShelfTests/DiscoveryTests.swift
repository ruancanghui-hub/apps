import Foundation
import XCTest

@testable import AppShelf

final class DiscoveryTests: XCTestCase {
    private var sandbox: URL!
    private var fm: FileManager { .default }

    override func setUpWithError() throws {
        let base = fm.temporaryDirectory.resolvingSymlinksInPath()
        sandbox = base.appendingPathComponent("应用架 ‘导入’ \(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: sandbox, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let sandbox { try fm.removeItem(at: sandbox) }
    }

    @discardableResult private func folder(_ name: String) throws -> URL {
        let folder = sandbox.appendingPathComponent(name, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func file(_ name: String, _ text: String = "") throws {
        let file = sandbox.appendingPathComponent(name)
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    private func git(_ root: URL, _ arguments: String..., expect: Int32 = 0) throws {
        let command = Process()
        command.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        command.environment = [
            "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null",
            "GIT_TERMINAL_PROMPT": "0", "PATH": "/usr/bin:/bin", "LC_ALL": "C",
        ]
        command.arguments =
            ["-C", root.path, "-c", "user.name=Test", "-c", "user.email=test@example.invalid"] + arguments
        command.standardInput = FileHandle.nullDevice
        command.standardOutput = FileHandle.nullDevice
        let pipe = Pipe()
        command.standardError = pipe
        try command.run()
        command.waitUntilExit()
        XCTAssertEqual(
            command.terminationStatus, expect,
            String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
    }

    private func repo(_ name: String) throws -> URL {
        let url = try folder(name)
        try git(url, "init", "-b", "main")
        return url
    }

    private func commit(_ url: URL, _ message: String = "initial") throws {
        try git(url, "add", ".")
        try git(url, "commit", "-m", message)
    }

    func testEmptyAndMissingGitAreDifferent() async throws {
        let ordinary = await GitReader.snapshot(at: sandbox.path)
        XCTAssertEqual(ordinary.error, "未关联 Git")
        let missing = await GitReader.snapshot(at: sandbox.appendingPathComponent("missing").path)
        XCTAssertNotNil(missing.error)
        XCTAssertNotEqual(missing.error, ordinary.error)
        let empty = try repo("empty")
        let git = await GitReader.snapshot(at: empty.path)
        XCTAssertNil(git.error)
        XCTAssertEqual(git.branch, "main")
        XCTAssertNil(git.ahead)
        XCTAssertNil(git.lastCommit)
        XCTAssertTrue(git.head.isEmpty)
        XCTAssertFalse(fm.fileExists(atPath: empty.appendingPathComponent(".git/index").path))
    }

    func testStatusIsReadOnlyAndCountsItemsInsteadOfFlags() async throws {
        let root = try repo("含 空格 & ' quotes")
        let prefix = root.lastPathComponent + "/"
        try file(prefix + "module/current", "one")
        try file(prefix + "module/? old name\nline", "rename me")
        try commit(root)
        try file(prefix + "module/current", "two")
        try git(root, "add", "module/current")
        try file(prefix + "module/current", "three")
        try git(root, "mv", "module/? old name\nline", "module/新名字")
        try file(prefix + "untracked/nested")
        try git(root, "remote", "add", "origin", "https://u:sample@github.com/example/project.git?x=1")
        try git(root, "remote", "add", "other", "git@github.com:example/work.git")
        try git(root, "remote", "add", "alias", "git@github-custom:example/other.git")
        let index = root.appendingPathComponent(".git/index")
        let prior = try Data(contentsOf: index)
        let state = await GitReader.snapshot(at: root.appendingPathComponent("module").path)
        XCTAssertNil(state.error)
        XCTAssertEqual(state.root, root.path)
        XCTAssertEqual(state.staged, 2)
        XCTAssertEqual(state.unstaged, 1)
        XCTAssertEqual(state.untracked, 1)
        XCTAssertEqual(state.changes, 3)
        XCTAssertNotNil(state.lastCommit)
        XCTAssertEqual(
            state.remotes, ["origin": "https://github.com/example/project", "other": "https://github.com/example/work"])
        XCTAssertEqual(try Data(contentsOf: index), prior)
        XCTAssertFalse(fm.fileExists(atPath: index.path + ".lock"))
        try file(prefix + "another-untracked")
        let later = await GitReader.snapshot(at: root.path)
        XCTAssertNotEqual(state.fingerprint, later.fingerprint)
    }

    func testDetachedHeadTrackingAndConflicts() async throws {
        let root = try repo("graph")
        try file("graph/text", "base")
        try commit(root)
        try git(root, "branch", "side")
        try git(root, "branch", "--set-upstream-to=side", "main")
        try file("graph/text", "main")
        try commit(root, "main change")
        let main = await GitReader.snapshot(at: root.path)
        XCTAssertEqual(main.upstream, "side")
        XCTAssertEqual(main.ahead, 1)
        XCTAssertEqual(main.behind, 0)
        try git(root, "checkout", "--detach")
        let detached = await GitReader.snapshot(at: root.path)
        XCTAssertEqual(detached.branch, "分离 HEAD")
        XCTAssertTrue(detached.isDetached)
        try git(root, "checkout", "side")
        try file("graph/text", "side")
        try commit(root, "conflicting change")
        try git(root, "merge", "main", expect: 1)
        let conflict = await GitReader.snapshot(at: root.path)
        XCTAssertNil(conflict.error)
        XCTAssertEqual(conflict.conflicts, 1)
        XCTAssertEqual(conflict.changes, 1)
    }

    func testRemoteConversionExcludesUnknownAliasesAndCredentials() {
        XCTAssertEqual(GitReader.remoteWeb("ssh://git@github.com/a/b.git"), "https://github.com/a/b")
        XCTAssertEqual(
            GitReader.remoteWeb("https://name:x@git.example.org/team/sub/project.git?key=sample#example"),
            "https://git.example.org/team/sub/project")
        XCTAssertNil(GitReader.remoteWeb("git@custom:a/b"))
        XCTAssertNil(GitReader.remoteWeb("ssh://example.org/a/b"))
        XCTAssertNil(GitReader.remoteWeb("file:///tmp/path"))
        XCTAssertNil(GitReader.remoteWeb("https://github.com/a/../b"))
    }

    func testNoLocalCommandsRunDuringRefresh() async throws {
        let root = try repo("filters")
        try file("filters/.gitattributes", "test filter=local\n")
        try file("filters/test", "before")
        try commit(root)
        try git(root, "config", "filter.local.clean", "touch changed && cat")
        try git(root, "config", "core.fsmonitor", "./monitor")
        try file("filters/monitor", "#!/bin/sh\ntouch called\n")
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.appendingPathComponent("monitor").path)
        try file("filters/test", "updated")
        let state = await GitReader.snapshot(at: root.path)
        XCTAssertNil(state.error)
        XCTAssertEqual(state.unstaged, 1)
        for file in ["called", "changed"] {
            XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent(file).path))
        }
    }

    func testWorktreesModulesDistinctClonesAndIndependentSite() async throws {
        let app = try repo("36_Example")
        try file("36_Example/apps/exampleApp/pubspec.yaml")
        try file("36_Example/apps/exampleApp/lib/main.dart")
        try folder("36_Example/apps/exampleApp/ios/Runner.xcodeproj")
        try file("36_Example/apps/exampleApp/ios/Runner/Assets.xcassets/AppIcon.appiconset/icon-any-1024.png")
        try file("36_Example/packages/library/pubspec.yaml")
        try commit(app)
        try git(app, "worktree", "add", "-b", "nested", "other")
        try git(app, "worktree", "add", "-b", "peer", "../peer")
        _ = try repo("36_ExamplePrivate")
        try file("36_ExamplePrivate/privacy/index.html")
        try file("36_ExamplePrivate/terms/index.html")
        try file("36_ExamplePrivate/support/index.html")
        _ = try repo("clone")
        try file("clone/apps/exampleApp/pubspec.yaml")
        try file("clone/apps/exampleApp/lib/main.dart")
        let result = await ProjectScanner.scan(roots: [sandbox.path, sandbox.path])
        XCTAssertTrue(result.warnings.isEmpty)
        XCTAssertEqual(result.candidates.filter { $0.kind == .app }.count, 2)
        let product = try XCTUnwrap(result.candidates.first { $0.kind == .app && $0.workspaces.count > 1 })
        XCTAssertEqual(product.workspaces.count, 3)
        XCTAssertEqual(product.workspaces.first?.root, app.path)
        XCTAssertEqual(product.workspaces.first?.path, app.appendingPathComponent("apps/exampleApp").path)
        XCTAssertTrue(product.iconPath.hasSuffix("/icon-any-1024.png"))
        XCTAssertEqual(result.candidates.filter { $0.kind == .module }.count, 1)
        let site = try XCTUnwrap(result.candidates.first { $0.kind == .legal })
        XCTAssertEqual(site.agreements.count, 3)
        XCTAssertTrue(site.agreements.allSatisfy { $0.url.isEmpty && $0.confirmedAt == nil })
        XCTAssertFalse(result.candidates.contains { $0.kind == .repository })
        let single = await ProjectScanner.scan(roots: [app.appendingPathComponent("other").path])
        XCTAssertEqual(single.candidates.first?.workspaces.count, 1)
    }

    func testDepthSymlinksBuildAndIgnoredFolders() async throws {
        try file("a/b/c/Package.swift")
        try file("a/b/c/Sources/Main.swift")
        for path in ["node_modules", ".hidden", "999_p8", "build", "Pods", "cache"] {
            try file("\(path)/pubspec.yaml")
        }
        try fm.createSymbolicLink(
            at: sandbox.appendingPathComponent("alias"), withDestinationURL: sandbox.appendingPathComponent("a/b/c"))
        let shallow = await ProjectScanner.scan(roots: [sandbox.path], depth: 2)
        XCTAssertTrue(shallow.candidates.isEmpty)
        let deeper = await ProjectScanner.scan(roots: [sandbox.path], depth: 3)
        XCTAssertEqual(deeper.candidates.map(\.kind), [.app])
        XCTAssertEqual(deeper.candidates.first?.workspaces.first?.root, "")
        let missing = await ProjectScanner.scan(roots: [sandbox.appendingPathComponent("gone").path])
        XCTAssertFalse(missing.warnings.isEmpty)
    }

    func testImportRequiresSelectionAndRetainsManualValuesOnRescan() async throws {
        let root = try repo("Demo Ledger")
        try file("Demo Ledger/source/src/pubspec.yaml")
        try file("Demo Ledger/source/src/lib/main.dart")
        for name in [
            "privacy.html", "privacy-policy.md", "privacy-en.html", "terms.html", "support.html",
            "privacy-questionnaire.md",
        ] {
            try file("Demo Ledger/docs/legal/" + name)
        }
        let scan = await ProjectScanner.scan(roots: [root.path])
        XCTAssertEqual(scan.candidates.map(\.kind), [.app, .legal])
        var plan = ImportPlan()
        plan.reload(scan, products: [], ignored: [])
        XCTAssertTrue(try plan.applying(to: [], ignored: []).products.isEmpty)
        _ = try XCTUnwrap(plan.items.indices.contains(1) ? plan.items[1] : nil)
        plan.items[0].action = .create
        plan.items[0].name = "自定义名称"
        plan.items[1].action = .attach(plan.items[0].cardID)
        let loaded = try plan.applying(to: [], ignored: [])
        XCTAssertEqual(loaded.sources, 4)
        XCTAssertEqual(loaded.workspaces, 1)
        var product = try XCTUnwrap(loaded.products.first)
        XCTAssertEqual(product.name, "自定义名称")
        XCTAssertEqual(product.agreements.filter { $0.language == "English" }.count, 1)
        XCTAssertFalse(product.agreements.contains { $0.sourceFile.hasSuffix(".md") })
        _ = try XCTUnwrap(product.workspaces.first)
        _ = try XCTUnwrap(product.agreements.first)
        product.workspaces[0].progress = "待核对"
        product.agreements[0].url = "https://example.org/privacy/"
        product.agreements[0].confirmedAt = Date()
        var again = ImportPlan()
        again.reload(scan, products: [product], ignored: [])
        XCTAssertFalse(again.items[0].recommended)
        for index in again.items.indices { again.items[index].action = .attach(product.id) }
        let preserved = try again.applying(to: [product], ignored: [])
        XCTAssertEqual(preserved.products, [product])
        XCTAssertEqual(preserved.skipped, 5)
        again.items[0].action = .ignore
        let hidden = try again.applying(to: [product], ignored: [])
        XCTAssertEqual(hidden.ignored, [again.items[0].id])
        XCTAssertEqual(hidden.products, [product])
    }

    func testOverlappingRootsKeepGitAncestryAndNestedReposSeparate() async throws {
        let root = try repo("suite")
        let nested = try repo("suite/nested")
        for entry in ["suite/apps/first", "suite/apps/second", "suite/nested/app"] {
            try file(entry + "/Package.swift")
            try file(entry + "/Sources/Main.swift")
        }
        try file("suite/apps/first/docs/terms.html")
        let app = root.appendingPathComponent("apps/first")
        let result = await ProjectScanner.scan(roots: [app.path, root.path, nested.path], depth: 2)
        let apps = result.candidates.filter { $0.kind == .app }
        XCTAssertEqual(apps.count, 3)
        XCTAssertEqual(apps.filter { $0.workspaces.first?.root == root.path }.count, 2)
        XCTAssertEqual(apps.filter { $0.workspaces.first?.root == nested.path }.count, 1)
        let source = try XCTUnwrap(result.candidates.first { $0.kind == .legal }?.agreements.first)
        XCTAssertEqual(source.sourceRoot, root.path)
        XCTAssertEqual(source.sourceFile, "apps/first/docs/terms.html")
    }

    func testAddingNewWorktreeAndIndependentSitePreservesOriginalWorkspace() async throws {
        let repo = try repo("Editor")
        try file("Editor/Package.swift")
        try file("Editor/Sources/main.swift")
        try commit(repo)
        try git(repo, "worktree", "add", "-b", "edition", "../edition")
        _ = try self.repo("EditorPrivate")
        try file("EditorPrivate/privacy/index.html")
        let existing = Workspace(path: repo.path, root: repo.path, label: "手写标签", progress: "保留进度")
        let product = Product(name: "Editor", workspaces: [existing], selectedWorkspaceID: existing.id)
        let scan = await ProjectScanner.scan(roots: [sandbox.path])
        var plan = ImportPlan()
        plan.reload(scan, products: [product], ignored: [])
        XCTAssertEqual(plan.items.count, 2)
        XCTAssertEqual(plan.items.first?.known, [product.id])
        for i in plan.items.indices { plan.items[i].action = .attach(product.id) }
        let result = try plan.applying(to: [product], ignored: [])
        XCTAssertEqual(result.skipped, 1)
        XCTAssertEqual(result.workspaces, 1)
        XCTAssertEqual(result.sources, 1)
        XCTAssertEqual(result.products.first?.active, existing)
        XCTAssertEqual(result.products.first?.agreements.first?.sourceFile, "privacy/index.html")
        XCTAssertEqual(result.products.first?.workspaces.last?.progress, "")
    }

    func testRemovedAssociationTargetRefusesPartialImport() throws {
        var plan = ImportPlan()
        let app = ProjectCandidate(
            name: "Ghost", path: "/missing", kind: .repository, reason: "", workspaces: [Workspace(path: "/missing")])
        plan.reload(ScanResult(candidates: [app]), products: [], ignored: [])
        plan.items[0].action = .attach(UUID())
        XCTAssertThrowsError(try plan.applying(to: [], ignored: []))
    }
}
