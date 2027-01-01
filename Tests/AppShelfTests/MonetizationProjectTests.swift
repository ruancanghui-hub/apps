import Foundation
import XCTest

@testable import AppShelf

final class MonetizationProjectTests: XCTestCase {
    private var repo: URL!
    private var root: URL!

    override func setUpWithError() throws {
        repo = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(
            UUID().uuidString)
        root = repo.appendingPathComponent("apps/one")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: repo)
    }

    private var product: Product {
        let space = Workspace(path: root.path, root: repo.path, openRoot: true, identity: PathTools.identity(root.path))
        return Product(
            name: "One", platform: "iOS / macOS", bundleID: "com.test.one",
            workspaces: [Workspace(path: repo.path), space], selectedWorkspaceID: space.id)
    }

    private func write(_ file: String, _ text: String) throws {
        let url = root.appendingPathComponent(file)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func target(
        path: String = "ios/Runner.xcodeproj", sdk: String = "iphoneos", ids: [String] = ["com.test.one"]
    ) throws {
        var objects: [String: [String: Any]] = [
            "root": ["targets": ids.indices.map { "target\($0)" } + ["test"], "buildConfigurationList": "rootConfig"],
            "rootConfig": ["buildConfigurations": ["rootRelease"]],
            "rootRelease": ["name": "Release", "buildSettings": ["SDKROOT": sdk]],
            "test": [
                "isa": "PBXNativeTarget", "name": "Tests", "productType": "com.apple.product-type.bundle.unit-test",
                "buildConfigurationList": "config0",
            ],
            "dev": ["name": "Debug", "buildSettings": ["PRODUCT_BUNDLE_IDENTIFIER": "com.test.dev"]],
        ]
        for (index, id) in ids.enumerated() {
            objects["target\(index)"] = [
                "isa": "PBXNativeTarget", "name": "Runner", "productType": "com.apple.product-type.application",
                "buildConfigurationList": "config\(index)",
            ]
            objects["config\(index)"] = ["buildConfigurations": ["dev", "release\(index)"]]
            let settings: [String: String] = id.isEmpty ? [:] : ["PRODUCT_BUNDLE_IDENTIFIER": id]
            objects["release\(index)"] = ["name": "Release", "buildSettings": settings]
        }
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["objects": objects, "rootObject": "root"],
            format: .xml, options: 0)
        try write("\(path)/project.pbxproj", String(decoding: data, as: UTF8.self))
    }

    private func flutter(_ dependencies: String = "") throws {
        try write("pubspec.yaml", "name: sample\ndependencies:\n" + dependencies)
        try write("lib/main.dart", "void main() {}")
        try write("ios/Runner/Info.plist", "")
        try target()
    }

    func testUsesSelectedApplicationDirectoryAndReleaseTarget() throws {
        try flutter()
        let project = try MonetizationProject.inspect(product)
        XCTAssertEqual(project.root.path, root.path)
        XCTAssertEqual(project.bundleID, product.bundleID)
        XCTAssertEqual(project.framework, "Flutter · iOS")
        XCTAssertTrue(project.supportsAds)
        var card = product
        card.bundleID = "com.test.dev"
        XCTAssertThrowsError(try MonetizationProject.inspect(card))
        card.bundleID = ""
        XCTAssertEqual(try MonetizationProject.inspect(card).bundleID, "com.test.one")
        try target(ids: ["com.test.one", "com.test.other"])
        XCTAssertThrowsError(try MonetizationProject.inspect(card))
        XCTAssertEqual(try MonetizationProject.inspect(product).bundleID, "com.test.one")
        try target(ids: ["com.test.one", "com.test.one"])
        XCTAssertThrowsError(try MonetizationProject.inspect(product))
    }

    func testRejectsUnsupportedOrStaleDirectory() throws {
        XCTAssertThrowsError(try MonetizationProject.inspect(product))
        try flutter()
        for edit: (inout Product) -> Void in [
            { $0.archived = true }, { $0.selectedWorkspaceID = UUID() }, { $0.selectedWorkspaceID = nil },
            { $0.workspaces[1].identity = "replaced" }, { $0.platform = "Android" }, { $0.bundleID = "com.test.other" },
        ] {
            var card = product
            edit(&card)
            XCTAssertThrowsError(try MonetizationProject.inspect(card))
        }
        let project = root.appendingPathComponent("ios/Runner.xcodeproj")
        let external = repo.appendingPathComponent("External.xcodeproj")
        try FileManager.default.moveItem(at: project, to: external)
        try FileManager.default.createSymbolicLink(at: project, withDestinationURL: external)
        XCTAssertThrowsError(try MonetizationProject.inspect(product))
    }

    func testUnspecifiedPlatformOnlyAcceptsUniqueMatch() throws {
        var card = product
        card.platform = ""
        try target(path: "Mac.xcodeproj", sdk: "macosx")
        XCTAssertFalse(try MonetizationProject.inspect(card).supportsAds)
        try target(path: "iPhone.xcodeproj", sdk: "iphoneos")
        XCTAssertThrowsError(try MonetizationProject.inspect(card))
        card.platform = "iOS"
        XCTAssertTrue(try MonetizationProject.inspect(card).supportsAds)
    }

    func testIgnoresLinkedSourcesNestedReposAndDoesNotCountConsumablesAsLifetimeAccess() throws {
        try flutter()
        let external = repo.appendingPathComponent("ads.dart")
        try "AppOpenAd.load()".write(to: external, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("lib/external.dart"), withDestinationURL: external)
        try write("lib/third_party/.git", "gitdir: ../other")
        try write("lib/third_party/ads.dart", "AppOpenAd.load()")
        try write("lib/features/shop.dart", "await _iap.buyConsumable(purchaseParam: p);")
        let project = try MonetizationProject.inspect(product)
        XCTAssertFalse(project.evidence(for: .ads).needsReview)
        XCTAssertFalse(project.evidence(for: .purchase).hasImplementation)
        XCTAssertTrue(project.evidence(for: .purchase).details.contains { $0.contains("shop.dart") })
    }

    func testSeparatesDependenciesAndCommentsFromImplementation() throws {
        try flutter("  google_mobile_ads: any\n  in_app_purchase: any")
        try write(
            "lib/annotations.dart",
            """
            // MobileAds.instance.initialize()
            /* AppOpenAd.load() */
            var subscription = updates.listen((event) {});
            const legal = 'product.purchase()';
            """)
        try write("test/ads.dart", "AppOpenAd.load();")
        try write("lib/mock_test.dart", "AppOpenAd.load();")
        try write("lib/orphan.dart", "/* product.purchase(); */")
        let project = try MonetizationProject.inspect(product)
        for kind in MonetizationKind.allCases {
            XCTAssertFalse(project.evidence(for: kind).hasImplementation)
            XCTAssertTrue(project.evidence(for: kind).details.contains { $0.contains("pubspec.yaml") })
        }
    }

    func testNoAdsAndFreePromisesRequireReviewWithoutReportingIntegration() throws {
        try flutter()
        try write(
            "lib/legal/legal_content.dart",
            """
            const english = 'Free and ad-free. No subscriptions, in-app purchases, or paid upgrades.';
            const chinese = '免费使用，无广告、订阅、应用内购买或付费升级。';
            """)
        let project = try MonetizationProject.inspect(product)
        for kind in MonetizationKind.allCases {
            let evidence = project.evidence(for: kind)
            XCTAssertFalse(evidence.hasImplementation)
            XCTAssertTrue(evidence.needsReview)
            XCTAssertTrue(evidence.details.contains { $0.hasPrefix("核对承诺") && $0.contains("legal_content.dart") })
            let text = try project.prompt(for: kind, config: .init())
            XCTAssertTrue(text.contains("flutter pub get --offline"))
            XCTAssertTrue(text.contains("thread/start"))
            XCTAssertTrue(text.contains("保留原文和正式构建行为"))
        }
    }

    func testRecognizesAdCodeAndDistinguishesFlutterProducts() throws {
        try flutter()
        try write("lib/ads.dart", "await MobileAds.instance.initialize();")
        try write("lib/checkout.dart", "await _iap.buyNonConsumable(purchaseParam: p);")
        var project = try MonetizationProject.inspect(product)
        XCTAssertTrue(project.evidence(for: .ads).hasImplementation)
        XCTAssertFalse(project.evidence(for: .purchase).hasImplementation)
        XCTAssertTrue(project.evidence(for: .purchase).needsReview)
        try write("lib/catalog.dart", "const monthlyId = 'com.test.monthly';")
        project = try MonetizationProject.inspect(product)
        XCTAssertTrue(project.evidence(for: .subscription).hasImplementation)
        XCTAssertFalse(project.evidence(for: .purchase).hasImplementation)
        try write("lib/catalog.dart", "const one = 'com.test.lifetime';")
        project = try MonetizationProject.inspect(product)
        XCTAssertTrue(project.evidence(for: .purchase).hasImplementation)
        XCTAssertFalse(project.evidence(for: .subscription).hasImplementation)
    }

    func testNativeTargetAndTestOnlyDefaults() throws {
        try target(path: "One.xcodeproj")
        try write("Sources/Paywall.swift", "import StoreKit\nlet store = SubscriptionStoreView(groupID: id)")
        let project = try MonetizationProject.inspect(product)
        XCTAssertTrue(project.evidence(for: .subscription).hasImplementation)
        XCTAssertFalse(project.evidence(for: .purchase).hasImplementation)
        for kind in MonetizationKind.allCases {
            let text = try project.prompt(for: kind, config: MonetizationConfig())
            XCTAssertTrue(text.contains("com.test.one"))
            XCTAssertTrue(text.contains("gpt-6.3-astra") && text.contains("ultra"))
            XCTAssertTrue(text.contains("xcodebuild"))
            XCTAssertFalse(text.contains(repo.path))
            XCTAssertFalse(ToolInstallation.containsSensitiveText(text))
            if kind == .ads {
                XCTAssertTrue(text.contains("ca-app-pub-3940256099942544/5575463023"))
            } else {
                XCTAssertTrue(text.contains(".storekit"))
                XCTAssertTrue(text.contains("恢复购买"))
            }
        }
    }

    func testMacSwiftPackageAndMacFlutterRejectAdsOnly() throws {
        var card = product
        card.platform = "macOS"
        try write("Package.swift", "platforms: [.macOS(.v14)], targets: [.executableTarget(name: \"One\")]")
        try write("Resources/Info.plist", "{ CFBundleIdentifier = \"com.test.one\"; }")
        var project = try MonetizationProject.inspect(card)
        XCTAssertFalse(project.supportsAds)
        XCTAssertThrowsError(try project.prompt(for: .ads, config: .init()))
        XCTAssertTrue(try project.prompt(for: .purchase, config: .init()).contains("swift test"))
        try flutter()
        try target(path: "macos/Runner.xcodeproj", sdk: "macosx", ids: [""])
        try write("macos/Runner/Configs/AppInfo.xcconfig", "PRODUCT_BUNDLE_IDENTIFIER = com.test.one")
        project = try MonetizationProject.inspect(card)
        XCTAssertEqual(project.framework, "Flutter · macOS")
        XCTAssertFalse(project.supportsAds)
        XCTAssertTrue(try project.prompt(for: .subscription, config: .init()).contains("feature_check.py"))
    }

    func testChecksOptionalIDsAndLimitsScopeToRequestedAction() throws {
        try flutter()
        let project = try MonetizationProject.inspect(product)
        var config = MonetizationConfig(adAppID: "ca-app-pub-1234567890123456~1234567890")
        XCTAssertThrowsError(try project.prompt(for: .ads, config: config))
        config.adUnitID = "ca-app-pub-1234567890123457/1234567890"
        XCTAssertNotNil(config.validationError(for: .ads))
        config.adUnitID = "ca-app-pub-1234567890123456/1234567890"
        config.purchaseID = "com.one.pro_unlock"
        config.subscriptionID = "com.one.pro-monthly"
        config.subscriptionBenefit = "可更换主题"
        let ads = try project.prompt(for: .ads, config: config)
        XCTAssertTrue(ads.contains(config.adAppID) && ads.contains(config.adUnitID))
        XCTAssertFalse(ads.contains(config.purchaseID))
        let text = try project.prompt(for: .subscription, config: config)
        XCTAssertTrue(text.contains(config.subscriptionID) && text.contains(config.subscriptionBenefit))
        XCTAssertFalse(text.contains(config.adAppID) || text.contains(config.purchaseID))
        config.purchaseID = config.subscriptionID
        XCTAssertNotNil(config.validationError(for: .subscription))
        for id in ["contains spaces", "test;run", String(repeating: "a", count: 101)] {
            config.purchaseID = id
            XCTAssertNotNil(config.validationError(for: .purchase))
        }
        config.purchaseID = ""
        for benefit in ["权益\n越界", "token=anything", String(repeating: "a", count: 201)] {
            config.purchaseBenefit = benefit
            XCTAssertNotNil(config.validationError(for: .purchase))
        }
    }
}
