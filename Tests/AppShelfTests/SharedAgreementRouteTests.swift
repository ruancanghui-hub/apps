import XCTest

@testable import AppShelf

@MainActor final class SharedAgreementRouteTests: XCTestCase {
    private let root = "https://ruancanghui-hub.github.io/app-private/"
    private let repo = "https://github.com/ruancanghui-hub/app-private"
    private let app = Product(name: "应用", platform: "iOS", bundleID: "app.demo.MyApp")
    private typealias Fixture = ShippingAutomationTests.Fixture

    private func plan(_ app: Product, other: [Product] = [], listing: StoreListing? = nil) throws -> StorePagesPlan {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let all = other + [app]
        var input = StorePages.suggested(product: app, products: all, version: "2.0")
        input.developer = "App Studio"
        input.email = "support@bookmarks.app"
        input.privacyZH = String(repeating: "本测试应用的书签仅在设备本地保存。", count: 8)
        input.privacyEN = String(repeating: "Bookmarks stay on this device. ", count: 6)
        input.termsZH = String(repeating: "用户仅可在自有设备上使用本应用。", count: 8)
        input.termsEN = String(repeating: "Use this app for personal bookmarks. ", count: 5)
        return try StorePages.prepare(
            product: app, products: all, version: "2.0", input: input, directory: folder, listing: listing)
    }

    func testRouteIsStableAcrossRenamesAndOtherAppsCanShareTheRepository() throws {
        let first = try plan(app)
        XCTAssertTrue(first.issues.isEmpty)
        XCTAssertEqual(first.site, root + "app.demo.myapp/")
        XCTAssertEqual(first.repositorySite, root)
        XCTAssertEqual(first.agreements.map(\.repoWeb), Array(repeating: repo, count: 6))
        var other = app
        other.agreements = first.agreements
        let second = Product(name: app.name, bundleID: "app.demo.second")
        let secondPlan = try plan(second, other: [other])
        XCTAssertTrue(secondPlan.issues.isEmpty)
        XCTAssertEqual(secondPlan.site, root + "app.demo.second/")
        XCTAssertTrue(Set(first.agreements.map(\.url)).isDisjoint(with: secondPlan.agreements.map(\.url)))
        var renamed = app
        renamed.name = "更名应用"
        XCTAssertEqual(try plan(renamed).site, first.site)
        XCTAssertEqual(first.agreements.map(\.url), try plan(renamed).agreements.map(\.url))
    }

    func testNoCrossAppWriteEvenWhenAConflictingCardWasRenamedOrArchived() throws {
        var other = Product(name: "另一应用", bundleID: "APP.DEMO.MYAPP", archived: true)
        XCTAssertFalse(try plan(app, other: [other]).issues.isEmpty)
        other.agreements = try plan(app).agreements
        other.bundleID = "app.demo.old"
        XCTAssertFalse(try plan(app, other: [other]).issues.isEmpty)
        other.agreements = []
        other.workspaces = [Workspace(path: "/tmp/repo", remoteWeb: repo + ".git")]
        XCTAssertFalse(try plan(app, other: [other]).issues.isEmpty)
        for invalid in ["../foo", "app.demo/steal", "docs", "a..b", "index.html", "a.%2F", "a.b\n", "a.b?x", ""] {
            XCTAssertNil(StorePages.sharedFolder(for: invalid))
        }
    }

    func testPreviousVersionProtectedEvenWhenLinksArePartialOrOnAnotherHost() throws {
        for old in ["https://dev.github.io/privacy/privacy.html", "https://support.acme.app/old/privacy"] {
            var existing = app
            existing.agreements = [Agreement(kind: "隐私政策", version: "1.0", url: old)]
            let next = try plan(existing)
            XCTAssertFalse(next.issues.isEmpty)
            XCTAssertFalse(next.isShared)
            XCTAssertEqual(next.agreements.map(\.url).filter { !$0.isEmpty }, [old])
            XCTAssertFalse(next.agreements.contains { $0.url.hasPrefix(root) })
        }
        var listing = StoreListing(bundleID: app.bundleID, version: "2.0")
        listing.en.privacyURL = "https://dev.github.io/old/PrivacyPolicy.html"
        let fromListing = try plan(app, listing: listing)
        XCTAssertFalse(fromListing.issues.isEmpty)
        XCTAssertTrue(fromListing.agreements.allSatisfy { $0.url.isEmpty })
    }

