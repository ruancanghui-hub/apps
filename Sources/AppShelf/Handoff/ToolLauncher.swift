import AppKit

enum HandoffError: LocalizedError {
    case directory, outdated, noPrefill, launch, copy, changed
    case unavailable(DevTool)
    case git(String)

    var errorDescription: String? {
        switch self {
        case .directory: "目录不可用或已被替换，请到工作区重新关联。"
        case .outdated: "进度对应的分支或提交已变化，请先核对旧进度。"
        case .noPrefill: "内容可能含敏感信息或过长。请检查文字后手动复制。"
        case .launch: "打开请求失败，请检查工具设置或复制路径和交接单。"
        case .copy: "无法写入剪贴板，请重试。"
        case .changed: "工作区或 Git 状态已变化，请重新核对并生成预览。"
        case .unavailable(let tool): "找不到 \(tool.rawValue) 入口。请在设置里指定应用，或手动复制。"
        case .git(let reason): "\(reason)。请重新检查 Git 状态。"
        }
    }
}

struct HandoffTarget: Equatable {
    let productID: UUID
    let workspaceID: UUID
    let path: String
    let projectIdentity: String
    let targetIdentity: String
    let projectPath: String
    let root: String

    init(_ product: Product) throws {
        guard let space = product.active, space.target != "/",
            !space.identity.isEmpty, PathTools.identity(space.path) == space.identity,
            PathTools.contains(space.target, space.path)
        else { throw HandoffError.directory }
        let identity = PathTools.identity(space.target)
        guard !identity.isEmpty else { throw HandoffError.directory }
        productID = product.id
        workspaceID = space.id
        path = space.target
        projectIdentity = space.identity
        targetIdentity = identity
        projectPath = space.path
        root = space.root
    }

    func verifyRoot(_ git: GitSnapshot) throws {
        if path != projectPath, git.root != path { throw HandoffError.directory }
        if !root.isEmpty, !git.root.isEmpty, root != git.root { throw HandoffError.changed }
    }
}

struct HandoffDraft: Equatable {
    var progress: String
    var nextStep: String
    var acceptance: String
    var documents: Set<String> = []

    init(_ workspace: Workspace?) {
        progress = workspace?.progress ?? ""
        nextStep = workspace?.nextStep ?? ""
        acceptance = workspace?.acceptance ?? ""
    }

    var notes: String {
        [("上次进度", progress), ("下一步", nextStep), ("验收要求", acceptance)]
            .filter { !$0.1.trimmed.isEmpty }
            .map { "\($0.0)　\($0.1.trimmed)" }.joined(separator: "\n")
    }

    func save(in space: inout Workspace, snapshot: GitSnapshot, at date: Date = Date()) {
        space.progress = progress
        space.nextStep = nextStep
        space.acceptance = acceptance
        space.savedAt = date
        space.savedBranch = snapshot.branch
        space.savedHead = snapshot.head
    }

    static func isOutdated(_ space: Workspace, snapshot: GitSnapshot) -> Bool {
        guard space.savedAt != nil else { return false }
        return space.savedBranch != snapshot.branch || space.savedHead != snapshot.head
    }

    static func availableDocuments(at target: String) -> [String] {
        guard target.hasPrefix("/"), target != "/" else { return [] }
        return ["AGENTS.md", "README.md", "CONTRIBUTING.md", "CLAUDE.md"].filter { name in
            let file = URL(fileURLWithPath: target).appendingPathComponent(name)
            guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            else { return false }
            return values.isRegularFile == true && values.isSymbolicLink != true
        }
    }
}

/// A second status read must match the file set and progress shown in the preview.
struct HandoffPreview: Identifiable {
    let id = UUID()
    let target: HandoffTarget
    let tool: DevTool
    let snapshot: GitSnapshot
    let savedAt: Date?
    let text: String

