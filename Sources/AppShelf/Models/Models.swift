import Foundation

enum DevTool: String, CaseIterable, Codable, Sendable {
    case codex = "Codex"
    case cursor = "Cursor"
}

struct Product: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var aliases = ""
    var platform = ""
    var bundleID = ""
    var iconPath = ""
    var favorite = false
    var archived = false
    var lastOpened: Date?
    var preferredTool: DevTool?
    var workspaces: [Workspace] = []
    var selectedWorkspaceID: UUID?
    var agreements: [Agreement] = []

    var active: Workspace? { workspaces.first { $0.id == selectedWorkspaceID } ?? workspaces.first }
}

struct Workspace: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var path: String  // absolute project directory
    var root = ""  // git working tree root, if known
    var label = ""
    var remoteName = ""
    var remoteWeb = ""
    var openRoot = false
    var identity = ""
    var progress = ""
    var nextStep = ""
    var acceptance = ""
    var savedBranch = ""
    var savedHead = ""
    var savedAt: Date?
    var target: String { openRoot && !root.isEmpty ? root : path }

    // A direct read defaults to the project. Only the library knows whether
    // a saved scan directory also authorizes looking for a parent repository.
    var gitBoundary: String { root.nonEmpty ?? path }

    // Relocating a project preserves its UUID but invalidates the old Git state.
    struct Location: Hashable, Sendable {
        let id: UUID
        let path: String
        let root: String
        let identity: String
    }
    var location: Location { Location(id: id, path: path, root: gitBoundary, identity: identity) }
}

struct GitSnapshot: Equatable, Sendable {
    var root = ""
    var branch = ""
    var head = ""
    var upstream = ""
    var staged = 0
    var unstaged = 0
    var untracked = 0
    var conflicts = 0
    var changes = 0
    var ahead: Int?
    var behind: Int?
    var lastCommit: Date?
    var commitSubject = ""
    var changedPaths: [String] = []  // Repo-relative display sample, not a complete diff.
    var remotes: [String: String] = [:]  // remote name -> sanitized web URL only
    var error: String?
    var directoryUnavailable = false
    var checkedAt = Date()
    var fingerprint = ""
    var repositoryStamp: RepositoryStamp?

    var isDetached: Bool { branch == "分离 HEAD" }
    var canQuickCommit: Bool {
        error == nil && !branch.isEmpty && !isDetached && conflicts == 0 && changes > 0
    }

    func branchWarning(for workspace: Workspace, previous: GitSnapshot?) -> String? {
        if isDetached { return "请先切换到开发分支再提交。" }
        if !workspace.savedBranch.isEmpty, workspace.savedBranch != branch {
            return "上次进度保存在 \(workspace.savedBranch)，请核对当前分支。"
        }
        if let old = previous?.branch.nonEmpty, old != branch {
            return "分支已从 \(old) 切换到 \(branch)。"
        }
        return nil
    }

    // These fields drive the card's status line. Detail and handoff views need
    // the full snapshot, including the read time and the working tree fingerprint.
    struct CardStatus: Equatable {
        let branch: String
        let changes: Int
        let conflicts: Int
        let error: String?
        let directoryUnavailable: Bool
    }

    var cardStatus: CardStatus {
        CardStatus(
            branch: branch, changes: changes, conflicts: conflicts, error: error,
            directoryUnavailable: directoryUnavailable)
    }

    // Keep in sync with LibraryScope.includes and LibraryQuery.fields.
    func matchesQueryFields(of other: Self?) -> Bool {
        root == (other?.root ?? "") && branch == (other?.branch ?? "")
            && remotes == (other?.remotes ?? [:]) && (changes > 0) == ((other?.changes ?? 0) > 0)
    }
}

struct Agreement: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var kind: String  // 隐私政策, 用户协议, 技术支持
    var language = "简体中文"
    var version = ""
    var sourceRoot = ""
    var sourceFile = ""  // relative to sourceRoot
    var repoWeb = ""
    var sourceNote = ""
    var url = ""
    var applicable = true
    var confirmedAt: Date?
    var revision = UUID()
    var check: LinkCheck?
    var lastAttempt: LinkCheck?  // Last inconclusive attempt, without losing the prior result
}

struct LinkCheck: Codable, Equatable, Sendable {
    var status: String
    var code: Int?
    var finalURL = ""
    var date = Date()
    var detail = ""
}
