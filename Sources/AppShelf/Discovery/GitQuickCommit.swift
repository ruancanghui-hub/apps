import CryptoKit
import Darwin
import Foundation

enum GitQuickCommit {
    enum Scope: Sendable { case staged, tracked, untracked, all }

    struct Plan: Sendable {
        let root: String
        let branch: String
        let head: String
        let paths: [String]
        let scope: Scope
        fileprivate let location: Workspace.Location
        fileprivate let expected: GitSnapshot
        fileprivate let gitDirectory: URL
        fileprivate let rootIdentity: String
        fileprivate let directoryIdentity: String
        fileprivate let contents: Data
    }

    enum Failure: String, LocalizedError {
        case changed = "分支、提交或文件已变化，请刷新后重新核对。"
        case busy = "仓库正在执行其他 Git 操作，请完成后重试。"
        case detached = "当前处于分离 HEAD，请先切换到要提交的分支。"
        case conflict = "请先在仓库中解决冲突。"
        case empty = "没有可快速提交的改动。"
        case sensitive = "提交范围包含可能敏感的文件，请在开发工具中核对并暂存要提交的文件。"
        case unsupported = "包含无法安全预览的路径或子模块，请在开发工具中提交。"
        case message = "请填写有效的提交说明。"
        case failed = "提交未完成，请检查 Git 作者信息、钩子、签名与仓库权限。"
        case uncertain = "提交结果待确认，请先检查分支和最近提交，再决定是否重试。"
        case index = "提交已创建，但暂存区更新失败，请在仓库中检查暂存区。"

        var errorDescription: String? { rawValue }
    }

    static func prepare(
        for location: Workspace.Location, expected: GitSnapshot, includeUntracked: Bool = false
    ) async throws -> Plan {
        let git = await GitReader.snapshot(for: location)
        if let error = git.error { throw HandoffError.git(error) }
        guard expected.error == nil, git.root == expected.root, git.branch == expected.branch,
            git.head == expected.head, git.fingerprint == expected.fingerprint,
            git.root == (location.root.nonEmpty ?? location.path)
        else { throw Failure.changed }
        if git.isDetached { throw Failure.detached }
        if git.conflicts > 0 { throw Failure.conflict }
        guard git.changes > 0 else { throw Failure.empty }
        let directory = try await checkedDirectory(at: git.root)
        let rootIdentity = PathTools.identity(git.root)
        let directoryIdentity = PathTools.identity(directory.path)
        guard !rootIdentity.isEmpty, !directoryIdentity.isEmpty else { throw Failure.changed }

        let scope: Scope
        var paths: [String]
        if git.staged > 0 {
            scope = .staged
            paths = try await changedPaths(at: git.root, cached: true)
        } else {
            paths = try await changedPaths(at: git.root, cached: false)
            if paths.isEmpty || includeUntracked {
                let others = try await GitCommand.output(
                    at: git.root, ["ls-files", "--others", "--exclude-standard", "-z"], mode: .userIgnores)
                let untracked = try decodePaths(others)
                scope = paths.isEmpty ? .untracked : untracked.isEmpty ? .tracked : .all
                paths += untracked
            } else {
                scope = .tracked
            }
        }
        guard !paths.isEmpty else { throw Failure.empty }
        // Porcelain v2 already fingerprints staged object IDs, but not working file contents.
        let contents = scope == .staged ? Data() : try fingerprint(paths, at: git.root)
        return Plan(
            root: git.root, branch: git.branch, head: git.head, paths: paths, scope: scope,
            location: location, expected: git, gitDirectory: directory, rootIdentity: rootIdentity,
            directoryIdentity: directoryIdentity, contents: contents)
    }

    private static func checkedDirectory(at root: String) async throws -> URL {
        let raw = try await GitCommand.output(at: root, ["rev-parse", "--absolute-git-dir", "--show-toplevel"])
        guard let output = String(data: raw, encoding: .utf8) else { throw Failure.unsupported }
        let lines = output.split(separator: "\n")
        guard lines.count == 2, lines[0].hasPrefix("/"),
            PathTools.identity(String(lines[1])) == PathTools.identity(root)
        else { throw Failure.changed }
        let directory = URL(fileURLWithPath: String(lines[0]), isDirectory: true)
        for marker in [
            "MERGE_HEAD", "CHERRY_PICK_HEAD", "REVERT_HEAD", "rebase-merge", "rebase-apply", "sequencer",
            "BISECT_START",
        ] {
            if FileManager.default.fileExists(atPath: directory.appendingPathComponent(marker).path) {
                throw Failure.busy
            }
        }
        return directory
    }

    private static func changedPaths(
        at root: String, cached: Bool, mode: GitCommand.Mode = .inspection
    ) async throws -> [String] {
        var args = [
            "diff", "--name-only", "--no-renames", "--no-ext-diff", "--no-textconv", "--ignore-submodules=dirty", "-z",
        ]
        if cached {
            args.append("--cached")
        } else {
            args = try await GitReader.configuration(at: root).overrides + args
        }
        return try decodePaths(await GitCommand.output(at: root, args + ["--"], mode: mode))
    }

