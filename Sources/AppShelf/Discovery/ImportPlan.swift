import Foundation

struct ImportItem: Identifiable {
    enum Action: Equatable {
        case later, ignore, create
        case attach(UUID)
    }
    var id: String { candidate.id }
    let cardID: UUID
    var candidate: ProjectCandidate
    var action: Action
    var name: String
    var included: Set<String>
    var primary: String
    var known: [UUID]
    var isLegal: Bool { candidate.kind == .legal }
    var selected: Bool { action != .later && action != .ignore }
    var targetID: UUID? {
        switch action {
        case .attach(let id): return id
        case .create: return cardID
        default: return nil
        }
    }
    var recommended: Bool { candidate.kind == .app && known.isEmpty && action != .ignore }

    init(_ candidate: ProjectCandidate, products: [Product], ignored: Set<String>, prior: ImportItem? = nil) {
        cardID = prior?.cardID ?? UUID()
        self.candidate = candidate
        action = prior?.action ?? (ignored.contains(candidate.id) ? .ignore : .later)
        name = prior?.name ?? candidate.name
        let paths = Set(candidate.sourcePaths)
        let identities = Set(candidate.workspaces.map(\.identity).filter { !$0.isEmpty })
        known = products.compactMap { product -> UUID? in
            if candidate.kind == .legal {
                return product.agreements.contains {
                    paths.contains($0.sourceRoot + "/" + $0.sourceFile)
                } ? product.id : nil
            }
            return product.workspaces.contains {
                paths.contains($0.path) || identities.contains($0.identity)
            } ? product.id : nil
        }
        var slots = Set<String>()
        let firstSources = candidate.agreements.filter { a in slots.insert(a.kind + "|" + a.language).inserted }
        if candidate.kind == .legal {
            included =
                prior?.included.intersection(candidate.agreements.map(\.sourceFile))
                ?? Set(firstSources.map(\.sourceFile))
        } else {
            included = prior?.included.intersection(paths) ?? paths
        }
        primary = prior?.primary ?? candidate.path
        if let prior {
            for i in self.candidate.workspaces.indices {
                let path = self.candidate.workspaces[i].path
                self.candidate.workspaces[i].openRoot =
                    prior.candidate.workspaces.first { $0.path == path }?.openRoot ?? false
            }
        }
    }

    mutating func include(_ key: String, selected: Bool) {
        if selected {
            if let page = candidate.agreements.first(where: { $0.sourceFile == key }) {
                for other in candidate.agreements where page.kind == other.kind && page.language == other.language {
                    included.remove(other.sourceFile)
                }
            }
            included.insert(key)
        } else {
            included.remove(key)
        }
        if !included.contains(primary) { primary = included.sorted().first ?? "" }
    }
}

struct ImportPlan {
    struct Result {
        var products: [Product]
        var ignored: [String]
        var workspaces = 0
        var linkedRoots = 0
        var sources = 0
        var skipped = 0
    }

    struct Issue: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    var items: [ImportItem] = []

    mutating func reload(_ scan: ScanResult, products: [Product], ignored: [String]) {
        let old = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let ignore = Set(ignored)
        items = scan.candidates.map { ImportItem($0, products: products, ignored: ignore, prior: old[$0.id]) }
    }

    func applying(to products: [Product], ignored: [String]) throws -> Result {
        var result = Result(products: products, ignored: ignored)
        var hidden = Set(ignored)
        for row in items {
            if row.action == .ignore { hidden.insert(row.id) } else { hidden.remove(row.id) }
            if row.selected && row.included.isEmpty {
                throw Issue(message: "请在「\(row.name)」中至少选择一项，或改为暂不导入。")
            }
            guard row.action == .create else { continue }
            let name = row.name.trimmed
            guard !name.isEmpty else { throw Issue(message: "请填写新卡片的名称。") }
            let product = Product(
                id: row.cardID, name: name, platform: row.candidate.platform,
                iconPath: row.candidate.iconPath)
            result.products.append(product)
        }
        result.ignored = hidden.sorted()
        // Create targets first, then apply explicit relationships. Existing
        // user-authored progress, selected workspaces and URLs win every tie.
        for row in items {
            guard let target = row.targetID else { continue }
            guard let index = result.products.firstIndex(where: { $0.id == target }) else {
                throw Issue(message: "「\(row.name)」的目标卡片已取消，请重新选择。")
            }
            var product = result.products[index]
            for workspace in row.candidate.workspaces where row.included.contains(workspace.path) {
                if let match = product.workspaces.firstIndex(where: {
                    $0.path == workspace.path || (!workspace.identity.isEmpty && $0.identity == workspace.identity)
                }) {
                    // An explicit rescan can authorize a parent repository, but
                    // never rebind an existing directory or override a chosen root.
                    let saved = product.workspaces[match]
                    if saved.root.isEmpty, !workspace.root.isEmpty, saved.path == workspace.path,
                        !saved.identity.isEmpty, saved.identity == workspace.identity
                    {
                        product.workspaces[match].root = workspace.root
                        result.linkedRoots += 1
                    } else {
                        result.skipped += 1
                    }
                    continue
                }
                product.workspaces.append(workspace)
                if row.action == .create && row.primary == workspace.path { product.selectedWorkspaceID = workspace.id }
                result.workspaces += 1
            }
            for source in row.candidate.agreements where row.included.contains(source.sourceFile) {
                guard
                    !product.agreements.contains(where: {
                        ($0.kind == source.kind && $0.language == source.language && $0.version == source.version)
                            || ($0.sourceRoot == source.sourceRoot && $0.sourceFile == source.sourceFile)
                    })
                else {
                    result.skipped += 1
                    continue
                }
                product.agreements.append(source)
                result.sources += 1
            }
            result.products[index] = product
        }
        return result
    }
}
