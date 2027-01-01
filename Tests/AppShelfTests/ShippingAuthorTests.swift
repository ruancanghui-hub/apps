import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest

@testable import AppShelf

final class ShippingAuthorTests: XCTestCase {
    private let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private var root: URL { base.appending(path: "App") }
    private let site = "https://demo-dev.github.io/demo-prvate/"
    private let bundle = "app.notes.colors"
    private let sku = "monthly.test.product"

    private func put(_ value: String, _ path: String) throws {
        let url = root.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try value.write(to: url, atomically: false, encoding: .utf8)
    }

    private func image(_ path: String) throws {
        let url = root.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let context = try XCTUnwrap(CGContext(data: nil, width: 750, height: 1334, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }

    override func setUpWithError() throws { try put("version: 1.0+7\ndescription: 按颜色整理并筛选笔记", "pubspec.yaml") }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: base) }

    private func draft(at path: URL? = nil) throws -> ShippingDraft {
        let project = path ?? root
        let ws = Workspace(path: project.path, identity: PathTools.identity(project.path))
        let product = Product(name: "图钉", platform: "iOS", bundleID: bundle, workspaces: [ws], selectedWorkspaceID: ws.id)
        return try ShippingDraft.scan(product, products: [product], resource: nil)
    }

    private var catalog: String {
        """
        {"subscriptionGroups":[{"subscriptions":[{"productID":"\(sku)","type":"RecurringSubscription",
         "localizations":[{"locale":"en_US","displayName":"Color Notes Pro","description":"Extra colors"}]}]}]}
        """
    }

    private func manifest(_ build: String, screenshot: String) -> String {
        """
        {"bundleID":"\(bundle)","marketingVersion":"1.0","sourceBuild":"\(build)","sku":"notes-v1",
         "supportEmail":"help@notes.app","category":"Productivity","commerceConfirmed":true,
         "zh-Hans":{"name":"彩签","description":"按颜色归类"},"en":{"name":"Color Notes"},
         "products":[{"productID":"\(sku)","type":"RecurringSubscription","zhName":"彩签会员",
         "enName":"Do not replace","reviewScreenshot":"\(screenshot)"}]}
        """
    }

