import XCTest
@testable import AppShelf

final class ShippingSubmissionMarkdownTests: XCTestCase {
    private var sample: StoreListing {
        var app = StoreListing(bundleID: "com.example.notes", version: "1.0", build: "2", sku: "notes", category: "Productivity")
        app.reviewNotes = "Open a note.\nSwitch to the calendar."
        app.en = .init(name: "Note Keeper", subtitle: "Write and organize", promotionalText: "Keep a journal.",
                       description: "Literal text\n~~~\n## Not a heading\n[ignored](iap/fake.png)", keywords: "journal,diary",
                       whatsNew: "Sort by day.", supportURL: "https://example.org/help/en")
        app.zh = .init(name: "随手记", description: "轻松记录。", keywords: "笔记,日历", whatsNew: "按日期排序。",
                       supportURL: "https://example.org/help/zh")
        return app
    }

    private var details: ShippingSubmission {
        ShippingSubmission(appleID: "123456789", primaryLanguage: "English (U.S.)", subcategories: "Utilities",
                           minimumOS: "iOS 17.0", signIn: "No", lastName: "李", firstName: "Alex",
                           email: "review@example.org", phone: "+1 202 555 0100", reviewNotesZH: "打开笔记，再切换到日历。",
                           ageRating: "分级建议｜需核对\n广告｜无", privacy: "数据收集｜待复核｜检查 SDK",
                           agreements: "公开地址｜https://example.org/legal", release: "发布方式｜手动发布")
    }

    func testReferenceStructureUsesRealBilingualFieldsAndNoFalseHeadings() throws {
        let md = sample.submissionMarkdown(details, problems: [])
        XCTAssertTrue(md.hasPrefix("# Note Keeper · App Store 上架资料"))
        let sections = ShippingDocument.parse(md).filter { $0.id != -1 }
        XCTAssertEqual(sections.prefix(3).map { String($0.title.prefix(2)) }, ["一、", "二、", "三、"])
        for section in sections.prefix(2) {
            let labels = section.rows.map { $0.kind == .heading ? $0.value : $0.label }
            XCTAssertEqual(labels.compactMap { Int($0.prefix(1)) }, [1, 2, 3, 4, 5])
        }
        let en = try XCTUnwrap(sections.first).rows
        let zh = try XCTUnwrap(sections.dropFirst().first).rows
        XCTAssertEqual(en.first { $0.label == "Name" }?.value, sample.en.name)
        XCTAssertEqual(en.first { $0.label.hasPrefix("3.") }?.value, sample.en.description)
        XCTAssertEqual(en.first { $0.label.hasPrefix("Contact Info · Email") }?.value, details.email)
        XCTAssertEqual(en.first { $0.label == "Sign-in required" }?.value, "No · Unchecked")
        XCTAssertEqual(en.first { $0.label.contains("Notes") }?.value, sample.reviewNotes)
        XCTAssertEqual(zh.first { $0.label == "审核操作说明" }?.value, details.reviewNotesZH)
        XCTAssertEqual(zh.first { $0.label == "技术支持网址" }?.value, sample.zh.supportURL)
        XCTAssertTrue(zh.contains { $0.label.contains("\(sample.zh.keywords.utf8.count) / 100 字节") })
        XCTAssertFalse(sections.flatMap(\.rows).contains { $0.kind == .link })
        XCTAssertFalse(md.contains("What’s New"))
        XCTAssertFalse(md.contains("分阶段发布"))
        XCTAssertFalse(md.contains("## 应用与版本"))
    }

    func testUnconfirmedFieldsAreNotAssumedAndContactIsOnlyInPrivateMarkdown() throws {
        let md = sample.submissionMarkdown(ShippingSubmission(), problems: ["请填写说明", "请填写说明"])
        XCTAssertTrue(md.contains("### Sign-in required\n\n~~~text\n待核实\n~~~"))
        XCTAssertTrue(md.contains("## 协议发布与支持\n\n待核实"))
        XCTAssertTrue(md.contains("本版是否有需提交的商品仍待核实"))
        XCTAssertTrue(md.contains("补全审核联系人"))
        XCTAssertFalse(md.contains("Unchecked"))
        XCTAssertFalse(md.contains("手动发布"))
        XCTAssertEqual(md.components(separatedBy: "请填写说明").count, 2)
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try sample.export(to: folder, submission: details)
        let privateMD = try String(contentsOf: folder.appending(path: "上架AppStore填写资料.md"), encoding: .utf8)
        let json = try String(contentsOf: folder.appending(path: "listing.json"), encoding: .utf8)
        for text in [details.email, details.phone, details.reviewNotesZH] {
            XCTAssertTrue(privateMD.contains(text))
            XCTAssertFalse(json.contains(text))
            XCTAssertFalse(sample.markdown(problems: []).contains(text))
        }
    }

    func testQuestionnaireRowsCommerceAndUpdateCopy() throws {
        var app = sample
        app.isUpdate = true
        app.products = [
            .init(productID: "app.year", kind: .subscription, zhName: "年度会员", screenshotPath: "iap/app.year.jpg"),
            .init(productID: "app.lifetime", kind: .nonConsumable, screenshotPath: "iap/app.other.png"),
        ]
        var info = details
        info.signIn = "Yes"
        info.ageRating += "\n待核实内容｜\n附注文字"
        info.commerce = "年度会员｜待核对美国价格"
        let md = app.submissionMarkdown(info, problems: [])
        let sections = ShippingDocument.parse(md)
        let all = sections.flatMap(\.rows)
        XCTAssertEqual(all.first { $0.label == "Sign-in required" }?.value, "Yes · Checked")
        XCTAssertEqual(all.first { $0.label == "数据收集" }?.value, "待复核｜检查 SDK")
        XCTAssertEqual(all.first { $0.label == "待核实内容" }?.value, "待核实")
        XCTAssertTrue(all.contains { $0.value == "附注文字" })
        XCTAssertTrue(all.contains { $0.value == "待核对美国价格" })
        XCTAssertEqual(all.filter { $0.kind == .link }.map(\.value), ["iap/app.year.jpg"])
        XCTAssertTrue(md.contains("2 件商品，已附 1 张审核截图"))
        XCTAssertTrue(md.contains("订阅群组"))
        XCTAssertTrue(md.contains("审核截图待补"))
        XCTAssertTrue(md.contains("What’s New"))
        XCTAssertTrue(md.contains("按日期排序。"))
        XCTAssertTrue(md.contains("分阶段发布"))
    }

    func testInvalidCredentialsAndUnsafeLinksNeverEnteredInTheDraft() {
        var app = sample
        app.en.supportURL = "https://127.0.0.1/private-review"
        app.products = [.init(productID: "app.pro", screenshotPath: "/Users/test/secret.png")]
        var info = details
        info.privacy = "Password｜do-not-export"
        XCTAssertThrowsError(try info.validate())
        let md = app.submissionMarkdown(info, problems: ["查看 /Users/test/outside.md"])
        for value in ["do-not-export", "/Users/", "127.0.0.1"] { XCTAssertFalse(md.contains(value)) }
        info.privacy = ""
        info.reviewNotesZH = "password: fake-credential"
        XCTAssertFalse(app.submissionMarkdown(info, problems: []).contains("fake-credential"))
    }
}
