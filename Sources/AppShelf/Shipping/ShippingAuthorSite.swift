import Foundation

extension ShippingAuthor {
    struct Site: Hashable {
        let owner: String
        let repository: String
        let prefix: String
        var isShared: Bool { StorePages.isShared(owner: owner, repository: repository) }

        init?(_ candidate: String, bundleID: String) {
            guard let url = PublicPage.url(candidate), let host = url.host?.lowercased(),
                host.hasSuffix(".github.io"), url.pathComponents.count >= 2
            else { return nil }
            owner = String(host.dropLast(".github.io".count))
            repository = url.pathComponents[1]
            guard StorePages.validSite(owner, repository) else { return nil }
            if StorePages.isShared(owner: owner, repository: repository) {
                guard let shared = StorePages.sharedSite(for: bundleID) else { return nil }
                prefix = shared
            } else {
                prefix = "https://\(owner).github.io/\(repository)/"
            }
            guard candidate.hasPrefix(prefix),
                candidate == prefix || StorePages.pageFiles.contains(String(candidate.dropFirst(prefix.count)))
            else { return nil }
        }
    }

    static let siteFields = [
        ("privacy", \StoreListing.Copy.privacyURL), ("terms", \.termsURL), ("support", \.supportURL),
    ]
    private static let locales = [("zh", \StoreListing.zh), ("en", \StoreListing.en)]

    static func existingSite(_ draft: ShippingDraft) -> Site? {
        guard let site = Site(draft.listing.zh.privacyURL, bundleID: draft.listing.bundleID) else { return nil }
        for (locale, key) in locales {
            for (kind, field) in siteFields
            where draft.listing[keyPath: key][keyPath: field] != site.prefix + "\(kind)-\(locale).html" {
                return nil
            }
        }
        return site
    }

    static func projectSite(_ draft: ShippingDraft) -> Site? {
        guard
            let files = try? ListingProject(
                Workspace(id: draft.workspaceID, path: draft.path, identity: draft.identity))
        else { return nil }
        return projectSite(files, bundleID: draft.listing.bundleID)
    }

    static func projectSite(_ files: ListingProject, bundleID: String) -> Site? {
        projectBinding(files, bundleID: bundleID).site
    }

    static func projectPrivacyURL(_ files: ListingProject, bundleID: String) -> String? {
        projectBinding(files, bundleID: bundleID).privacyURL
    }

    private struct ProjectLinks {
        var sites = Set<Site>()
        var site: Site? { sites.count == 1 ? sites.first : nil }
        var privacyURL: String?

        mutating func inspect(_ source: String, bundleID: String) {
            let text = source.components(separatedBy: .newlines).filter { !$0.trimmed.hasPrefix("//") }.joined(
                separator: "\n")
            let required = StorePages.pageFiles.dropFirst()
            let complete = required.allSatisfy { text.contains($0) }
            let pattern = #"https://[A-Za-z0-9-]+\.github\.io/[A-Za-z0-9._-]+/[^"'\s<>]*"#
            var range = text.startIndex..<text.endIndex
            var candidates = Set<Site>()
            var usesBase = false
            var invalid = false
            while let match = text.range(of: pattern, options: .regularExpression, range: range) {
                range = match.upperBound..<text.endIndex
                let value = String(text[match])
                if privacyURL == nil, Self.explicitPrivacyLink(value, preceding: text[..<match.lowerBound]) {
                    privacyURL = value
                }
                guard complete else { continue }
                guard let site = Site(value, bundleID: bundleID) else {
                    invalid = true
                    continue
                }
                candidates.insert(site)
                if value == site.prefix { usesBase = true }
            }
            // Source code may concatenate a single base URL and six filenames, or
            // spell out all six URLs. Never construct missing pages from a lone link.
            guard !invalid, candidates.count == 1, let site = candidates.first,
                usesBase || required.allSatisfy({ text.contains(site.prefix + $0) })
            else { return }
            sites.insert(site)
        }

