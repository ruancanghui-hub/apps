import XCTest
@testable import AppShelf

@MainActor
final class AgreementAuthoringTests: XCTestCase {
    typealias Fixture = ShippingAutomationTests.Fixture

    private func editor(_ f: Fixture, version: String = "") -> AgreementPagesSession {
        AgreementPagesSession(store: f.library, product: f.product, version: version, shipping: f.session)
    }

    private func makeDraft(_ f: Fixture) throws -> ShippingDraft {
        var draft = try ShippingDraft.scan(f.product, products: [f.product], resource: nil)
        draft.facts = "按颜色整理收藏，使用关键词筛选已保存的条目。"
        draft.listing.en.name = "Bookmarks"
        draft.listing.reviewNotes = "Do not send private notes."
        draft.listing.products = [.init(productID: "test.local.premium", enName: "Private catalog text")]
        draft.review.email = "private-review@bookmarks.app"
        return draft
    }

    private func answer(_ keys: Set<String>) throws -> Data {
        let payload = [
            "privacyEN": String(repeating: "Saved bookmarks and color choices are used to display your collection. ", count: 3),
            "privacyZH": String(repeating: "已保存的书签和颜色偏好用于显示你的个人收藏和筛选结果。", count: 4),
            "termsEN": String(repeating: "Choose a color and save a bookmark to organize your collection. ", count: 3),
            "termsZH": String(repeating: "本应用用于整理书签。选择颜色标签后即可筛选已保存的收藏条目。", count: 4),
            "policyChecks": "仅本机核对存储位置及删除方法。",
        ]
        return try JSONEncoder().encode(payload.filter { keys.contains($0.key) })
    }

    private func keys(_ data: Data) throws -> Set<String> {
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return Set(try XCTUnwrap(object["required"] as? [String]))
    }

    func testOldDefaultSheetUsesSameProjectAndRepairsOnlyUnfinishedDocuments() async throws {
        let f = try Fixture()
        defer { f.clean() }
        var draft = try makeDraft(f)
        draft.pages.privacyEN = "Effective date [Confirm date]\n\n[Confirm relay usage]"
        draft.pages.termsZH = String(repeating: "这是已编辑的用户协议，保留现有的个人使用说明。", count: 6)
        draft.pages.developer = "Acme Studio"
        draft.pages.email = "support@bookmarks.app"
        try ShippingRecord(draft: draft).save(f.session.base)
        let defaults = StorePages.suggested(product: f.product, products: [f.product], version: "")
        let old = AgreementDraft(sourceDigest: defaults.digest, input: defaults)
        let folder = AgreementDraft.folder(f.session.base, bundle: f.product.bundleID, version: "")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(old).write(to: folder.appending(path: "draft.json"))
        let model = editor(f)
        try await model.load()
        XCTAssertEqual(model.input.privacyEN, draft.pages.privacyEN)
        XCTAssertEqual(model.input.email, draft.pages.email)
        XCTAssertTrue(model.needsAuthor)
        var count = 0
        try await model.prepare { source in
            try await ShippingAuthor.writePrepared(source, includePolicies: true, policiesOnly: true) { prompt, schema in
                count += 1
                let requested = try self.keys(schema)
                XCTAssertEqual(requested, ["privacyEN", "termsEN", "privacyZH", "policyChecks"])
                XCTAssertTrue(prompt.contains("按颜色整理收藏"))
                for key in ["private-review@", "support@", "Acme Studio", "Private catalog", "Do not send", "已编辑", f.product.bundleID] {
                    XCTAssertFalse(prompt.contains(key))
                }
                return try self.answer(requested)
            }
        }
        XCTAssertEqual(count, 1)
        XCTAssertEqual(model.input.termsZH, draft.pages.termsZH)
        XCTAssertFalse(model.needsAuthor)
        XCTAssertFalse(model.dirty)
        XCTAssertTrue(model.input.needsReview)
        XCTAssertTrue(model.plan?.issues.count == 1)
        let page = try XCTUnwrap(model.plan)
        XCTAssertEqual(page.digests.count, 7)
        for file in StorePages.pageFiles {
            let text = try String(contentsOf: page.directory.appending(path: file), encoding: .utf8)
            if file.hasSuffix("-en.html") { XCTAssertTrue(text.contains("<title>Bookmarks · ")) }
            XCTAssertFalse(text.contains("[Confirm"))
            XCTAssertFalse(text.contains("仅本机核对存储"))
            XCTAssertFalse(text.contains("private-review"))
        }
        let second = editor(f)
        try await second.load()
        XCTAssertEqual(second.input, model.input)
        second.input.confirmBody(true)
        try await second.prepare { _ in XCTFail("Complete agreements should not be rewritten"); throw CancellationError() }
        XCTAssertTrue(try XCTUnwrap(second.plan).issues.isEmpty)
        var updated = draft
        try AgreementDraft.apply(to: &updated, base: f.session.base, product: f.product, products: f.library.products)
        XCTAssertEqual(updated.pages, second.input)
        XCTAssertEqual(updated.listing, draft.listing)
        XCTAssertEqual(updated.review, draft.review)
        XCTAssertEqual(try ShippingRecord.read(f.session.base, product: f.product)?.draft, draft)
        second.input.privacyZH += "新表述"
        XCTAssertTrue(second.input.needsReview)
        XCTAssertNil(second.plan)
        XCTAssertTrue(f.library.products[0].agreements.isEmpty)
    }

