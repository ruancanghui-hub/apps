import Foundation
import XCTest

@testable import AppShelf

final class GitResumeTests: XCTestCase {
    private func snapshot(_ records: [String]) -> GitSnapshot {
        let text = (["# branch.head main"] + records).joined(separator: "\0") + "\0"
        return GitReader.parseStatus(Data(text.utf8), root: "/test")
    }

    func testConflictAndSourceWinWithoutLosingTotalsOrFingerprint() {
        var records = (0..<25).map { "? file \($0).txt" }
        records += [
            "1 MM N... 100644 100644 100644 a b Src/新 页面.swift",
            "2 R. N... 100644 100644 100644 a b R100  new name.dart",
            "? old name.dart",
            "u UU N... 100644 100644 100644 100644 a b c 合并 说明.md",
        ]
        let state = snapshot(records)
        XCTAssertNil(state.error)
        XCTAssertEqual(state.changedPaths.count, 8)
        XCTAssertEqual(Array(state.changedPaths.prefix(3)), ["合并 说明.md", "Src/新 页面.swift", " new name.dart"])
        XCTAssertEqual(state.changedPaths.last, "file 4.txt")
        XCTAssertEqual(state.changes, 28)
        XCTAssertEqual(state.staged, 2)
        XCTAssertEqual(state.unstaged, 1)
        XCTAssertEqual(state.untracked, 25)
        XCTAssertEqual(state.conflicts, 1)
        records[24] = "? never shown.txt"
        let later = snapshot(records)
        XCTAssertEqual(state.changedPaths, later.changedPaths)
        XCTAssertNotEqual(state.fingerprint, later.fingerprint)
    }

    func testPrivateGeneratedInvalidAndDuplicatePathsAreNotDisplayed() {
        let paths = [
            ".env.local", "Sources/.git/config", "AuthKey_Sample.p8", "target/Key.PEM",
            "android/app/google-services.json", "ios/GoogleService-Info.plist", "ios/Pods/Tool.swift",
            "build/debug/", "data/model.g.dart", "src/\u{202e}foo.swift", "src/a\nb.swift", "file\tname",
            "file\u{2028}name", "/absolute/path", "src/../escaped", String(repeating: "x", count: 513),
            "directory/", "read me.md", "lib/main.dart", "lib/main.dart",
        ]
        let state = snapshot(paths.map { "? " + $0 })
        XCTAssertEqual(state.untracked, paths.count)
        XCTAssertEqual(state.changedPaths, ["lib/main.dart", "read me.md", "directory/"])
    }

    func testNestedProjectShowsOnlyItsOwnFilesWithWholeRepoCounts() {
        let data = Data("# branch.head main\0? App2/main.swift\0? App/Tests/一.swift\0? Other/a.md\0".utf8)
        let scoped = GitReader.parseStatus(data, root: "/repo", projectPrefix: "App/")
        XCTAssertEqual(scoped.changedPaths, ["App/Tests/一.swift"])
        XCTAssertEqual(scoped.changes, 3)
        XCTAssertEqual(scoped.fingerprint, GitReader.parseStatus(data, root: "/repo").fingerprint)
    }

    func testCommitSubjectIsSingleLineBoundedAndExcludesLikelyCredentials() {
        let subject = GitReader.parseCommit(Data("1710000000\0\t完成  图标\u{202e}\n  缓存  \r\n".utf8))
        XCTAssertEqual(subject.date, Date(timeIntervalSince1970: 1_710_000_000))
        XCTAssertEqual(subject.subject, "完成 图标 缓存")
        let long = GitReader.parseCommit(Data(("123\0" + String(repeating: "测", count: 600)).utf8))
        XCTAssertEqual(long.subject.count, 160)
        XCTAssertTrue(long.subject.hasSuffix("…"))
        let hidden = GitReader.parseCommit(Data("123\0api_key=sample".utf8))
        XCTAssertNotNil(hidden.date)
        XCTAssertTrue(hidden.subject.isEmpty)
        XCTAssertNil(GitReader.parseCommit(Data("bad timestamp".utf8)).date)
    }

    func testActualGitOutputAndReadOnlySnapshot() async throws {
        let fm = FileManager.default
        let repo = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: repo, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: repo) }
        _ = try await GitCommand.output(at: repo.path, ["init", "-b", "main"])
        let empty = await GitReader.snapshot(at: repo.path)
        XCTAssertTrue(empty.commitSubject.isEmpty)
        XCTAssertNil(empty.lastCommit)
        try Data("sample".utf8).write(to: repo.appendingPathComponent("旧 名.swift"))
        _ = try await GitCommand.output(at: repo.path, ["add", "旧 名.swift"])
        _ = try await GitCommand.output(
            at: repo.path,
            ["-c", "user.name=Test", "-c", "user.email=test@example.invalid", "commit", "-m", "更新 图标", "-m", "正文"])
        _ = try await GitCommand.output(at: repo.path, ["mv", "旧 名.swift", "新 名.swift"])
        try Data().write(to: repo.appendingPathComponent("笔记.md"))
        let index = repo.appendingPathComponent(".git/index")
        let before = try Data(contentsOf: index)
        let state = await GitReader.snapshot(at: repo.path)
        XCTAssertNil(state.error)
        XCTAssertEqual(state.commitSubject, "更新 图标")
        XCTAssertNotNil(state.lastCommit)
        XCTAssertEqual(state.changedPaths, ["新 名.swift", "笔记.md"])
        XCTAssertEqual(try Data(contentsOf: index), before)
    }
}