    func testOldCompleteSiteIsReusedForALaterVersionWithoutChangingApproval() async throws {
        var existing = app
        existing.agreements = try plan(app).agreements.map { row in
            var row = row
            row.version = "1.0"
            row.repoWeb = "https://github.com/dev/old"
            row.url = "https://dev.github.io/old/" + row.sourceFile
            row.sourceNote = "旧站"
            return row
        }
        let saved = existing
        let old = try plan(existing)
        XCTAssertTrue(old.reusesExisting)
        XCTAssertTrue(old.issues.isEmpty)
        XCTAssertEqual(old.site, "https://dev.github.io/old/")
        let verified = try await StorePages.verify(old) { _ in Data("<p>Original</p>".utf8) }
        try ShippingRecord.mergeVerified(verified, into: &existing)
        XCTAssertEqual(existing, saved)
    }

    func testOnlyUnpublishedDestinationMigratesOnReopenAndLocalTextSurvives() async throws {
        let t = try Fixture()
        defer { t.clean() }
        var draft = try ShippingDraft.scan(t.product, products: [t.product], resource: nil)
        draft.pages.owner = "dev"
        draft.pages.repository = "test-my-bookmarks-legal"
        draft.pages.termsZH = "已经手工修改的协议内容"
        try ShippingRecord(draft: draft).save(t.session.base)
        t.session.load(product: t.product, library: t.library, resource: nil)
        let deadline = ContinuousClock.now + .seconds(4)
        while t.session.busy, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        let restored = try XCTUnwrap(t.session.record?.draft.pages)
        XCTAssertTrue(restored.isShared)
        XCTAssertEqual(restored.termsZH, draft.pages.termsZH)
        XCTAssertNil(t.session.record?.package)
        try await t.run()
        let package = try XCTUnwrap(t.session.record?.package)
        XCTAssertTrue(package.pages.verified)
        XCTAssertEqual(package.pages.site, root + "test.my.bookmarks/")
        XCTAssertFalse(try String(contentsOf: package.markdown, encoding: .utf8).contains("test-my-bookmarks-legal"))
    }

    func testOneClickRechecksPagesFromStandaloneEditorInsteadOfOverwritingThem() async throws {
        var t = try Fixture()
        defer { t.clean() }
        let draft = try ShippingDraft.scan(t.product, products: [t.product], resource: nil)
        try ShippingRecord(draft: draft).save(t.session.base)
        var current = t.product
        let site = try plan(current)
        let verified = try await StorePages.verify(site) { url in
            try Data(contentsOf: site.directory.appending(path: url.lastPathComponent))
        }
        try ShippingRecord.mergeVerified(verified, into: &current)
        XCTAssertTrue(t.library.update(current.id) { $0.agreements = current.agreements })
        t.services.site = { plan in
            XCTAssertTrue(plan.reusesExisting)
            return try await StorePages.verify(plan) { _ in Data("<main>Published</main>".utf8) }
        }
        try await t.run()
        XCTAssertTrue(try XCTUnwrap(t.session.record?.package).pages.verified)
        XCTAssertEqual(t.library.products.first?.agreements, current.agreements)
    }

    func testNewlyDetectedOldLinkStopsOneClickBeforeWriting() async throws {
        var t = try Fixture()
        defer { t.clean() }
        let fill = t.services.fill
        let file = URL(fileURLWithPath: try XCTUnwrap(t.product.active?.path)).appending(path: "Settings.swift")
        t.services.fill = { input in
            let ready = try await fill(input)
            try Data(#"let privacyURL = "https://studio.github.io/legacy/privacy.html""#.utf8).write(to: file)
            return ready
        }
        t.services.site = { _ in
            XCTFail("The original site must be preserved")
            throw CancellationError()
        }
        try await t.run()
        let record = try XCTUnwrap(t.session.record)
        XCTAssertFalse(try XCTUnwrap(record.package).pages.verified)
        XCTAssertEqual(record.progress?.attention, .pages)
        XCTAssertTrue(t.library.products[0].agreements.isEmpty)
    }

    func testUnpublishedLocalSourcesSurviveApprovalAtTheSameVersion() async throws {
        var value = app
        let old = Agreement(
            kind: "隐私政策", version: "2.0", sourceRoot: "/tmp/policies", sourceFile: "original.md", sourceNote: "原稿")
        value.agreements = [old]
        let prepared = try plan(value)
        let published = try await StorePages.verify(prepared) { url in
            try Data(contentsOf: prepared.directory.appending(path: url.lastPathComponent))
        }
        try ShippingRecord.mergeVerified(published, into: &value)
        let row = try XCTUnwrap(value.agreements.first)
        XCTAssertEqual(row.id, old.id)
        XCTAssertEqual(row.sourceFile, old.sourceFile)
        XCTAssertEqual(row.sourceNote, old.sourceNote)
        XCTAssertEqual(row.url, root + "app.demo.myapp/privacy-zh.html")
    }
}
