import XCTest

@testable import AppShelf

@MainActor final class AgreementPagesSessionTests: XCTestCase {
    private let mac = Product(name: "小工具", platform: "macOS", bundleID: "com.acme.MiniTool")
    private let prefix = "https://ruancanghui-hub.github.io/app-private/com.acme.minitool/"

    private func session(_ existing: Product? = nil) throws -> AgreementPagesSession {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(folder: root)
        let product = existing ?? mac
        XCTAssertTrue(store.replaceLibrary(products: [product], roots: [], ignored: []))
        let shipping = ShippingDesk(folder: root).session(for: product.id)
        return AgreementPagesSession(store: store, product: product, version: "", shipping: shipping)
    }

    private func complete(_ model: AgreementPagesSession) {
        model.input.developer = "Acme Studio"
        model.input.email = "support@acme.app"
        model.input.privacyZH = String(repeating: "这是一份为本机测试准备的隐私政策。", count: 6)
        model.input.privacyEN = String(repeating: "Privacy policy fixture for local tests. ", count: 4)
        model.input.termsZH = String(repeating: "这是一份为本机测试准备的使用协议。", count: 6)
        model.input.termsEN = String(repeating: "Terms of use fixture for local tests. ", count: 4)
    }

    func testSuggestedManualURLFollowsAppKindAndLanguageWithoutClaimingVerification() throws {
        let zh = Agreement(kind: "用户协议", confirmedAt: Date(), check: .init(status: PageResult.success, code: 200))
        let row = try XCTUnwrap(zh.fillingSharedURL(for: mac))
        XCTAssertEqual(row.url, prefix + "terms-zh.html")
        XCTAssertEqual(row.repoWeb, "https://github.com/ruancanghui-hub/app-private")
        XCTAssertNil(row.confirmedAt)
        XCTAssertNil(row.check)
        XCTAssertFalse(row.isReady)
        XCTAssertFalse(row.mismatchesSharedURL(for: mac.bundleID))
        XCTAssertTrue(row.mismatchesSharedURL(for: "com.acme.other"))
        var english = row
        english.language = "English"
        XCTAssertTrue(english.mismatchesSharedURL(for: mac.bundleID))
        english.url = ""
        XCTAssertEqual(english.fillingSharedURL(for: mac)?.url, prefix + "terms-en.html")
        english.language = "日本語"
        XCTAssertNil(english.fillingSharedURL(for: mac))
        var legacy = mac
        legacy.agreements = [Agreement(kind: "技术支持", url: "https://app.acme.com/help")]
        XCTAssertNil(zh.fillingSharedURL(for: legacy))
        XCTAssertNil(legacy.agreements.first?.fillingSharedURL(for: legacy))
    }

