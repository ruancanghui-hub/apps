import Foundation
import XCTest

@testable import AppShelf

final class GitQuickCommitTests: XCTestCase {
    private var root: URL!
    private var work: Workspace {
        Workspace(path: root.path, root: root.path, identity: PathTools.identity(root.path))
    }

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("提交 测试 \(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        try await git("init", "-b", "main")
        try await git("config", "user.name", "Test")
        try await git("config", "user.email", "test@example.invalid")
        try await git("config", "commit.gpgSign", "false")
        try await git("config", "core.hooksPath", ".git/hooks")
        try await git("config", "core.excludesFile", "/dev/null")
    }

    override func tearDownWithError() throws {
        if let root { try FileManager.default.removeItem(at: root) }
    }

    @discardableResult
    private func git(_ arguments: String...) async throws -> String {
        String(decoding: try await GitCommand.output(at: root.path, arguments), as: UTF8.self).trimmed
    }

    private func write(_ path: String, _ text: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func preview(includeUntracked: Bool = false) async throws -> GitQuickCommit.Plan {
        let snapshot = await GitReader.snapshot(for: work.location)
        return try await GitQuickCommit.prepare(
            for: work.location, expected: snapshot, includeUntracked: includeUntracked)
    }

    private func initial() async throws {
        try write("App.swift", "base")
        try write("Other.swift", "other")
        try await git("add", ".")
        try await git("commit", "-m", "initial")
    }

    @MainActor private func library(for product: Product) throws -> LibraryStore {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        try Database(folder: folder).write(Catalog(products: [product]))
        return LibraryStore(folder: folder)
    }

    @MainActor func testCommitRefreshesCardFilterAndResumeWithoutLosingDraft() async throws {
        try await initial()
        try write("App.swift", "staged")
        try await git("add", "App.swift")
        try write("App.swift", "unstaged")
        let space = work
        let app = Product(name: "应用架", workspaces: [space])
        let store = try library(for: app)
        let session = ResumeSession(store: store, product: app)
        await session.reload()
        session.draft.nextStep = "保留草稿"
        let snapshot = try XCTUnwrap(session.context?.git)
        let request = try XCTUnwrap(QuickCommitRequest(product: app, git: snapshot))
        let plan = try await request.prepare(in: store, includeUntracked: false)
        let notice = try await request.commit(plan, message: "新提交", in: store)
        session.applyGitUpdate(notice: notice)
        session.applyGitUpdate()
        XCTAssertTrue(session.notice.contains("还有 1 项改动"))
        XCTAssertEqual(session.context?.git.head, store.cardGit(space.id)?.head)
        XCTAssertEqual(session.context?.git.commitSubject, "新提交")
        XCTAssertEqual(session.context?.git.staged, 0)
        XCTAssertEqual(session.context?.git.unstaged, 1)
        XCTAssertEqual(session.draft.nextStep, "保留草稿")
        XCTAssertTrue(session.stale)

        let next = try await request.prepare(in: store, includeUntracked: false)
        let result = try await request.commit(next, message: "完成", in: store)
        XCTAssertTrue(result.contains("工作区干净"))
        XCTAssertEqual(store.cardGit(space.id)?.changes, 0)
        XCTAssertTrue(store.index.select(LibraryQuery(scope: .modified), store.queryGit).isEmpty)
    }

    @MainActor func testSheetRefusesAnotherWindowsWorkspaceSelectionAndBranchSwitch() async throws {
        try await initial()
        try write("App.swift", "changed")
        let space = work
        let second = Workspace(path: root.path)
        let app = Product(name: "测试", workspaces: [space, second], selectedWorkspaceID: space.id)
        let store = try library(for: app)
        let snapshot = await store.refresh(space)
        let request = try XCTUnwrap(QuickCommitRequest(product: app, git: snapshot))
        let plan = try await request.prepare(in: store, includeUntracked: false)
        XCTAssertTrue(store.update(app.id) { $0.selectedWorkspaceID = second.id })
        do {
            _ = try await request.commit(plan, message: "禁止错投", in: store)
            XCTFail("A different workspace is now active")
        } catch HandoffError.changed {}
        XCTAssertTrue(store.update(app.id) { $0.selectedWorkspaceID = space.id })
        try await git("switch", "-c", "feature/other")
        try await assertBlocked(.changed) { _ = try await request.prepare(in: store, includeUntracked: false) }
        XCTAssertEqual(store.workspaceGit(space.id)?.branch, "feature/other")
        XCTAssertEqual(store.branchReference(space.id)?.branch, "main")
        XCTAssertEqual(store.workspaceGit(space.id)?.head, snapshot.head)
    }

    func testPrivateTmpSpellingSurvivesStatusAndCommitPreview() async throws {
        let repo = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: repo) }
        _ = try await GitCommand.output(at: repo.path, ["init", "-b", "main"])
        try Data("initial".utf8).write(to: repo.appendingPathComponent("App.swift"))
        let space = Workspace(path: repo.path, root: repo.path, identity: PathTools.identity(repo.path))
        let snapshot = await GitReader.snapshot(for: space.location)
        XCTAssertEqual(snapshot.root, space.root)
        let plan = try await GitQuickCommit.prepare(for: space.location, expected: snapshot)
        XCTAssertEqual(plan.paths, ["App.swift"])
    }

    private func assertBlocked(
        _ expected: GitQuickCommit.Failure, _ operation: () async throws -> Void,
        file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        do {
            try await operation()
            XCTFail("Expected \(expected)", file: file, line: line)
        } catch let error as GitQuickCommit.Failure {
            XCTAssertEqual(error, expected, file: file, line: line)
        }
    }

    func testUnbornCommitShowsEveryPathAndHandlesLiteralPathspecs() async throws {
        for i in 0..<12 { try write("Src/文件 \(i)", "text") }
        try write(":(glob)*", "literal")
        try write("--help", "literal")
        try write(".gitignore", "ignored\n")
        try write("ignored", "unlisted")
        let plan = try await preview()
        XCTAssertEqual(plan.scope, .untracked)
        XCTAssertTrue(plan.head.isEmpty)
        XCTAssertEqual(plan.branch, "main")
        XCTAssertEqual(plan.paths.count, 15)
        XCTAssertFalse(plan.paths.contains("ignored"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(".git/index").path))
        try await GitQuickCommit.commit(plan, message: "首次提交")
        let updated = await GitReader.snapshot(for: work.location)
        XCTAssertEqual(updated.changes, 0)
        XCTAssertEqual(updated.commitSubject, "首次提交")
        let paths = try await git("ls-tree", "--name-only", "-r", "-z", "HEAD")
        XCTAssertEqual(paths.split(separator: "\0").map(String.init), plan.paths)
    }

    func testStagedTakesPriorityAndPreservesUnstagedHunks() async throws {
        try await initial()
        try write("App.swift", "staged")
        try await git("add", "App.swift")
        try write("App.swift", "later")
        try write("Other.swift", "unrelated")
        try write(".env.local", "private")
        let plan = try await preview(includeUntracked: true)
        XCTAssertEqual(plan.scope, .staged)
        XCTAssertEqual(plan.paths, ["App.swift"])
        try await GitQuickCommit.commit(plan, message: "仅暂存版本")
        let contents = try await git("show", "HEAD:App.swift")
        XCTAssertEqual(contents, "staged")
        let updated = await GitReader.snapshot(for: work.location)
        XCTAssertEqual(updated.staged, 0)
        XCTAssertEqual(updated.unstaged, 2)
        XCTAssertEqual(updated.untracked, 1)
    }

    func testTrackedChangesIncludeDeletionAndLeaveUntrackedFilesAlone() async throws {
        try await initial()
        try write("App.swift", "new")
        try FileManager.default.removeItem(at: root.appendingPathComponent("Other.swift"))
        try write("New.swift", "untracked")
        let plan = try await preview()
        XCTAssertEqual(plan.scope, .tracked)
        XCTAssertEqual(plan.paths, ["App.swift", "Other.swift"])
        let withNew = try await preview(includeUntracked: true)
        XCTAssertEqual(withNew.scope, .all)
        XCTAssertEqual(withNew.paths.sorted(), ["App.swift", "New.swift", "Other.swift"])
        try await GitQuickCommit.commit(plan, message: "修改和删除")
        let changed = try await git("status", "--porcelain")
        XCTAssertEqual(changed, "?? New.swift")
        let remaining = try await preview()
        XCTAssertEqual(remaining.scope, .untracked)
        try await GitQuickCommit.commit(remaining, message: "新增")
        let clean = await GitReader.snapshot(for: work.location)
        XCTAssertEqual(clean.changes, 0)
        try await assertBlocked(.empty) { _ = try await self.preview() }
    }

    func testExplicitlyIncludingUntrackedFilesAndWorkingInLinkedWorktree() async throws {
        try await initial()
        let main = root!
        let linked = main.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        try await git("worktree", "add", "-b", "feature/one", linked.path)
        root = linked
        defer {
            root = main
            try? FileManager.default.removeItem(at: linked)
        }
        try write("App.swift", "new")
        try write("New.swift", "untracked")
        let plan = try await preview(includeUntracked: true)
        XCTAssertEqual(plan.scope, .all)
        XCTAssertEqual(plan.branch, "feature/one")
        try await GitQuickCommit.commit(plan, message: "工作树")
        let updated = await GitReader.snapshot(for: work.location)
        XCTAssertEqual(updated.changes, 0)
        XCTAssertEqual(updated.commitSubject, "工作树")
        let original = await GitReader.snapshot(at: main.path)
        XCTAssertEqual(original.commitSubject, "initial")
    }

    func testRejectsStaleChangesOnSamePathsAndBranchSwitchToSameRevision() async throws {
        try await initial()
        try write("App.swift", "first")
        let plan = try await preview()
        try write("App.swift", "other")
        try await assertBlocked(.changed) { try await GitQuickCommit.commit(plan, message: "过期") }
        try write("App.swift", "first")
        try await git("switch", "-c", "another")
        try await assertBlocked(.changed) { try await GitQuickCommit.commit(plan, message: "切分支") }
        let current = await GitReader.snapshot(for: work.location)
        XCTAssertEqual(current.head, plan.head)
        XCTAssertEqual(current.unstaged, 1)
        try await git("add", "App.swift")
        let staged = try await preview()
        try write("App.swift", "replacement")
        try await git("add", "App.swift")
        try await assertBlocked(.changed) { try await GitQuickCommit.commit(staged, message: "暂存变化") }
    }

    func testIntentToAddIncludesContentsAndPreservesOtherUntrackedFiles() async throws {
        try await initial()
        try write("Intent.swift", "new contents")
        try write("Untracked.swift", "other")
        try await git("add", "-N", "Intent.swift")
        let plan = try await preview()
        XCTAssertEqual(plan.scope, .tracked)
        XCTAssertEqual(plan.paths, ["Intent.swift"])
        try await GitQuickCommit.commit(plan, message: "新增文件")
        let contents = try await git("show", "HEAD:Intent.swift")
        XCTAssertEqual(contents, "new contents")
        let updated = await GitReader.snapshot(for: work.location)
        XCTAssertEqual(updated.untracked, 1)
        XCTAssertEqual(updated.staged, 0)
    }

    func testRejectsNewChildInsidePreviouslyVisibleUntrackedDirectory() async throws {
        try write("Src/one", "one")
        let plan = try await preview()
        try write("Src/two", "two")
        try await assertBlocked(.changed) { try await GitQuickCommit.commit(plan, message: "目录变化") }
        let current = await GitReader.snapshot(for: work.location)
        XCTAssertTrue(current.head.isEmpty)
        XCTAssertEqual(current.staged, 0)
    }

    func testRejectsSensitivePathsDetachedHeadAndInProgressOperations() async throws {
        try await initial()
        try write(".env.local", "private")
        try await assertBlocked(.sensitive) { _ = try await self.preview() }
        try await git("switch", "--detach")
        try await assertBlocked(.detached) { _ = try await self.preview() }
        try await git("switch", "main")
        let revision = try await git("rev-parse", "HEAD")
        try write(".git/MERGE_HEAD", revision + "\n")
        try await assertBlocked(.busy) { _ = try await self.preview() }
    }

    func testFailedHookAndExistingLockLeaveOriginalIndexUntouched() async throws {
        try await initial()
        try write("App.swift", "changed")
        try write(".git/hooks/pre-commit", "#!/bin/sh\nexit 1\n")
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: root.appendingPathComponent(".git/hooks/pre-commit").path)
        let plan = try await preview()
        let index = root.appendingPathComponent(".git/index")
        let before = try Data(contentsOf: index)
        let lock = root.appendingPathComponent(".git/index.lock")
        try write(".git/index.lock", "locked")
        try await assertBlocked(.busy) { try await GitQuickCommit.commit(plan, message: "锁") }
        XCTAssertEqual(try Data(contentsOf: lock), Data("locked".utf8))
        try FileManager.default.removeItem(at: lock)
        try await assertBlocked(.message) { try await GitQuickCommit.commit(plan, message: "   ") }
        try await assertBlocked(.failed) { try await GitQuickCommit.commit(plan, message: "失败") }
        XCTAssertEqual(try Data(contentsOf: index), before)
        XCTAssertFalse(FileManager.default.fileExists(atPath: lock.path))
        let current = await GitReader.snapshot(for: work.location)
        XCTAssertEqual(current.head, plan.head)
        XCTAssertEqual(current.unstaged, 1)
        XCTAssertEqual(current.staged, 0)
    }
}
