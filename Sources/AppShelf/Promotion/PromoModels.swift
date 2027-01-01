import Foundation

enum PromoCategory: String, Codable, CaseIterable, Sendable {
    case game, app
    var title: String { self == .game ? "游戏" : "应用" }
}

enum PromoChannel: String, Codable, CaseIterable, Sendable {
    case ios = "ios-main"
    case android = "android-main"

    var title: String { self == .ios ? "App Store" : "Google Play" }
    var store: String { self == .ios ? "appstore" : "googleplay" }
}

// MARK: - Private draft. Product.id is the only link back to a development card.

struct PromoListing: Codable, Equatable, Sendable {
    var storefront: AppleSnapshot?
    var checks: [String: StoreCheck]?
    var nextRelease: ReleasePlan?
    var released: [ReleasePlan]?
    var stage: ReleaseStage?
    var releaseVersion: String?
    var releaseNote: String?
    var status: ReleaseStage {
        stage ?? (verifiedAt != nil && !storeURL.isEmpty ? .live : .preparing)
    }
    var source = false
    var target = false
    var storeURL = "" {
        didSet { if storeURL != oldValue { verifiedAt = nil } }
    }
    var publisher = "" {
        didSet { if publisher != oldValue { verifiedAt = nil } }
    }
    var market = "cn" {
        didSet { if market != oldValue { verifiedAt = nil } }
    }
    var age = -1 {
        didSet { if age != oldValue { verifiedAt = nil } }
    }
    var verifiedAt: Date?
    var position = "home" {
        didSet { if position != oldValue { testedAt = nil } }
    }
    var clientVersion = "" {
        didSet { if clientVersion != oldValue { testedAt = nil } }
    }
    var testedAt: Date?
}

struct PromoResource: Identifiable, Codable, Equatable, Sendable {
    var inbox: [GrowthTicket]?
    var reviewSample: ReviewSample?
    var feedbackSyncedAt: Date?
    let id: UUID
    let code: String
    var name: String {
        didSet { if name != oldValue { authorized = false } }
    }
    var summary = "" {
        didSet { if summary != oldValue { authorized = false } }
    }
    var category = PromoCategory.app
    var icon = "" {
        didSet { if icon != oldValue { authorized = false } }
    }
    var authorized = false
    private var listings: [PromoChannel: PromoListing] = [:]

    init(product: Product, reservedCode: String? = nil) {
        id = product.id
        code = reservedCode ?? UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
        name = product.name
    }

    func key(_ channel: PromoChannel) -> String { code + "/" + channel.rawValue }

    subscript(_ channel: PromoChannel) -> PromoListing {
        get { listings[channel] ?? PromoListing(position: category == .game ? "menu" : "home") }
        set { listings[channel] = newValue }
    }
}

struct PromoPlan: Codable, Equatable, Sendable {
    struct Move: Codable, Equatable, Sendable {
        var code: String
        var anchor: String
        var after: Bool
    }

    var first: PromoCategory?
    var enabled: [PromoCategory: Bool] = [:]
    var hidden: Set<String> = []
    var moves: [Move] = []

    var categories: [PromoCategory] { first == .game ? [.game, .app] : [.app, .game] }
    func isEnabled(_ category: PromoCategory) -> Bool { enabled[category] ?? true }

    mutating func move(_ code: String, relativeTo anchor: String, after: Bool) {
        guard code != anchor else { return }
        moves.append(Move(code: code, anchor: anchor, after: after))
    }

    // Replay only the edited positions on today's eligible list. No snapshot can
    // reintroduce a filtered item or freeze the old set of recommended products.
    func ordered(_ codes: [String]) -> [String] {
        var seen = Set<String>()
        var result = codes.filter { seen.insert($0).inserted }
        for move in moves {
            guard move.code != move.anchor, let from = result.firstIndex(of: move.code),
                let anchor = result.firstIndex(of: move.anchor)
            else { continue }
            result.remove(at: from)
            let adjusted = anchor - (from < anchor ? 1 : 0)
            result.insert(move.code, at: adjusted + (move.after ? 1 : 0))
        }
        return result
    }
}

struct PromoDraft: Codable, Equatable, Sendable {
    var developer = ""
    var feedback = ""
    var market = "cn"
    var resources: [PromoResource] = []
    var templates: [PromoCategory: PromoPlan] = [:]
    var overrides: [String: PromoPlan] = [:]

    subscript(template category: PromoCategory) -> PromoPlan {
        get { templates[category] ?? PromoPlan(first: category) }
        set { templates[category] = newValue }
    }

    subscript(source key: String) -> PromoPlan {
        get { overrides[key] ?? PromoPlan() }
        set { overrides[key] = newValue == PromoPlan() ? nil : newValue }
    }

    func plan(for template: PromoCategory, source: String? = nil) -> PromoPlan {
        var base = self[template: template]
        base.first = base.first ?? template
        if let source, let local = overrides[source] {
            base.first = local.first ?? base.first
            base.enabled.merge(local.enabled) { _, custom in custom }
            base.hidden.formUnion(local.hidden)
            base.moves.append(contentsOf: local.moves)
        }
        return base
    }

    // A template position is global. Dropping an item before a host must still
    // move it in that host's view, even though the host itself gets filtered out.
    func ordered(_ eligible: [String], category: PromoCategory, template: PromoCategory, source: String?) -> [String] {
        let keep = Set(eligible)
        let base = self[template: template].ordered(resources.filter { $0.category == category }.map(\.code))
            .filter(keep.contains)
        guard let source else { return base }
        return self[source: source].ordered(base)
    }

    mutating func changeCategory(_ id: UUID, to newCategory: PromoCategory) {
        guard let index = resources.firstIndex(where: { $0.id == id }), resources[index].category != newCategory
        else { return }
        let code = resources[index].code
        resources[index].category = newCategory
        func clean(_ plan: PromoPlan) -> PromoPlan {
            var result = plan
            result.moves.removeAll { $0.code == code || $0.anchor == code }
            return result
        }
        templates = templates.mapValues(clean)
        overrides = overrides.mapValues(clean).filter { $0.value != PromoPlan() }
    }
}

// MARK: - Public allowlist. Only these structures are encoded for the site.

struct PromoCatalog: Codable, Equatable, Sendable {
    var schema = 1
    var version: String
    var developer: String
    var feedback: String
    var views: [String: [PromoSection]]
    var items: [String: PromoItem]
}

struct PromoSection: Codable, Equatable, Sendable {
    var category: PromoCategory
    var items: [String]
}

struct PromoItem: Codable, Equatable, Sendable {
    var name: String
    var summary: String
    var icon: String
    var destinations: [String: PromoDestination]
}

struct PromoDestination: Codable, Equatable, Sendable {
    var store: String
    var id: String
    var market: String
    var campaign: [String: String]? = nil
}

struct PromoBuild: Equatable, Sendable {
    var catalog: PromoCatalog
    var issues: [String] = []
    var warnings: [String] = []
    var reasons: [String: [String: String]] = [:]
}

struct PromoChange: Identifiable, Equatable, Sendable {
    var id: String
    var summary: String
}
