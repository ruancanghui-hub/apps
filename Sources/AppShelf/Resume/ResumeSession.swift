import Foundation
import Observation

struct ResumeRevision: Equatable {
    let branch: String
    let head: String
    init(_ git: GitSnapshot) {
        branch = git.branch
        head = git.head
    }
}

struct ResumeDraft {
    let productID: UUID
    let source: Workspace
    let revision: ResumeRevision?
    let notes: HandoffDraft
}

@MainActor @Observable
final class ResumeSession {
    enum Action { case save, copy, folder, launch }
    private(set) var product: Product
    private(set) var context: ResumeContext?
    private(set) var busy = false
    private(set) var problem = ""
    private(set) var notice = ""
    private(set) var origin: ResumeRevision?
    var draft: HandoffDraft {
        didSet {
            notice = ""
            if !dirty {
                origin = nil
            } else if origin == nil, let context {
                origin = ResumeRevision(context.git)
            }
        }
    }
    var tool: DevTool {
        didSet { notice = "" }
    }
    private let store: LibraryStore

    init(store: LibraryStore, product: Product) {
        self.store = store
        self.product = product
        tool = product.preferredTool ?? store.defaultTool
        draft = HandoffDraft(product.active)
        recoverDraft()
    }

    var dirty: Bool { draft.notes != HandoffDraft(product.active).notes }
    var stale: Bool {
        guard let space = product.active, let context else { return false }
        if dirty, let origin, origin != ResumeRevision(context.git) { return true }
        return !HandoffDraft(space).notes.isEmpty && HandoffDraft.isOutdated(space, snapshot: context.git)
    }
    var reviewFrom: String {
        guard let space = product.active else { return "" }
        if let origin, let context, origin != ResumeRevision(context.git) {
            return "草稿开始于 " + (origin.branch.nonEmpty ?? "无分支") + " " + origin.head.prefix(8)
        }
        return "进度保存于 " + (space.savedBranch.nonEmpty ?? "无分支") + " " + space.savedHead.prefix(8)
    }
    var message: String { context?.message(product: product, draft: draft) ?? "" }

    private func current() throws -> Product {
        guard let latest = store.products.first(where: { $0.id == product.id }),
            product.sameResumeSource(as: latest)
        else { throw HandoffError.changed }
        return latest
    }

    func reset(_ current: Product) {
        product = current
        context = nil
        draft = HandoffDraft(current.active)
        recoverDraft()
        notice = ""
        problem = ""
    }

    /// Closing the window keeps an unsaved task in this process, never in the catalog or backups.
    func suspend() {
        guard let space = product.active, (try? current()) != nil else { return }
        store.resumeDrafts[space.id] =
            dirty
            ? ResumeDraft(productID: product.id, source: space, revision: origin, notes: draft) : nil
    }

    private func recoverDraft() {
        guard let space = product.active, let saved = store.resumeDrafts[space.id],
            saved.source.resumeSource == space.resumeSource, saved.productID == product.id
        else { return }
        draft = saved.notes
        origin = saved.revision
    }

    func select(_ id: UUID) {
        guard !busy, !dirty, let latest = try? current(), latest.workspaces.contains(where: { $0.id == id }),
            latest.active?.id != id
        else { return }
        if store.update(product.id, { $0.selectedWorkspaceID = id }) {
            var changed = latest
            changed.selectedWorkspaceID = id
            reset(changed)
        } else {
            problem = store.notification
        }
    }

    private func read() async throws -> ResumeContext {
        let app = try current()
        guard let space = app.active else { throw HandoffError.directory }
        let snapshot = await store.refresh(space)
        try Task.checkCancellation()
        let fresh = try await ResumeContext.inspect(app, git: snapshot)
        try Task.checkCancellation()
        _ = try current()
        return fresh
    }

    /// Reuse the published snapshot without starting another Git read or
    /// interrupting typing. The launch path still rechecks all project hints.
    func applyGitUpdate(notice success: String? = nil) {
        guard !busy, let space = product.active, let latest = store.workspaceGit(space.id),
            success != nil || context?.git.fingerprint != latest.fingerprint || context?.git.error != latest.error
        else { return }
        do {
            let app = try current()
            context = try ResumeContext(product: app, git: latest, hints: context?.hints ?? ProjectHints())
            notice = success ?? ""
            problem = ""
        } catch {
            context = nil
            notice = ""
            problem = error.localizedDescription
        }
    }

    func reload() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        notice = ""
        problem = ""
        do {
            context = try await read()
        } catch {
            if Task.isCancelled { return }
            context = nil
            problem = error.localizedDescription
        }
    }

    func perform(_ action: Action) async {
        guard !busy, let reviewed = context else { return }
        let text = message
        let chosen = tool
        let notes = draft
        busy = true
        notice = ""
        problem = ""
        defer { busy = false }
        do {
            if stale && action != .save && action != .folder { throw HandoffError.outdated }
            let fresh = try await read()
            guard reviewed.matches(fresh), draft == notes, chosen == tool else {
                context = fresh
                throw HandoffError.changed
            }
            context = fresh
            switch action {
            case .save:
                let latest = try current()
                guard let index = latest.workspaces.firstIndex(where: { $0.id == fresh.target.workspaceID })
                else { throw HandoffError.changed }
                var space = latest.workspaces[index]
                notes.save(in: &space, snapshot: fresh.git)
                guard store.update(latest.id, { $0.workspaces[index] = space }) else {
                    problem = store.notification
                    return
                }
                product = latest
                product.workspaces[index] = space
                store.resumeDrafts[space.id] = nil
                origin = nil
                notice = "已保存到当前工作区"
            case .copy:
                try ToolLauncher.copy(text)
                notice = "已复制本次任务"
            case .launch, .folder:
                guard
                    try await ToolLauncher.confirmBranch(
                        store: store, product: product, tool: chosen, current: fresh.git, target: fresh.target)
                else { return }
                if action == .launch && chosen == .cursor {
                    guard ToolInstallation.locate(chosen) != nil else { throw HandoffError.unavailable(chosen) }
                    guard !ToolInstallation.containsSensitiveText(text) else { throw HandoffError.noPrefill }
                    try ToolLauncher.copy(text)
                    notice = "已复制任务，请在 Cursor 中粘贴"
                }
                let prompt = action == .launch && chosen == .codex ? text : nil
                try await ToolLauncher.launch(store: store, target: fresh.target, tool: chosen, prompt: prompt)
                if notice.isEmpty { notice = "已请求打开 \(chosen.rawValue)，请核对目录" }
            }
        } catch {
            if Task.isCancelled { return }
            problem = notice + (notice.isEmpty ? "" : "。") + error.localizedDescription
            notice = ""
        }
    }

    func copy(_ text: String) {
        do {
            try ToolLauncher.copy(text)
            problem = ""
            notice = "已复制 " + text
        } catch {
            problem = error.localizedDescription
        }
    }
}
