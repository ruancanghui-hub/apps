import Foundation

/// The model works on a filtered copy of the current files, including local edits and new
/// files. The disposable repository is only a diff base for feature_check.py.
struct MonetizationWorkspace {
    typealias Failure = MonetizationRunner.Failure
    private let live: URL
    private let rootID: UInt64
    let work: URL
    private let original: [String: Data]
    var flutter: Bool { original["pubspec.yaml"] != nil }

    // URL.resolvingSymlinksInPath shortens /private/var to /var on macOS, whereas
    // both the directory enumerator and the app-server return canonical paths.
    static func canonical(_ url: URL) throws -> URL {
        guard let p = realpath(url.path, nil) else { throw Failure.project }
        defer { free(p) }
        return URL(filePath: String(cString: p))
    }

    init(project: URL, temporary: URL) throws {
        let root = try Self.canonical(project)
        guard project.isFileURL, root.path != "/", root.path != NSHomeDirectory(),
            !temporary.path.hasPrefix(root.path + "/"), let rootID = Self.directoryID(root)
        else { throw Failure.project }
        self.rootID = rootID
        live = root
        work = try Self.canonical(temporary).appending(path: "project", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
        original = try Self.snapshot(root, copyingTo: work)
        guard
            flutter || original["Package.swift"] != nil
                || original.keys.contains(where: { $0.hasSuffix(".xcodeproj/project.pbxproj") })
        else { throw Failure.project }
        if flutter {
            try git(["init", "--quiet"])
            // Only editable files need a baseline. Never duplicate fonts/audio in Git's object database.
            let exclusions = Self.resources.sorted().map { "*.\($0)" }.joined(separator: "\n")
            try Data((exclusions + "\n").utf8).write(to: work.appending(path: ".git/info/exclude"))
            try git(["add", "--all"])
            try git(["commit", "--quiet", "-m", "AppShelf isolated baseline"])
        }
    }

    private func git(_ arguments: [String], cwd: URL? = nil, output: FileHandle? = nil) throws {
        try Task.checkCancellation()
        let process = Process()
        process.currentDirectoryURL = cwd ?? work
        process.executableURL = URL(filePath: "/usr/bin/git")
        process.arguments =
            [
                "-c", "core.hooksPath=/dev/null", "-c", "user.name=AppShelf",
                "-c", "user.email=local@invalid",
            ] + arguments
        process.environment = [
            "PATH": "/usr/bin:/bin", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_TERMINAL_PROMPT": "0",
        ]
        process.standardOutput = output ?? FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == (output == nil ? 0 : 1) else { throw Failure.project }
    }

    private static let skip: Set<String> = [
        "pods", "deriveddata", "build", "dist", "node_modules", "vendor", "coverage", "xcuserdata",
        "ephemeral", "fastlane", "secrets", "credentials", "certificates", "backups", "private_keys",
    ]
    private static let source: Set<String> = ["dart", "swift", "m", "mm", "kt", "java"]
    private static let editable = source.union([
        "h", "yaml", "pbxproj", "xcconfig", "xcprivacy", "xcworkspacedata", "xcscheme",
        "plist", "strings", "stringsdict", "xcstrings", "storekit", "resolved", "arb", "xml", "json",
        "gradle", "kts", "storyboard", "xib", "xcintentdefinition", "xcdatamodel", "podspec",
    ])
    private static let resources: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "svg", "otf", "ttf", "webm", "wav", "mp3", "m4a", "lottie", "riv",
    ]
    private static let forbidden = [
        "googleservice-info", "google-services", "firebase_options", "authkey_", "credentials", "password",
        "secrets.", "secret.", "api_key", "apikey", "service-account", "privatekey", "keychain-db",
        "generated.xcconfig", "generatedpluginregistrant", "local.properties", "exportoptions",
    ]
    private static let privateText = try! NSRegularExpression(
        pattern:
            #"(?i)-----BEGIN [A-Z ]*PRIVATE KEY-----|\b(?:sk-|gh[pousr]_|github_pat_|xox[baprs]-|AIza)[\w-]{10,}|\bBearer\s+[a-z0-9._-]{12,}|\b\w+://[^\s/]+@|(?:api[-_]?key|secret|password|token|private[-_]?key)["']?\s*[:=]\s*["']?[a-z0-9._/-]{12,}|\b(?:api[-_]?key|password|token)</key>\s*<string>"#
    )

