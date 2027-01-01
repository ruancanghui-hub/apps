import XCTest
@testable import AppShelf

@MainActor final class ShippingAutomationTests: XCTestCase {
    struct Fixture {
        let root: URL
        let library: LibraryStore
        let product: Product
        let session: ShippingSession
        let studio: PromoStudio
        var services: ShippingServices

        @MainActor init() throws {
            let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            root = base
            let folder = base.appending(path: "product")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("version: 1.4+13\n".utf8).write(to: folder.appending(path: "pubspec.yaml"))
            let ws = Workspace(path: folder.path, identity: PathTools.identity(folder.path))
            product = Product(name: "书签", platform: "iOS", bundleID: "test.my.bookmarks",
                              workspaces: [ws], selectedWorkspaceID: ws.id)
            library = LibraryStore(folder: base)
            guard library.replaceLibrary(products: [product], roots: [], ignored: []) else { throw PromoFailure("Fixture") }
            session = ShippingDesk(folder: base).session(for: product.id)
            studio = PromoStudio(directory: base)
            services = ShippingServices(fill: { draft in
                var draft = draft
                draft.pages.developer = "App Studio"
                draft.pages.email = "support@bookmarks.app"
                draft.pages.privacyZH = String(repeating: "书签仅在设备本地保存。", count: 10)
                draft.pages.privacyEN = String(repeating: "Bookmarks stay on this device. ", count: 6)
                draft.pages.termsZH = String(repeating: "书签为个人使用提供便利。", count: 10)
                draft.pages.termsEN = String(repeating: "Use this app for personal bookmarks. ", count: 6)
                draft.listing.en.name = "Bookmarks"
                draft.listing.zh.description = "保存和查找自己的书签"
                draft.listing.en.description = "Organize bookmarks"
                return draft
            }, site: { plan in
                try await StorePages.verify(plan) { url in
                    try Data(contentsOf: plan.directory.appending(path: url.lastPathComponent))
                }
            })
        }
        func clean() { try? FileManager.default.removeItem(at: root) }
        @MainActor func run() async throws {
            try await session.prepareAll(product: product, library: library, resource: nil, services: services)
        }
    }

