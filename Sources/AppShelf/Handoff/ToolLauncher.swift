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
        root = space.gitBoundary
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
            guard try await confirmBranch(store: store, product: product, tool: tool, target: target) else { return }
            try await launch(store: store, target: target, tool: tool, prompt: nil)
        } catch is CancellationError {
            return
        } catch {
            store.toast(error.localizedDescription)
        }
    }

    /// A reviewed task already has a fresh snapshot. Directory-only actions read one here.
    static func confirmBranch(
        store: LibraryStore, product: Product, tool: DevTool,
        current: GitSnapshot? = nil, target: HandoffTarget, confirm: ((String) async throws -> Bool)? = nil
    ) async throws -> Bool {
        guard let space = product.active, target == (try HandoffTarget(product)) else { throw HandoffError.changed }
        let visible = store.workspaceGit(space.id)?.branch.nonEmpty
        let reference = store.branchReference(space.id)?.branch.nonEmpty
        let git: GitSnapshot
        if let current {
            git = current
        } else {
            git = try await refreshed(store: store, product: product)
        }
        let previous = [visible, reference].compactMap { $0 }.first { $0 != git.branch }
        if let problem = git.error {
            guard problem == "未关联 Git", space.root.isEmpty, previous == nil, space.savedBranch.isEmpty
            else { throw HandoffError.git(problem) }
            return true
        }

        var warnings = [String]()
        if let previous { warnings.append("此前显示　\(previous)") }
        if !space.savedBranch.isEmpty, space.savedBranch != git.branch {
            warnings.append("进度保存于　\(space.savedBranch)")
        }
        if git.isDetached { warnings.append("当前处于分离状态，建议先切换到开发分支。") }
        guard !warnings.isEmpty else { return true }

        let message = (["当前　" + HandoffPreview.summary(git)] + warnings + ["", target.path]).joined(separator: "\n")
        if let confirm {
            guard try await confirm(message) else { return false }
        } else {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "打开“\(product.name)”前请核对分支"
            alert.informativeText = message
            alert.addButton(withTitle: "取消").keyEquivalent = "\r"
            alert.addButton(withTitle: "继续用 \(tool.rawValue) 打开")
            guard alert.runModal() == .alertSecondButtonReturn else { return false }
        }
        let checked = try await refreshed(store: store, product: product)
        guard checked.error == nil, checked.root == git.root, checked.branch == git.branch, checked.head == git.head,
            checked.fingerprint == git.fingerprint, try HandoffTarget(product) == target
        else { throw HandoffError.git("确认期间 Git 状态发生变化，已取消打开") }
        return true
    }

    static func launch(store: LibraryStore, target: HandoffTarget, tool: DevTool, prompt: String?) async throws {
        guard let app = ToolInstallation.locate(tool) else { throw HandoffError.unavailable(tool) }
        let openingBranch = store.workspaceGit(target.workspaceID)?.branch
        do {
            try await app.launch(path: target.path, prompt: prompt)
        } catch let reason as HandoffError {
            throw reason
        } catch {
            // Never display a system error containing the deep link and its prompt.
            throw HandoffError.launch
        }
        if openingBranch == store.workspaceGit(target.workspaceID)?.branch {
            store.acknowledgeBranch(target.workspaceID)
        }
        store.markOpened(target.productID)
        store.toast("已请求打开 \(tool.rawValue)，请核对目标目录。")
    }

    static func copy(_ text: String, to pasteboard: NSPasteboard = .general) throws {
        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else { throw HandoffError.copy }
    }
}
