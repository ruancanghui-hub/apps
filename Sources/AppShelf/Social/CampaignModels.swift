import Foundation

enum CampaignLayout: String, Codable, CaseIterable, Sendable {
    case hero, focus, gallery, finale
}

enum CampaignStyle: String, Codable, CaseIterable, Sendable {
    case festive, vivid, calm, minimal, night
}

struct CampaignScene: Codable, Equatable, Sendable {
    let headline: String
    let detail: String
    let layout: CampaignLayout
    let asset: Int
}

struct CampaignPlan: Codable, Equatable, Sendable {
    let style: CampaignStyle
    let scenes: [CampaignScene]
    // Index the original local selection without sending file identifiers to the model.
    var gallery: [CampaignFrame]?
}

struct CampaignFrame: Codable, Equatable, Sendable {
    let index: Int
    let wholeImage: Bool
}

struct CampaignVisual: Sendable {
    let url: URL
    let isArtwork: Bool
}
