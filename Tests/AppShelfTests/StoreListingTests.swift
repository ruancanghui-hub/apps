import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest

@testable import AppShelf

final class StoreListingTests: XCTestCase {
    private let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private var project: URL { base.appending(path: "App") }
    private var output: URL { base.appending(path: "release") }
    private var product: Product {
        let space = Workspace(
            path: project.path, root: base.path, openRoot: true, identity: PathTools.identity(project.path))
        return Product(
            name: "小纸片", platform: "iOS", bundleID: "app.sample.notes", workspaces: [space],
            selectedWorkspaceID: space.id)
    }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: base)
    }

    private func put(_ value: String, _ name: String, root: URL? = nil) throws {
        let path = (root ?? project).appending(path: name)
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try value.write(to: path, atomically: false, encoding: .utf8)
    }

    private func discover(_ resource: PromoResource? = nil) throws -> StoreListing {
        try StoreListing.discover(product: product, resource: resource)
    }

    private func image(_ name: String) throws -> URL {
        let url = project.appending(path: name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let ctx = try XCTUnwrap(
            CGContext(
                data: nil, width: 750, height: 1334, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let output = try XCTUnwrap(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(output, try XCTUnwrap(ctx.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(output))
        return url
    }

    func testPreferredTextAndSelectedProjectAreIsolated() throws {
        try put("version: 1.2.3+15 # comment", "pubspec.yaml")
        try put("中文商店标题", "ios/fastlane/metadata/zh-Hans/name.txt")
        try put("Not this", "ios/fastlane/metadata/en-US/name.txt", root: base)
        try put("中文关键词", "fastlane/metadata/zh-Hans/keywords.txt")
        try put("password: dummy", "fastlane/metadata/en-US/keywords.txt")
        try put(
            """
            === 应用信息 ===
            名称：备用标题
            副标题：分组收藏
            主要类别：效率

            === 宣传文本 ===
            随时记下灵感。

            === 描述 ===
            让灵感留在这里。
            === 其他 ===
            测试账号：dummy
            """, "docs/app_store_connect/zh-Hans.txt")
        try put(
            """
            === App Information ===
            Name: Paper Notes
            SKU: notes_v1
            === Keywords ===
            notes,paper
            """, "docs/app_store_connect/en-US.txt")
        let listing = try discover()
        XCTAssertEqual(listing.zh.name, "中文商店标题")
        XCTAssertEqual(listing.zh.promotionalText, "随时记下灵感。")
        XCTAssertEqual(listing.zh.subtitle, "分组收藏")
        XCTAssertEqual(listing.zh.description, "让灵感留在这里。")
        XCTAssertEqual(listing.zh.keywords, "中文关键词")
        XCTAssertEqual(listing.en.keywords, "notes,paper")
        XCTAssertEqual(listing.en.name, "Paper Notes")
        XCTAssertEqual(listing.category, "效率")
        XCTAssertEqual(listing.sku, "notes_v1")
        XCTAssertEqual(listing.version, "1.2.3")
        XCTAssertEqual(listing.build, "15")
        XCTAssertFalse(listing.containsSensitiveContent)
        XCTAssertFalse(listing.commerceConfirmed)
    }

    func testBilingualMarkdownColumnsAndBlocks() throws {
        try put(
            """
            | 字段 | 简体中文 | English (U.S.) |
            | --- | --- | --- |
            | 名称 | 纸片 | Paper |
            | 副标题 | 随手收藏 | Bookmark ideas |

            ### 简体中文描述
            ~~~text
            日常记录。
            ~~~

            ### English description
            ~~~
            Capture your day.
            ~~~

            ## 3. 关键词（Keywords）
            - **English（直接复制）**
            ~~~
            daily,paper
            ~~~
            - **中文对照**：
            ~~~
            日常,收藏
            ~~~
            """, "docs/store/app-store-submission.md")
        let listing = try discover()
        XCTAssertEqual(listing.zh.name, "纸片")
        XCTAssertEqual(listing.en.name, "Paper")
        XCTAssertEqual(listing.zh.subtitle, "随手收藏")
        XCTAssertEqual(listing.en.subtitle, "Bookmark ideas")
        XCTAssertEqual(listing.zh.description, "日常记录。")
        XCTAssertEqual(listing.en.description, "Capture your day.")
        XCTAssertEqual(listing.en.keywords, "daily,paper")
        XCTAssertEqual(listing.zh.keywords, "日常,收藏")
    }

    func testMixedCaseDocFolderAndAlternativeLanguageSections() throws {
        try put(
            """
            ## 1.1 关键词（Keywords）
            ~~~
            随笔,笔记
            ~~~

            英文市场可用：
            ~~~
            notes,book
            ~~~

            ## 商店文案
            ### 简体中文
            - 应用名　手记
            - 副标题　随时可记

            ### 繁體中文
            - 副标题　此处不应导入
            **描述**
            這是繁體中文。

            ### English
            - Name　Pocket Notes
            - Promotional text　Keep ideas handy.
            **Description**
            Quick notes for the day.
            """, "Docs/上架appstore资料.md")
        let listing = try discover()
        XCTAssertEqual(listing.zh.name, "手记")
        XCTAssertEqual(listing.zh.subtitle, "随时可记")
        XCTAssertEqual(listing.en.name, "Pocket Notes")
        XCTAssertEqual(listing.en.promotionalText, "Keep ideas handy.")
        XCTAssertEqual(listing.en.description, "Quick notes for the day.")
        XCTAssertEqual(listing.zh.keywords, "随笔,笔记")
        XCTAssertEqual(listing.en.keywords, "notes,book")
    }

    func testPreparedUpdateAndStorefront() throws {
        try put("version: 1.0.0+5", "pubspec.yaml")
        let p = product
        var entry = PromoResource(product: p)
        let json =
            #"{"resultCount":1,"results":[{"kind":"software","trackId":123456789,"trackName":"Real Notes","bundleId":"app.sample.notes","version":"1.0.0"}]}"#
        XCTAssertTrue(entry[.ios].adopt(try StoreCheck.parse(Data(json.utf8), bundle: p.bundleID, market: "us")))
        entry[.ios].nextRelease = ReleasePlan(version: "2.0", build: "7")
        let listing = try StoreListing.discover(product: p, resource: entry)
        XCTAssertEqual(listing.en.name, "Real Notes")
        XCTAssertEqual(listing.version, "2.0")
        XCTAssertEqual(listing.build, "7")
        XCTAssertTrue(listing.isUpdate)
        XCTAssertTrue(listing.issues().contains { $0.contains("英文新增内容") })
        XCTAssertTrue(listing.diagnostics.contains { $0.contains("1.0.0") })
        XCTAssertFalse(try discover(entry).isUpdate)
    }

    func testCatalogSourceDedupAndReviewAssets() throws {
        try put(
            """
            {
                "products": [
                    {"productID":"notes.pro","type":"NonConsumable","referenceName":"Pro"},
                    {"productID":"notes.coins","type":"Consumable"}
                ],
                "nonRenewingSubscriptions": [{"productID":"notes.pass"}],
                "subscriptionGroups":[{"subscriptions":[
                    {"productID":"notes.monthly","type":"RecurringSubscription","localizations":[
                        {"locale":"zh_CN","displayName":"月会员","description":"每月无限笔记"},
                        {"locale":"en_US","displayName":"Monthly","description":"Unlimited notes monthly"}
                    ]}
                ]}]
            }
            """, "ios/Runner/Purchases.storekit")
        try put(
            """
            // const monthlyID = 'ignored.monthly';
            const productID = 'notes.pro';
            const yearlyID = 'notes.yearly';
            const sample = 'local.appshelf.demo.yearly';
            """, "lib/product_ids.dart")
        try put("const yearlyID = 'other.yearly';", "test/product_ids.dart")
        let url = try image("iap/notes.monthly.png")
        try put("invalid screenshot", "iap/notes.pass.png")
        let listing = try discover()
        XCTAssertTrue(listing.diagnostics.contains { $0.contains("notes.pass") && $0.contains("不符合规格") })
        XCTAssertEqual(
            listing.products.map(\.productID),
            ["notes.coins", "notes.monthly", "notes.pass", "notes.pro", "notes.yearly"])
        XCTAssertEqual(
            listing.products.map(\.kind), [.consumable, .subscription, .nonRenewing, .nonConsumable, .subscription])
        let month = try XCTUnwrap(listing.products.first { $0.productID == "notes.monthly" })
        XCTAssertEqual(month.zhName, "月会员")
        XCTAssertEqual(month.enDescription, "Unlimited notes monthly")
        XCTAssertEqual(
            URL(fileURLWithPath: month.screenshotPath).resolvingSymlinksInPath(), url.resolvingSymlinksInPath())
        XCTAssertEqual(listing.issues().filter { $0.contains("缺少审核截图") }.count, 4)
        XCTAssertEqual(listing.products.first { $0.productID == "notes.pro" }?.referenceName, "Pro")
    }

    func testExportIsPortableAndNeverOverwrites() throws {
        var listing = try discover()
        listing.zh.description = "第一段\n~~~\n第二段"
        listing.en.description = "Write notes."
        listing.products = [
            .init(productID: "notes.pro", screenshotPath: try image("one.png").path),
            .init(productID: "notes.monthly", kind: .subscription, screenshotPath: try image("two.png").path),
        ]
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try listing.export(to: output)
        let json = try Data(contentsOf: output.appending(path: "listing.json"))
        let exported = try JSONDecoder().decode(StoreListing.self, from: json)
        let md = try String(contentsOf: output.appending(path: "上架AppStore填写资料.md"), encoding: .utf8)
        XCTAssertEqual(exported.products.map(\.screenshotPath), ["iap/notes.pro.png", "iap/notes.monthly.png"])
        XCTAssertFalse(String(decoding: json, as: UTF8.self).contains(base.lastPathComponent))
        XCTAssertTrue(md.contains("~~~~text\n第一段\n~~~\n第二段\n~~~~"))
        XCTAssertTrue(md.contains("Write notes."))
        for item in exported.products {
            XCTAssertTrue(md.contains("](\(item.screenshotPath))"))
            try StoreMedia.validateReviewScreenshot(output.appending(path: item.screenshotPath))
        }
        XCTAssertThrowsError(try listing.export(to: output))
        XCTAssertEqual(try Data(contentsOf: output.appending(path: "listing.json")), json)
    }

    func testInvalidFieldsDuplicateAndTraversal() throws {
        var listing = try discover()
        listing.zh.keywords = String(repeating: "中", count: 34)
        listing.en.name = String(repeating: "a", count: 31)
        listing.reviewNotes = String(repeating: "中", count: 1334)
        listing.products = [
            .init(productID: "../outside", screenshotPath: try image("image.png").path),
            .init(productID: "notes.annual"), .init(productID: "Notes.Annual"),
        ]
        let issues = listing.issues().joined(separator: ",")
        for problem in ["中文关键词", "英文名称", "4000 字节", "商品 1 ID", "商品 3 ID 重复"] {
            XCTAssertTrue(issues.contains(problem), problem)
        }
        try listing.export(to: output)
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.appending(path: "outside.png").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: base.appending(path: "outside.png").path))
    }

    func testSensitiveContentAndInvalidImagesBlockExport() throws {
        var listing = try discover()
        listing.reviewNotes = "authorization: dummy"
        XCTAssertThrowsError(try listing.export(to: output))
        listing.reviewNotes = ""
        try put("invalid", "tampered.jpg")
        listing.products = [
            .init(productID: "notes.annual", screenshotPath: project.appending(path: "tampered.jpg").path)
        ]
        XCTAssertThrowsError(try listing.export(to: output))
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }

    func testRejectChangedWorkspaceAndIgnoreSymlinks() throws {
        var stale = product
        stale.workspaces[0].identity = "different"
        XCTAssertThrowsError(try StoreListing.discover(product: stale, resource: nil))
        try put("Other app", "fastlane/metadata/en-US/name.txt", root: base)
        try FileManager.default.createSymbolicLink(
            at: project.appending(path: "fastlane"), withDestinationURL: base.appending(path: "fastlane"))
        XCTAssertEqual(try discover().en.name, "")
    }
}