    private static func snapshot(_ root: URL, copyingTo destination: URL? = nil) throws -> [String: Data] {
        let manager = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey]
        var unreadable = false
        guard
            let entries = manager.enumerator(
                at: root, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles],
                errorHandler: { _, _ in
                    unreadable = true
                    return false
                })
        else { throw Failure.project }
        var result: [String: Data] = [:]
        var size = 0
        var assetBytes = 0
        for case let file as URL in entries {
            try Task.checkCancellation()
            let flags = try file.resourceValues(forKeys: keys)
            let name = file.lastPathComponent.lowercased()
            if flags.isSymbolicLink == true || skip.contains(name) || forbidden.contains(where: name.contains) {
                if flags.isDirectory == true && flags.isSymbolicLink != true { entries.skipDescendants() }
                continue
            }
            if flags.isDirectory == true {
                if manager.fileExists(atPath: file.appending(path: ".git").path) { entries.skipDescendants() }
                continue
            }
            let path = String(file.path.dropFirst(root.path.count + 1))
            let ext = file.pathExtension.lowercased()
            let isSource =
                editable.contains(ext) || ["podfile", "agents.md", "podfile.lock", "pubspec.lock"].contains(name)
            let isResource =
                resources.contains(ext)
                && path.lowercased().range(
                    of: #"(^|/)(assets|fonts|images|resources|[^/]+\.xcassets)/"#, options: .regularExpression) != nil
            guard flags.isRegularFile == true, isSource || (destination != nil && isResource),
                !path.hasPrefix("/"), path.rangeOfCharacter(from: .controlCharacters) == nil,
                !path.contains("\\"), file.path.hasPrefix(root.path + "/")
            else { continue }
            guard let count = flags.fileSize else { throw Failure.project }
            if !isSource, let destination {
                // Assets are only inputs to the build. Copy without buffering their contents in RAM.
                guard count <= 256 * 1024 * 1024, assetBytes + count <= 1024 * 1024 * 1024 else {
                    throw Failure.project
                }
                assetBytes += count
                let copy = destination.appending(path: path)
                try manager.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
                try manager.copyItem(at: file, to: copy)
                guard try copy.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false
                else { throw Failure.unsafe }
                continue
            }
            guard count <= 24 * 1024 * 1024, result.count < 30_000,
                size + count < 512 * 1024 * 1024
            else { throw Failure.project }
            size += count
            let data = try Data(contentsOf: file)
            guard let text = String(data: data, encoding: .utf8),
                privateText.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) == nil
            else { continue }
            result[path] = data
            if let destination {
                let copy = destination.appending(path: path)
                try manager.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: copy, options: .withoutOverwriting)
            }
        }
        guard !unreadable else { throw Failure.project }
        return result
    }

    /// Work exclusively from measured changes. A path in model output never becomes a write target.
    func finish(reported: [String], patchFolder: URL?) throws -> (files: [String], patch: URL?) {
        let after = try Self.snapshot(work)
        guard original.keys.allSatisfy({ after[$0] != nil }) else { throw Failure.unsafe }
        let files = after.keys.filter { original[$0] != after[$0] }.sorted()
        guard files.contains(where: Self.isImplementation) else { throw Failure.noCode }
        let generated = Set(["pubspec.lock", "Podfile.lock", "Package.resolved"])
        let manual = files.filter { !generated.contains(($0 as NSString).lastPathComponent) }
        let claimed = Set(reported.map { $0.hasPrefix("./") ? String($0.dropFirst(2)) : $0 })
        guard files.count <= 120, Set(manual).isSubset(of: claimed), claimed.isSubset(of: Set(files)) else {
            throw Failure.mismatch
        }
        // Check every destination first, before touching the user's project.
        for path in files {
            guard !path.lowercased().hasSuffix("agents.md"), let updated = after[path],
                updated.count <= 8 * 1024 * 1024,
                Self.protectedSettings(original[path]) == Self.protectedSettings(updated)
            else { throw Failure.unsafe }
            try checkBaseline(path)
        }
        try Task.checkCancellation()
        if let patchFolder {
            let patch = try savePatch(files, after: after, in: patchFolder)
            return (files, patch)
        }
        var applied = [String]()
        do {
            for path in files {
                try Task.checkCancellation()
                let url = live.appending(path: path)
                try checkBaseline(path)
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try checkBaseline(path)
                try after[path]!.write(to: url, options: original[path] == nil ? .withoutOverwriting : .atomic)
                applied.append(path)
            }
        } catch {
            // Roll back only our own writes. Do not undo a concurrent edit, even on failure.
            var recovered = true
            for path in applied.reversed() {
                do {
                    let url = live.appending(path: path)
                    guard try Self.canonical(url).path == url.path,
                        try Data(contentsOf: url) == after[path]
                    else { throw Failure.conflict }
                    if let previous = original[path] {
                        try previous.write(to: url, options: .atomic)
                    } else {
                        try FileManager.default.removeItem(at: url)
                    }
                } catch { recovered = false }
            }
            guard recovered else { throw Failure.partial }
            throw error
        }
        return (files, nil)
    }

    /// Build the diff from two measured trees, never from a Git index supplied by the model.
    private func savePatch(_ files: [String], after: [String: Data], in folder: URL) throws -> URL {
        let manager = FileManager.default
        let temp = work.deletingLastPathComponent()
        for (prefix, snapshot) in [("a", original), ("b", after)] {
            let root = temp.appending(path: prefix)
            try manager.createDirectory(at: root, withIntermediateDirectories: false)
            for file in files {
                guard let data = snapshot[file] else { continue }
                let url = root.appending(path: file)
                try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url, options: .withoutOverwriting)
            }
        }
        let file = temp.appending(path: "proposal.patch")
        try Data().write(to: file, options: .withoutOverwriting)
        let writer = try FileHandle(forWritingTo: file)
        defer { try? writer.close() }
        try git(
            ["diff", "--no-index", "--no-prefix", "--no-ext-diff", "--binary", "--", "a", "b"],
            cwd: temp, output: writer)
        try Task.checkCancellation()
        try manager.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let dest = folder.appending(path: "\(UUID().uuidString).patch")
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        try manager.moveItem(at: file, to: dest)
        return dest
    }

    private static func isImplementation(_ path: String) -> Bool {
        let lower = path.lowercased()
        return source.contains((lower as NSString).pathExtension) && lower != "package.swift"
            && !lower.hasSuffix("_test.dart") && !lower.hasSuffix("tests.swift")
            && !lower.split(separator: "/").contains(where: {
                $0 == "test" || $0.hasSuffix("tests") || $0 == "integration_test"
            })
    }

    private static func protectedSettings(_ data: Data?) -> [String] {
        guard let data else { return [] }
        let keys = [
            "PRODUCT_BUNDLE_IDENTIFIER", "DEVELOPMENT_TEAM", "CODE_SIGN_", "PROVISIONING_PROFILE",
            "CURRENT_PROJECT_VERSION", "MARKETING_VERSION", "shellScript =", "CFBundleIdentifier",
        ]
        return String(decoding: data, as: UTF8.self).components(separatedBy: .newlines)
            .filter { line in keys.contains(where: line.contains) }.sorted()
    }

    private static func directoryID(_ directory: URL) -> UInt64? {
        var info = stat()
        guard lstat(directory.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return nil }
        return info.st_ino
    }

    private func checkBaseline(_ path: String) throws {
        guard Self.directoryID(live) == rootID else { throw Failure.conflict }
        var url = live
        for name in path.split(separator: "/").dropLast() {
            url.append(path: String(name))
            var info = stat()
            if lstat(url.path, &info) == 0 {
                guard info.st_mode & S_IFMT == S_IFDIR,
                    !FileManager.default.fileExists(atPath: url.appending(path: ".git").path)
                else { throw Failure.conflict }
            } else if errno != ENOENT {
                throw Failure.conflict
            }
        }
        let file = live.appending(path: path)
        var info = stat()
        if lstat(file.path, &info) == 0 {
            guard info.st_mode & S_IFMT == S_IFREG, let before = original[path],
                try Data(contentsOf: file) == before
            else { throw Failure.conflict }
        } else if errno != ENOENT || original[path] != nil {
            throw Failure.conflict
        }
    }
}
