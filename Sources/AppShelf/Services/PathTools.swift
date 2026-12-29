import Darwin
import Foundation

enum PathTools {
    static func identity(_ path: String) -> String {
        // attributesOfItem also loads extended attributes, which can block a scan.
        // Follow symlinks and keep the same device:inode format as existing catalogs.
        var info = stat()
        guard path.hasPrefix("/"), !path.contains("\0"),
            FileManager.default.isReadableFile(atPath: path),
            path.withCString({ fstatat(AT_FDCWD, $0, &info, 0) }) == 0,
            info.st_mode & S_IFMT == S_IFDIR
        else { return "" }
        return "\(info.st_dev):\(info.st_ino)"
    }

    static func contains(_ folder: String, _ path: String) -> Bool {
        guard folder.hasPrefix("/"), path.hasPrefix("/") else { return false }
        let base = URL(fileURLWithPath: folder).standardizedFileURL.resolvingSymlinksInPath().path
        let child = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
        return base == "/" || base == child || child.hasPrefix(base + "/")
    }

    static func cleanWeb(_ value: String) -> String {
        guard let parts = URLComponents(string: value), parts.scheme?.lowercased() == "https",
            parts.host?.isEmpty == false, parts.user == nil, parts.password == nil,
            parts.query == nil, parts.fragment == nil
        else { return "" }
        return value
    }
}

extension Workspace {
    var title: String { label.isEmpty ? (path as NSString).lastPathComponent : label }
    func web(_ git: GitSnapshot?) -> String {
        if !remoteWeb.isEmpty { return PathTools.cleanWeb(remoteWeb) }
        guard let remotes = git?.remotes else { return "" }
        if remoteName.isEmpty, remotes.count == 1 { return remotes.values.first ?? "" }
        return remotes[remoteName] ?? ""
    }
}

extension Product {
    var toolLabel: String { preferredTool?.rawValue ?? "跟随设置" }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
