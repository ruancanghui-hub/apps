import Foundation

struct PromoNotebook: Codable, Sendable {
    var schema = 2
    var draft = PromoDraft()
    var address = ""
    var online = false
    var consentedSite = ""
    var releases: [PromoRecord] = []
    var observations: [PromoObservation] = []
    var releaseOrder: [UUID]?

    static func site(_ address: String) -> URL? {
        guard let parts = URLComponents(string: address), parts.scheme == "https",
            let host = parts.host, host.contains("."), !host.hasSuffix(".example.com"),
            !["example.com", "example.org", "example.net"].contains(host),
            parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
            parts.path.hasSuffix("/v1/"), !parts.path.contains(".."),
            parts.path.range(of: #"^/[a-zA-Z0-9_./-]+$"#, options: .regularExpression) != nil,
            address.range(of: #"[\s\\%]"#, options: .regularExpression) == nil
        else { return nil }
        return parts.url
    }
    var endpoint: String { online ? address : "local" }
    var latest: PromoRecord? { releases.first { $0.endpoint == endpoint && $0.didNotActivate != true } }
    func link(_ resource: PromoResource, _ channel: PromoChannel) -> String? {
        guard let base = Self.site(address), ["menu", "home", "profile"].contains(resource[channel].position) else {
            return nil
        }
        return base.absoluteString + fragment(resource, channel)
    }
    func fragment(_ resource: PromoResource, _ channel: PromoChannel) -> String {
        "#s=\(resource.code)&c=\(channel.rawValue)&p=\(resource[channel].position)"
    }

    mutating func add(_ product: Product) {
        guard !product.archived, !draft.resources.contains(where: { $0.id == product.id }) else { return }
        draft.resources.append(PromoResource(product: product))
    }
}

struct PromoObservation: Codable, Identifiable, Sendable {
    var id = UUID()
    var date = Date()
    var source: String
    var destination: String
    var event: String
    var count: Int
    var note: String
}

struct PromoRecord: Codable, Identifiable, Sendable {
    var id = UUID()
    var date = Date()
    var endpoint: String
    var action: String
    var catalog: PromoCatalog
    var pointer: PromoPointer
    var verified: Bool
    var didNotActivate: Bool?
    var spotCheck: Date?
    var detail: String
    var differences: [String]
}

extension PromoCatalog {
    /// Reapply the current restrictions to history, previews and release comparisons.
    func applying(_ pointer: PromoPointer?) -> Self {
        guard let pointer else { return self }
        var result = self
        let hidden = Set(pointer.blockedItems)
        for (key, sections) in views {
            guard !pointer.blockedSources.contains(key), let channel = key.split(separator: "/").last
            else {
                result.views[key] = nil
                continue
            }
            result.views[key] = sections.compactMap { section in
                let keep = section.items.filter { !hidden.contains($0 + "/" + channel) }
                return keep.isEmpty ? nil : PromoSection(category: section.category, items: keep)
            }
        }
        return result
    }

    /// Retain the previous order and membership only where still eligible.
    /// Rebuild all public fields (including links) from currently approved resources.
    func restoringOrder(of history: Self) -> Self {
        var result = self
        result.views = [:]
        result.items = [:]
        for (key, oldSections) in history.views {
            guard let eligible = views[key], let channel = key.split(separator: "/").last.map(String.init) else {
                continue
            }
            var sections: [PromoSection] = []
            for section in oldSections {
                let ids = Set(eligible.first { $0.category == section.category }?.items ?? [])
                let keep = section.items.filter(ids.contains)
                if keep.isEmpty { continue }
                sections.append(PromoSection(category: section.category, items: keep))
                for id in keep {
                    guard var item = items[id], let destination = item.destinations[channel] else { continue }
                    item.destinations = result.items[id]?.destinations ?? [:]
                    item.destinations[channel] = destination
                    result.items[id] = item
                }
            }
            if !sections.isEmpty { result.views[key] = sections }
        }
        return result
    }
}

struct PromoOrigin: Identifiable, Hashable {
    var id: String
    var name: String
    var category: PromoCategory
    var channel: PromoChannel
    var code: String { String(id.prefix(while: { $0 != "/" })) }
    var label: String { name + " · " + channel.title }
}

extension PromoDraft {
    var origins: [PromoOrigin] {
        resources.flatMap { resource in
            PromoChannel.allCases.compactMap { channel in
                guard resource[channel].source else { return nil }
                return PromoOrigin(
                    id: resource.key(channel), name: resource.name, category: resource.category, channel: channel)
            }
        }
    }
    func label(_ key: String) -> String {
        let parts = key.components(separatedBy: "/")
        let name = resources.first { $0.code == parts.first }?.name ?? String(key.prefix(8))
        return name + " · " + (PromoChannel(rawValue: parts.last ?? "")?.title ?? "")
    }
}
