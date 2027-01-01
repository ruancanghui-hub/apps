import Foundation

extension StorePages {
    static let sharedOwner = "ruancanghui-hub"
    static let sharedRepository = "app-private"
    static let sharedKey = sharedOwner + "/" + sharedRepository

    static func isShared(owner: String, repository: String) -> Bool {
        owner.trimmed.lowercased() == sharedOwner && repository.trimmed.lowercased() == sharedRepository
    }

    /// A bundle identifier is stable across changes of name, locale, workspace and version.
    /// Never turn an arbitrary user-entered string into part of a remote path.
    static func sharedFolder(for bundleID: String) -> String? {
        guard bundleID.utf8.count <= 255,
            bundleID.range(of: #"\A[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+\z"#, options: .regularExpression) != nil
        else { return nil }
        let value = bundleID.lowercased()
        guard !["index.html", "404.html", "robots.txt", "sitemap.xml"].contains(value) else { return nil }
        return value
    }

    static func sharedSite(for bundleID: String) -> String? {
        sharedFolder(for: bundleID).map { "https://\(sharedOwner).github.io/\(sharedRepository)/\($0)/" }
    }

    /// A second window or the project itself may acquire a site while the
    /// listing is being prepared. A shipping job must never overwrite it.
    static func checkNewSite(_ plan: StorePagesPlan, product: Product, products: [Product], version: String)
        async throws
    {
        let destination = await suggestedForEditor(product: product, products: products, version: version)
        guard plan.isShared, plan.bundleID == product.bundleID, !plan.reusesExisting,
            destination.isShared, !destination.usesBoundSite, destination.unboundPrivacyURL == nil
        else {
            throw PromoFailure("发现已有协议站点或目录变化。已停止发布，请在「上线协议」核对。")
        }
    }

    static func suggestedForEditor(product: Product, products: [Product], version: String) async -> StorePagesInput {
        var value = suggested(product: product, products: products, version: version)
        guard product.agreements.allSatisfy({ $0.url.trimmed.isEmpty }), let space = product.active,
            let files = try? ListingProject(space)
        else { return value }
        let binding = ShippingAuthor.projectBinding(files, bundleID: product.bundleID)
        guard let site = binding.site else {
            value.unboundPrivacyURL = binding.privacyURL
            return value
        }
        value.owner = site.owner
        value.repository = site.repository
        value.existingSiteKey = (site.owner + "/" + site.repository).lowercased()
        return value
    }
}

extension StorePagesInput {
    var isShared: Bool { StorePages.isShared(owner: owner, repository: repository) }
}

extension StorePagesPlan {
    var isShared: Bool { StorePages.isShared(owner: owner, repository: repository) }
    var sharedFolder: String? { isShared ? StorePages.sharedFolder(for: bundleID) : nil }
    var repositorySite: String {
        let name = isShared ? StorePages.sharedRepository : repository
        return "https://\(owner.lowercased()).github.io/\(name)/"
    }
    var site: String {
        if isShared { return StorePages.sharedSite(for: bundleID) ?? "" }
        return repositorySite
    }
}
