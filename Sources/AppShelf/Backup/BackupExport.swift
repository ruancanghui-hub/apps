import Foundation

extension BackupArchive {
    /// Archive paths start with a root number. Without path export, each distinct
    /// directory has an anonymous number, preserving joins without disclosing names.
    static func make(from library: Catalog, notes: Bool = false, paths: Bool = false) throws -> Self {
        var archive = Self(includesNotes: notes, includesPaths: paths, roots: [], products: [], ignored: [])
        var known: [String: String] = [:]

        func cleaned(_ value: String, url: Bool = false, fallback: String = "") -> String {
            if url ? !safeURL(value) : privateText(value) {
                archive.redactions += 1
                return fallback
            }
            return value
        }

        @discardableResult
        func register(_ path: String, _ title: String, scan: Bool = false) -> String {
            guard path.hasPrefix("/"), path != "/" else { return "" }
            if let number = known[path] { return number }
            let number = String(known.count + 1)
            archive.roots.append(Root(id: number, title: cleaned(title, fallback: "目录 " + number), scan: scan))
            known[path] = number
            return number
        }

        func reference(_ path: String, title: String? = nil) -> String {
            guard !path.isEmpty else { return "" }
            if let number = known[path] { return number }
            if paths, let base = known.keys.filter({ path.hasPrefix($0 + "/") }).max(by: { $0.count < $1.count }),
                let number = known[base]
            {
                let suffix = String(path.dropFirst(base.count + 1))
                guard relative(suffix), !ToolInstallation.containsSensitiveText(suffix) else {
                    archive.redactions += 1
                    return ""
                }
                return number + "/" + suffix
            }
            guard let title else { return "" }
            return register(path, title)
        }

        if paths {
            for root in library.roots { register(root, (root as NSString).lastPathComponent, scan: true) }
        }
        for var product in library.products {
            product.lastOpened = nil
            product.name = cleaned(product.name, fallback: "未命名应用")
            product.platform = cleaned(product.platform)
            product.aliases = cleaned(product.aliases)
            product.bundleID = cleaned(product.bundleID)
            for i in product.workspaces.indices {
                var space = product.workspaces[i]
                let title = "\(product.name) · 工作区 \(i + 1)"
                space.root = reference(space.root, title: title + " · Git")
                space.path = reference(space.path, title: title)
                space.identity = ""
                space.label = cleaned(space.label)
                space.remoteName = cleaned(space.remoteName)
                if !space.remoteWeb.isEmpty, PathTools.cleanWeb(space.remoteWeb).isEmpty {
                    archive.redactions += 1
                    space.remoteWeb = ""
                }
                space.remoteWeb = cleaned(space.remoteWeb, url: true)
                space.progress = notes ? cleaned(space.progress) : ""
                space.nextStep = notes ? cleaned(space.nextStep) : ""
                space.acceptance = notes ? cleaned(space.acceptance) : ""
                space.savedBranch = notes ? cleaned(space.savedBranch) : ""
                space.savedHead = notes ? cleaned(space.savedHead) : ""
                if !notes { space.savedAt = nil }
                product.workspaces[i] = space
            }
            for i in product.agreements.indices {
                var page = product.agreements[i]
                page.url = cleaned(page.url, url: true)
                page.repoWeb = cleaned(page.repoWeb, url: true)
                page.sourceNote = notes ? cleaned(page.sourceNote) : ""
                page.sourceRoot = reference(page.sourceRoot, title: product.name + " · 协议")
                if !paths || page.sourceRoot.isEmpty || !relative(page.sourceFile)
                    || ToolInstallation.containsSensitiveText(page.sourceFile)
                {
                    page.sourceFile = ""
                }
                if page.url.isEmpty || page.check?.status == "失败" { page.confirmedAt = nil }
                page.check = nil
                page.lastAttempt = nil
                product.agreements[i] = page
            }
            product.iconPath = paths ? reference(product.iconPath) : ""
            archive.products.append(product)
        }
        if paths {
            for item in library.ignored {
                guard let (kind, path) = ignoreParts(item), ["project", "legal"].contains(kind) else { continue }
                let ref = reference(path)
                if !ref.isEmpty { archive.ignored.append(kind + ":" + ref) }
            }
        }
        try archive.validate()
        return archive
    }
}