    private static func decodePaths(_ data: Data) throws -> [String] {
        try data.split(separator: 0).map { bytes in
            guard let path = String(data: bytes, encoding: .utf8), !path.hasPrefix("/"),
                !path.split(separator: "/").contains(".."), !path.hasSuffix("/"),
                path.rangeOfCharacter(from: CharacterSet.controlCharacters.union(.newlines)) == nil
            else { throw Failure.unsupported }
            let name = (path as NSString).lastPathComponent.lowercased()
            let privateNames = [
                ".env", ".netrc", ".npmrc", "credentials.json", "secrets.plist", "key.properties", "local.properties",
                "id_rsa", "id_ed25519", "google-services.json", "googleservice-info.plist",
            ]
            let privateTypes = ["key", "p8", "pem", "p12", "pfx", "jks", "keystore", "mobileprovision"]
            if privateNames.contains(name) || (name.hasPrefix(".env.") && name != ".env.example")
                || privateTypes.contains((name as NSString).pathExtension)
                || ToolInstallation.containsSensitiveText(path)
            {
                throw Failure.sensitive
            }
            return path
        }
    }

    private static func fingerprint(_ paths: [String], at root: String) throws -> Data {
        var digest = SHA256()
        for path in paths {
            try Task.checkCancellation()
            let url = URL(fileURLWithPath: root).appendingPathComponent(path)
            var info = stat()
            digest.update(data: Data(path.utf8))
            if lstat(url.path, &info) != 0 {
                guard errno == ENOENT else { throw Failure.unsupported }
                digest.update(data: Data([0]))
                continue
            }
            digest.update(data: Data("\0\(info.st_mode) \(info.st_size)\0".utf8))
            switch info.st_mode & S_IFMT {
            case S_IFREG:
                let file = try FileHandle(forReadingFrom: url)
                defer { try? file.close() }
                while let data = try file.read(upToCount: 256 * 1024), !data.isEmpty {
                    try Task.checkCancellation()
                    digest.update(data: data)
                }
            case S_IFLNK:
                digest.update(data: Data(try FileManager.default.destinationOfSymbolicLink(atPath: url.path).utf8))
            default: throw Failure.unsupported
            }
        }
        return Data(digest.finalize())
    }

    static func commit(_ plan: Plan, message: String) async throws {
        let message = message.trimmed
        guard !message.isEmpty, !message.utf8.contains(0) else { throw Failure.message }
        try Task.checkCancellation()
        do {
            try await performCommit(plan, message: message)
        } catch let failure as Failure {
            throw failure
        } catch GitCommand.Failure.timedOut, GitCommand.Failure.cancelled, GitCommand.Failure.tooLarge {
            throw Failure.uncertain
        } catch {
            throw Failure.failed
        }
    }

    private static func performCommit(_ plan: Plan, message: String) async throws {
        let manager = FileManager.default
        let directory = plan.gitDirectory
        guard PathTools.identity(plan.root) == plan.rootIdentity,
            PathTools.identity(directory.path) == plan.directoryIdentity
        else { throw Failure.changed }
        // Reserve Git's regular index lock. Commit through a private copy so a
        // failed add, rejected hook or cancelled preview never stages user files.
        let index = directory.appendingPathComponent("index")
        let lock = directory.appendingPathComponent("index.lock")
        let scratch = directory.appendingPathComponent("appshelf-\(UUID().uuidString)")
        let list = scratch.appendingPathExtension("paths")
        do { try Data().write(to: lock, options: .withoutOverwriting) } catch { throw Failure.busy }
        defer {
            try? manager.removeItem(at: list)
            try? manager.removeItem(at: scratch)
            try? manager.removeItem(at: lock)
        }
        try await validate(plan)
        if manager.fileExists(atPath: index.path) {
            let info = try index.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true else { throw Failure.unsupported }
            try manager.copyItem(at: index, to: scratch)
        }
        let mode = GitCommand.Mode.commit(index: scratch.path)
        if plan.scope != .staged {
            try Data((plan.paths.joined(separator: "\0") + "\0").utf8).write(to: list, options: .withoutOverwriting)
            _ = try await GitCommand.output(
                at: plan.root,
                ["--literal-pathspecs", "add", "--pathspec-from-file=\(list.path)", "--pathspec-file-nul"],
                timeout: 60, mode: mode)
            let added = try await changedPaths(at: plan.root, cached: true, mode: mode)
            guard added.sorted() == plan.paths.sorted() else { throw Failure.changed }
            try await validate(plan)
        }
        try await confirmRevision(plan)
        try Task.checkCancellation()
        // Once Git starts updating references, let it finish and publish the
        // matching index even if the initiating window has since closed.
        _ = try await Task.detached {
            try await GitCommand.output(
                at: plan.root, ["commit", "--quiet", "-m", message], timeout: 120, mode: mode)
        }.value
        guard rename(scratch.path, index.path) == 0 else { throw Failure.index }
    }

    private static func confirmRevision(_ plan: Plan) async throws {
        let head: String
        do {
            let revision = try await GitCommand.output(at: plan.root, ["rev-parse", "--verify", "--quiet", "HEAD"])
            head = String(decoding: revision, as: UTF8.self).trimmed
        } catch GitCommand.Failure.exit(1) {
            head = ""  // Unborn branch
        }
        guard head == plan.head,
            let branch = try? await GitCommand.output(at: plan.root, ["symbolic-ref", "HEAD"]),
            branch == Data("refs/heads/\(plan.branch)\n".utf8)
        else { throw Failure.changed }
    }

    private static func validate(_ plan: Plan) async throws {
        let current = try await prepare(
            for: plan.location, expected: plan.expected, includeUntracked: plan.scope == .all)
        guard current.rootIdentity == plan.rootIdentity, current.directoryIdentity == plan.directoryIdentity,
            current.scope == plan.scope, current.paths == plan.paths, current.contents == plan.contents
        else { throw Failure.changed }
    }
}
