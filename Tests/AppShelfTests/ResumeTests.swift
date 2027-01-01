import XCTest

@testable import AppShelf

final class ResumeTests: XCTestCase {
    private func project() throws -> Product {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? fm.removeItem(at: root) }
        let spaces = try ["第一版", "第二版"].map { name in
            let path = root.appendingPathComponent(name).path
            try fm.createDirectory(atPath: path, withIntermediateDirectories: true)
            return Workspace(path: path, label: name, identity: PathTools.identity(path))
        }
        return Product(name: "测试项目", workspaces: spaces, selectedWorkspaceID: spaces[0].id)
    }

    @MainActor
    private func store(_ app: Product) throws -> LibraryStore {
        let folder = URL(fileURLWithPath: app.workspaces[0].path).deletingLastPathComponent().appendingPathComponent(
            "store")
        try Database(folder: folder).write(Catalog(products: [app]))
        return LibraryStore(folder: folder)
    }

    func testFirstUseGivesReadOnlyTaskAndKeepsGitContentLocal() throws {
        let p = try project()
        let hints = ProjectHints(stack: "Flutter", documents: ["AGENTS.md"], checks: ["flutter test"])
        let git = GitSnapshot(
            branch: "main", head: "abcd", changes: 8, commitSubject: "LOCAL_SUBJECT", changedPaths: ["LOCAL_NAME"])
        let context = try ResumeContext(product: p, git: git, hints: hints)
        var draft = HandoffDraft(p.active)
        let message = context.message(product: p, draft: draft)
        for value in ["先只读", "未提交", "8 项改动", "Flutter", "AGENTS.md", "abcd", p.workspaces[0].path] {
            XCTAssertTrue(message.contains(value), value)
        }
        for value in ["LOCAL_NAME", "LOCAL_SUBJECT", "flutter test", p.workspaces[1].path] {
            XCTAssertFalse(message.contains(value), value)
        }
        XCTAssertNoThrow(try ToolInstallation.codexURL(path: p.workspaces[0].path, prompt: message))
        draft.progress = "已完成布局"
        draft.nextStep = "补齐键盘交互"
        draft.acceptance = "按回车打开"
        let task = context.message(product: p, draft: draft)
        for value in [draft.progress, draft.nextStep, draft.acceptance, "flutter test"] {
            XCTAssertTrue(task.contains(value))
        }
        XCTAssertFalse(task.contains(context.suggestion))
    }

    func testContextChangesAndFallbacks() throws {
        let p = try project()
        func read(_ git: GitSnapshot, _ hints: ProjectHints = .init()) throws -> ResumeContext {
            try ResumeContext(product: p, git: git, hints: hints)
        }
        let git = GitSnapshot(branch: "main", head: "abcd", fingerprint: "A")
        let first = try read(git)
        XCTAssertTrue(first.suggestion.contains("提交"))
        XCTAssertTrue(try read(GitSnapshot(conflicts: 1)).suggestion.contains("冲突"))
        XCTAssertTrue(try read(GitSnapshot(error: "未关联 Git")).suggestion.contains("工程入口"))
        XCTAssertThrowsError(try read(GitSnapshot(error: "Git 读取超时")))
        var newer = git
        newer.checkedAt = .distantFuture
        XCTAssertTrue(try first.matches(read(newer)))
        newer.fingerprint = "B"
        XCTAssertFalse(try first.matches(read(newer)))
        XCTAssertFalse(try first.matches(read(git, ProjectHints(documents: ["README.md"]))))
    }

    @MainActor func testSaveStaysInCurrentWorkspaceAndPersistsAfterReopening() async throws {
        let p = try project()
        let store = try store(p)
        let session = ResumeSession(store: store, product: p)
        await session.reload()
        XCTAssertNotNil(session.context, session.problem)
        session.draft.nextStep = "回到第一个任务"
        session.select(p.workspaces[1].id)
        XCTAssertEqual(session.product.active?.id, p.active?.id)
        await session.perform(.save)
        XCTAssertFalse(session.dirty)
        XCTAssertFalse(session.notice.isEmpty, session.problem)
        let folder = URL(fileURLWithPath: p.workspaces[0].path).deletingLastPathComponent().appendingPathComponent(
            "store")
        let reopened = LibraryStore(folder: folder)
        XCTAssertEqual(reopened.products.first?.active?.nextStep, "回到第一个任务")
        session.select(p.workspaces[1].id)
        XCTAssertEqual(session.product.active?.id, p.workspaces[1].id)
        XCTAssertTrue(session.draft.notes.isEmpty)
        XCTAssertNil(session.context)
        let query = LibraryQuery(text: "第一个任务")
        let result = try XCTUnwrap(store.index.select(query, [:]).first)
        XCTAssertEqual(query.alternatives(result, [:]).first?.id, p.active?.id)
    }

    @MainActor func testDraftSurvivesClosingButCannotOverwriteAnotherWindowsSave() async throws {
        let p = try project()
        let store = try store(p)
        let editor = ResumeSession(store: store, product: p)
        await editor.reload()
        editor.draft.nextStep = "未保存"
        editor.suspend()
        let restored = ResumeSession(store: store, product: p)
        XCTAssertEqual(restored.draft.nextStep, "未保存")
        XCTAssertEqual(store.products[0], p)
        await restored.reload()
        XCTAssertTrue(store.update(p.id) { $0.workspaces[0].nextStep = "另一窗口的新进度" })
        await restored.perform(.save)
        XCTAssertFalse(restored.problem.isEmpty)
        XCTAssertEqual(store.products[0].active?.nextStep, "另一窗口的新进度")
        XCTAssertEqual(ResumeSession(store: store, product: store.products[0]).draft.nextStep, "另一窗口的新进度")
    }

    @MainActor func testBranchSwitchRequiresReviewEvenForFirstDraft() async throws {
        let p = try project()
        let path = p.workspaces[0].path
        _ = try await GitCommand.output(at: path, ["init", "-b", "main"])
        let store = try store(p)
        let session = ResumeSession(store: store, product: p)
        await session.reload()
        XCTAssertEqual(session.context?.git.branch, "main")
        session.draft.nextStep = "核对分支"
        _ = try await GitCommand.output(at: path, ["symbolic-ref", "HEAD", "refs/heads/other"])
        await session.perform(.save)
        XCTAssertNil(store.products[0].active?.savedAt)
        XCTAssertTrue(session.stale)
        XCTAssertTrue(session.reviewFrom.contains("main"))
        session.suspend()
        let restored = ResumeSession(store: store, product: p)
        await restored.reload()
        XCTAssertTrue(restored.stale)
        await restored.perform(.save)
        XCTAssertEqual(store.products[0].active?.savedBranch, "other")
        XCTAssertFalse(restored.stale)
    }

    func testModifiedScopeOffersOnlyWorkspacesWithChanges() throws {
        var app = try project()
        let query = LibraryQuery(scope: .modified)
        let second = app.workspaces[1]
        let snapshots = [second.id: GitSnapshot(changes: 1)]
        XCTAssertEqual(query.alternatives(app, snapshots), [second])
        app.selectedWorkspaceID = second.id
        XCTAssertTrue(query.alternatives(app, snapshots).isEmpty)
    }
}
