import Foundation

struct StoreListing: Codable, Equatable, Sendable {
    struct Copy: Codable, Equatable, Sendable {
        var name = ""
        var subtitle = ""
        var promotionalText = ""
        var description = ""
        var keywords = ""
        var whatsNew = ""
        var supportURL = ""
        var privacyURL = ""
        var termsURL = ""
    }

    enum Kind: String, Codable, CaseIterable, Sendable {
        case subscription = "自动续期订阅"
        case nonConsumable = "非消耗型"
        case consumable = "消耗型"
        case nonRenewing = "非续期订阅"
        var title: String { rawValue }
    }

    struct Item: Codable, Equatable, Identifiable, Sendable {
        var id = UUID()
        var productID = ""
        var referenceName = ""
        var kind: Kind = .nonConsumable
        var zhName = ""
        var enName = ""
        var zhDescription = ""
        var enDescription = ""
        var reviewNotes = ""
        var screenshotPath = ""
    }

    var bundleID = ""
    var version = ""
    var build = ""
    var sku = ""
    var category = ""
    var copyright = ""
    var reviewNotes = ""
    var marketingURL = ""
    var isUpdate = false
    var commerceConfirmed = false
    var zh = Copy()
    var en = Copy()
    var products: [Item] = []
    var diagnostics: [String] = []

}