    func testMacOnlyAppCanPrepareThenPublishWithoutShippingOrCreatingAnAppStorePackage() async throws {
        let model = try session()
        try await model.load()
        XCTAssertTrue(model.input.isShared)
        complete(model)
        XCTAssertTrue(model.dirty)
        try await model.prepare()
        XCTAssertFalse(model.dirty)
        let plan = try XCTUnwrap(model.plan)
        XCTAssertEqual(plan.site, prefix)
        XCTAssertEqual(plan.issues, [])
        XCTAssertTrue(model.store.products[0].agreements.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: plan.previewURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: ShippingRecord.file(model.shipping.base).path))
        let reopen = AgreementPagesSession(store: model.store, product: mac, version: "", shipping: model.shipping)
        try await reopen.load()
        XCTAssertEqual(reopen.input, model.input)
        try await model.resolve(publish: true) { value, shouldPublish in
            XCTAssertTrue(shouldPublish)
            return try await StorePages.verify(value) { url in
                try Data(contentsOf: value.directory.appending(path: url.lastPathComponent))
            }
        }
        XCTAssertEqual(model.store.products[0].agreements.count, 6)
        XCTAssertEqual(Set(model.store.products[0].agreements.map(\.url)), Set(plan.agreements.map(\.url)))
        XCTAssertTrue(model.plan?.verified == true)
        XCTAssertNil(model.shipping.record)
        XCTAssertFalse(FileManager.default.fileExists(atPath: model.shipping.base.appending(path: "Packages").path))
        let editor = AgreementPagesSession(
            store: model.store, product: model.store.products[0], version: "", shipping: model.shipping)
        try await editor.load()
        XCTAssertFalse(editor.input.usesBoundSite)
        XCTAssertEqual(editor.input.email, model.input.email)
        XCTAssertEqual(editor.input.termsZH, model.input.termsZH)
        editor.input.termsZH += "更新正文"
        try await editor.prepare()
        XCTAssertFalse(try XCTUnwrap(editor.plan).reusesExisting)
        XCTAssertEqual(editor.plan?.agreements.map(\.url), model.plan?.agreements.map(\.url))
        XCTAssertNotEqual(editor.plan?.digests, model.plan?.digests)
    }

    func testChangedAgreementAndStaleContentStopBeforePublication() async throws {
        let model = try session()
        try await model.load()
        complete(model)
        try await model.prepare()
        model.input.privacyZH += "新内容"
        XCTAssertNil(model.plan)
        try await model.prepare()
        XCTAssertTrue(
            model.store.update(mac.id) { $0.agreements = [Agreement(kind: "技术支持", url: "https://app.acme.com/help")] })
        do {
            try await model.resolve(publish: true) { _, _ in
                XCTFail("Must not contact GitHub for stale content")
                throw CancellationError()
            }
            XCTFail("Expected a local conflict")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("变更"))
        }
        XCTAssertEqual(model.store.products[0].agreements.first?.url, "https://app.acme.com/help")
    }

    func testPartialPrivacyURLInSourcePreventsPublicationEvenIfDraftWasAlreadyPrepared() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var app = mac
        app.workspaces = [Workspace(path: directory.path, identity: PathTools.identity(directory.path))]
        let model = try session(app)
        try await model.load()
        complete(model)
        try await model.prepare()
        let old = "https://example-owner.github.io/old/PrivacyPolicy.html"
        try Data("let privacyURL = \"\(old)\"".utf8).write(to: directory.appending(path: "Settings.swift"))
        do {
            try await model.resolve(publish: true) { _, _ in
                XCTFail("Existing privacy link must block publication")
                throw CancellationError()
            }
            XCTFail("Expected rejection")
        } catch {
            XCTAssertFalse(error is CancellationError)
        }
        let reopen = AgreementPagesSession(store: model.store, product: app, version: "", shipping: model.shipping)
        try await reopen.load()
        XCTAssertEqual(reopen.input.unboundPrivacyURL, old)
        try await reopen.prepare()
        XCTAssertFalse(try XCTUnwrap(reopen.plan).issues.isEmpty)
        XCTAssertEqual(model.store.products[0].agreements, [])
    }

    func testAnExistingSiteIsNeverRedeployedByTheAgreementSheet() async throws {
        var original = mac
        for language in StorePages.languages {
            for (i, kind) in Agreement.standardKinds.enumerated() {
                let suffix = language == "English" ? "en" : "zh"
                let url = "https://example-owner.github.io/legacy/" + StorePages.names[i] + "-" + suffix + ".html"
                original.agreements.append(Agreement(kind: kind, language: language, url: url))
            }
        }
        let model = try session(original)
        try await model.load()
        try await model.prepare()
        let plan = try XCTUnwrap(model.plan)
        XCTAssertEqual(plan.site, "https://example-owner.github.io/legacy/")
        XCTAssertTrue(plan.reusesExisting)
        do {
            try await model.resolve(publish: true) { _, _ in
                XCTFail("Legacy links are read-only")
                throw CancellationError()
            }
            XCTFail("Expected rejection")
        } catch {
            XCTAssertFalse(error is CancellationError)
        }
        XCTAssertEqual(model.store.products[0].agreements, original.agreements)
    }
}
