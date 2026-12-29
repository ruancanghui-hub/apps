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

    // Relocating a project preserves its UUID but invalidates the old Git state.
    struct Location: Hashable, Sendable {
        let id: UUID
        let path: String
        let root: String
        let identity: String
    }
    var location: Location { Location(id: id, path: path, root: root, identity: identity) }
}

struct GitSnapshot: Equatable, Sendable {
    var root = ""
    var branch = ""
    var head = ""
    var staged = 0
    var unstaged = 0
    var untracked = 0
    var conflicts = 0
    var changes = 0
    var ahead: Int?
    var behind: Int?
    var lastCommit: Date?
    var remotes: [String: String] = [:]  // remote name -> sanitized web URL only
    var error: String?
    var directoryUnavailable = false
    var checkedAt = Date()
    var fingerprint = ""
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
