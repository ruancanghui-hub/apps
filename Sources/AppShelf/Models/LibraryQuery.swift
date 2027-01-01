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

    func includes(_ app: Product, _ git: [UUID: GitSnapshot], issues: Int? = nil) -> Bool {
        if self == .archive { return app.archived }
        guard !app.archived else { return false }
        switch self {
        case .all: return true
        case .recent: return app.lastOpened != nil
        case .favorite: return app.favorite
        case .modified: return app.workspaces.contains { (git[$0.id]?.changes ?? 0) > 0 }
        case .multiple: return app.workspaces.count > 1
        case .pending: return (issues ?? app.agreementIssues) > 0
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

    fileprivate static func fields(_ w: Workspace) -> [String] {
        [w.path, w.root, w.label, w.remoteWeb, w.remoteName, w.nextStep]
    }

    fileprivate static func fields(_ state: GitSnapshot) -> [String] {
        [state.branch, state.root] + Array(state.remotes.values) + Array(state.remotes.keys)
    }
    func matchingWorkspace(_ app: Product, _ git: [UUID: GitSnapshot]) -> Workspace? {
        let q = term
        guard !q.isEmpty else { return nil }
        let matches = app.workspaces.filter { w in
            Self.fields(w).contains { $0.lowercased().contains(q) }
                || git[w.id].map { Self.fields($0).contains { $0.lowercased().contains(q) } } == true
        }
        guard matches.count == 1, matches.first?.id != app.active?.id else { return nil }
        return matches.first
    }

    func alternatives(_ app: Product, _ git: [UUID: GitSnapshot]) -> [Workspace] {
        if let match = matchingWorkspace(app, git) { return [match] }
        guard scope == .modified, let current = app.active, (git[current.id]?.changes ?? 0) == 0
        else { return [] }
        return app.workspaces.filter { (git[$0.id]?.changes ?? 0) > 0 }
    }
    func matchingPage(_ app: Product) -> UUID? {
        let q = term
        guard !q.isEmpty else { return nil }
        let matches = app.agreements.filter { $0.url.lowercased().contains(q) }
        return matches.count == 1 ? matches.first?.id : nil
    }

    fileprivate static func searchFields(_ app: Product) -> [String] {
        var values = [app.name, app.aliases, app.bundleID, app.platform]
        for w in app.workspaces { values += fields(w) }
        for page in app.agreements { values += [page.url, page.repoWeb, page.sourceRoot, page.sourceFile] }
        return values.filter { !$0.isEmpty }.map { $0.lowercased() }
    }

    fileprivate var sortOrder: ShelfOrder { scope == .recent ? .recent : order }

    func select(_ products: [Product], _ git: [UUID: GitSnapshot]) -> [Product] {
        // One-off lookups do not need to build all the sidebar and card metadata.
        let sorted = products.sorted { a, b in
            if sortOrder == .pinned, a.favorite != b.favorite { return a.favorite }
            if sortOrder != .name, a.lastOpened != b.lastOpened {
                return (a.lastOpened ?? .distantPast) > (b.lastOpened ?? .distantPast)
            }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        return filter(sorted, git, index: nil)
    }

    fileprivate func filter(_ sorted: [Product], _ git: [UUID: GitSnapshot], index: LibraryIndex?) -> [Product] {
        let term = self.term
        let matches = sorted.filter {
            scope.includes($0, git, issues: index?.issues[$0.id])
                && (platform.isEmpty || (index?.platformNames[$0.id] ?? $0.platforms).contains(platform))
        }
        guard !term.isEmpty else { return matches }
        var exact: [Product] = []
        var prefix: [Product] = []
        var partial: [Product] = []
        for app in matches {
            var values = index?.fields[app.id] ?? Self.searchFields(app)
            for workspace in app.workspaces {
                if let state = git[workspace.id] { values += Self.fields(state).map { $0.lowercased() } }
            }
            if values.contains(term) {
                exact.append(app)
            } else if values.contains(where: { $0.hasPrefix(term) }) {
                prefix.append(app)
            } else if values.contains(where: { $0.contains(term) }) {
                partial.append(app)
            }
        }
        return exact + prefix + partial
    }
}

/// Rebuilt only on a catalog edit. Selection, hover and background Git updates
/// reuse the same sorted orders, agreement counts and normalized search fields.
struct LibraryIndex {
    let issues: [UUID: Int]
    let subtitles: [UUID: String]
    let platforms: [String]
    let iconPaths: [String]
    fileprivate let fields: [UUID: [String]]
    fileprivate let platformNames: [UUID: [String]]
    private let counts: [LibraryScope: Int]
    private let byName: [Product]
    private let byRecent: [Product]
    private let byPinned: [Product]

    init(_ products: [Product]) {
        var issues: [UUID: Int] = [:]
        var subtitles: [UUID: String] = [:]
        var fields: [UUID: [String]] = [:]
        var platformNames: [UUID: [String]] = [:]
        var counts: [LibraryScope: Int] = [:]
        let fixed = LibraryScope.allCases.filter { !$0.needsSnapshots }
        for app in products {
            let count = app.agreementIssues
            issues[app.id] = count
            subtitles[app.id] = app.workspaces.count > 1 ? "\(app.workspaces.count) 个工作区" : app.shortPlatform
            platformNames[app.id] = app.platforms
            for scope in fixed where scope.includes(app, [:], issues: count) { counts[scope, default: 0] += 1 }
            fields[app.id] = LibraryQuery.searchFields(app)
        }
        self.issues = issues
        self.subtitles = subtitles
        self.counts = counts
        self.fields = fields
        self.platformNames = platformNames
        platforms = Set(platformNames.values.joined()).sorted()
        // Stable sorts keep localized name order for equal dates.
        byName = products.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        byRecent = byName.sorted { ($0.lastOpened ?? .distantPast) > ($1.lastOpened ?? .distantPast) }
        byPinned = byRecent.filter(\.favorite) + byRecent.filter { !$0.favorite }
        iconPaths = byPinned.filter { !$0.archived }.map(\.iconPath) + byPinned.filter(\.archived).map(\.iconPath)
    }

    func count(_ scope: LibraryScope, _ git: [UUID: GitSnapshot]) -> Int {
        if !scope.needsSnapshots { return counts[scope, default: 0] }
        return byName.lazy.filter { scope.includes($0, git) }.count
    }

    func select(_ query: LibraryQuery, _ git: [UUID: GitSnapshot]) -> [Product] {
        let order = query.sortOrder
        let apps = order == .pinned ? byPinned : order == .recent ? byRecent : byName
        return query.filter(apps, git, index: self)
    }
}
