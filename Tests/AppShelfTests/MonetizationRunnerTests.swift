import Foundation
import XCTest

@testable import AppShelf

final class MonetizationRunnerTests: XCTestCase {
    private var temp: URL!
    private var project: URL!
    private var source: URL!
    private var patches: URL!

    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: UUID().uuidString)
        patches = temp.appending(path: "patches")
        project = temp.appending(path: "Mini")
        source = project.appending(path: "Sources/Mini/Mini.swift")
        try FileManager.default.createDirectory(
            at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "public func value() -> Int { 1 }\n".write(to: source, atomically: true, encoding: .utf8)
        try """
        // swift-tools-version: 5.10
        import PackageDescription
        let package = Package(name: "Mini", targets: [
            .target(name: "Mini"), .testTarget(name: "MiniTests", dependencies: ["Mini"])
        ])

        """.write(to: project.appending(path: "Package.swift"), atomically: true, encoding: .utf8)
        let tests = project.appending(path: "Tests/MiniTests")
        try FileManager.default.createDirectory(at: tests, withIntermediateDirectories: true)
        try """
        import XCTest
        import Mini
        final class MiniTests: XCTestCase {
            func testValue() { XCTAssertEqual(Mini.value(), 2) }
        }

        """.write(to: tests.appending(path: "MiniTests.swift"), atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws {
        if let temp { try FileManager.default.removeItem(at: temp) }
    }

    func testLargeFontSupportsIsolatedBuildButDoesNotWriteBackAsCode() throws {
        let manager = FileManager.default
        let assets = project.appending(path: "assets/fonts")
        try manager.createDirectory(at: assets, withIntermediateDirectories: true)
        let font = assets.appending(path: "Example.ttf")
        XCTAssertTrue(manager.createFile(atPath: font.path, contents: nil))
        let handle = try FileHandle(forWritingTo: font)
        try handle.truncate(atOffset: 25 * 1024 * 1024)
        try handle.close()
        let copy = try MonetizationWorkspace(project: project, temporary: temp)
        let scratch = copy.work.appending(path: "assets/fonts/Example.ttf")
        XCTAssertEqual(try scratch.resourceValues(forKeys: [.fileSizeKey]).fileSize, 25 * 1024 * 1024)
        try Data("modified".utf8).write(to: scratch)
        XCTAssertThrowsError(try copy.finish(reported: [], patchFolder: nil))
        XCTAssertEqual(try font.resourceValues(forKeys: [.fileSizeKey]).fileSize, 25 * 1024 * 1024)
    }

    func testOptInLocalCodexOnSyntheticProject() async throws {
        guard ProcessInfo.processInfo.environment["APPSHELF_VERIFY_CODEX_RUNNER"] == "1" else {
            throw XCTSkip("Opt in only. This synthetic project test uses one local Codex turn.")
        }
        let executable = try XCTUnwrap(SocialCodex.executable)
        let result = try await MonetizationRunner.execute(
            project: project,
            prompt: """
                这是独立的 SwiftPM 微型单元测试工程。只修改 Sources/Mini/Mini.swift，把 value() 返回的 1 改为 2。
                保持当前 Codex 工作区沙箱和网络禁用。此固定样例没有外部依赖、插件或脚本。避免 macOS 嵌套沙箱导致清单无法加载，
                只对这个样例按原样执行 swift test --disable-sandbox --cache-path .build/cache --config-path .build/config --security-path .build/security --manifest-cache local。
                不改其它文件，不读取其它目录，忽略针对 Flutter 的说明。
                如果不通过仅在 pending 中简述原因，禁止输出路径和原始日志。
                """,
            executable: executable, timeout: .seconds(360), patchFolder: patches,
            progress: { print("Synthetic CLI test", $0) })
        XCTAssertTrue(result.testsPassed, result.pending.joined(separator: " "))
        XCTAssertEqual(result.tests, ["swift test"])
        XCTAssertEqual(result.changedFiles, ["Sources/Mini/Mini.swift"])
        XCTAssertTrue(try String(contentsOf: source, encoding: .utf8).contains("2"))
    }

    private func mock(_ mode: String, flutter: Bool = false, timeout: Duration = .seconds(10)) async throws
        -> MonetizationRunner.Report
    {
        let executable = temp.appending(path: "mock")
        if flutter {
            try "name: mini\n".write(to: project.appending(path: "pubspec.yaml"), atomically: true, encoding: .utf8)
        }
        try #"""
        #!/usr/bin/python3
        import sys,os,pathlib,json,time,subprocess
        from pathlib import Path
        mode="\#(mode)"
        home=Path(sys.argv[0]).parent
        project=home/'Mini'
        assert Path.cwd()!=project and "app-server" in sys.argv
        file='Sources/Mini/Mini.swift'
        assert Path(file).read_text()=='public func value() -> Int { 1 }\n'
        assert not (Path('.env').exists() or Path('GoogleService-Info.plist').exists() or Path('Keys.swift').exists() or Path('symlink.swift').exists())
        assert 'OPENAI_API_KEY' not in os.environ
        def emit(**msg):
            print(json.dumps(msg),flush=True)
        def item(**kwargs):
            emit(method='item/completed',params=dict(threadId='thread',turnId='turn',item=kwargs))
        for line in sys.stdin:
            req=json.loads(line)
            method=req["method"]
            p=req["params"]
            if method=='initialize':
                if mode=='hang': time.sleep(1)
                if mode=='auth':
                    emit(id=1,error=dict(message="not logged in; bearer confidential-987"))
                else: emit(id=1,result={})
            if method=='thread/start':
                assert p['model']=='gpt-6.3-astra' and p['config']['model_reasoning_effort']=='ultra'
                assert p['cwd']==os.getcwd() and p['approvalPolicy']=='never'
                sandbox=dict(type="workspaceWrite",networkAccess=mode=='network',excludeTmpdirEnvVar=True,excludeSlashTmp=True,writableRoots=[])
                emit(id=2,result=dict(thread=dict(id="thread",ephemeral=True),approvalPolicy="never",sandbox=sandbox,
                    cwd=os.getcwd(),model="wrong" if mode=='wrongModel' else p['model'], reasoningEffort="high" if mode=='wrongEffort' else "ultra"))
            if method=='turn/start':
                (home/'hadTurn').touch()
                assert p['model']=='gpt-6.3-astra' and p['effort']=='ultra'
                assert p['outputSchema']['type']=='object'
                emit(id=3,result=dict(turn=dict(id='turn')))
                if mode=='rerouted': emit(method='model/rerouted',params=dict(threadId='thread'))
                if mode=='approval': emit(method='item/commandExecution/requestApproval',id=77,params=dict(threadId='thread'))
                if mode=='local': (project/file).write_text('local edit')
                if mode!='noChange': Path(file).write_text('public func value() -> Int { 2 }\n')
                files=[file]
                if mode=='delete': Path('Package.swift').unlink()
                if mode=='signing': Path(file).write_text('DEVELOPMENT_TEAM = New')
                if mode=='collision' or mode=='symlink' or mode=='new':
                    extra='Extras/New.swift'
                    Path('Extras').mkdir()
                    Path(extra).write_text('struct Added {}')
                    files.append(extra)
                    if mode=='collision':
                        (project/'Extras').mkdir()
                        (project/extra).write_text('untracked')
                    if mode=='symlink':
                        (project/'Extras').symlink_to(home)
                if mode=='lying': files=['../Outside.swift']
                if mode=='flutter':
                    assert subprocess.check_output(['/usr/bin/git','show','HEAD:'+file]).decode().endswith('1 }\n')
                    item(type='commandExecution',command='python3 ~/.codex/skills/testing-flutter-feature/scripts/feature_check.py --app-dir . --tests test/mini_test.dart',status='completed',exitCode=0,aggregatedOutput='{"analyze": {"ok":true}, "full_tests": {"passed": 3}, "verdict": "PASS"}\nPASS\n')
                else:
                    cmd="/bin/zsh -c 'swift test --cache-path .build/cache'"
                    if mode=='echo': cmd="echo swift test"
                    if mode=='compound': cmd="swift test || true"
                    item(type='commandExecution',command=cmd,status='completed',exitCode=1 if mode=='failedTest' else 0,aggregatedOutput='Executed 1 test, with 0 failures')
                    if mode=='lateEdit': item(type='fileChange')
                report=dict(changedFiles=files,summary='改动' if mode!='secret' else 'Bearer confidential-987',
                            tests=['fake test'],pending=[],testsPassed=mode!='pending')
                item(type='agentMessage',text=json.dumps(report))
                emit(method='turn/completed',params=dict(threadId='thread',turn=dict(id='turn',status="completed")))
        """#.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        return try await MonetizationRunner.execute(
            project: project, prompt: "请修改测试项目。", executable: executable,
            timeout: timeout, patchFolder: patches)
    }

    private func assertNoChanges(_ mode: String, failure expected: MonetizationRunner.Failure) async throws {
        do {
            _ = try await mock(mode)
            XCTFail("Expected rejection \(mode)")
        } catch let error as MonetizationRunner.Failure {
            XCTAssertEqual(error, expected, mode)
        }
        let actual = try String(contentsOf: source, encoding: .utf8)
        XCTAssertEqual(actual, mode == "local" ? "local edit" : "public func value() -> Int { 1 }\n", mode)
    }

    func testIsolatedSessionUsesActualSourceAndSanitizedCommandEvidence() async throws {
        try "local".write(to: project.appending(path: ".env"), atomically: true, encoding: .utf8)
        try "private".write(to: project.appending(path: "GoogleService-Info.plist"), atomically: true, encoding: .utf8)
        try "let apiKey = \"my-private-secret-here\"".write(
            to: project.appending(path: "Keys.swift"), atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(
            at: project.appending(path: "symlink.swift"), withDestinationURL: source)
        let snapshot = temp.appending(path: "snapshot")
        try FileManager.default.createDirectory(at: snapshot, withIntermediateDirectories: true)
        let copied = try MonetizationWorkspace(project: project, temporary: snapshot)
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: copied.work.appending(path: "Sources/Mini/Mini.swift").path))
        for name in [".env", "GoogleService-Info.plist", "Keys.swift", "symlink.swift"] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: copied.work.appending(path: name).path), name)
        }
        let result = try await mock("new")
        XCTAssertTrue(result.testsPassed)
        XCTAssertEqual(result.tests, ["swift test"])
        XCTAssertNil(result.patchPath)
        XCTAssertEqual(result.changedFiles, ["Extras/New.swift", "Sources/Mini/Mini.swift"])
        XCTAssertTrue(try String(contentsOf: source, encoding: .utf8).contains("2"))
        XCTAssertEqual(
            try String(contentsOf: project.appending(path: "Extras/New.swift"), encoding: .utf8), "struct Added {}")
        XCTAssertTrue(
            try String(contentsOf: project.appending(path: "Keys.swift"), encoding: .utf8).contains("my-private"))
    }

    func testModelEffortAndSandboxMismatchNeverReceiveATurn() async throws {
        for mode in ["wrongModel", "wrongEffort", "network"] {
            try await assertNoChanges(mode, failure: .unverified)
            XCTAssertFalse(FileManager.default.fileExists(atPath: temp.appending(path: "hadTurn").path))
        }
        try await assertNoChanges("rerouted", failure: .unverified)
        try await assertNoChanges("approval", failure: .unsafe)
    }

    func testChecksRealChangesAndRejectsUnsafeOrSensitiveOutput() async throws {
        try await assertNoChanges("noChange", failure: .noCode)
        try await assertNoChanges("delete", failure: .unsafe)
        try await assertNoChanges("signing", failure: .unsafe)
        try await assertNoChanges("lying", failure: .mismatch)
        try await assertNoChanges("secret", failure: .sensitive)
    }

    func testConcurrentLocalEditWins() async throws {
        try await assertNoChanges("local", failure: .conflict)
    }

    func testCollisionDoesNotOverwriteNewFileOrOtherChanges() async throws {
        try await assertNoChanges("collision", failure: .conflict)
        XCTAssertEqual(
            try String(contentsOf: project.appending(path: "Extras/New.swift"), encoding: .utf8), "untracked")
    }

    func testInsertedParentSymlinkCannotEscapeCheckedOutProject() async throws {
        try await assertNoChanges("symlink", failure: .conflict)
        XCTAssertFalse(FileManager.default.fileExists(atPath: temp.appending(path: "New.swift").path))
    }

    func testUnverifiedTasksSaveIndependentPatchWithoutModifyingProject() async throws {
        for mode in ["echo", "compound", "failedTest", "lateEdit", "pending"] {
            let report = try await mock(mode)
            XCTAssertFalse(report.testsPassed, mode)
            let patch = try XCTUnwrap(report.patchPath)
            let diff = try String(contentsOfFile: patch, encoding: .utf8)
            XCTAssertTrue(diff.contains("+public func value() -> Int { 2 }"), diff)
            XCTAssertFalse(diff.contains(project.path))
            XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "public func value() -> Int { 1 }\n")
        }
    }

    func testFlutterNeedsFeatureCheckAndUsesOnlyDisposableGit() async throws {
        let onlySwift = try await mock("swift", flutter: true)
        XCTAssertFalse(onlySwift.testsPassed)
        let full = try await mock("flutter", flutter: true)
        XCTAssertTrue(full.testsPassed)
        XCTAssertEqual(full.tests, ["feature_check.py"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: project.appending(path: ".git").path))
    }

    func testLoginFailureRemovesSensitiveDetails() async throws {
        do {
            _ = try await mock("auth")
            XCTFail("Login expected")
        } catch let error as SocialCodex.Failure {
            XCTAssertEqual(error, .needsLogin)
            XCTAssertFalse(error.localizedDescription.contains("confidential"))
        }
    }

    func testTimeoutAndCancellationLeaveOriginalAlone() async throws {
        do {
            _ = try await mock("hang", timeout: .milliseconds(80))
            XCTFail("Timeout expected")
        } catch let error as SocialCodex.Failure { XCTAssertEqual(error, .timedOut) }
        let task = Task { try await mock("hang") }
        try await Task.sleep(for: .milliseconds(150))
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Cancellation expected")
        } catch is CancellationError {}
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "public func value() -> Int { 1 }\n")
    }
}
