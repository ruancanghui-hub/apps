import XCTest
@testable import AppShelf

final class StoreListingMarkdownTests: XCTestCase {
    func testBilingualFieldsAndReviewNotesPreserveCopyAndGroupByReleaseType() {
        var app = StoreListing(bundleID: "com.example.notes", version: "2.0", build: "7",
                               reviewNotes: "Open the library.\nSelect a note.", isUpdate: true, commerceConfirmed: true)
        app.zh = .init(name: "手记", description: "第一段\n~~~\n第二段", whatsNew: "支持排序。")
        app.en = .init(name: "Journal", description: "Take notes.", whatsNew: "Sort your notes.")
        app.diagnostics = ["请核对版本", "请核对版本", "核对构建号"]
        let md = app.markdown(problems: ["核对构建号"])
        XCTAssertTrue(md.hasPrefix("# App Store 填写资料\n\n更新已有版本"))
        for text in [
            "## 简体中文 · zh-Hans", "## English · en-US", "~~~text\n支持排序。\n~~~",
            "~~~text\nSort your notes.\n~~~", "~~~~text\n第一段\n~~~\n第二段\n~~~~",
            "## App 审核信息\n\n### App 审核备注\n\n~~~text\n\(app.reviewNotes)\n~~~",
            "审核联系人姓名", "分阶段发布", "已核对无上架商品",
        ] {
            XCTAssertTrue(md.contains(text), text)
        }
        XCTAssertEqual(md.components(separatedBy: "请核对版本").count, 2)
        XCTAssertEqual(md.components(separatedBy: "核对构建号").count, 2)
        XCTAssertFalse(md.contains("订阅群组"))
        app.isUpdate = false
        let first = app.markdown(problems: [])
        XCTAssertFalse(first.contains("What’s New"))
        XCTAssertFalse(first.contains("分阶段发布"))
    }

    func testPerProductPathsAndOnlyApplicableSubscriptionChecks() {
        var app = StoreListing()
        app.products = [
            .init(productID: "app.year", kind: .subscription, zhName: "年会员", enName: "Annual",
                  screenshotPath: "iap/app.year.jpg"),
            .init(productID: "app.lifetime", kind: .nonConsumable, screenshotPath: "iap/app.lifetime.png"),
        ]
        let md = app.markdown(problems: [])
        XCTAssertTrue(md.contains("2 件商品，已附 2 张审核截图"))
        XCTAssertTrue(md.contains("订阅群组及其本地化名称、周期、级别"))
        XCTAssertTrue(md.contains("恢复购买"))
        XCTAssertFalse(md.contains("非续期订阅"))
        XCTAssertFalse(md.contains("扣减"))
        for (index, product) in app.products.enumerated() {
            XCTAssertTrue(md.contains("审核截图路径　[\(product.screenshotPath)](\(product.screenshotPath))"))
            XCTAssertTrue(md.contains("![商品 \(index + 1) 审核截图](\(product.screenshotPath))"))
        }
        app.products = [.init(productID: "app.coins", kind: .consumable), .init(productID: "app.pass", kind: .nonRenewing)]
        let limited = app.markdown(problems: [])
        XCTAssertTrue(limited.contains("非续期订阅需核对权益起止时间"))
        XCTAssertTrue(limited.contains("扣减"))
        XCTAssertTrue(limited.contains("审核截图待补"))
        XCTAssertFalse(limited.contains("订阅群组"))
        XCTAssertFalse(limited.contains("恢复购买"))
    }

    func testOnlyPortableMatchingPathsAndSafeNotesEnterMarkdown() {
        var app = StoreListing()
        app.products = [
            .init(productID: "app.pro", screenshotPath: "/Users/test/private.png"),
            .init(productID: "app.vip", screenshotPath: "iap/app.other.png"),
            .init(productID: "../private", screenshotPath: "iap/../private.png"),
        ]
        let md = app.markdown(problems: ["打开 /Users/test/private.png", "请补商品说明"])
        XCTAssertFalse(md.contains("/Users/"))
        XCTAssertFalse(md.contains("![商品"))
        XCTAssertTrue(md.contains("已附 0 张审核截图"))
        XCTAssertTrue(md.contains("请补商品说明"))
        app.reviewNotes = "password: dummy"
        XCTAssertFalse(app.markdown(problems: []).contains("dummy"))
    }

    func testPrivateURLIsRetainedOnlyInDraftAndProblemRemains() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        var app = StoreListing()
        app.marketingURL = "https://127.0.0.1/preview"
        app.zh.privacyURL = "https://example.com/privacy"
        app.en.supportURL = "https://support.internal/team"
        try app.export(to: folder)
        let document = try String(contentsOf: folder.appending(path: "上架AppStore填写资料.md"), encoding: .utf8)
        let copy = try JSONDecoder().decode(StoreListing.self, from: Data(contentsOf: folder.appending(path: "listing.json")))
        XCTAssertFalse(app.en.supportURL.isEmpty)
        XCTAssertTrue(copy.en.supportURL.isEmpty)
        XCTAssertTrue(copy.marketingURL.isEmpty)
        XCTAssertFalse(document.contains(app.marketingURL))
        XCTAssertFalse(document.contains(app.en.supportURL))
        XCTAssertTrue(document.contains(app.zh.privacyURL))
        XCTAssertTrue(document.contains("英文技术支持缺少有效的公开 HTTPS 地址"))
        XCTAssertEqual(document, copy.markdown(problems: app.issues()))
    }
}