    func testManualTextAndDifferentWorkspaceAreProtected() async throws {
        let f = try Fixture()
        defer { f.clean() }
        var draft = try makeDraft(f)
        f.session.record = ShippingRecord(draft: draft)
        let model = editor(f)
        try await model.load()
        model.input.email = "support@bookmarks.app"
        model.input.termsEN = "Text saved from the agreement editor."
        try model.save()
        draft.pages.termsEN = "Independent hand edit."
        try AgreementDraft.apply(to: &draft, base: f.session.base, product: f.product, products: f.library.products)
        XCTAssertEqual(draft.pages.termsEN, "Independent hand edit.")
        XCTAssertEqual(draft.pages.email, model.input.email)
        XCTAssertEqual(draft.review.email, "private-review@bookmarks.app")
        var other = f.product
        other.workspaces[0].id = UUID()
        other.selectedWorkspaceID = other.workspaces[0].id
        XCTAssertNil(try AgreementDraft.read(f.session.base, product: other, version: ""))
        let different = editor(f, version: "1.0")
        try await different.load()
        XCTAssertFalse(different.needsAuthor)
        XCTAssertTrue(different.input.email.isEmpty)
        XCTAssertTrue(different.input.termsEN.contains("[Enter the confirmed date]"))
    }

    func testIncompleteResponseRepairsOneFieldAndDoesNotPublishBeforeReview() async throws {
        let f = try Fixture()
        defer { f.clean() }
        var draft = try makeDraft(f)
        draft.pages.developer = "Acme Studio"
        draft.pages.email = "support@bookmarks.app"
        var calls = 0
        let result = try await ShippingAuthor.writePrepared(draft, includePolicies: true, policiesOnly: true) { _, data in
            calls += 1
            let requested = try self.keys(data)
            if calls == 1 {
                var first = try JSONDecoder().decode([String:String].self, from: self.answer(requested))
                first["termsEN"] = "Effective date [Confirm date]\n" + (first["termsEN"] ?? "")
                return try JSONEncoder().encode(first)
            }
            XCTAssertEqual(requested, ["termsEN"])
            return try self.answer(requested)
        }
        XCTAssertEqual(calls, 2)
        XCTAssertTrue(StorePages.problems(result.pages).isEmpty)
        XCTAssertTrue(result.pages.needsReview)
        f.session.record = ShippingRecord(draft: result)
        var services = f.services
        services.fill = { $0 }
        services.site = { _ in XCTFail("Unreviewed policies cannot be published"); throw CancellationError() }
        try await f.session.prepareAll(product: f.product, library: f.library, resource: nil, services: services)
        let plan = try XCTUnwrap(f.session.record?.package?.pages)
        XCTAssertFalse(plan.verified)
        XCTAssertTrue(plan.issues.contains(where: { $0.contains("请核对两种语言") }))
    }

    func testNoProjectSummaryOrUnavailableAuthorCannotPretendToFinish() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let model = editor(f)
        try await model.load()
        model.facts = ""
        do {
            try await model.prepare { _ in XCTFail("No facts"); throw CancellationError() }
            XCTFail("Requires product facts")
        } catch { XCTAssertTrue(error.localizedDescription.contains("项目依据")) }
        model.facts = "按个人偏好分类书签。"
        try await model.prepare { _ in throw PromoFailure("CLI offline") }
        XCTAssertTrue(model.notice.contains("CLI offline"))
        XCTAssertFalse(try XCTUnwrap(model.plan).issues.isEmpty)
        XCTAssertTrue(model.needsAuthor)
    }

    func testOneClickRecognizesEarlierCodexDateButKeepsManuallyCompletedFields() async throws {
        let f = try Fixture()
        defer { f.clean() }
        var draft = try makeDraft(f)
        draft.listing.diagnostics.append("Codex 仅补写空白草稿。")
        draft.pages.termsEN = "Effective date [Confirm date]\n\n[Confirm policy]"
        draft.pages.privacyZH = "生效日期【待确认】\n\n旧版内容"
        draft.pages.termsZH = "这是一份手写条款。"
        let result = try await ShippingAuthor.fill(draft) { _, schema in
            let requested = try self.keys(schema)
            XCTAssertTrue(requested.contains("termsEN"))
            XCTAssertTrue(requested.contains("privacyZH"))
            XCTAssertFalse(requested.contains("termsZH"))
            let texts = try JSONDecoder().decode([String:String].self, from: self.answer(requested))
            return try JSONEncoder().encode(Dictionary(uniqueKeysWithValues: requested.map { ($0, texts[$0] ?? "") }))
        }
        XCTAssertFalse(result.pages.hasOldDraft)
        XCTAssertTrue(result.pages.termsEN.contains("Choose a color"))
        XCTAssertEqual(result.pages.termsZH, draft.pages.termsZH)
        XCTAssertTrue(result.pages.needsReview)
    }
}
