import Foundation

/// A fresh, local app-server session. The prompt is withheld until the CLI confirms
/// the selected model, effort, disposable project and sandbox in its thread response.
struct MonetizationSession {
    private typealias Object = [String: Any]
    private typealias Failure = MonetizationRunner.Failure
    private typealias Report = MonetizationRunner.Report
    let executable: URL
    let workspace: MonetizationWorkspace
    let deadline: ContinuousClock.Instant

    private var schema: Object {
        let strings: Object = ["type": "array", "items": ["type": "string"]]
        let properties: Object = [
            "changedFiles": strings, "summary": ["type": "string"], "tests": strings,
            "pending": strings, "testsPassed": ["type": "boolean"],
        ]
        return [
            "type": "object", "properties": properties, "additionalProperties": false,
            "required": Array(properties.keys),
        ]
    }

    private func check() throws {
        try Task.checkCancellation()
        guard ContinuousClock.now < deadline else { throw SocialCodex.Failure.timedOut }
    }

    private func process(in temp: URL) -> Process {
        let process = Process()
        process.executableURL = executable
        process.currentDirectoryURL = workspace.work
        process.environment = [
            "HOME": NSHomeDirectory(), "USER": NSUserName(), "LANG": "en_US.UTF-8",
            "TMPDIR": workspace.work.appending(path: ".tmp").path, "FLUTTER_SUPPRESS_ANALYTICS": "true",
            "SWIFTPM_MODULECACHE_OVERRIDE": workspace.work.appending(path: ".build/ModuleCache").path,
            "CLANG_MODULE_CACHE_PATH": workspace.work.appending(path: ".build/ModuleCache").path,
            "XDG_CACHE_HOME": workspace.work.appending(path: ".cache").path,
            "PATH": "\(NSHomeDirectory())/homebrew/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
        ]
        let disabled = [
            "plugins", "apps", "browser_use", "computer_use", "image_generation",
            "multi_agent", "multi_agent_v2",
        ]
        let config = [
            "project_doc_max_bytes=0", "memories.use_memories=false", "memories.generate_memories=false",
            "mcp_servers={}", "web_search=\"disabled\"", "sandbox_workspace_write.network_access=false",
            "sandbox_workspace_write.exclude_tmpdir_env_var=true", "sandbox_workspace_write.exclude_slash_tmp=true",
        ]
        process.arguments =
            ["app-server", "--stdio", "--log-dir", temp.path]
            + disabled.flatMap { ["--disable", $0] } + config.flatMap { ["-c", $0] }
        return process
    }

    func run(prompt: String, progress: @escaping MonetizationRunner.Progress) async throws -> MonetizationRunner.Report
    {
        try check()
        let temp = workspace.work.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: workspace.work.appending(path: ".tmp"), withIntermediateDirectories: false)
        let process = process(in: temp)
        let input = Pipe()
        let stdout = Pipe()
        let err = temp.appending(path: "diagnostics")
        try Data().write(to: err, options: .withoutOverwriting)
        let diagnostics = try FileHandle(forWritingTo: err)
        process.standardInput = input
        process.standardOutput = stdout
        process.standardError = diagnostics
        let reader = stdout.fileHandleForReading.fileDescriptor
        let writer = input.fileHandleForWriting.fileDescriptor
        guard fcntl(reader, F_SETFL, O_NONBLOCK) >= 0, fcntl(writer, F_SETFL, O_NONBLOCK) >= 0,
            fcntl(writer, F_SETNOSIGPIPE, 1) >= 0
        else { throw Failure.invalid }
        defer {
            try? input.fileHandleForWriting.close()
            try? stdout.fileHandleForReading.close()
            try? diagnostics.close()
            if process.isRunning { process.terminate() }
        }
        do { try process.run() } catch { throw SocialCodex.Failure.unavailable }

        func send(_ id: Int?, _ method: String, _ params: Object) async throws {
            var message: Object = ["method": method, "params": params]
            if let id { message["id"] = id }
            var data = try JSONSerialization.data(withJSONObject: message)
            data.append(10)
            var offset = 0
            while offset < data.count {
                try check()
                let count = data.withUnsafeBytes {
                    Darwin.write(writer, $0.baseAddress!.advanced(by: offset), data.count - offset)
                }
                if count > 0 {
                    offset += count
                } else if count == -1 && (errno == EAGAIN || errno == EINTR) {
                    try await Task.sleep(for: .milliseconds(30))
                } else {
                    throw SocialCodex.classifyFailure(err)
                }
            }
        }

