import CryptoKit
import Foundation

enum GitReader {
    static func snapshot(for location: Workspace.Location) async -> GitSnapshot {
        guard !Task.isCancelled else { return GitSnapshot(error: "已停止刷新") }
        let identity = PathTools.identity(location.path)
        guard !identity.isEmpty, location.identity.isEmpty || identity == location.identity else {
            return GitSnapshot(error: "目录已移动或身份改变，请重新定位", directoryUnavailable: true)
        }
        let root = location.root.nonEmpty ?? location.path
        var state = await snapshot(at: location.path, within: root)
        // Foundation can abbreviate /private/tmp as /tmp. Retain the catalog
        // spelling only when both paths resolve to the same working tree.
        if !state.root.isEmpty, state.root != root {
            let actual = PathTools.identity(state.root)
            if !actual.isEmpty, actual == PathTools.identity(root) { state.root = root }
        }
        return state
    }

    static func snapshot(at path: String, within allowedRoot: String? = nil) async -> GitSnapshot {
        let folder = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        guard path.hasPrefix("/"), (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
            FileManager.default.isReadableFile(atPath: path)
        else {
            return GitSnapshot(error: "目录已移动或无法访问", directoryUnavailable: true)
        }
        let boundary = allowedRoot.map { URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL.path }
        if let boundary, !PathTools.contains(boundary, path) {
            return GitSnapshot(error: "工程已不在关联的 Git 根目录下")
        }
        var root = folder
        while !FileManager.default.fileExists(atPath: root.appendingPathComponent(".git").path) {
            guard root.path != boundary else { return GitSnapshot(error: "未关联 Git") }
            let parent = root.deletingLastPathComponent()
            if let boundary, !PathTools.contains(boundary, parent.path) { return GitSnapshot(error: "未关联 Git") }
            guard parent.path != "/", parent != root else { return GitSnapshot(error: "未关联 Git") }
            root = parent
        }
        let path = root.path
        guard
            (try? root.appendingPathComponent(".git").resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink)
                != true
        else {
            return GitSnapshot(root: path, error: "请核对 Git 目录的符号链接")
        }
        do {
            let config = try await configuration(at: path)
            let raw = try await GitCommand.output(
                at: path,
                config.overrides + [
                    "status", "--porcelain=v2", "--branch", "--ahead-behind", "-z", "--renames",
                    "--untracked-files=normal", "--ignore-submodules=dirty",
                ])
            let prefix = folder.path == path ? "" : String(folder.path.dropFirst(path.count + 1)) + "/"
            var state = parseStatus(raw, root: path, projectPrefix: prefix)
            state.remotes = config.remotes
            if !state.head.isEmpty,
                let log = try? await GitCommand.output(
                    at: path,
                    [
                        "log", "-1", "--no-show-signature", "--no-notes", "--encoding=UTF-8", "--format=%ct%x00%s",
                        state.head, "--",
                    ])
            {
                let commit = parseCommit(log)
                state.lastCommit = commit.date
                state.commitSubject = commit.subject
            }
            return state
        } catch GitCommand.Failure.timedOut {
            return GitSnapshot(root: path, error: "Git 读取超时")
        } catch GitCommand.Failure.unavailable {
            return GitSnapshot(root: path, error: "Git 不可用")
        } catch GitCommand.Failure.cancelled {
            return GitSnapshot(root: path, error: "已停止刷新")
        } catch GitCommand.Failure.tooLarge {
            return GitSnapshot(root: path, error: "Git 状态过大，请在仓库内检查")
        } catch {
            return GitSnapshot(root: path, error: "无法读取 Git 状态，请检查仓库与权限")
        }
    }

    /// Read user ignore rules so the card and the commit preview agree.
    /// The status process itself stays isolated from user hooks and filters.
    static func configuration(at path: String) async throws -> (overrides: [String], remotes: [String: String]) {
        let raw: Data
        do {
            raw = try await GitCommand.output(
                at: path,
                [
                    "config", "--null", "--get-regexp",
                    #"^(core\.excludesfile|remote\..*\.url|filter\..*\.(process|clean|required))$"#,
                ], mode: .userIgnores)
        } catch GitCommand.Failure.exit(1) {
            return ([], [:])
        }
        var remotes: [String: String] = [:]
        var overrides: [String] = []
        for record in raw.split(separator: 0) {
            guard let separator = record.firstIndex(of: 10) else { continue }
            let key = String(decoding: record[..<separator], as: UTF8.self)
            if key == "core.excludesfile" {
                overrides += ["-c", key + "=" + String(decoding: record[(separator + 1)...], as: UTF8.self)]
            } else if key.hasPrefix("filter.") {
                overrides += ["-c", key + (key.hasSuffix(".required") ? "=false" : "=")]
            } else if key.hasPrefix("remote.") {
                let name = String(key.dropFirst(7).dropLast(4))
                guard !name.isEmpty, remotes[name] == nil, !name.contains("@"), !name.contains(":") else { continue }
                let value = String(decoding: record[(separator + 1)...], as: UTF8.self)
                if let web = remoteWeb(value) { remotes[name] = web }
            }
        }
        return (overrides, remotes)
    }

    static func remoteWeb(_ value: String) -> String? {
        var input = value
        if input.hasPrefix("git@github.com:") {
            input = "https://github.com/" + input.dropFirst("git@github.com:".count)
        }
        guard let parts = URLComponents(string: input), let host = parts.host?.lowercased(),
            let scheme = parts.scheme?.lowercased(), host.contains("."),
            scheme == "https" || (scheme == "ssh" && host == "github.com")
        else { return nil }
        var path = parts.path
        if path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix(".git") { path.removeLast(4) }
        let pieces = path.split(separator: "/", omittingEmptySubsequences: false)
        guard path.hasPrefix("/"), pieces.count >= 3, host != "github.com" || pieces.count == 3,
            pieces.dropFirst().allSatisfy({ part in
                !part.isEmpty && part != "." && part != ".."
                    && part.allSatisfy { $0.isLetter || $0.isNumber || "._-".contains($0) }
            })
        else { return nil }
        var clean = URLComponents()
        clean.scheme = "https"
        clean.host = host
        if scheme == "https" { clean.port = parts.port }
        clean.path = path
        return clean.url?.absoluteString
    }

    static func parseCommit(_ data: Data) -> (date: Date?, subject: String) {
        guard let separator = data.firstIndex(of: 0),
            let seconds = Int64(String(decoding: data[..<separator], as: UTF8.self))
        else { return (nil, "") }
        let date = Date(timeIntervalSince1970: TimeInterval(seconds))
        let text = String(decoding: data[(separator + 1)...].prefix(1024), as: UTF8.self)
        let line = text.components(separatedBy: CharacterSet.controlCharacters.union(.whitespacesAndNewlines))
            .filter { !$0.isEmpty }.joined(separator: " ")
        guard !ToolInstallation.containsSensitiveText(line) else { return (date, "") }
        return (date, line.count > 160 ? String(line.prefix(159)) + "…" : line)
    }

    static func parseStatus(_ data: Data, root: String, projectPrefix: String = "") -> GitSnapshot {
        var snapshot = GitSnapshot(root: root)
        snapshot.fingerprint = Data(SHA256.hash(data: data)).base64EncodedString()
        var sample = GitPathSample(projectPrefix: projectPrefix)
        var records = data.split(separator: 0).makeIterator()
        while let item = records.next() {
            switch item.first {
            case 35:  // # branch metadata
                let field = String(decoding: item, as: UTF8.self)
                if field.hasPrefix("# branch.head ") {
                    let name = String(field.dropFirst(14))
                    snapshot.branch = name == "(detached)" ? "分离 HEAD" : name
                } else if field.hasPrefix("# branch.oid ") {
                    let oid = String(field.dropFirst(13))
                    snapshot.head = oid == "(initial)" ? "" : oid
                } else if field.hasPrefix("# branch.upstream ") {
                    snapshot.upstream = String(field.dropFirst("# branch.upstream ".count))
                } else if field.hasPrefix("# branch.ab ") {
                    let counts = field.dropFirst(12).split(separator: " ")
                    if counts.count == 2 {
                        snapshot.ahead = Int(counts[0].dropFirst())
                        snapshot.behind = Int(counts[1].dropFirst())
                    }
                }
            case 49, 50:  // ordinary or rename/copy, XY indexes begin at byte 2
                guard item.count >= 5 else {
                    snapshot.error = "Git 状态不完整"
                    continue
                }
                if item[item.startIndex + 2] != 46 { snapshot.staged += 1 }
                if item[item.startIndex + 3] != 46 { snapshot.unstaged += 1 }
                snapshot.changes += 1
                sample.consider(item, fields: item.first == 50 ? 9 : 8)
                if item.first == 50 { _ = records.next() }  // previous path, also NUL delimited
            case 117:
                snapshot.conflicts += 1
                snapshot.changes += 1
                sample.consider(item, fields: 10, conflict: true)
            case 63:
                snapshot.untracked += 1
                snapshot.changes += 1
                sample.consider(item, fields: 1)
            default: snapshot.error = "无法识别 Git 状态"
            }
        }
        snapshot.changedPaths = sample.paths
        if snapshot.branch.isEmpty { snapshot.error = "无法读取分支" }
        return snapshot
    }

    /// Only already discovered paths may be considered for import. A sibling
    /// listed by Git is never added merely because another root was scanned.
    static func worktrees(at root: String) async -> [String] {
        guard
            let output = try? await GitCommand.output(
                at: root,
                ["worktree", "list", "--porcelain", "-z"], timeout: 3)
        else { return [] }
        return output.split(separator: 0).compactMap {
            let record = String(decoding: $0, as: UTF8.self)
            guard record.hasPrefix("worktree ") else { return nil }
            return String(record.dropFirst(9))
        }
    }
}
