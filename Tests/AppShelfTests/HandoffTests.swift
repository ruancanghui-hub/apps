import AppKit
import XCTest

@testable import AppShelf

final class HandoffTests: XCTestCase {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("中文 工程+&" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func product(in directory: URL) -> Product {
        let space = Workspace(path: directory.path, identity: PathTools.identity(directory.path))
        return Product(name: "应用甲", workspaces: [space], selectedWorkspaceID: space.id)
    }

    @MainActor private func store(containing product: Product) throws -> LibraryStore {
        let folder = try directory()
        try Database(folder: folder).write(Catalog(products: [product]))
        return LibraryStore(folder: folder)
    }

    @MainActor private func canOpen(
        _ app: Product, in store: LibraryStore, confirm: @escaping (String) async throws -> Bool
    ) async throws -> Bool {
        try await ToolLauncher.confirmBranch(
            store: store, product: app, tool: .codex, target: HandoffTarget(app), confirm: confirm)
    }

    @MainActor
    func testDirectOpenReadsBranchEvenWhenOpeningTheProjectDirectory() async throws {
        let dir = try directory()
        _ = try await GitCommand.output(at: dir.path, ["init", "-b", "main"])
        let app = product(in: dir)
        let store = try store(containing: app)
        let space = try XCTUnwrap(app.active)
        await store.refresh(space)
        XCTAssertEqual(store.workspaceGit(space.id)?.branch, "main")

        _ = try await GitCommand.output(at: dir.path, ["symbolic-ref", "HEAD", "refs/heads/feature/login"])
        let canceled = try await canOpen(app, in: store) { message in
            XCTAssertTrue(message.contains("main"))
            XCTAssertTrue(message.contains("feature/login"))
            XCTAssertTrue(message.contains(dir.path))
            return false
        }
        XCTAssertFalse(canceled)
        XCTAssertEqual(store.workspaceGit(space.id)?.branch, "feature/login")
        var prompted = false
        let reviewed = try await canOpen(app, in: store) { message in
            prompted = true
            XCTAssertTrue(message.contains("main"))
            return true
        }
        XCTAssertTrue(reviewed)
        XCTAssertTrue(prompted)
        store.acknowledgeBranch(space.id)
        let accepted = try await canOpen(app, in: store) { _ in
            XCTFail("显示的分支与实际分支一致，应直接打开")
            return false
        }
        XCTAssertTrue(accepted)

        // A second checkout may return to the acknowledged branch while the card still shows a different one.
        _ = try await GitCommand.output(at: dir.path, ["symbolic-ref", "HEAD", "refs/heads/main"])
        await store.refresh(space)
        _ = try await GitCommand.output(at: dir.path, ["symbolic-ref", "HEAD", "refs/heads/feature/login"])
        let returned = try await canOpen(app, in: store) { message in
            XCTAssertTrue(message.contains("main"))
            return false
        }
        XCTAssertFalse(returned)
    }

    @MainActor
    func testDirectOpenRechecksDifferentSavedBranchAfterConfirmation() async throws {
        let dir = try directory()
        _ = try await GitCommand.output(at: dir.path, ["init", "-b", "develop"])
        var app = product(in: dir)
        app.workspaces[0].savedBranch = "release"
        app.workspaces[0].savedAt = .now
        let store = try store(containing: app)
        let accepted = try await canOpen(app, in: store) { message in
            XCTAssertTrue(message.contains("release"))
            XCTAssertTrue(message.contains("develop"))
            return true
        }
        XCTAssertTrue(accepted)
        var confirmations = 0
        do {
            _ = try await canOpen(app, in: store) { _ in
                confirmations += 1
                _ = try await GitCommand.output(at: dir.path, ["symbolic-ref", "HEAD", "refs/heads/other"])
                return true
            }
            XCTFail("确认期间切换了分支")
        } catch HandoffError.git {
            XCTAssertEqual(confirmations, 1)
            XCTAssertEqual(store.workspaceGit(app.workspaces[0].id)?.branch, "other")
        }
    }

    @MainActor
    func testDirectOpenRequiresConfirmationOnDetachedHead() async throws {
        let dir = try directory()
        _ = try await GitCommand.output(at: dir.path, ["init", "-b", "main"])
        _ = try await GitCommand.output(
            at: dir.path,
            ["-c", "user.name=Test", "-c", "user.email=test@example.invalid", "commit", "--allow-empty", "-m", "test"])
        _ = try await GitCommand.output(at: dir.path, ["checkout", "--detach"])
        let app = product(in: dir)
        let store = try store(containing: app)
        let canceled = try await canOpen(app, in: store) { message in
            XCTAssertTrue(message.contains("分离 HEAD"))
            return false
        }
        XCTAssertFalse(canceled)
    }

    @MainActor
    func testDirectOpenAllowsNonGitProjectsButRejectsMissingRepositories() async throws {
        let dir = try directory()
        var app = product(in: dir)
        let plain = try store(containing: app)
        let accepted = try await canOpen(app, in: plain) { _ in
            XCTFail("普通工程无需核对分支")
            return false
        }
        XCTAssertTrue(accepted)
        app.workspaces[0].root = dir.path
        let linked = try store(containing: app)
        do {
            _ = try await canOpen(app, in: linked) { _ in
                XCTFail("无法验证已关联的仓库时应停止打开")
                return true
            }
            XCTFail("仓库缺失时应停止打开")
        } catch HandoffError.git(let reason) {
            XCTAssertEqual(reason, "未关联 Git")
        }
    }

    func testCodexUsesAbsolutePathAndRoundTripsReservedCharacters() throws {
        let path = "/tmp/用户 #42/项目+100%&'=?"
        let task = "核对 C++ 和 #3\n保留 A&B?x=1 + % / 引号 \"'。"
        let url = try ToolInstallation.codexURL(path: path, prompt: task)
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.scheme, "codex")
        XCTAssertEqual(components.host, "new")
        XCTAssertEqual(components.queryItems, [.init(name: "path", value: path), .init(name: "prompt", value: task)])
        XCTAssertFalse(url.absoluteString.contains("+"))
        XCTAssertNil(components.fragment)
    }

