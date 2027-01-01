import Darwin
import Foundation

/// Cheap hints for a targeted refresh. Never trust them for commits or handoff.
/// Keep the baseline from *before* Git ran so edits during a read are rechecked.
struct RepositoryStamp: Equatable, Sendable {
    private struct Entry: Equatable, Sendable {
        let inode: UInt64
        let mode: mode_t
        let seconds: Int
        let nanos: Int

        init?(_ path: String) {
            var info = stat()
            guard path.withCString({ fstatat(AT_FDCWD, $0, &info, AT_SYMLINK_NOFOLLOW) }) == 0 else { return nil }
            inode = info.st_ino
            mode = info.st_mode
            seconds = info.st_mtimespec.tv_sec
            nanos = info.st_mtimespec.tv_nsec
        }
    }

    private let entries: [Entry?]
    private let linkedWorktree: Bool
    let root: String

    private static func isCanonical(_ path: String) -> Bool {
        let resolved = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
        // Foundation can shorten the system aliases even for physical paths.
        return path == resolved
            || ((resolved.hasPrefix("/tmp/") || resolved.hasPrefix("/var/")) && path == "/private" + resolved)
    }

    init?(_ location: Workspace.Location, scanRoot: String? = nil) {
        let identity = PathTools.identity(location.path)
        guard !identity.isEmpty, location.identity.isEmpty || identity == location.identity else { return nil }
        var root = location.root
        // A saved scan can cover a native subproject such as <repository>/ios.
        // Never widen a manual binding or walk above the selected scan directory.
        if let scanRoot, root == location.path, !location.identity.isEmpty,
            root.hasPrefix(scanRoot + "/"), scanRoot.hasPrefix("/"), scanRoot != NSHomeDirectory(),
            scanRoot != "/", Self.isCanonical(root)
        {
            var folder = root
            while folder == scanRoot || folder.hasPrefix(scanRoot + "/") {
                if Entry(folder + "/.git") != nil {
                    root = folder
                    break
                }
                folder = (folder as NSString).deletingLastPathComponent
            }
        }
        self.root = root
        var entries = [Entry(location.path)]
        if root != location.path {
            guard PathTools.contains(root, location.path) else { return nil }
            entries.append(Entry(root))
        }
        let marker = root + "/.git"
        let git = Entry(marker)
        entries.append(git)
        if let git, git.mode & S_IFMT == S_IFDIR {
            for name in ["config", "HEAD", "index", "logs/HEAD", "FETCH_HEAD", "packed-refs"] {
                entries.append(Entry(marker + "/" + name))
            }
        }
        // Worktree pointers can refer outside the authorized directory. Let
        // Git resolve those pointers on a slower cadence, not the file probe.
        linkedWorktree = git.map { $0.mode & S_IFMT == S_IFREG } ?? false
        self.entries = entries
    }

    static func changed(
        _ targets: Set<Workspace.Location>, since previous: [UUID: GitSnapshot],
        scanRoots: [Workspace.Location: String], now: Date = .now
    ) async
        -> [Workspace.Location]
    {
        var changed: [Workspace.Location] = []
        var oldest: (location: Workspace.Location, checked: Date)?
        for location in targets {
            if Task.isCancelled { break }
            let prior = previous[location.id]
            let stamp = RepositoryStamp(location, scanRoot: scanRoots[location])
            if prior == nil || prior?.repositoryStamp != stamp
                || (stamp?.linkedWorktree == true && now.timeIntervalSince(prior?.checkedAt ?? .distantPast) >= 12)
            {
                changed.append(location)
            } else if let prior, !prior.root.isEmpty, now.timeIntervalSince(prior.checkedAt) >= 120,
                prior.checkedAt < (oldest?.checked ?? .distantFuture)
            {
                oldest = (location, prior.checkedAt)
            }
        }
        // Editing a tracked file in place can leave both directory and Git
        // timestamps untouched. Recheck one old repository per idle pass.
        if changed.isEmpty, let oldest { changed.append(oldest.location) }
        return changed
    }
}
