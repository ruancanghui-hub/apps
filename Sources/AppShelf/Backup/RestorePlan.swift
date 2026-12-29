import Foundation

struct RestorePlan: Equatable {
    struct Entry: Identifiable, Equatable {
        var product: Product
        var replaces: Bool
        var warning: String?
        var unresolved: [String]
        var id: UUID { product.id }
    }

    var original: Catalog
    var entries: [Entry]
    var scanRoots: [String]
    var ignored: [String]
    var identities: [String: String]
    var conflicts: Set<UUID> { Set(entries.filter { $0.warning != nil }.map(\.id)) }
    var orphanCount: Int { entries.reduce(0) { $0 + $1.unresolved.count } }

    init(archive: BackupArchive, current: Catalog, mapping: [String: String]) throws {
        try archive.validate()
        var locations: [String: String] = [:]
        var directoryIDs: [String: String] = [:]
        var roots: [String] = []
        for root in archive.roots {
            guard let value = mapping[root.id] else { continue }
            let identity = PathTools.identity(value)
            guard !identity.isEmpty, value != "/" else { throw BackupError.invalidPath }
            let path = URL(fileURLWithPath: value).resolvingSymlinksInPath().path
            guard path != "/" else { throw BackupError.invalidPath }
            locations[root.id] = path
            directoryIDs[path] = identity
            if root.scan { roots.append(path) }
        }

        // Use only user-selected absolute roots. A backup never grants access to a path.
        func resolve(_ ref: String) throws -> String {
            let parts = ref.split(separator: "/", maxSplits: 1)
            guard let name = parts.first, let base = locations[String(name)] else { return "" }
            if parts.count == 1 { return base }
            let url = URL(fileURLWithPath: base, isDirectory: true).appendingPathComponent(String(parts[1]))
            guard PathTools.contains(base, url.path) else { throw BackupError.invalidPath }
            return url.resolvingSymlinksInPath().path
        }

        var rows: [Entry] = []
        let existingFolders = Set(current.products.flatMap(\.workspaces).map(\.identity).filter { !$0.isEmpty })
        for var product in archive.products {
            var unresolved: [String] = []
            var folders = Set<String>()
            product.iconPath = try resolve(product.iconPath)
            for i in product.workspaces.indices {
                var space = product.workspaces[i]
                let requiresRoot = !space.root.isEmpty
                space.root = try resolve(space.root)
                space.path = try resolve(space.path)
                space.identity = PathTools.identity(space.path)
                if !space.identity.isEmpty, !folders.insert(space.identity).inserted {
                    throw BackupError.invalidPath
                }
                if space.identity.isEmpty {
                    space.path = ""
                    space.root = ""
                    if space.label.isEmpty { space.label = "待关联目录 \(i + 1)" }
                    unresolved.append(space.label)
                } else if requiresRoot {
                    let identity = PathTools.identity(space.root)
                    if identity.isEmpty {
                        space.root = ""
                        unresolved.append("工作区 \(i + 1) 的 Git 根目录")
                    } else {
                        guard PathTools.contains(space.root, space.path) else { throw BackupError.invalidPath }
                        directoryIDs[space.root] = identity
                    }
                }
                if space.root.isEmpty { space.openRoot = false }
                product.workspaces[i] = space
            }
            for i in product.agreements.indices {
                var page = product.agreements[i]
                if !page.sourceRoot.isEmpty {
                    page.sourceRoot = try resolve(page.sourceRoot)
                    let identity = PathTools.identity(page.sourceRoot)
                    if identity.isEmpty {
                        page.sourceRoot = ""
                        page.sourceFile = ""
                        unresolved.append("\(page.language) · \(page.kind) 的协议目录")
                    } else {
                        directoryIDs[page.sourceRoot] = identity
                    }
                    if !page.sourceFile.isEmpty {
                        let source = (page.sourceRoot as NSString).appendingPathComponent(page.sourceFile)
                        guard PathTools.contains(page.sourceRoot, source) else { throw BackupError.invalidPath }
                        if !FileManager.default.fileExists(atPath: source) { unresolved.append(page.sourceFile) }
                    }
                }
                product.agreements[i] = page
            }
            let replaces = current.products.contains { $0.id == product.id }
            var warning: String?
            if replaces {
                warning = "同一张卡，选中会替换本机记录和笔记"
            } else if !existingFolders.isDisjoint(with: folders) {
                warning = "本机已有卡片使用该目录，选中会保留两张卡"
            } else if current.products.contains(where: {
                $0.name == product.name || (!$0.bundleID.isEmpty && $0.bundleID == product.bundleID)
            }) {
                warning = "同名或相同包标识，选中会保留两张卡"
            }
            rows.append(Entry(product: product, replaces: replaces, warning: warning, unresolved: unresolved))
        }
        var ignored: [String] = []
        for item in archive.ignored {
            guard let (kind, ref) = BackupArchive.ignoreParts(item) else { continue }
            let path = try resolve(ref)
            if !path.isEmpty { ignored.append(kind + ":" + path) }
        }
        self.original = current
        self.identities = directoryIDs
        self.entries = rows
        self.scanRoots = roots
        self.ignored = ignored
    }

    func result(selected: Set<UUID>) throws -> Catalog {
        guard !selected.isEmpty, selected.isSubset(of: entries.map(\.id)) else { throw BackupError.malformed }
        var result = original
        for row in entries where selected.contains(row.id) {
            var product = row.product
            // Pending network responses from the old library must not attach to restored pages.
            for i in product.agreements.indices { product.agreements[i].revision = UUID() }
            if let index = result.products.firstIndex(where: { $0.id == product.id }) {
                result.products[index] = product
            } else {
                result.products.append(product)
            }
        }
        var ids = Set<UUID>()
        for product in result.products {
            let linked = [product.id] + product.workspaces.map(\.id) + product.agreements.map(\.id)
            guard linked.allSatisfy({ ids.insert($0).inserted }) else { throw BackupError.malformed }
        }
        for root in scanRoots where !result.roots.contains(root) { result.roots.append(root) }
        result.ignored = Array(Set(result.ignored + ignored)).sorted()
        return result
    }

    @MainActor
    func commit(
        to store: LibraryStore, archive: BackupArchive, mapping: [String: String],
        selected: Set<UUID>
    ) throws {
        guard try Self(archive: archive, current: store.library, mapping: mapping) == self
        else { throw BackupError.changed }
        let library = try result(selected: selected)
        guard store.replaceLibrary(products: library.products, roots: library.roots, ignored: library.ignored)
        else { throw BackupError.failed }
    }
}