    func testDirectoryOnlyRequestIncludesNoPromptOrSendFlag() throws {
        let url = try ToolInstallation.codexURL(path: "/tmp/work space", prompt: nil)
        XCTAssertEqual(
            URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
            [URLQueryItem(name: "path", value: "/tmp/work space")])
        for invalid in ["", "relative", "/tmp/a\0b"] {
            XCTAssertThrowsError(try ToolInstallation.codexURL(path: invalid, prompt: nil))
        }
    }

    @MainActor
    func testCursorReceivesANewWindowAndOneLiteralDirectoryArgument() async throws {
        let root = try directory()
        let mock = ToolInstallation(tool: .cursor, app: root.appendingPathComponent("Mock.app"), version: "test")
        let script = mock.cursorCLI
        try FileManager.default.createDirectory(
            at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
        let cli = #"""
            #!/bin/sh
            printf '%s\n' "$@" > "$0.arguments"
            """#
        try cli.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        let directory = root.appendingPathComponent("分支 & + ' $HOME").path
        try await mock.launch(path: directory, prompt: "不可传给 Cursor 命令行")
        let arguments = try String(contentsOf: script.appendingPathExtension("arguments"), encoding: .utf8)
        XCTAssertEqual(arguments, "--new-window\n\(directory)\n")
    }

    func testLongAndSensitiveTaskCannotBePrefilled() {
        for prompt in [
            "password = example", "API_KEY: example", "密码：示例", "https://demo:demo@example.org",
            "Bearer example", "-----BEGIN PRIVATE KEY-----", String(repeating: "长", count: 750),
        ] {
            XCTAssertThrowsError(try ToolInstallation.codexURL(path: "/tmp/project", prompt: prompt))
        }
        XCTAssertNoThrow(try ToolInstallation.codexURL(path: "/tmp/project", prompt: "修复密码重置页面"))
    }

    @MainActor
    func testMissingApplicationOverrideDoesNotUseAnInstalledTool() async throws {
        let missing = try directory().appendingPathComponent("missing.app")
        XCTAssertNil(ToolInstallation.locate(.codex, override: missing.path))
        XCTAssertNil(ToolInstallation.locate(.cursor, override: missing.path))
        XCTAssertNotEqual(DevTool.codex.locationKey, DevTool.cursor.locationKey)
    }

    @MainActor
    func testClipboardContainsOnlyReviewedText() async throws {
        let clipboard = NSPasteboard.withUniqueName()
        defer { clipboard.releaseGlobally() }
        let text = "本地任务 % + & # \n 请保留改动"
        try ToolLauncher.copy(text, to: clipboard)
        XCTAssertEqual(clipboard.string(forType: .string), text)
    }

    func testWorkspaceProgressIsIndependentAndStaleAfterNewCommitOrBranch() throws {
        var p = product(in: try directory())
        p.workspaces.append(Workspace(path: "/second", nextStep: "另一个任务"))
        let git = GitSnapshot(branch: "main", head: "abcd")
        var draft = HandoffDraft(p.active)
        draft.nextStep = "分支任务"
        draft.acceptance = "验证恢复"
        draft.save(in: &p.workspaces[0], snapshot: git)
        let first = try XCTUnwrap(p.active)
        XCTAssertEqual(first.savedHead, "abcd")
        XCTAssertEqual(first.savedBranch, "main")
        XCTAssertNotNil(first.savedAt)
        XCTAssertFalse(HandoffDraft.isOutdated(first, snapshot: git))
        for other in [GitSnapshot(branch: "main", head: "abce"), GitSnapshot(branch: "dev", head: "abcd")] {
            XCTAssertTrue(HandoffDraft.isOutdated(first, snapshot: other))
            XCTAssertThrowsError(try HandoffPreview(product: p, tool: .codex, draft: draft, git: other))
        }
        p.selectedWorkspaceID = p.workspaces[1].id
        XCTAssertEqual(HandoffDraft(p.active).nextStep, "另一个任务")
    }

    func testPreviewDetectsChangedFilesWhenTotalsAreIdentical() throws {
        let p = product(in: try directory())
        let git = GitSnapshot(branch: "main", head: "xyz", conflicts: 1, changes: 3, fingerprint: "a")
        let draft = HandoffDraft(p.active)
        let first = try HandoffPreview(product: p, tool: .cursor, draft: draft, git: git)
        XCTAssertTrue(first.text.contains("含 1 项冲突"))
        var later = git
        later.checkedAt = Date.distantFuture
        XCTAssertTrue(first.matches(try HandoffPreview(product: p, tool: .cursor, draft: draft, git: later)))
        later.fingerprint = "b"
        XCTAssertFalse(first.matches(try HandoffPreview(product: p, tool: .cursor, draft: draft, git: later)))
        XCTAssertFalse(first.matches(try HandoffPreview(product: p, tool: .codex, draft: draft, git: git)))
        var changed = p
        draft.save(in: &changed.workspaces[0], snapshot: git)
        XCTAssertFalse(first.matches(try HandoffPreview(product: changed, tool: .cursor, draft: draft, git: git)))
    }

    func testRejectsReplacedDirectoryAndWrongRoot() throws {
        let dir = try directory()
        let project = dir.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: false)
        var p = product(in: project)
        p.workspaces[0].openRoot = true
        p.workspaces[0].root = dir.path
        let target = try HandoffTarget(p)
        XCTAssertEqual(target.path, dir.path)
        XCTAssertNoThrow(try target.verifyRoot(.init(root: dir.path)))
        XCTAssertThrowsError(try target.verifyRoot(.init(root: project.path)))
        p.workspaces[0].root = try directory().path
        XCTAssertThrowsError(try HandoffTarget(p))
        p.workspaces[0].openRoot = false
        try FileManager.default.moveItem(at: project, to: dir.appendingPathComponent("old"))
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: false)
        XCTAssertThrowsError(try HandoffTarget(p))
    }

    func testOnlySelectedRegularDocumentPathsAppearInPreview() throws {
        let dir = try directory()
        let file = dir.appendingPathComponent("README.md")
        try "EXAMPLE_CONTENT".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(
            at: dir.appendingPathComponent("AGENTS.md"), withDestinationURL: file)
        XCTAssertEqual(HandoffDraft.availableDocuments(at: dir.path), ["README.md"])
        let p = product(in: dir)
        var draft = HandoffDraft(p.active)
        draft.documents = ["README.md"]
        let review = try HandoffPreview(product: p, tool: .codex, draft: draft, git: .init(error: "未关联 Git"))
        XCTAssertTrue(review.text.contains("README.md"))
        XCTAssertFalse(review.text.contains("EXAMPLE_CONTENT"))
        XCTAssertTrue(review.text.contains("未关联 Git"))
        draft.documents = ["../outside.md"]
        XCTAssertThrowsError(try HandoffPreview(product: p, tool: .codex, draft: draft, git: .init()))
        draft.documents = []
        XCTAssertThrowsError(try HandoffPreview(product: p, tool: .codex, draft: draft, git: .init(error: "Git 读取超时")))
    }
}
