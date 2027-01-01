import Foundation

/// Bind a sheet to the workspace the user chose, even if another window
/// changes the active workspace or a filter changes the visible selection.
struct QuickCommitRequest: Identifiable {
    let id = UUID()
    let productID: UUID
    let name: String
    let workspace: Workspace
    let git: GitSnapshot

    init?(product: Product, git: GitSnapshot) {
        guard let active = product.active, !product.archived, git.canQuickCommit else { return nil }
        productID = product.id
        name = product.name
        workspace = active
        self.git = git
    }

    @MainActor func validate(in store: LibraryStore) throws {
        guard let current = store.products.first(where: { $0.id == productID }), !current.archived,
            current.active?.location == workspace.location,
            current.active?.savedBranch == workspace.savedBranch
        else { throw HandoffError.changed }
    }

    @MainActor func prepare(in store: LibraryStore, includeUntracked: Bool) async throws -> GitQuickCommit.Plan {
        try validate(in: store)
        let fresh = await store.refresh(workspace)
        try Task.checkCancellation()
        if let error = fresh.error { throw HandoffError.git(error) }
        guard git.root == fresh.root, git.branch == fresh.branch else { throw GitQuickCommit.Failure.changed }
        let plan = try await GitQuickCommit.prepare(
            for: workspace.location, expected: fresh, includeUntracked: includeUntracked)
        try validate(in: store)
        return plan
    }

    @MainActor func commit(_ plan: GitQuickCommit.Plan, message: String, in store: LibraryStore) async throws -> String
    {
        try validate(in: store)
        guard plan.root == git.root, plan.branch == git.branch else { throw GitQuickCommit.Failure.changed }
        do {
            try await GitQuickCommit.commit(plan, message: message)
        } catch {
            await store.refresh(workspace)
            throw error
        }
        let result = await store.refresh(workspace)
        if result.branch == plan.branch { store.acknowledgeBranch(workspace.id) }
        // Other projects in the same working tree need their own path samples.
        let peers = store.products.filter { !$0.archived }.flatMap(\.workspaces).filter {
            $0.id != workspace.id && ($0.root.nonEmpty ?? $0.path) == plan.root
        }
        if !peers.isEmpty {
            Task(priority: .utility) {
                for peer in peers { await store.refresh(peer) }
            }
        }
        var notice = "已提交到 \(plan.branch)"
        if result.error == nil, result.branch == plan.branch, result.head != plan.head {
            notice += " · \(result.head.prefix(8))"
            notice += result.changes == 0 ? " · 工作区干净" : " · 还有 \(result.changes) 项改动"
        }
        return notice
    }
}