        try await send(1, "initialize", ["clientInfo": ["name": "appshelf", "title": "AppShelf", "version": "1.5.0"]])
        var requested = false
        var threadID: String?
        var turnID: String?
        var pending = Data()
        var buffer = [UInt8](repeating: 0, count: 128 * 1024)
        var output = Data()
        var tests = Set<String>()
        while true {
            try check()
            let count = Darwin.read(reader, &buffer, buffer.count)
            if count <= 0 {
                if count == -1 && (errno == EAGAIN || errno == EINTR) {
                    try await Task.sleep(for: .milliseconds(40))
                    continue
                }
                throw SocialCodex.classifyFailure(err)
            }
            pending.append(contentsOf: buffer.prefix(count))
            guard pending.count <= 16 * 1024 * 1024 else { throw Failure.invalid }
            while let nl = pending.firstIndex(of: 10) {
                let line = pending[..<nl]
                pending.removeSubrange(...nl)
                guard let event = try? JSONSerialization.jsonObject(with: line) as? Object else {
                    throw Failure.invalid
                }
                if let error = event["error"] as? Object {
                    throw SocialCodex.classifyFailure(error["message"] as? String ?? "")
                }
                if let method = event["method"] as? String {
                    if method == "model/rerouted" { throw Failure.unverified }
                    if event["id"] != nil { throw Failure.unsafe }
                    guard let threadID, let params = event["params"] as? Object,
                        params["threadId"] as? String == threadID, let turnID
                    else { continue }
                    if method == "item/started" || method == "item/completed",
                        params["turnId"] as? String == turnID, let item = params["item"] as? Object
                    {
                        switch item["type"] as? String {
                        case "agentMessage" where method == "item/completed":
                            if item["phase"] as? String != "commentary", let text = item["text"] as? String,
                                text.utf8.count <= 64 * 1024
                            {
                                output = Data(text.utf8)
                            }
                        case "fileChange": tests.removeAll()
                        case "commandExecution" where method == "item/completed":
                            if let name = Self.testName(item) {
                                if item["exitCode"] as? Int == 0, item["status"] as? String == "completed",
                                    Self.passed(name, output: item["aggregatedOutput"] as? String ?? "")
                                {
                                    tests.insert(name)
                                    await progress("检测到测试通过 · \(name)")
                                } else {
                                    tests.removeAll()
                                    await progress("测试未通过或缺少结果 · \(name)")
                                }
                            }
                        case "mcpToolCall", "collabAgentToolCall", "webSearch", "dynamicToolCall":
                            throw Failure.unsafe
                        default: break
                        }
                    }
                    if method == "turn/completed", let turn = params["turn"] as? Object,
                        turn["id"] as? String == turnID
                    {
                        try check()
                        guard turn["status"] as? String == "completed" else {
                            let error = turn["error"] as? Object
                            throw SocialCodex.classifyFailure(error?["message"] as? String ?? "")
                        }
                        return try verifiedReport(output, tests: tests)
                    }
                    continue
                }
                guard let id = event["id"] as? Int, let result = event["result"] as? Object else { continue }
                switch id {
                case 1 where !requested:
                    requested = true
                    try await send(nil, "initialized", [:])
                    let config: Object = ["model_reasoning_effort": SocialCodex.effort, "web_search": "disabled"]
                    try await send(
                        2, "thread/start",
                        [
                            "cwd": workspace.work.path, "ephemeral": true, "approvalPolicy": "never",
                            "sandbox": "workspace-write", "model": SocialCodex.model, "config": config,
                        ])
                case 2 where requested && threadID == nil:
                    guard let thread = result["thread"] as? Object, let session = thread["id"] as? String,
                        !session.isEmpty,
                        thread["ephemeral"] as? Bool == true, result["cwd"] as? String == workspace.work.path,
                        result["model"] as? String == SocialCodex.model,
                        result["reasoningEffort"] as? String == SocialCodex.effort,
                        result["approvalPolicy"] as? String == "never",
                        let sandbox = result["sandbox"] as? Object, sandbox["type"] as? String == "workspaceWrite",
                        sandbox["networkAccess"] as? Bool == false, sandbox["excludeTmpdirEnvVar"] as? Bool == true,
                        sandbox["excludeSlashTmp"] as? Bool == true,
                        (sandbox["writableRoots"] as? [String])?.isEmpty == true
                    else { throw Failure.unverified }
                    threadID = session
                    await progress("Codex 正在副本内接入并测试")
                    let instruction = """
                        应用架已核实本会话 thread/start 返回 model=\(SocialCodex.model)，reasoningEffort=\(SocialCodex.effort)，沿用这两项。
                        应用架已核对目标身份，副本省略外部脚本。只操作当前临时工程。不要读取原工程、其他项目、用户配置、环境变量或凭据。不要委派、联网、发布、签名、付款或运行项目提供的脚本。
                        仅新增或编辑必要的源码、测试与配置。不得移动、删除、提交或更改签名。副本已过滤敏感信息和生成物。
                        \(prompt)
                        单独执行测试命令，不加管道、环境变量前缀或其他命令，禁止跳过全量测试。SwiftPM 缓存和临时目录应放在副本内部。保留外层 Codex 工作区隔离。仅对无外部依赖与插件的独立 SwiftPM 包，避免 macOS 嵌套沙箱，使用 swift test --disable-sandbox --cache-path .build/cache --config-path .build/config --security-path .build/security --manifest-cache local。其它 SwiftPM 工程保留内层沙箱，去掉 --disable-sandbox。
                        Flutter 副本已建 HEAD 基线，执行 python3 ~/.codex/skills/testing-flutter-feature/scripts/feature_check.py --app-dir . --tests 相关测试路径。
                        返回 changedFiles 列出所有源码、测试和配置改动的相对路径（包括新文件和依赖锁），不含构建产物。
                        summary 简述实际实现，tests 列出测试，testsPassed 只在验证通过时为真，pending 列出待办或受阻原因。无需提供原始日志、凭据和用户路径。
                        """
                    try await send(
                        3, "turn/start",
                        [
                            "threadId": session, "model": SocialCodex.model, "effort": SocialCodex.effort,
                            "input": [["type": "text", "text": instruction]], "outputSchema": schema,
                        ])
                case 3 where threadID != nil && turnID == nil:
                    guard let turn = result["turn"] as? Object, let id = turn["id"] as? String, !id.isEmpty
                    else { throw Failure.invalid }
                    turnID = id
                default: throw Failure.invalid
                }
            }
        }
    }

    // Accept standalone test invocations only, never an echoed command or a filtered log.
    private static func testName(_ item: Object) -> String? {
        guard var command = (item["command"] as? String)?.trimmed else { return nil }
        for shell in [
            "/bin/zsh -c ", "/bin/zsh -lc ", "/bin/bash -c ", "/bin/bash -lc ", "/bin/sh -c ", "/bin/sh -lc ",
        ] where command.hasPrefix(shell) {
            command.removeFirst(shell.count)
            if let quote = command.first, ["'", "\""].contains(quote), command.last == quote, command.count > 1 {
                command = String(command.dropFirst().dropLast())
            }
        }
        guard command.rangeOfCharacter(from: CharacterSet(charactersIn: ";&|`$<>\n\r")) == nil else { return nil }
        let args = command.split(separator: " ").map(String.init)
        guard args.count >= 2 else { return nil }
        let executable = (args[0] as NSString).lastPathComponent
        if executable == "python3", args[1].hasSuffix("/testing-flutter-feature/scripts/feature_check.py"),
            !args.contains("--skip-full"), !args.contains("--no-format")
        {
            return "feature_check.py"
        }
        if ["flutter", "swift", "dart"].contains(executable), args[1] == "test" { return "\(executable) test" }
        if executable == "xcodebuild", args.contains("test") { return "xcodebuild test" }
        return nil
    }

    private static func passed(_ name: String, output: String) -> Bool {
        switch name {
        case "feature_check.py":
            return output.trimmed.hasSuffix("\nPASS") && output.contains("\"full_tests\"")
                && output.contains("\"verdict\": \"PASS\"") && output.contains("\"analyze\"")
        case "xcodebuild test": return output.contains("** TEST SUCCEEDED **")
        case "swift test":
            return output.range(
                of: #"Executed [1-9]\d* tests?, with 0 failures|Test run with [1-9]\d* tests? .*passed"#,
                options: .regularExpression) != nil
        default: return output.contains("All tests passed")
        }
    }

    private func verifiedReport(_ data: Data, tests: Set<String>) throws -> Report {
        guard let report = try? JSONDecoder().decode(Report.self, from: data), !report.summary.trimmed.isEmpty,
            report.summary.count <= 1600, report.pending.count <= 40
        else { throw Failure.invalid }
        guard !ToolInstallation.containsSensitiveText(String(decoding: data, as: UTF8.self)),
            !String(decoding: data, as: UTF8.self).contains(NSHomeDirectory())
        else { throw Failure.sensitive }
        let verified =
            workspace.flutter
            ? tests.contains("feature_check.py")
            : !tests.isDisjoint(with: ["xcodebuild test", "swift test"])
        let passed = report.testsPassed && verified
        var pending = report.pending
        if !passed {
            pending.append(workspace.flutter ? "仍需完成 Flutter 功能测试及模拟器验收。" : "仍需在工程中验证接入及测试。")
        }
        return Report(
            changedFiles: report.changedFiles, summary: report.summary,
            tests: tests.sorted(), pending: pending, testsPassed: passed)
    }
}
