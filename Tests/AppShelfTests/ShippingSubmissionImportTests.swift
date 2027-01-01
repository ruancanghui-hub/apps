import XCTest
@testable import AppShelf

final class ShippingSubmissionImportTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private let bundle = "app.example.duel"
    private var product: Product!

    override func setUpWithError() throws {
        try put("version: 1.2.0+3", "pubspec.yaml")
        let ws = Workspace(path: root.path, identity: PathTools.identity(root.path))
        product = Product(name: "塔防", platform: "iOS", bundleID: bundle, workspaces: [ws], selectedWorkspaceID: ws.id)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func put(_ value: String, _ path: String) throws {
        let file = root.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try value.write(to: file, atomically: true, encoding: .utf8)
    }

    private func scan(_ resource: PromoResource? = nil) throws -> ShippingDraft {
        try ShippingDraft.scan(product, products: [product], resource: resource)
    }

    private func xcode(_ setting: String = "") throws {
        try put("""
            { rootObject = project; objects = {
                project = { buildConfigurationList = base; targets = (app, other); };
                base = { buildConfigurations = (debug, release); };
                debug = { name = Debug; buildSettings = { IPHONEOS_DEPLOYMENT_TARGET = 13.0; }; };
                release = { name = Release; buildSettings = { IPHONEOS_DEPLOYMENT_TARGET = 15.0; }; };
                app = { productType = "com.apple.product-type.application"; buildConfigurationList = appConfigs; };
                appConfigs = { buildConfigurations = (appRelease); };
                appRelease = { name = Release; buildSettings = {
                    PRODUCT_BUNDLE_IDENTIFIER = "\(bundle)";
                    INFOPLIST_FILE = "Runner/Info.plist"; \(setting)
                }; };
                other = { productType = "com.apple.product-type.application"; buildConfigurationList = otherConfigs; };
                otherConfigs = { buildConfigurations = (otherRelease); };
                otherRelease = { name = Release; buildSettings = {
                    PRODUCT_BUNDLE_IDENTIFIER = "other.bundle"; IPHONEOS_DEPLOYMENT_TARGET = 19.0;
                }; };
            }; }
            """, "ios/Runner.xcodeproj/project.pbxproj")
    }

    func testFlutterReleaseUsesSelectedTargetsOrProjectsSettingAndAmericanEnglish() throws {
        try xcode()
        try put(#""CFBundleDisplayName" = "Favourite Tower";"#, "ios/Runner/en.lproj/InfoPlist.strings")
        try put(#""CFBundleDisplayName" = "Favorite Tower";"#, "ios/Runner/en-US.lproj/InfoPlist.strings")
        let draft = try scan()
        XCTAssertEqual(draft.submission?.primaryLanguage, "English (U.S.)")
        XCTAssertEqual(draft.submission?.minimumOS, "iOS 15.0")
        XCTAssertEqual(draft.listing.en.name, "Favorite Tower")
        XCTAssertEqual(draft.listing.version, "1.2.0")
        XCTAssertEqual(draft.listing.build, "3")
        try xcode("IPHONEOS_DEPLOYMENT_TARGET = 16.4;")
        XCTAssertEqual(try scan().submission?.minimumOS, "iOS 16.4")
        try xcode(#"IPHONEOS_DEPLOYMENT_TARGET = "$(CUSTOM_TARGET)";"#)
        XCTAssertEqual(try scan().submission?.minimumOS, "")
        product.bundleID = "different.app"
        XCTAssertEqual(try scan().submission?.minimumOS, "")
    }

    func testOldDraftImportsExplicitSignInEvidenceButNotConditionalOrConflictingCopy() throws {
        var draft = try scan()
        draft.submission = nil
        draft.listing.en.description = "No account required for previews."
        XCTAssertEqual(ShippingAuthor.importLocal(draft).submission?.signIn, "")
        try put("## English\n**Description**\nNo account required. Online matches require a connection.", "docs/商店文案.md")
        let updated = ShippingAuthor.importLocal(draft)
        XCTAssertEqual(updated.submission?.signIn, "No")
        XCTAssertEqual(updated.submission?.primaryLanguage, "English (U.S.)")
        draft.listing.zh.description = "需要登录。"
        XCTAssertEqual(ShippingAuthor.importLocal(draft).submission?.signIn, "")
        draft.submission = ShippingSubmission(primaryLanguage: "French", signIn: "Yes")
        XCTAssertEqual(ShippingAuthor.importLocal(draft).submission, draft.submission)
    }

    func testScopedMetadataKeepsContactPrivateAndRejectsCredentialsAndStaleAnswers() throws {
        let input = """
            {"bundleID":"\(bundle)", "version":"1.2.0","build":"3","supportEmail":"help@example.org",
             "zh-Hans":{"reviewNotes":"选择队长，点击对战。"},
             "submission":{"appleID":123456789,"minimumOS":"16.0","signIn":false,"subcategories":["Strategy","Action"],
                "ageRating":"竞赛｜频繁","privacy":"Password｜not-for-export","release":"定价｜免费",
                "agreements":"主体｜Example","commerce":"测试｜单次购买","email":"private@example.org",
                "firstName":"Example","lastName":"Tester","phone":"invalid"}}
            """
        try put(input.replacingOccurrences(of: #""build":"3""#, with: #""build":"2""#), "docs/store/listing.json")
        XCTAssertEqual(try scan().submission, ShippingSubmission())
        try put(input, "docs/store/listing.json")
        try xcode()
        var draft = try scan()
        let info = try XCTUnwrap(draft.submission)
        XCTAssertEqual(info.appleID, "123456789")
        XCTAssertEqual(info.minimumOS, "iOS 15.0")
        XCTAssertEqual(info.signIn, "No")
        XCTAssertEqual(info.subcategories, "Strategy, Action")
        XCTAssertEqual(info.ageRating, "竞赛｜频繁")
        XCTAssertEqual(info.reviewNotesZH, "选择队长，点击对战。")
        XCTAssertEqual(info.release, "定价｜免费")
        XCTAssertEqual(info.agreements, "主体｜Example")
        XCTAssertEqual(info.commerce, "测试｜单次购买")
        XCTAssertEqual(info.email, "private@example.org")
        XCTAssertEqual(info.firstName, "Example")
        XCTAssertEqual(info.lastName, "Tester")
        XCTAssertTrue(info.phone.isEmpty)
        XCTAssertTrue(info.privacy.isEmpty)
        XCTAssertNoThrow(try info.validate())
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(draft.listing), as: UTF8.self).contains(info.email))
        draft.submission?.subcategories = "Family"
        draft.submission?.email = "manual@example.org"
        let updated = ShippingAuthor.importLocal(draft)
        XCTAssertEqual(updated.submission, draft.submission)
        XCTAssertEqual(updated.pages.email, "help@example.org")
    }

    func testAppleIDRequiresAnUnambiguousMatchForThisCardAndBundle() throws {
        func check(_ id: Int, bundle: String) throws -> StoreCheck {
            let json = """
                {"resultCount":1,"results":[{"kind":"software","trackId":\(id),"trackName":"Duel",
                "bundleId":"\(bundle)","version":"1.0.0"}]}
                """
            return try StoreCheck.parse(Data(json.utf8), bundle: bundle, market: "us")
        }
        var resource = PromoResource(product: product)
        let match = try check(123456789, bundle: bundle)
        XCTAssertTrue(resource[.ios].adopt(match))
        var draft = try scan(resource)
        XCTAssertEqual(draft.submission?.appleID, "123456789")
        draft.submission?.appleID = "111111111"
        draft.importAppleID(from: resource, product: product)
        XCTAssertEqual(draft.submission?.appleID, "111111111")
        resource[.ios].checks?["cn"] = try check(987654321, bundle: bundle)
        XCTAssertEqual(try scan(resource).submission?.appleID, "")
        resource = PromoResource(product: product)
        XCTAssertTrue(resource[.ios].adopt(try check(123456780, bundle: "other.bundle")))
        XCTAssertEqual(try scan(resource).submission?.appleID, "")
        resource = PromoResource(product: Product(name: "Other", platform: "iOS", bundleID: bundle))
        XCTAssertTrue(resource[.ios].adopt(match))
        XCTAssertEqual(try scan(resource).submission?.appleID, "")
    }

    func testDedicatedFastlaneContactFilesOnly() throws {
        let folder = "ios/fastlane/metadata/"
        try put("Games", folder + "primary_category.txt")
        try put("Strategy", folder + "primary_first_sub_category.txt")
        try put("Action", folder + "primary_second_sub_category.txt")
        try put("Riley", folder + "review_information/first_name.txt")
        try put("Review", folder + "review_information/last_name.txt")
        try put("review@example.org", folder + "review_information/email_address.txt")
        try put("+1 202 555 0100", folder + "review_information/phone_number.txt")
        try put("never-import", folder + "review_information/demo_password.txt")
        let draft = try scan()
        let info = try XCTUnwrap(draft.submission)
        XCTAssertEqual(info.subcategories, "Strategy, Action")
        XCTAssertEqual(info.email, "review@example.org")
        XCTAssertTrue(info.hasContact)
        XCTAssertTrue(info.signIn.isEmpty)
        XCTAssertTrue(draft.pages.email.isEmpty)
        XCTAssertFalse(info.fields.contains("never-import"))
    }
}
