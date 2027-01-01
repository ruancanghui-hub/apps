import Foundation

extension ShippingAuthor {
    /// No CLI, network request, executable project files, sibling apps or parent repositories.
    static func importLocal(_ input: ShippingDraft) -> ShippingDraft {
        let space = Workspace(id: input.workspaceID, path: input.path, identity: input.identity)
        guard let files = try? ListingProject(space) else { return input }
        var result = input
        if !result.listing.commerceConfirmed {
            // Recheck an existing local draft for new SKUs and screenshots added after the first run.
            var discovered = StoreListing()
            if (try? discovered.importProducts(files)) != nil {
                for item in discovered.products { merge(item, into: &result.listing) }
            }
        }
        // The workspace may have gained a localized store document since the first export.
        try? result.listing.importMetadata(files)
        importListing(&result.listing, from: files)
        result.importSubmission(from: files)
        if result.pages.email.trimmed.isEmpty, let email = reviewMetadata(result.listing, files: files)?.data["supportEmail"] as? String,
           email.range(of: #"^[A-Za-z0-9._+!-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$"#, options: .regularExpression) != nil {
            result.pages.email = email
        }
        importPages(&result, files: files)
        result = localFallback(result)
        result.refreshFacts(from: files)
        if result.listing.products != input.listing.products { result.listing.commerceConfirmed = false }
        guard (try? files.checkCurrent()) != nil else { return input }
        return result
    }

    typealias Metadata = (folder: String, data: [String: Any])
    static func reviewMetadata(_ listing: StoreListing, files: ListingProject) -> Metadata? {
        guard !listing.bundleID.isEmpty, !listing.version.isEmpty, !listing.build.isEmpty else { return nil }
        for path in ["上架复核/商店字段草稿.json", "上架包/listing.json", "docs/store/listing.json", "store/listing.json"] {
            guard let text = files.text(path),
                  let data = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                  data["bundleID"] as? String == listing.bundleID,
                  (data["marketingVersion"] ?? data["version"]) as? String == listing.version,
                  (data["sourceBuild"] ?? data["build"]) as? String == listing.build
            else { continue }
            return ((path as NSString).deletingLastPathComponent, data)
        }
        return nil
    }

    /// Called before applying default SKU, app-name and storefront suggestions, and again for saved drafts.
    static func importListing(_ listing: inout StoreListing, from files: ListingProject) {
        guard let (folder, data) = reviewMetadata(listing, files: files) else { return }
        func add(_ value: Any?, to target: inout String) {
            guard target.trimmed.isEmpty, let text = (value as? String)?.trimmed.nonEmpty, !StoreListing.privateText(text)
            else { return }
            target = text
        }
        for (keys, path) in [(["en-US", "en"], \StoreListing.en), (["zh-Hans", "zh"], \StoreListing.zh)] {
            guard let locale = keys.compactMap({ data[$0] as? [String: Any] }).first else { continue }
            for f in StoreCopyAssistant.fields {
                add(locale[f.key], to: &listing[keyPath: path][keyPath: f.path])
            }
            for (name, field) in siteFields {
                guard let value = locale[name + "URL"] as? String, let url = PublicPage.url(value) else { continue }
                if url.host?.lowercased() == StorePages.sharedOwner + ".github.io",
                   url.pathComponents.dropFirst().first?.lowercased() == StorePages.sharedRepository {
                    let language = path == \StoreListing.zh ? "zh" : "en"
                    guard let prefix = StorePages.sharedSite(for: listing.bundleID),
                          value == prefix + "\(name)-\(language).html" else { continue }
                }
                add(value, to: &listing[keyPath: path][keyPath: field])
            }
        }
        add(data["sku"], to: &listing.sku)
        add(data["category"], to: &listing.category)
        add(data["copyright"], to: &listing.copyright)
        let english = (data["en-US"] ?? data["en"]) as? [String: Any]
        add(data["reviewNotes"] ?? english?["reviewNotes"], to: &listing.reviewNotes)
        for entry in data["products"] as? [[String: Any]] ?? [] {
            guard let id = entry["productID"] as? String, !StoreListing.privateText(id),
                  let type = (entry["type"] ?? entry["kind"]) as? String,
                  let kind = StoreListing.Kind(rawValue: type) ?? StoreListing.Kind.catalogType(type)
            else { continue }
            var item = StoreListing.Item(productID: id, kind: kind)
            guard item.validID, !id.hasPrefix("local.appshelf.") else { continue }
            add(entry["referenceName"], to: &item.referenceName)
            add(entry["zhName"], to: &item.zhName)
            add(entry["enName"], to: &item.enName)
            add(entry["zhDescription"], to: &item.zhDescription)
            add(entry["enDescription"], to: &item.enDescription)
            add(entry["reviewNotes"], to: &item.reviewNotes)
            let reviews = entry["xcodeReviewScreenshots"] as? [String: String]
            let raw = entry["reviewScreenshot"] as? String ?? entry["screenshotPath"] as? String
                ?? reviews?["en"] ?? reviews?["zh-Hans"]
            if let raw, !raw.hasPrefix("/"), !raw.contains("\\") {
                // A review manifest may reference ../内购审核/... but must stay under this project.
                let file = files.root.appending(path: folder).appending(path: raw).standardizedFileURL
                if file.path.hasPrefix(files.root.path + "/") {
                    let relative = String(file.path.dropFirst(files.root.path.count + 1))
                    if relative.split(separator: "/").contains(where: { ["iap", "内购审核", "会员审核"].contains(String($0)) }),
                       let url = files.regularFile(relative, maxBytes: 50 * 1024 * 1024),
                       (try? StoreMedia.validateReviewScreenshot(url)) != nil {
                        item.screenshotPath = url.path
                    }
                }
            }
            merge(item, into: &listing)
        }
        let note = "已读取当前应用同版本、同构建的\(folder)资料，审核凭据请另行填写。"
        if !listing.diagnostics.contains(note) { listing.diagnostics.append(note) }
    }

    private static func merge(_ source: StoreListing.Item, into listing: inout StoreListing) {
        guard let index = listing.products.firstIndex(where: { $0.productID == source.productID }) else {
            if !listing.commerceConfirmed { listing.products.append(source) }
            return
        }
        guard listing.products[index].kind == source.kind else { return }
        for key in [\StoreListing.Item.referenceName, \.zhName, \.enName, \.zhDescription, \.enDescription, \.reviewNotes, \.screenshotPath]
            where listing.products[index][keyPath: key].trimmed.isEmpty && !source[keyPath: key].trimmed.isEmpty {
            listing.products[index][keyPath: key] = source[keyPath: key]
        }
    }
}
