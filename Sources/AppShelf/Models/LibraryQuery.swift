import Foundation

enum LibraryScope: String, CaseIterable, Identifiable {
    case all = "全部应用"
    case recent = "最近打开"
    case favorite = "已收藏"
    case modified = "有改动"
    case multiple = "多个工作区"
    case pending = "协议待处理"
    case independent = "独立协议仓"
    case shared = "同仓协议"
    case archive = "已归档"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .all: "square.grid.2x2"
        case .recent: "clock"
        case .favorite: "star"
        case .modified: "arrow.triangle.branch"
        case .multiple: "square.stack.3d.up"
        case .pending: "exclamationmark.circle"
        case .independent: "link"
        case .shared: "doc.on.doc"
        case .archive: "archivebox"
        }
    }

    var needsSnapshots: Bool { self == .modified || self == .shared || self == .independent }

    func includes(_ app: Product, _ git: [UUID: GitSnapshot]) -> Bool {
        if self == .archive { return app.archived }
        guard !app.archived else { return false }
        switch self {
        case .all: return true
        case .recent: return app.lastOpened != nil
        case .favorite: return app.favorite
        case .modified: return app.workspaces.contains { (git[$0.id]?.changes ?? 0) > 0 }
        case .multiple: return app.workspaces.count > 1
        case .pending: return app.agreementIssues > 0
        case .independent, .shared:
            return app.agreements.contains { a in
                guard !a.sourceRoot.isEmpty else { return false }
                let same = app.workspaces.contains { w in
                    let root = git[w.id]?.root.nonEmpty ?? w.root.nonEmpty ?? w.path
                    return !root.isEmpty && (a.sourceRoot == root || a.sourceRoot.hasPrefix(root + "/"))
                }
                return self == .shared ? same : !same
            }
        case .archive: return false
        }
    }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

extension Product {
    var platforms: [String] {
        platform.components(separatedBy: CharacterSet(charactersIn: "/,，、·"))
            .map { $0.trimmed }.filter { !$0.isEmpty }
    }
    var shortPlatform: String {
        let names = platforms
        if names.count <= 2 { return names.joined(separator: " / ").nonEmpty ?? "未指定平台" }
        return names.prefix(2).joined(separator: " / ") + " +\(names.count-2)"
    }
}

enum ShelfOrder: String, CaseIterable {
    case pinned = "收藏优先"
    case name = "应用名称"
    case recent = "最近打开"
}

struct LibraryQuery {
    var scope: LibraryScope = .all
    var text = ""
    var order: ShelfOrder = .pinned
    var platform = ""
    var term: String { text.trimmed.lowercased() }

    var needsSnapshots: Bool { scope.needsSnapshots || !term.isEmpty }

    private func fields(_ w: Workspace, _ snapshot: GitSnapshot?) -> [String] {
        var values = [w.path, w.root, w.label, w.remoteWeb, w.remoteName]
        if let s = snapshot {
            values += [s.branch, s.root] + Array(s.remotes.values) + Array(s.remotes.keys)
        }
        return values
    }
    func matchingWorkspace(_ app: Product, _ git: [UUID: GitSnapshot]) -> Workspace? {
        let q = term
        guard !q.isEmpty else { return nil }
        let matches = app.workspaces.filter { w in
            fields(w, git[w.id]).contains { $0.lowercased().contains(q) }
        }
        guard matches.count == 1, matches.first?.id != app.active?.id else { return nil }
        return matches.first
    }
    func matchingPage(_ app: Product) -> UUID? {
        let q = term
        guard !q.isEmpty else { return nil }
        let matches = app.agreements.filter { $0.url.lowercased().contains(q) }
        return matches.count == 1 ? matches.first?.id : nil
    }

    func select(_ products: [Product], _ git: [UUID: GitSnapshot]) -> [Product] {
        let q = term
        let ranked: [(Product, Int)] = products.compactMap { app in
            guard scope.includes(app, git), platform.isEmpty || app.platforms.contains(platform) else { return nil }
            guard !q.isEmpty else { return (app, 0) }
            var values = [app.name, app.aliases, app.bundleID, app.platform]
            for workspace in app.workspaces { values += fields(workspace, git[workspace.id]) }
            for page in app.agreements { values += [page.url, page.repoWeb, page.sourceRoot, page.sourceFile] }
            var rank = 3
            for value in values where !value.isEmpty {
                let field = value.lowercased()
                if field == q { return (app, 0) }
                if field.hasPrefix(q) { rank = 1 } else if rank > 2 && field.contains(q) { rank = 2 }
            }
            return rank < 3 ? (app, rank) : nil
        }
        return ranked.sorted { l, r in
            if l.1 != r.1 { return l.1 < r.1 }
            let a = l.0
            let b = r.0
            if order == .pinned && scope != .recent && a.favorite != b.favorite { return a.favorite }
            if (order != .name || scope == .recent) && a.lastOpened != b.lastOpened {
                return (a.lastOpened ?? .distantPast) > (b.lastOpened ?? .distantPast)
            }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }.map(\.0)
    }
}
