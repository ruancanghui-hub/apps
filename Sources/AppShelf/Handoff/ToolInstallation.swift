import AppKit
import Foundation

extension DevTool {
    var applicationID: String {
        switch self {
        case .codex: "com.openai.codex"
        case .cursor: "com.todesktop.230313mzl4w4u92"
        }
    }

    var locationKey: String { "tool.\(rawValue).applicationPath" }
}

/// Resolve the exact application that will receive the path. A missing manual
/// override must never silently fall back to another installation.
struct ToolInstallation: Equatable {
    var tool: DevTool
    var app: URL
    var version: String
    var cursorCLI: URL {
        app.appendingPathComponent("Contents/Resources/app/bin/cursor")
    }

    @MainActor
    static func locate(_ tool: DevTool, override: String? = nil) -> Self? {
        let path = override ?? UserDefaults.standard.string(forKey: tool.locationKey) ?? ""
        if !path.isEmpty { return inspect(tool, at: URL(fileURLWithPath: path)) }
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: tool.applicationID)
        else { return nil }
        return inspect(tool, at: app)
    }

    static func inspect(_ tool: DevTool, at url: URL) -> Self? {
        let app = url.resolvingSymlinksInPath()
        guard url.isFileURL, app.pathExtension.lowercased() == "app",
            let bundle = Bundle(url: app), bundle.bundleIdentifier == tool.applicationID,
            let executable = bundle.executableURL, FileManager.default.isExecutableFile(atPath: executable.path)
        else { return nil }
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let result = Self(tool: tool, app: app, version: version)
        switch tool {
        case .codex:
            let types = bundle.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] ?? []
            guard
                types.contains(where: {
                    ($0["CFBundleURLSchemes"] as? [String])?.contains("codex") == true
                })
            else { return nil }
        case .cursor:
            let cli = result.cursorCLI.resolvingSymlinksInPath()
            guard cli.path.hasPrefix(app.path + "/"), FileManager.default.isExecutableFile(atPath: cli.path)
            else { return nil }
        }
        return result
    }

    @MainActor
    func launch(path: String, prompt: String?) async throws {
        switch tool {
        case .codex:
            let url = try Self.codexURL(path: path, prompt: prompt)
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            _ = try await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: configuration)
        case .cursor:
            try await Self.openCursor(at: cursorCLI, directory: path)
        }
    }

    static func codexURL(path: String, prompt: String?) throws -> URL {
        guard path.hasPrefix("/"), !path.utf8.contains(0) else { throw HandoffError.directory }
        var components = URLComponents()
        components.scheme = "codex"
        components.host = "new"
        var query = [URLQueryItem(name: "path", value: path)]
        if let prompt {
            guard prompt.utf8.count <= 6000, !containsSensitiveText(prompt), !prompt.utf8.contains(0)
            else { throw HandoffError.noPrefill }
            query.append(URLQueryItem(name: "prompt", value: prompt))
        }
        components.queryItems = query
        // URLSearchParams interprets a literal "+" as a space.
        let encoded = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        components.percentEncodedQuery = encoded
        guard let url = components.url, url.absoluteString.utf8.count <= 6000 else {
            throw prompt == nil ? HandoffError.directory : HandoffError.noPrefill
        }
        return url
    }

    // This is a best-effort warning. The user still reviews the exact text.
    static func containsSensitiveText(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        let indicators = [
            #"-----BEGIN [A-Z ]*PRIVATE KEY-----|\b(?:sk-|gh[pousr]_|github_pat_|xox[baprs]-)[\w-]{8,}"#,
            #"(?:(?:api|private|access)[-_ ]?key|token|secret|passw(?:or)?d|密码|密钥|令牌|authorization)[\"']?\s*[:=：]"#,
            #"\bbearer\s+\S+|\b\w+://[^\s/]+@"#,
        ]
        return indicators.contains {
            text.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil
        }
    }

    private static func openCursor(at executable: URL, directory: String) async throws {
        // Use Cursor's bundled command. PATH may point to an unrelated Agent shim.
        let process = Process()
        process.executableURL = executable
        process.arguments = ["--new-window", directory]
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        process.environment = [
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory(),
            "TMPDIR": NSTemporaryDirectory(), "USER": NSUserName(),
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            process.terminationHandler = { child in
                if child.terminationStatus == 0 {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: HandoffError.launch)
                }
            }
            do { try process.run() } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: HandoffError.launch)
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 20) { [weak process] in
                if let process, process.isRunning { process.terminate() }
            }
        }
    }
}
