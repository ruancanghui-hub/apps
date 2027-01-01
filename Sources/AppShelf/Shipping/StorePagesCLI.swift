import Foundation

/// Use gh's own authenticated user. No token, CLI output, or HTML is placed in
/// process arguments, logs, or the application library.
enum StorePagesCLI {
    static func request(_ method: String, _ endpoint: String, _ body: [String: Any]?) async throws -> [String: Any]? {
        let manager = FileManager.default
        let programs = [
            "/opt/homebrew/bin/gh", "/usr/local/bin/gh", NSHomeDirectory() + "/homebrew/bin/gh",
        ]
        guard let executable = programs.first(where: manager.isExecutableFile) else {
            throw PromoFailure("未找到 GitHub CLI。请安装 gh 并运行 gh auth login。")
        }
        let scratch = manager.temporaryDirectory.appending(path: UUID().uuidString)
        try manager.createDirectory(
            at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: scratch) }
        let output = scratch.appending(path: "response")
        try Data().write(to: output, options: .withoutOverwriting)
        let file = try FileHandle(forWritingTo: output)
        defer { try? file.close() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.currentDirectoryURL = scratch
        process.environment = [
            "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", "HOME": NSHomeDirectory(),
            "GH_PROMPT_DISABLED": "1", "GH_NO_UPDATE_NOTIFIER": "1", "NO_COLOR": "1",
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = file
        process.standardError = FileHandle.nullDevice
        var arguments = [
            "api", "--hostname", "github.com", "--method", method,
            "--include", "--header", "Accept: application/vnd.github+json", endpoint,
        ]
        if let body {
            let input = scratch.appending(path: "request")
            try JSONSerialization.data(withJSONObject: body).write(to: input, options: .withoutOverwriting)
            arguments += ["--input", input.path]
        }
        process.arguments = arguments
        try Task.checkCancellation()
        try process.run()
        let deadline = ContinuousClock.now + .seconds(45)
        defer { if process.isRunning { process.terminate() } }
        while process.isRunning {
            guard ContinuousClock.now < deadline else { throw PromoFailure("GitHub 请求超时，请核实远程状态后重试。") }
            try await Task.sleep(for: .milliseconds(75))
        }
        guard try file.offset() < 4_000_000 else { throw PromoFailure("远程响应过大，请核对仓库。") }
        return try parse(Data(contentsOf: output), status: process.terminationStatus, method: method)
    }

    static func parse(_ data: Data, status: Int32, method: String) throws -> [String: Any]? {
        let normalized = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n")
        guard normalized.hasPrefix("HTTP/"), let line = normalized.split(separator: "\n").first,
            let token = line.split(separator: " ").dropFirst().first, let code = Int(token),
            let split = normalized.range(of: "\n\n")
        else {
            throw PromoFailure("未收到 GitHub 响应。请检查网络与 gh auth status。")
        }
        if code == 404 && method == "GET" { return nil }
        if code == 401 || code == 403 {
            throw PromoFailure("GitHub 登录失效或权限不足。请核对 gh 的账号、仓库与 Pages 权限。")
        }
        if code == 409 || code == 422 {
            throw PromoFailure("仓库名称、分支或远程版本已变化。请核对 GitHub 后重新准备。")
        }
        if status == 0, (200...299).contains(code),
            let response = try? JSONSerialization.jsonObject(with: Data(normalized[split.upperBound...].utf8))
        {
            if let object = response as? [String: Any] { return object }
            // The path-filtered commit history endpoint returns an array.
            if method == "GET", let items = response as? [[String: Any]] { return ["items": items] }
        }
        throw PromoFailure("GitHub 请求未完成（HTTP \(code)），请检查远程状态。")
    }
}
