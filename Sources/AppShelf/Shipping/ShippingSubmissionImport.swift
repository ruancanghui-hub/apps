import Foundation

extension ShippingDraft {
    /// Private fields stay in the local draft. In particular, support addresses,
    /// developer identities and account credentials aren't App Review contacts.
    mutating func importSubmission(from files: ListingProject) {
        var info = submission ?? ShippingSubmission()
        if info.primaryLanguage.trimmed.isEmpty { info.primaryLanguage = ShippingSubmission.defaultLanguage }
        if info.minimumOS.trimmed.isEmpty {
            info.setDeploymentTarget(files.nativeVersion(bundle: listing.bundleID)?.minimumOS)
        }
        if let current = ShippingAuthor.reviewMetadata(listing, files: files)?.data {
            info.importReview(current)
        }
        for prefix in ["ios/fastlane/metadata", "fastlane/metadata"] {
            let categories = ["primary_first_sub_category", "primary_second_sub_category"]
                .compactMap { files.text("\(prefix)/\($0).txt", maxBytes: 256) }
            info.fill(\.subcategories, categories.joined(separator: ", "))
            for (name, field) in [
                ("first_name", \ShippingSubmission.firstName), ("last_name", \.lastName),
                ("email_address", \.email), ("phone_number", \.phone),
            ] {
                info.fill(field, files.text("\(prefix)/review_information/\(name).txt", maxBytes: 512))
            }
        }
        if info.signIn.trimmed.isEmpty {
            // Do not promote generated marketing copy into an account requirement on a subsequent run.
            var descriptions = [files.text("docs/商店文案.md") ?? ""]
            if !listing.diagnostics.contains(where: { $0.hasPrefix("Codex ") }) {
                descriptions += [listing.en.description, listing.zh.description]
            } else {
                var local = StoreListing(bundleID: listing.bundleID, version: listing.version, build: listing.build)
                try? local.importMetadata(files)
                ShippingAuthor.importListing(&local, from: files)
                descriptions += [local.en.description, local.zh.description]
            }
            info.signIn = ShippingSubmission.signInRequirement(descriptions)
        }
        submission = info
    }

    /// A previous version's Apple ID can be reused for the same app. A store URL
    /// or an App Store search result by name alone cannot establish its identity.
    mutating func importAppleID(from resource: PromoResource?, product: Product) {
        guard matches(product), !listing.bundleID.isEmpty, let resource, resource.id == product.id,
              submission?.appleID.trimmed.nonEmpty == nil else { return }
        let store = resource[.ios]
        let checks = store.checks?.values.filter { $0.error == nil && $0.bundleID == listing.bundleID } ?? []
        let hits = checks.compactMap(\.match) + [store.storefront].compactMap { $0 }
        let ids = Set(hits.filter {
            $0.bundleId == listing.bundleID && $0.kind == "software" && !$0.version.isEmpty
                && (100000...999_999_999_999).contains($0.trackId)
        }.map { String($0.trackId) })
        guard ids.count == 1, let id = ids.first,
              store.storefront == nil || store.storefront?.bundleId == listing.bundleID,
              store.storeURL.isEmpty || store.destination(.ios)?.id == id else { return }
        var info = submission ?? ShippingSubmission()
        info.appleID = id
        submission = info
    }
}

private extension ShippingSubmission {
    mutating func fill(_ field: WritableKeyPath<Self, String>, _ value: String?) {
        guard self[keyPath: field].trimmed.isEmpty, let value = value?.trimmed.nonEmpty,
              value.count <= 12000, !["—", "待核实", "待填写", "TBD"].contains(value) else { return }
        // Validate each imported value independently. A malformed phone number
        // must not block the rest of the import or invalidate a future export.
        var check = Self()
        check[keyPath: field] = value
        guard (try? check.validate()) != nil else { return }
        self[keyPath: field] = value
    }

    mutating func setDeploymentTarget(_ source: String?) {
        guard let source else { return }
        let value = source.hasPrefix("iOS ") ? String(source.dropFirst(4)) : source
        guard value.range(of: #"^[1-9][0-9]?(?:\.[0-9]{1,2}){0,2}$"#, options: .regularExpression) != nil else { return }
        fill(\.minimumOS, "iOS " + value)
    }

    mutating func importReview(_ metadata: [String: Any]) {
        let submission = metadata["submission"] as? [String: Any] ?? [:]
        func field(_ name: String) -> Any? { submission[name] ?? metadata[name] }

        let appleID = (field("appleID") as? String)?.trimmed ?? (field("appleID") as? Int).map { String($0) }
        if let appleID, appleID.range(of: #"^[1-9][0-9]{5,11}$"#, options: .regularExpression) != nil {
            fill(\.appleID, appleID)
        }
        setDeploymentTarget(field("minimumOS") as? String)
        fill(\.subcategories, (field("subcategories") as? [String])?.joined(separator: ", ") ?? field("subcategories") as? String)
        if let signIn = field("signIn") as? Bool {
            fill(\.signIn, signIn ? "Yes" : "No")
        } else if let value = field("signIn") as? String {
            fill(\.signIn, value.trimmed.capitalized)
        }
        // Never treat an unqualified top-level email or phone as a review contact.
        let contact = field("reviewContact") as? [String: Any] ?? submission
        for (name, path) in [("lastName", \Self.lastName), ("firstName", \.firstName), ("email", \.email), ("phone", \.phone)] {
            fill(path, contact[name] as? String)
        }
        for (name, path) in [
            ("ageRating", \Self.ageRating), ("privacy", \.privacy), ("agreements", \.agreements),
            ("release", \.release), ("commerce", \.commerce), ("reviewNotesZH", \.reviewNotesZH),
        ] {
            fill(path, field(name) as? String)
        }
        for locale in ["zh-Hans", "zh"] {
            fill(\.reviewNotesZH, (metadata[locale] as? [String: Any])?["reviewNotes"] as? String)
        }
    }

    /// Accept only an explicit, unqualified statement. A missing login screen,
    /// guest mode, or the absence of an authentication dependency proves nothing.
    static func signInRequirement(_ descriptions: [String]) -> String {
        let sentences = Set(descriptions.flatMap { $0.components(separatedBy: CharacterSet(charactersIn: ".。!！\n")) }
            .map { $0.trimmed.lowercased() })
        let no = ["no account required", "no account is required", "no login required", "no sign-in required",
                  "sign-in is not required", "无需登录", "无需账号", "无需帐号", "无需注册或登录"]
        let yes = ["account required", "an account is required", "login required", "sign-in required",
                   "sign-in is required", "需要登录", "必须登录"]
        let without = !sentences.isDisjoint(with: no)
        let with = !sentences.isDisjoint(with: yes)
        guard with != without else { return "" }
        return with ? "Yes" : "No"
    }
}