    init(product: Product, tool: DevTool, draft: HandoffDraft, git: GitSnapshot) throws {
        guard let space = product.active else { throw HandoffError.directory }
        let target = try HandoffTarget(product)
        try target.verifyRoot(git)
        if let problem = git.error, problem != "未关联 Git" { throw HandoffError.git(problem) }
        guard !HandoffDraft.isOutdated(space, snapshot: git) else { throw HandoffError.outdated }
        if !draft.documents.isEmpty,
            !draft.documents.isSubset(of: HandoffDraft.availableDocuments(at: target.path))
        {
            throw HandoffError.changed
        }

        self.target = target
        self.tool = tool
        snapshot = git
        savedAt = space.savedAt
        var lines = ["\(product.name) · \(space.title)", "工作目录　\(target.path)"]
        if target.path != target.projectPath { lines.append("工程目录　\(target.projectPath)") }
        lines.append(Self.summary(git))
        if !draft.documents.isEmpty {
            lines.append("请先查看 " + draft.documents.sorted().joined(separator: "、"))
        }
        if !draft.notes.isEmpty { lines.append(draft.notes) }
        lines.append("请先确认工作目录，保留现有改动。完成后列出改动和验证结果，不要自行提交或推送。")
        text = lines.joined(separator: "\n")
    }

    static func summary(_ git: GitSnapshot) -> String {
        if let error = git.error { return error }
        let revision = git.head.isEmpty ? "无提交" : String(git.head.prefix(8))
        let status = git.changes == 0 ? "无本地改动" : "\(git.changes) 项改动"
        let conflict = git.conflicts == 0 ? "" : "，含 \(git.conflicts) 项冲突"
        return "\(git.branch) · \(revision) · \(status)\(conflict)"
    }

    func matches(_ other: Self) -> Bool {
        target == other.target && tool == other.tool && text == other.text && savedAt == other.savedAt
            && snapshot.branch == other.snapshot.branch && snapshot.head == other.snapshot.head
            && snapshot.error == other.snapshot.error && snapshot.root == other.snapshot.root
            && snapshot.fingerprint == other.snapshot.fingerprint
    }
}

@MainActor
enum ToolLauncher {
    static func refreshed(store: LibraryStore, product: Product) async throws -> GitSnapshot {
        let target = try HandoffTarget(product)
        guard let space = product.active else { throw HandoffError.directory }
        let git = await store.refresh(space)
        try Task.checkCancellation()
        guard let current = store.products.first(where: { $0.id == product.id }),
            try HandoffTarget(current) == target, current.name == product.name,
            current.active?.savedAt == space.savedAt
        else { throw HandoffError.changed }
        try target.verifyRoot(git)
        return git
    }

    static func open(store: LibraryStore, product: Product, tool: DevTool) async {
        do {
            let target = try HandoffTarget(product)
            if target.projectPath != target.path { _ = try await refreshed(store: store, product: product) }
            guard let current = store.products.first(where: { $0.id == product.id }),
                try HandoffTarget(current) == target
            else { throw HandoffError.changed }
            try await launch(store: store, target: target, tool: tool, prompt: nil)
        } catch is CancellationError {
            return
        } catch {
            store.toast(error.localizedDescription)
        }
    }

    static func launch(store: LibraryStore, target: HandoffTarget, tool: DevTool, prompt: String?) async throws {
        guard let app = ToolInstallation.locate(tool) else { throw HandoffError.unavailable(tool) }
        do {
            try await app.launch(path: target.path, prompt: prompt)
        } catch let reason as HandoffError {
            throw reason
        } catch {
            // Never display a system error containing the deep link and its prompt.
            throw HandoffError.launch
        }
        store.markOpened(target.productID)
        store.toast("已请求打开 \(tool.rawValue)，请核对目标目录。")
    }

    static func copy(_ text: String, to pasteboard: NSPasteboard = .general) throws {
        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else { throw HandoffError.copy }
    }
}