    func testLaunchTwiceStartsOnceAndPersistsThreeStepsWithoutUpload() async throws {
        let t = try Fixture()
        defer { t.clean() }
        for _ in 0..<2 {
            t.session.start(product: t.product, library: t.library, studio: t.studio, services: t.services)
        }
        XCTAssertTrue(t.session.busy)
        await t.session.operation?.value
        XCTAssertEqual(t.session.problem, "")
        let current = try XCTUnwrap(t.library.products.first)
        XCTAssertEqual(current.agreements.count, 6)
        let saved = try XCTUnwrap(ShippingRecord.read(t.session.base, product: current))
        let package = try XCTUnwrap(saved.package)
        try package.validate()
        XCTAssertEqual(saved.progress?.results.count, 3)
        XCTAssertTrue(saved.progress?.done == true)
        XCTAssertTrue(package.pages.verified)
        XCTAssertFalse(saved.qaConfirmed)
        XCTAssertNil(saved.ipa)
        XCTAssertEqual(package.pages.repository, "app-private")
        XCTAssertEqual(package.pages.site, "https://ruancanghui-hub.github.io/app-private/test.my.bookmarks/")
        XCTAssertTrue(current.agreements.allSatisfy { $0.url.hasPrefix(package.pages.site) })
        for path in ["creative/prompts-en.md", "creative/prompts-zh-Hans.md", "creative/storyboards.md",
                     "上架AppStore填写资料.md", "Pages/privacy-zh.html", "Pages/terms-en.html"] {
            XCTAssertNotNil(package.manifest.files[path], path)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: package.folder.deletingLastPathComponent().path).count, 1)
        XCTAssertFalse(package.mediaIssues.isEmpty)
        XCTAssertEqual(saved.progress?.attention, .media)
    }

    func testMissingFactsAndAuthorFailureKeepWorkingDraftAndDoNotPublish() async throws {
        var t = try Fixture()
        defer { t.clean() }
        t.services.fill = { _ in throw PromoFailure("离线") }
        t.services.site = { _ in XCTFail("incomplete legal facts"); throw PromoFailure("unexpected") }
        try await t.run()
        let record = try XCTUnwrap(t.session.record)
        XCTAssertTrue(record.progress?.warning?.contains("离线") == true)
        XCTAssertFalse(try XCTUnwrap(record.package).pages.verified)
        XCTAssertEqual(record.progress?.attention, .pages)
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(record.package).markdown.path))
        XCTAssertTrue(t.library.products[0].agreements.isEmpty)
    }

    func testGitHubFailureLeavesMediaAndListingRecoverable() async throws {
        var t = try Fixture()
        defer { t.clean() }
        t.services.site = { _ in throw PromoFailure("GitHub 登录失效") }
        try await t.run()
        let record = try XCTUnwrap(t.session.record)
        XCTAssertEqual(record.progress?.results["pages"]?.issues, ["GitHub 登录失效"])
        XCTAssertEqual(record.progress?.results.count, 3)
        XCTAssertFalse(try XCTUnwrap(record.package).pages.verified)
        let page = try String(contentsOf: XCTUnwrap(record.package).overview, encoding: .utf8)
        XCTAssertTrue(page.contains("公开网址待核验"))
        XCTAssertFalse(page.contains("生成时已验证"))
        XCTAssertTrue(t.library.products[0].agreements.isEmpty)
    }

    func testPrivateOverviewIsEscapedAndKeptOutsidePublicSite() async throws {
        var t = try Fixture()
        defer { t.clean() }
        let original = t.services.fill
        t.services.fill = { input in
            var draft = try await original(input)
            draft.listing.en.name = "<script>Book</script>"
            draft.listing.products = [.init(productID: "test.pro", kind: .subscription, zhName: "年度会员")]
            return draft
        }
        try await t.run()
        let package = try XCTUnwrap(t.session.record?.package)
        let html = try String(contentsOf: package.overview, encoding: .utf8)
        XCTAssertTrue(html.contains("&lt;script&gt;Book"))
        XCTAssertFalse(html.contains("<script>"))
        XCTAssertFalse(html.contains(t.root.path))
        XCTAssertTrue(html.contains("年度会员"))
        XCTAssertTrue(html.contains("待补审核截图"))
        XCTAssertTrue(html.contains("生成时已验证"))
        XCTAssertFalse(html.contains("<video"))
        XCTAssertTrue(html.contains("creative/prompts-en.md"))
        XCTAssertTrue(html.contains("creative/prompts-zh-Hans.md"))
        XCTAssertNotNil(package.manifest.files["index.html"])
        XCTAssertNotEqual(package.overview, package.pages.previewURL)
        XCTAssertFalse(try String(contentsOf: package.pages.previewURL, encoding: .utf8).contains("年度会员"))
        try package.validate()
    }

    func testChangedWorkspaceDuringWritingNeverPublishes() async throws {
        var t = try Fixture()
        defer { t.clean() }
        let lib = t.library, id = t.product.id
        t.services.fill = { draft in
            _ = await MainActor.run { lib.update(id) { $0.bundleID = "test.other.app" } }
            return draft
        }
        t.services.site = { _ in XCTFail("stale workspace"); throw PromoFailure("unexpected") }
        do { try await t.run(); XCTFail("Should stop") } catch { XCTAssertTrue(error.localizedDescription.contains("变更")) }
        XCTAssertNil(t.session.record?.package)
    }

    func testOnlyACompleteMatchingSetCanReuseAnExternalSite() async throws {
        let t = try Fixture()
        defer { t.clean() }
        var draft = try ShippingDraft.scan(t.product, products: [t.product], resource: nil)
        draft.pages.owner = "dev"
        draft.pages.repository = "legal"
        draft.pages.existingSiteKey = "dev/legal"
        let prefix = "https://dev.github.io/legal/"
        for (lang, key) in [("zh", \StoreListing.zh), ("en", \StoreListing.en)] {
            for (kind, field) in ShippingAuthor.siteFields {
                draft.listing[keyPath: key][keyPath: field] = prefix + kind + "-" + lang + ".html"
            }
        }
        func stage() throws -> StorePagesPlan {
            try StorePages.prepare(product: t.product, products: [t.product], version: draft.listing.version, input: draft.pages,
                                   directory: t.root.appending(path: UUID().uuidString), listing: draft.listing)
        }
        let good = try stage()
        XCTAssertTrue(good.reusesExisting)
        XCTAssertTrue(good.issues.isEmpty)
        XCTAssertFalse(good.verified)
        draft.listing.zh.termsURL = "https://wrong.github.io/legal/terms-zh.html"
        let mismatch = try stage()
        XCTAssertFalse(mismatch.reusesExisting)
        XCTAssertFalse(mismatch.issues.isEmpty)
    }

    func testCancelBeforeStartDoesNotPublish() async throws {
        let t = try Fixture()
        defer { t.clean() }
        t.session.start(product: t.product, library: t.library, studio: t.studio, services: t.services)
        let op = t.session.operation
        op?.cancel()
        await op?.value
        XCTAssertFalse(t.session.busy)
        XCTAssertTrue(t.library.products[0].agreements.isEmpty)
        XCTAssertNil(t.session.record?.package)
    }
}