    func testNativeTargetStringsOnlyFromMatchingBundle() throws {
        try put("""
            { objects = {
                A = { name = Release; buildSettings = {
                    PRODUCT_BUNDLE_IDENTIFIER = "app.notes.colors"; MARKETING_VERSION = "1.0"; CURRENT_PROJECT_VERSION = "7";
                    INFOPLIST_FILE = "Notes/Info.plist";
                }; };
            }; }
            """, "ios/Notes.xcodeproj/project.pbxproj")
        try put(#""CFBundleDisplayName" = "Color Notes";"#, "ios/Notes/en.lproj/InfoPlist.strings")
        try put(#""app_description" = "按颜色整理笔记";"#, "ios/Notes/zh-Hans.lproj/Localizable.strings")
        try put(#""CFBundleDisplayName" = "Other App";"#, "ios/Other/en.lproj/InfoPlist.strings")
        let result = try draft()
        XCTAssertEqual(result.listing.en.name, "Color Notes")
        XCTAssertEqual(result.listing.zh.description, "按颜色整理笔记")
    }

    func testScopedDraftAndReviewImageImportAreIdempotent() throws {
        try put(catalog, "ios/App/Notes.storekit")
        try put(manifest("7", screenshot: "../内购审核/en/month.png"), "上架复核/商店字段草稿.json")
        try image("内购审核/en/month.png")
        var prepared = try draft()
        prepared.listing.zh.name = "保留原文"
        let result = ShippingAuthor.importLocal(prepared)
        XCTAssertEqual(result.listing.zh.name, "保留原文")
        XCTAssertEqual(result.listing.en.name, "Color Notes")
        XCTAssertEqual(result.listing.sku, "notes-v1")
        XCTAssertEqual(result.listing.category, "Productivity")
        XCTAssertEqual(result.pages.email, "help@notes.app")
        let item = try XCTUnwrap(result.listing.products.first)
        XCTAssertEqual(item.kind, .subscription)
        XCTAssertEqual(item.enName, "Color Notes Pro")
        XCTAssertEqual(item.zhName, "彩签会员")
        XCTAssertTrue(item.screenshotPath.hasSuffix("/内购审核/en/month.png"))
        XCTAssertFalse(result.listing.commerceConfirmed)
        XCTAssertEqual(ShippingAuthor.importLocal(result), result)
        let directory = base.appending(path: "output")
        try result.listing.export(to: directory)
        let markdown = try String(contentsOf: directory.appending(path: "上架AppStore填写资料.md"), encoding: .utf8)
        XCTAssertTrue(markdown.contains("![商品 1 审核截图](iap/\(sku).png)"))
        XCTAssertFalse(markdown.contains(root.path))
    }

    func testCrossBuildMetadataAndEscapingReviewFilesAreRejected() throws {
        try put(catalog, "ios/App/Notes.storekit")
        try image("../内购审核/en/month.png")
        try put(manifest("6", screenshot: "../内购审核/en/month.png"), "上架复核/商店字段草稿.json")
        let stale = ShippingAuthor.importLocal(try draft())
        XCTAssertTrue(stale.pages.email.isEmpty)
        XCTAssertTrue(stale.listing.en.name.isEmpty)
        try put(manifest("7", screenshot: "../../内购审核/en/month.png"), "上架复核/商店字段草稿.json")
        var current = ShippingAuthor.importLocal(try draft())
        current.listing.commerceConfirmed = true
        XCTAssertTrue(current.listing.products[0].screenshotPath.isEmpty)
        XCTAssertTrue(current.listing.issues().contains { $0.contains("缺少审核截图") })
    }

    func testMemberScreenshotAddedAfterScanIsPickedUp() throws {
        try put(catalog, "ios/App/Notes.storekit")
        let prepared = try draft()
        try image("会员审核/\(sku).png")
        var listing = ShippingAuthor.importLocal(prepared).listing
        XCTAssertTrue(listing.products[0].screenshotPath.hasSuffix("\(sku).png"))
        listing.products.append(.init(productID: "another.name", screenshotPath: listing.products[0].screenshotPath))
        XCTAssertTrue(listing.issues().contains { $0.contains("共用同一审核截图") })
    }

    func testMissingScreenshotBlocksOnlyUploadAndSymlinksRemainErrors() throws {
        let lost = root.appending(path: "会员审核/expired.png")
        var listing = try draft().listing
        listing.products = [.init(productID: sku, kind: .subscription, screenshotPath: lost.path)]
        listing.commerceConfirmed = true
        XCTAssertTrue(listing.issues().contains { $0.contains("原审核截图") })
        let directory = base.appending(path: "export")
        try listing.export(to: directory)
        let metadata = try JSONDecoder().decode(StoreListing.self, from: Data(contentsOf: directory.appending(path: "listing.json")))
        XCTAssertEqual(metadata.products.map(\.productID), [sku])
        XCTAssertEqual(metadata.products[0].screenshotPath, "")
        let markdown = try String(contentsOf: directory.appending(path: "上架AppStore填写资料.md"), encoding: .utf8)
        XCTAssertTrue(markdown.contains("审核截图待补"))
        XCTAssertFalse(markdown.contains(lost.path))
        let link = root.appending(path: "linked.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: lost)
        listing.products[0].screenshotPath = link.path
        XCTAssertThrowsError(try listing.export(to: base.appending(path: "unsafe")))
    }

    func testExistingSiteFromWorkspaceRootIOSAndRunner() throws {
        let source = "let base = \"\(site)\"\n" + StorePages.pageFiles.dropFirst().map { "\"\($0)\"" }.joined(separator: ", ")
        try put(source, "ios/RiftDuel/Game.swift")
        for project in [root, root.appending(path: "ios"), root.appending(path: "ios/RiftDuel")] {
            let scan = try draft(at: project)
            XCTAssertEqual(ShippingAuthor.projectSite(scan)?.repository, "demo-prvate")
            let prepared = ShippingAuthor.importLocal(scan)
            XCTAssertEqual(ShippingAuthor.existingSite(prepared)?.owner, "demo-dev")
            XCTAssertEqual(prepared.listing.en.termsURL, site + "terms-en.html")
            XCTAssertTrue(prepared.pages.usesBoundSite)
            var redirected = prepared
            redirected.listing.zh.supportURL = site + "support-zh.html?token=wrong"
            XCTAssertNil(ShippingAuthor.existingSite(redirected))
        }
        var custom = try draft()
        custom.pages.repository = "manual-site"
        XCTAssertEqual(ShippingAuthor.importLocal(custom).pages.repository, "manual-site")
        try put(source.replacingOccurrences(of: "demo-prvate", with: "second"), "ios/Runner/Other.swift")
        XCTAssertNil(ShippingAuthor.projectSite(try draft()))
    }

    func testCorrectlyScopedCodexDraftLeavesManualValuesUntouched() async throws {
        var source = try draft()
        source.listing.en.name = "Color Notes"
        source.listing.reviewNotes = "internal reviewer"
        source.listing.products = [.init(productID: sku, kind: .subscription, enName: "More colors")]
        source.pages.privacyZH = "保留现有正文"
        source.pages.email = "help@notes.app"
        let output = try await ShippingAuthor.fill(source) { prompt, schema in
            XCTAssertTrue(prompt.contains("按颜色整理并筛选笔记"))
            XCTAssertTrue(prompt.contains("More colors"))
            for prohibited in [self.sku, self.bundle, self.root.path, "internal reviewer", "help@notes.app", "保留现有正文"] {
                XCTAssertFalse(prompt.contains(prohibited))
            }
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: schema) as? [String: Any])
            let keys = try XCTUnwrap(object["required"] as? [String])
            XCTAssertFalse(keys.contains("en_name"))
            XCTAssertFalse(keys.contains("privacyZH"))
            var fields = Dictionary(uniqueKeysWithValues: keys.map { ($0, "") })
            fields["termsZH"] = String(repeating: "彩签支持按颜色筛选个人笔记。", count: 9)
            fields["privacyEN"] = String(repeating: "Use colors to organize your notes. ", count: 4)
            fields["en_description"] = "Sort notes by color."
            fields["p0_zhName"] = "更多颜色"
            return try JSONEncoder().encode(fields)
        }
        XCTAssertEqual(output.pages.privacyZH, source.pages.privacyZH)
        XCTAssertTrue(output.pages.privacyEN.contains("Use colors"))
        XCTAssertTrue(output.pages.termsZH.contains("按颜色"))
        XCTAssertFalse(StorePages.problems(output.pages).isEmpty)
        XCTAssertEqual(output.listing.en.description, "Sort notes by color.")
        XCTAssertEqual(output.listing.products[0].zhName, "更多颜色")
        XCTAssertEqual(output.listing.products[0].productID, sku)
        XCTAssertFalse(output.listing.commerceConfirmed)
    }

    func testFallbackIsAppSpecificBlockedAndCanBeCompletedUponRetry() async throws {
        var source = try draft()
        source.listing.en.name = "Color Notes"
        source.pages.termsZH = "保留我自己的条款"
        let draft = ShippingAuthor.localFallback(source)
        XCTAssertTrue(draft.pages.privacyZH.contains("图钉"))
        XCTAssertTrue(draft.pages.privacyEN.contains("Color Notes"))
        XCTAssertTrue(draft.pages.termsEN.contains("[Enter the confirmed date]"))
        XCTAssertEqual(draft.pages.termsZH, source.pages.termsZH)
        XCTAssertFalse(StorePages.problems(draft.pages).isEmpty)
        XCTAssertEqual(ShippingAuthor.localFallback(draft), draft)
        let result = try await ShippingAuthor.fill(draft) { _, schema in
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: schema) as? [String: Any])
            let keys = try XCTUnwrap(object["required"] as? [String])
            XCTAssertTrue(keys.contains("privacyEN"))
            XCTAssertFalse(keys.contains("termsZH"))
            var fields = Dictionary(uniqueKeysWithValues: keys.map { ($0, "") })
            fields["privacyEN"] = String(repeating: "Color Notes lets you organize personal notes by color. ", count: 3)
            return try JSONEncoder().encode(fields)
        }
        XCTAssertTrue(result.pages.privacyEN.contains("Color Notes lets you organize"))
        XCTAssertEqual(result.pages.termsZH, source.pages.termsZH)
    }

    func testNoBlanksMakeNoRequestAndSensitiveFactsStayLocal() async throws {
        var source = try draft()
        source.listing.zh = .init(name: "彩签", subtitle: "颜色", promotionalText: "按颜色筛选笔记", description: "彩签", keywords: "彩签")
        source.listing.en = .init(name: "Notes", subtitle: "Colors", promotionalText: "Colors", description: "Notes", keywords: "notes")
        source.listing.category = "Productivity"
        source.listing.reviewNotes = "Open Notes"
        source.submission = ShippingSubmission(subcategories: "Utilities", reviewNotesZH: "打开笔记。",
            ageRating: "内容｜笔记", privacy: "存储｜本机保存")
        source.pages.privacyZH = "隐私政策"
        source.pages.privacyEN = "Privacy"
        source.pages.termsZH = "用户协议"
        source.pages.termsEN = "Terms"
        _ = try await ShippingAuthor.fill(source) { _, _ in XCTFail("Nothing to complete"); return Data() }
        source.facts = "password: do not send"
        source.listing.en.description = ""
        do {
            _ = try await ShippingAuthor.fill(source) { _, _ in XCTFail("Private facts"); return Data() }
            XCTFail("Sensitive inputs must be rejected")
        } catch {}
    }
}
