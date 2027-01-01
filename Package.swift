// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "AppShelf",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "AppShelf", resources: [.copy("PromoSite"), .copy("CampaignResources")]),
        .testTarget(name: "AppShelfTests", dependencies: ["AppShelf"]),
    ]
)