        // A legacy privacy link with no declared language is a reason to pause
        // for review, never a source for six inferred URLs or an automatic upload.
        private static func explicitPrivacyLink(_ link: String, preceding: Substring) -> Bool {
            guard let url = PublicPage.url(link), url.query == nil, url.fragment == nil,
                url.pathComponents.count == 3,
                url.lastPathComponent.range(
                    of: #"(?i)^privacy(?:[-_]?policy)?(?:[-_](?:zh|en))?\.html$"#, options: .regularExpression) != nil,
                !StorePages.isShared(
                    owner: String((url.host ?? "").dropLast(".github.io".count)), repository: url.pathComponents[1])
            else { return false }
            let marker = #"(?i)\b[a-z0-9_]*privacy(?:[_-]?policy)?(?:[_-]?(?:url|link|uri))?\b[^;/]{0,160}$"#
            return preceding.suffix(220).range(of: marker, options: .regularExpression) != nil
        }
    }

    static func projectBinding(_ files: ListingProject, bundleID: String) -> (site: Site?, privacyURL: String?) {
        // Read only potential app source files. README examples don't establish a binding.
        let excluded = ["pods", "build", "tests", "test", "backup", "archives", "dist", "vendor", "example", "android"]
        var bases = [
            "", "ios", "lib", "lib/config", "lib/services", "lib/screens", "lib/core", "lib/constants",
            "lib/features/settings", "lib/ui", "lib/screens/settings",
        ]
        for prefix in ["", "ios"] {
            let projects = files.children(prefix).filter { $0.hasSuffix(".xcodeproj") }.map { String($0.dropLast(10)) }
            let iosRoot = prefix == "ios" || files.root.lastPathComponent.lowercased() == "ios"
            for name in files.children(prefix).prefix(160) {
                guard !name.contains("."), !excluded.contains(name.lowercased()), !name.hasSuffix("Tests"),
                    iosRoot || projects.contains(name) || name == "Runner"
                else { continue }
                let path = prefix.isEmpty ? name : prefix + "/" + name
                if !bases.contains(path),
                    !FileManager.default.fileExists(atPath: files.root.appending(path: path + "/.git").path)
                {
                    bases.append(path)
                }
            }
        }
        var links = ProjectLinks()
        var count = 0
        for base in bases {
            for name in files.children(base) where name.hasSuffix(".swift") || name.hasSuffix(".dart") {
                guard !name.hasSuffix("Tests.swift"), !name.hasSuffix("_test.dart"), !name.hasSuffix(".g.dart") else {
                    continue
                }
                count += 1
                guard count <= 200, !Task.isCancelled else { return (nil, nil) }
                let file = base.isEmpty ? name : "\(base)/\(name)"
                guard let source = files.text(file), source.contains(".github.io/") else { continue }
                links.inspect(source, bundleID: bundleID)
            }
        }
        guard (try? files.checkCurrent()) != nil else { return (nil, nil) }
        return (links.site, links.privacyURL)
    }

    static func importPages(_ draft: inout ShippingDraft, files: ListingProject) {
        guard draft.pages.existingSiteKey == nil else { return }
        let links = projectBinding(files, bundleID: draft.listing.bundleID)
        guard let site = existingSite(draft) ?? links.site else {
            if let url = links.privacyURL { draft.pages.unboundPrivacyURL = url }
            return
        }

        // A pre-upgrade suggestion or the shared default may adopt a pre-existing
        // dedicated site. Preserve both custom destinations and edited policy text.
        let bundle = draft.listing.bundleID.lowercased().replacingOccurrences(of: ".", with: "-")
        let suggested = String(bundle.prefix(88)) + "-legal"
        let defaultSite = draft.pages.isShared || draft.pages.repository == suggested
        let compatible =
            (draft.pages.owner.isEmpty || draft.pages.owner.lowercased() == site.owner)
            && (draft.pages.repository.isEmpty || draft.pages.repository == site.repository)
        guard defaultSite || compatible, !hasEditedAgreement(draft) || (defaultSite && !site.isShared) else { return }
        var listing = draft.listing
        for (locale, path) in locales {
            for (kind, field) in siteFields {
                let value = site.prefix + "\(kind)-\(locale).html"
                let current = listing[keyPath: path][keyPath: field]
                guard current.isEmpty || current == value else { return }
                listing[keyPath: path][keyPath: field] = value
            }
        }
        draft.listing = listing
        draft.pages.owner = site.owner
        draft.pages.repository = site.repository
        draft.pages.existingSiteKey = (site.owner + "/" + site.repository).lowercased()
        draft.pages.unboundPrivacyURL = nil
    }
}
