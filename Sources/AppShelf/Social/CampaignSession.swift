import Foundation

/// A private, ephemeral CLI session per search or writing request. The runtime must confirm the
/// model, effort and sandbox before receiving the prompt, an attachment, or a turn/start request.
struct CampaignSession {
    typealias Failure = SocialCodex.Failure
    private typealias Object = [String: Any]
    let executable: URL
    let folder: URL
    let search: Bool
    let deadline: ContinuousClock.Instant

    func run(prompt: String, previews: [Data], schema: Data) async throws -> (data: Data, pages: Set<String>) {
        try Task.checkCancellation()
        guard ContinuousClock.now < deadline else { throw Failure.timedOut }
        let process = Process()
        process.executableURL = executable
        process.currentDirectoryURL = folder
        process.environment = [
            "HOME": NSHomeDirectory(), "USER": NSUserName(), "TMPDIR": NSTemporaryDirectory(),
            "LANG": "en_US.UTF-8", "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin",
        ]
        let disabled = [
            "shell_tool", "unified_exec", "plugins", "apps", "browser_use", "computer_use",
            "view_image", "image_generation", "multi_agent",
        ]
        process.arguments =
            ["app-server", "--stdio"] + disabled.flatMap { ["--disable", $0] } + [
                "-c", "project_doc_max_bytes=0", "-c", "memories.use_memories=false",
                "-c", "memories.generate_memories=false", "-c", "mcp_servers={}",
                "-c", "web_search=\"\(search ? "live" : "disabled")\"",
            ]

        // Separate stdout and diagnostics. Reading a growing regular file avoids a blocked
        // pipe when the CLI emits long lines or waits for an approval that will never come.
        let out = folder.appending(path: "events")
        let err = folder.appending(path: "diagnostics")
        try Data().write(to: out)
        try Data().write(to: err)
        let events = try FileHandle(forWritingTo: out)
        let reader = try FileHandle(forReadingFrom: out)
        let diagnostics = try FileHandle(forWritingTo: err)
        let input = Pipe()
        defer {
            try? input.fileHandleForWriting.close()
            if process.isRunning { process.terminate() }
            try? reader.close()
            try? events.close()
            try? diagnostics.close()
        }
        process.standardInput = input
        process.standardOutput = events
        process.standardError = diagnostics
        do { try process.run() } catch { throw Failure.unavailable }

        func send(_ id: Int?, _ method: String, _ params: Object) throws {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { throw Failure.timedOut }
            var object: Object = ["method": method, "params": params]
            if let id { object["id"] = id }
            var data = try JSONSerialization.data(withJSONObject: object)
            data.append(10)
            do { try input.fileHandleForWriting.write(contentsOf: data) } catch {
                throw SocialCodex.classifyFailure(err)
            }
        }
        try send(1, "initialize", ["clientInfo": ["name": "appshelf", "title": "AppShelf", "version": "1.5.0"]])
        var pending = Data()
        var requested = false
        var threadID: String?
        var turnID: String?
        var pages = Set<String>()
        var output = Data()
        while true {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { throw Failure.timedOut }
            let running = process.isRunning
            if let chunk = try reader.read(upToCount: 128 * 1024), !chunk.isEmpty {
                pending.append(chunk)
                guard pending.count < 8 * 1024 * 1024 else { throw Failure.failed }
            } else {
                guard running else { throw SocialCodex.classifyFailure(err) }
                try await Task.sleep(for: .milliseconds(40))
                continue
            }
            while let nl = pending.firstIndex(of: 10) {
                let line = pending[..<nl]
                pending.removeSubrange(...nl)
                guard let event = try? JSONSerialization.jsonObject(with: line) as? Object else { continue }
                if let error = event["error"] as? Object {
                    throw SocialCodex.classifyFailure(error["message"] as? String ?? "")
                }
                if let method = event["method"] as? String {
                    // No human input, tool approvals or privileged operations in a campaign.
                    if event["id"] != nil { throw Failure.failed }
                    guard let threadID, let params = event["params"] as? Object,
                        params["threadId"] as? String == threadID
                    else { continue }
                    if method == "model/rerouted" { throw Failure.unverified }
                    if method == "item/completed", let turnID, params["turnId"] as? String == turnID,
                        let item = params["item"] as? Object
                    {
                        if item["type"] as? String == "agentMessage",
                            item["phase"] as? String != "commentary", let text = item["text"] as? String,
                            text.utf8.count <= 64 * 1024
                        {
                            output = Data(text.utf8)
                        }
                        if search, item["type"] as? String == "webSearch",
                            let action = item["action"] as? Object, action["type"] as? String == "openPage",
                            let url = action["url"] as? String
                        {
                            pages.insert(url)
                        }
                    }
                    if method == "turn/completed", let turnID, let turn = params["turn"] as? Object,
                        turn["id"] as? String == turnID
                    {
                        try Task.checkCancellation()
                        guard turn["status"] as? String == "completed" else {
                            let error = turn["error"] as? Object
                            throw SocialCodex.classifyFailure(error?["message"] as? String ?? "")
                        }
                        return (output, pages)
                    }
                    continue
                }
                guard let id = event["id"] as? Int, let result = event["result"] as? Object else { continue }
                switch id {
                case 1 where !requested:
                    requested = true
                    try send(nil, "initialized", [:])
                    let config: Object = [
                        "model_reasoning_effort": SocialCodex.effort, "web_search": search ? "live" : "disabled",
                    ]
                    try send(
                        2, "thread/start",
                        [
                            "cwd": folder.path, "ephemeral": true, "approvalPolicy": "never", "sandbox": "read-only",
                            "model": SocialCodex.model, "config": config,
                        ])
                case 2 where requested && threadID == nil:
                    guard let thread = result["thread"] as? Object, let session = thread["id"] as? String,
                        !session.isEmpty, thread["ephemeral"] as? Bool == true,
                        let model = result["model"] as? String, model == SocialCodex.model,
                        let effort = result["reasoningEffort"] as? String, effort == SocialCodex.effort,
                        result["approvalPolicy"] as? String == "never",
                        let sandbox = result["sandbox"] as? Object, sandbox["type"] as? String == "readOnly",
                        sandbox["networkAccess"] as? Bool == false
                    else { throw Failure.unverified }
                    threadID = session
                    let evidence =
                        "应用架已向本次 Codex CLI 空会话核实运行设置。thread/start 实际返回 model=\(model)，reasoningEffort=\(effort)。本轮沿用这两项。\n"
                    var content: [Object] = [["type": "text", "text": evidence + prompt]]
                    for (index, preview) in previews.enumerated() {
                        let url = folder.appending(path: "preview-\(index).jpg")
                        try preview.write(to: url)
                        content.append(["type": "localImage", "path": url.path])
                    }
                    try send(
                        3, "turn/start",
                        [
                            "threadId": session, "model": model, "effort": effort, "input": content,
                            "outputSchema": try JSONSerialization.jsonObject(with: schema),
                        ])
                case 3 where threadID != nil:
                    guard let turn = result["turn"] as? Object, let id = turn["id"] as? String else {
                        throw Failure.failed
                    }
                    turnID = id
                default: break
                }
            }
        }
    }
}
