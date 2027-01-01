import XCTest
@testable import AppShelf

@MainActor
final class ShippingListingFlowTests: XCTestCase {
    private typealias Fixture = ShippingAutomationTests.Fixture

    private func installStoreDocument(in t: Fixture) throws {
        let folder = URL(fileURLWithPath: t.product.active!.path).appending(path: "docs")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let text = """
        # 商店文案草案
        ## 简体中文
        **名称**　彩签
        **副标题**　用颜色找回笔记
        **关键词**　颜色,笔记,标签
        **描述**
        点颜色标签查看对应的笔记。

        - 长按标签可以修改颜色。
        ## English
        **Name**　Color Notes
        **Subtitle** Choose a color
        **Keywords**: notes,color,tags
        **Description**
        Select a color to see the matching notes.

        - Hold a tag to change its color.
        No account required.
        ## 商店素材拍摄清单
        This is not part of the description.
        """
        try Data(text.utf8).write(to: folder.appending(path: "商店文案.md"))
    }

    private func response(_ schema: Data, fields: [String: String]) throws -> Data {
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: schema) as? [String: Any])
        let keys = try XCTUnwrap(object["required"] as? [String])
        XCTAssertTrue(Set(fields.keys).isSubset(of: Set(keys)))
        return try JSONEncoder().encode(Dictionary(uniqueKeysWithValues: keys.map { ($0, fields[$0] ?? "") }))
    }

    func testOldDraftScansLocalizedMarkdownAndOnlyRequestsMissingFields() async throws {
        let t = try Fixture()
        defer { t.clean() }
        var source = try ShippingDraft.scan(t.product, products: [t.product], resource: nil)
        source.submission = .init(appleID: "123456789", primaryLanguage: "", lastName: "PrivateName",
                                  email: "review@private.invalid", phone: "+1 202 555 0198")
        source.listing.zh.subtitle = "保留手写"
        source.listing.reviewNotes = "Private English review route."
        try installStoreDocument(in: t)
        let result = try await ShippingAuthor.fill(source, includePolicies: false) { prompt, schema in
            XCTAssertTrue(prompt.contains("English (U.S.)"))
            XCTAssertTrue(prompt.contains("点颜色标签"))
            XCTAssertTrue(prompt.contains("Hold a tag"))
            for text in [t.product.bundleID, t.root.path, "PrivateName", "review@private.invalid", "123456789",
                         "Private English", "555 0198", "This is not part"] {
                XCTAssertFalse(prompt.contains(text), text)
            }
            let required = try XCTUnwrap((try JSONSerialization.jsonObject(with: schema) as? [String: Any])?["required"] as? [String])
            XCTAssertTrue(Set(required).isDisjoint(with: ["privacyZH", "reviewNotes", "en_description", "zh_subtitle",
                "signIn", "minimumOS", "appleID", "firstName", "release", "commerce", "copyright"]))
            return try self.response(schema, fields: [
                "category": "Productivity", "reviewNotesZH": "点选颜色标签，查看筛选结果。",
                "ageRating": "用户内容｜笔记由用户录入，需核对分享范围。",
                "privacy": "本机存储｜应核实笔记保存位置。",
                "en_promotionalText": "Find a note by color.", "zh_promotionalText": "用颜色快速查找笔记。",
            ])
        }
        XCTAssertEqual(result.review.primaryLanguage, "English (U.S.)")
        XCTAssertEqual(result.review.signIn, "No")
        XCTAssertEqual(result.review.email, source.review.email)
        XCTAssertEqual(result.listing.reviewNotes, source.listing.reviewNotes)
        XCTAssertEqual(result.listing.zh.subtitle, "保留手写")
        XCTAssertEqual(result.listing.en.name, "Color Notes")
        XCTAssertEqual(result.listing.en.keywords, "notes,color,tags")
        XCTAssertTrue(result.listing.zh.description.contains("长按标签"))
        XCTAssertFalse(result.listing.en.description.contains("This is not part"))
        XCTAssertEqual(result.review.reviewNotesZH, "点选颜色标签，查看筛选结果。")
        XCTAssertTrue(result.review.ageRating.contains("用户内容"))
        XCTAssertTrue(result.review.privacy.contains("本机存储"))
    }

    func testBadFieldsAreRepairedIndividuallyAndCredentialsAreNeverPersisted() async throws {
        let t = try Fixture()
        defer { t.clean() }
        var draft = try ShippingDraft.scan(t.product, products: [t.product], resource: nil)
        draft.facts = "Pick a tower, freeze enemies and defend the path."
        var calls = 0
        let output = try await ShippingAuthor.fill(draft, includePolicies: false) { prompt, schema in
            calls += 1
            XCTAssertFalse(prompt.contains("privatevalue"))
            if calls == 1 {
                return try self.response(schema, fields: [
                    "category": "Games", "subcategories": "Strategy", "en_name": "Frost",
                    "en_subtitle": String(repeating: "A", count: 31), "zh_keywords": String(repeating: "塔", count: 34),
                    "reviewNotes": "Pick a tower to freeze the enemies.", "reviewNotesZH": "选择冰塔，查看冻结效果。",
                    "privacy": "密码｜privatevalue", "ageRating": "缺少分隔符",
                ])
            }
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: schema) as? [String: Any])
            let keys = try XCTUnwrap(object["required"] as? [String])
            XCTAssertEqual(Set(keys), ["en_subtitle", "zh_keywords", "privacy", "ageRating"])
            return try self.response(schema, fields: ["en_subtitle": "Defend the path", "zh_keywords": "塔防,冰冻",
                "privacy": "密码｜privatevalue", "ageRating": "战斗｜使用冰塔冻结敌人"])
        }
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(output.listing.en.name, "Frost")
        XCTAssertEqual(output.listing.en.subtitle, "Defend the path")
        XCTAssertEqual(output.listing.zh.keywords, "塔防,冰冻")
        XCTAssertEqual(output.review.subcategories, "Strategy")
        XCTAssertEqual(output.review.ageRating, "战斗｜使用冰塔冻结敌人")
        XCTAssertTrue(output.review.privacy.isEmpty)
        XCTAssertEqual(output.listing.reviewNotes, "Pick a tower to freeze the enemies.")
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(output), as: UTF8.self).contains("privatevalue"))
    }

    func testManualAuthorExportsTwoCopiesAndPrivateGuideWithoutPublishing() async throws {
        let t = try Fixture()
        defer { t.clean() }
        try installStoreDocument(in: t)
        let draft = try ShippingDraft.scan(t.product, products: [t.product], resource: nil)
        t.session.record = ShippingRecord(draft: draft)
        let products = t.library.products
        try await t.session.prepareListing(product: t.product, library: t.library, resource: nil) { local in
            var value = local
            value.review.reviewNotesZH = "点选绿色笔记。"
            value.listing.reviewNotes = "Open the green note."
            value.review.email = "review@private.invalid"
            value.review.ageRating = "用户内容｜待核对"
            return value
        }
        XCTAssertEqual(t.library.products, products)
        let doc = try XCTUnwrap(ShippingDocument.read(base: t.session.base, product: t.product))
        try doc.package.validate()
        XCTAssertFalse(doc.package.pages.verified)
        XCTAssertEqual(doc.package.manifest.locales, ["en-US", "zh-Hans"])
        XCTAssertEqual(doc.sections.filter { $0.id != -1 }.first?.isEnglishEntry, true)
        XCTAssertTrue(doc.source.contains("English (U.S.)"))
        XCTAssertTrue(doc.source.contains("Open the green note."))
        XCTAssertTrue(doc.source.contains("点选绿色笔记。"))
        XCTAssertTrue(doc.source.contains("review@private.invalid"))
        XCTAssertTrue(doc.source.contains("尚未验证"))
        XCTAssertTrue(doc.source.contains("1.4（13）"))
        XCTAssertTrue(doc.source.contains("待核对 App Store Connect"))
        for (locale, present, absent) in [("en-US", "Select a color", "点颜色标签"), ("zh-Hans", "点颜色标签", "Select a color")] {
            let file = try XCTUnwrap(doc.localURL("AppStore-\(locale).md"))
            let copy = try String(contentsOf: file, encoding: .utf8)
            XCTAssertTrue(doc.available.contains(file.lastPathComponent))
            XCTAssertTrue(copy.contains(present))
            for phrase in [absent, "review@private.invalid", "green note", "绿色笔记", "用户内容", "github.io"] {
                XCTAssertFalse(copy.contains(phrase), phrase)
            }
        }
        let pending = doc.package.listingIssues
        for phrase in ["审核联系人", "Apple ID", "隐私", "分级", "定价"] {
            XCTAssertTrue(pending.contains { $0.contains(phrase) }, phrase)
        }
        XCTAssertFalse(doc.package.manifest.pending.joined().contains("private.invalid"))
    }

    func testOneClickFallbackOnOutageRetainsLocalCopyAndReportsUnresolvedReviewFields() async throws {
        var t = try Fixture()
        defer { t.clean() }
        try installStoreDocument(in: t)
        t.services.fill = { _ in throw SocialCodex.Failure.network }
        t.services.site = { _ in XCTFail("Publishing is not part of the test"); throw PromoFailure("Unexpected") }
        try await t.run()
        let saved = try XCTUnwrap(ShippingRecord.read(t.session.base, product: t.product))
        XCTAssertTrue(saved.progress?.warning?.contains("Codex") == true)
        XCTAssertEqual(saved.draft.review.primaryLanguage, "English (U.S.)")
        XCTAssertEqual(saved.draft.review.signIn, "No")
        XCTAssertEqual(saved.draft.listing.en.name, "Color Notes")
        let package = try XCTUnwrap(saved.package)
        XCTAssertEqual(saved.progress?.results["listing"]?.issues, package.listingIssues)
        XCTAssertTrue(package.listingIssues.contains { $0.contains("英文审核") })
        XCTAssertTrue(package.listingIssues.contains { $0.contains("中文对照") })
        XCTAssertTrue(package.listingIssues.contains { $0.contains("年龄") })
        XCTAssertTrue(package.listingIssues.contains { $0.contains("隐私标签") })
        XCTAssertFalse(package.listingIssues.contains { $0.contains("是否需要登录") })
        try package.validate()
    }

    func testGuidanceTracksEditsAndNeverOverwritesAnOperatorDecision() throws {
        let t = try Fixture()
        defer { t.clean() }
        var draft = try ShippingDraft.scan(t.product, products: [t.product], resource: nil)
        draft.review.release = "发布方式｜审核后手动发布"
        XCTAssertEqual(draft.preparedSubmission.release, draft.review.release)
        draft.review.release = ""
        draft.pad = true
        draft.listing.build = "14"
        draft.listing.products = [.init(productID: "example.pro.year", kind: .subscription)]
        let info = draft.preparedSubmission
        XCTAssertTrue(info.release.contains("1.4（14）"))
        XCTAssertTrue(info.release.contains("iPad"))
        XCTAssertTrue(info.commerce.contains("example.pro.year"))
        XCTAssertTrue(info.commerce.contains("订阅周期"))
        XCTAssertTrue(info.agreements.contains(t.product.bundleID))
        XCTAssertTrue(draft.review.commerce.isEmpty)
    }

    func testGeneratedCopyCannotSetAccountRequirementOnSecondRun() throws {
        let t = try Fixture()
        defer { t.clean() }
        var draft = try ShippingDraft.scan(t.product, products: [t.product], resource: nil)
        draft.listing.en.description = "No account required."
        draft.listing.diagnostics.append("Codex 仅补写空白草稿。")
        XCTAssertEqual(ShippingAuthor.importLocal(draft).review.signIn, "")
        try installStoreDocument(in: t)
        XCTAssertEqual(ShippingAuthor.importLocal(draft).review.signIn, "No")
    }

    func testLocalizedHandoffFilesCanBeReadWithoutImportingIAPOrMissingMarkers() throws {
        let t = try Fixture()
        defer { t.clean() }
        let root = URL(fileURLWithPath: t.product.active!.path)
        var listing = StoreListing()
        listing.en = .init(name: "Color Notes", description: "Select a color.", keywords: "color,notes")
        listing.zh = .init(name: "彩签", description: "选择颜色。", keywords: "颜色,笔记")
        listing.products = [.init(productID: "example.item", zhDescription: "会员专享", enDescription: "Member benefits")]
        for locale in ["en-US", "zh-Hans"] {
            let text = listing.storefrontMarkdown(english: locale == "en-US")
            try Data(text.utf8).write(to: root.appending(path: "AppStore-\(locale).md"))
        }
        let loaded = try StoreListing.discover(product: t.product, resource: nil)
        XCTAssertEqual(loaded.en, listing.en)
        XCTAssertEqual(loaded.zh, listing.zh)
    }
}
