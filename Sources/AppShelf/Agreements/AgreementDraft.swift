import Foundation

extension StorePagesInput {
    var checksText: String {
        get { policyChecks ?? "" }
        set { policyChecks = newValue.trimmed.nonEmpty }
    }

    /// Import the public fields only. Site ownership and the selected target
    /// always come from the current card. Never merge review contacts.
    mutating func supplement(from other: Self, listing: StoreListing) {
        guard editableSharedSite, other.editableSharedSite else { return }
        if developer.trimmed.isEmpty { developer = other.developer }
        if email.trimmed.isEmpty { email = other.email }
        let before = bodyDigest
        for policy in ShippingAuthor.policies {
            let mine = self[keyPath: policy.field]
            let theirs = other[keyPath: policy.field]
            guard !policy.isTemplate(theirs, listing: listing),
                  policy.isTemplate(mine, listing: listing) || (policy.legacyDraft(mine) && !StorePages.unfinished(theirs))
            else { continue }
            self[keyPath: policy.field] = theirs
        }
        if before != bodyDigest {
            policyChecks = other.policyChecks ?? policyChecks
            if other.reviewedBody != nil { reviewedBody = other.reviewedBody }
        }
    }

    var hasOldDraft: Bool {
        ShippingAuthor.policies.contains { $0.legacyDraft(self[keyPath: $0.field]) }
    }
}

/// A saved agreement is scoped to this card and Bundle ID. Older drafts only
/// carry the site digest. They may supply missing text, never replace edits.
struct AgreementDraft: Codable {
    let sourceDigest: String
    let input: StorePagesInput
    var workspace: UUID?
    var identity: String?
    var shippingDigest: String?

    static func folder(_ base: URL, bundle: String, version: String) -> URL {
        let key = StorePages.hash(Data((bundle + "\n" + version).utf8))
        return base.appending(path: "Agreements/" + key)
    }

    static func read(_ base: URL, product: Product, version: String) throws -> Self? {
        let file = folder(base, bundle: product.bundleID, version: version).appending(path: "draft.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let data = try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
        guard data.input.editableSharedSite, data.workspace == nil ||
                (data.workspace == product.active?.id && data.identity == product.active?.identity)
        else { return nil }
        return data
    }

    /// Use a more recent editor revision only if it was based on this exact
    /// shipping draft. Otherwise merge missing fields and keep concurrent edits.
    static func apply(to value: inout ShippingDraft, base: URL, product: Product, products: [Product]) throws {
        guard value.matches(product), value.pages.editableSharedSite else { return }
        let version = value.listing.version
        for key in version.isEmpty ? [""] : [version, ""] {
            guard let row = try read(base, product: product, version: key) else { continue }
            let site = StorePages.suggested(product: product, products: products, version: key)
            guard site.editableSharedSite, site.digest == row.sourceDigest else { continue }
            if row.shippingDigest == value.pages.digest {
                value.pages = row.input
            } else {
                value.pages.supplement(from: row.input, listing: value.listing)
            }
            if key == version && ShippingAuthor.policies.contains(where: {
                !$0.isTemplate(row.input[keyPath: $0.field], listing: value.listing)
            }) { break }
        }
    }
}
