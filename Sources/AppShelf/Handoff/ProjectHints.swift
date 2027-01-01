import Darwin
import Foundation

/// A filename-only inspection. Documents are relative to the tool's working
/// directory. Suggested commands always belong to the project itself.
struct ProjectHints: Equatable, Sendable {
    var stack = ""
    var documents: [String] = []
    var checks: [String] = []

    static func inspect(projectPath: String, targetPath: String) async -> ProjectHints {
        guard !Task.isCancelled, let target = components(targetPath), let project = components(projectPath),
            project.starts(with: target)
        else { return ProjectHints() }

        // Pin both directories so a symlink swap cannot redirect later marker checks.
        let flags = O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY
        let root = open("/" + target.joined(separator: "/"), flags)
        guard root >= 0 else { return ProjectHints() }
        defer { close(root) }
        let relative = project.dropFirst(target.count).joined(separator: "/")
        let directory = openat(root, relative.isEmpty ? "." : relative, flags)
        guard directory >= 0, !Task.isCancelled else {
            if directory >= 0 { close(directory) }
            return ProjectHints()
        }
        defer { close(directory) }

        var hints = identify(directory)
        for name in ["AGENTS.md", "README.md", "CONTRIBUTING.md", "CLAUDE.md"] {
            if exists(root, name) { hints.documents.append(name) }
            if !relative.isEmpty, exists(directory, name) { hints.documents.append(relative + "/" + name) }
        }
        return Task.isCancelled ? ProjectHints() : hints
    }

    private static func components(_ path: String) -> [String]? {
        guard path.hasPrefix("/"), path.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        var parts = path.split(separator: "/").map(String.init)
        guard !parts.isEmpty, !parts.contains("."), !parts.contains("..") else { return nil }
        // The system temporary directories use these aliases on macOS.
        if parts.first == "var" || parts.first == "tmp" { parts.insert("private", at: 0) }
        return parts
    }

    private static func exists(_ directory: Int32, _ name: String, _ type: mode_t = S_IFREG) -> Bool {
        var info = stat()
        return fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) == 0 && info.st_mode & S_IFMT == type
    }

    private static func identify(_ directory: Int32) -> ProjectHints {
        func file(_ name: String) -> Bool { exists(directory, name) }
        func folder(_ name: String) -> Bool { exists(directory, name, S_IFDIR) }
        if file("pubspec.yaml") {
            let hosts = ["ios", "android", "macos", "linux", "windows", "web"]
            guard file(".metadata") || hosts.contains(where: folder) else {
                // A pubspec alone may also describe a pure Dart package.
                return ProjectHints(stack: "Dart / Flutter")
            }
            let checks = folder("test") ? ["flutter analyze", "flutter test"] : ["flutter analyze"]
            return ProjectHints(stack: "Flutter", checks: checks)
        }
        if file("Package.swift") {
            return ProjectHints(stack: "SwiftPM", checks: folder("Tests") ? ["swift test"] : ["swift build"])
        }
        if hasXcodeProject(directory) { return ProjectHints(stack: "Xcode") }
        if file("Cargo.toml") { return ProjectHints(stack: "Rust", checks: ["cargo check"]) }
        if file("go.mod") { return ProjectHints(stack: "Go", checks: ["go test ./..."]) }
        if file("build.gradle.kts") || file("build.gradle") { return ProjectHints(stack: "Gradle") }
        if file("pyproject.toml") { return ProjectHints(stack: "Python") }
        if file("tsconfig.json") { return ProjectHints(stack: "TypeScript") }
        if file("package.json") { return ProjectHints(stack: "JavaScript / Node.js") }
        return ProjectHints()
    }

    /// Xcode packages have variable names. Bound the directory listing and
    /// never descend into a package or guess a scheme.
    private static func hasXcodeProject(_ directory: Int32) -> Bool {
        let copy = dup(directory)
        guard copy >= 0 else { return false }
        guard let stream = fdopendir(copy) else {
            close(copy)
            return false
        }
        defer { closedir(stream) }
        for _ in 0..<256 {
            guard !Task.isCancelled, let entry = readdir(stream) else { break }
            let length = Int(entry.pointee.d_namlen)
            let name = withUnsafeBytes(of: &entry.pointee.d_name) { String(decoding: $0.prefix(length), as: UTF8.self) }
            if !name.hasPrefix("."), name.hasSuffix(".xcodeproj") || name.hasSuffix(".xcworkspace"),
                exists(directory, name, S_IFDIR)
            {
                return true
            }
        }
        return false
    }
}
