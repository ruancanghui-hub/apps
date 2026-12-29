import Foundation
import XCTest

@testable import AppShelf

final class AgreementTests: XCTestCase {
    private let address = "https://demo.example.com/Docs/Privacy/?a=1&b=A%2fB#Part-3"

    func testWebsiteAndSourceOnlySlotsRemainDistinctAcrossLanguages() throws {
        let repo = "https://github.com/example/documentation"
        let records = ["简体中文", "English"].flatMap { language -> [Agreement] in
            let suffix = language == "简体中文" ? "cn" : "en"
            let url = "https://example.com/app/policy/Example/privacy_policy_\(suffix).html?theme=light"
            return [
                Agreement(kind: "隐私政策", language: language, url: url, check: LinkCheck(status: "可达", code: 200)),
                Agreement(kind: "技术支持", language: language, sourceFile: "\(suffix)/support.html", repoWeb: repo),
            ]
        }
        let app = Product(name: "Example", agreements: records)
        let groups = AgreementGroup.choices(in: records)
        XCTAssertEqual(groups.map(\.language), ["简体中文", "English"])
        for group in groups {
            let bundle = ReleaseBundle(product: app, group: group)
            let privacy = try XCTUnwrap(bundle.slots[0].record)
            XCTAssertEqual(privacy.language, group.language)
            XCTAssertEqual(PublicPage.url(privacy.url)?.absoluteString, privacy.url)
            XCTAssertEqual(privacy.reason, "待核对")
            XCTAssertEqual(LibraryQuery(text: privacy.url).matchingPage(app), privacy.id)
            XCTAssertEqual(bundle.slots[2].record?.repoWeb, repo)
            XCTAssertEqual(bundle.slots[2].problem, "缺少网址")
            XCTAssertNil(bundle.text)
        }
        XCTAssertEqual(app.agreementIssues, 6)
    }

    private func complete(language: String = "简体中文", version: String = "") -> [Agreement] {
        Agreement.standardKinds.enumerated().map { index, kind in
            Agreement(
                kind: kind, language: language, version: version,
                url: "https://demo.example.com/\(language)/\(index)/", confirmedAt: Date())
        }
    }

    func testBundleCopiesExactAddressesWithLabels() throws {
        var records = complete()
        records[0].url = address
        let bundle = ReleaseBundle(product: Product(name: "甲", agreements: records), group: .initial)
        let text = try XCTUnwrap(bundle.text)
        XCTAssertEqual(text, "甲 · 简体中文 · 通用\n隐私政策　" + address + "\n用户协议　" + records[1].url + "\n技术支持　" + records[2].url)
    }

    func testLanguageIsolationAndNotApplicable() {
        var product = Product(name: "甲")
        XCTAssertEqual(product.agreementIssues, 3)
        product.agreements = complete() + complete(language: "English").dropLast()
        let english = AgreementGroup(language: "English", version: "")
        XCTAssertEqual(product.agreementIssues, 1)
        XCTAssertNil(ReleaseBundle(product: product, group: english).text)
        XCTAssertNotNil(ReleaseBundle(product: product, group: .initial).text)
        product.agreements.append(Agreement(kind: "技术支持", language: "English", applicable: false))
        XCTAssertEqual(product.agreementIssues, 0)
        XCTAssertFalse(ReleaseBundle(product: product, group: english).text?.contains("技术支持") ?? true)
        for i in product.agreements.indices { product.agreements[i].applicable = false }
        XCTAssertNil(ReleaseBundle(product: product, group: english).text)
    }

    func testExplicitVersionWinsAndCannotSilentlyFallBack() throws {
        var product = Product(name: "甲", agreements: complete())
        let group = AgreementGroup(language: "简体中文", version: "2.0")
        product.agreements.append(Agreement(kind: "隐私政策", version: "2.0"))
        XCTAssertNil(ReleaseBundle(product: product, group: group).text)
        product.agreements[3].url = address
        product.agreements[3].confirmedAt = Date()
        let text = try XCTUnwrap(ReleaseBundle(product: product, group: group).text)
        XCTAssertTrue(text.contains("隐私政策　" + address))
        XCTAssertTrue(text.contains("用户协议（通用）"))
        XCTAssertFalse(text.contains(product.agreements[0].url))
        product.agreements[2].confirmedAt = nil
        XCTAssertEqual(product.agreementIssues, 1, "同一条通用资料的问题不重复计数")
    }

    func testEditResetsBothConfirmationAndOldNetworkResults() {
        var original = complete()[0]
        original.record(LinkCheck(status: PageResult.success, code: 200, finalURL: original.url))
        original.record(LinkCheck(status: PageResult.unknown, detail: "访问超时"))
        for field in [\Agreement.url, \.version, \.language, \.kind, \.sourceRoot, \.sourceFile, \.repoWeb] {
            var changed = original
            changed[keyPath: field] += "2"
            changed.prepareForSave(previous: original)
            XCTAssertNil(changed.confirmedAt)
            XCTAssertNil(changed.check)
            XCTAssertNil(changed.lastAttempt)
            XCTAssertNotEqual(original.revision, changed.revision)
        }
        var note = original
        note.sourceNote = "main"
        note.prepareForSave(previous: original)
        XCTAssertTrue(note.isReady)
    }

    func testDuplicateGroupsAndEscapingPaths() {
        let original = complete()[0]
        XCTAssertNotNil(Agreement(kind: original.kind).validationError(in: [original]))
        XCTAssertNil(Agreement(kind: original.kind, language: "English").validationError(in: [original]))
        XCTAssertNil(Agreement(kind: "隐私政策", sourceRoot: "/tmp/demo", sourceFile: "../secret").sourceURL)
        XCTAssertNil(Agreement(kind: "隐私政策", sourceRoot: "/tmp/demo", sourceFile: "/outside").sourceURL)
        XCTAssertNotNil(Agreement(kind: "隐私政策", sourceRoot: "/tmp/demo", sourceFile: "隐私政策/index.html").sourceURL)
    }

    func testPublicURLPolicyRejectsNonPublicAndAmbiguousAddresses() {
        for raw in [
            "file:///etc/hosts", "http://example.com", "https://joe:test@example.com",
            "https://localhost", "https://something.local", "https://intranet/",
            "https://127.0.0.1", "https://10.1.1.1", "https://172.31.9.8", "https://192.168.0.1",
            "https://169.254.169.254", "https://100.64.0.3", "https://203.0.113.45",
            "https://2130706433", "https://0x7f000001", "https://127.1", "https://0177.0.0.1",
            "https://[::1]", "https://[fc00::1]", "https://[fe80::1]", "https://[::ffff:127.0.0.1]",
            "https://example.com/\nother", "https://user@example.com",
            "https://example.com/x?access_Token=secret", "https://example.com/?api%5Fkey=secret",
        ] {
            XCTAssertNil(PublicPage.url(raw), raw)
        }
        XCTAssertNotNil(PublicPage.url(address))
        XCTAssertNotNil(PublicPage.url("https://demo.example.com/中文/测试.html"))
    }

    func testAccessDeniedOrUnreachableNewTargetRequiresReview() {
        var item = complete()[0]
        item.record(LinkCheck(status: PageResult.success, code: 200, finalURL: item.url))
        item.record(LinkCheck(status: PageResult.unknown, code: 403, finalURL: item.url))
        XCTAssertFalse(item.isReady)
        item.confirmedAt = Date()
        item.record(LinkCheck(status: PageResult.unknown, finalURL: "https://other.example.com/unavailable"))
        XCTAssertFalse(item.isReady)
    }

    func testReachabilityIsNotOwnershipAndFailureRequiresReconfirmation() async throws {
        let checker = AgreementChecker(resolve: { _ in }, request: { _, _ in .init(code: 200) })
        var item = Agreement(kind: "隐私政策", url: address)
        item.record(try await checker.check(address))
        XCTAssertEqual(item.check?.status, PageResult.success)
        XCTAssertFalse(item.isReady, "HTTP 200 不应自动确认归属")
        item.confirmedAt = Date()
        item.record(LinkCheck(status: PageResult.unknown, detail: "访问超时"))
        XCTAssertTrue(item.isReady)
        XCTAssertEqual(item.check?.code, 200)
        XCTAssertEqual(item.lastAttempt?.detail, "访问超时")
        item.record(LinkCheck(status: PageResult.failed, code: 404))
        XCTAssertNil(item.confirmedAt)
        item.record(try await checker.check(address))
        XCTAssertFalse(item.isReady)
    }

    func testHEADFallbackAndRedirectReview() async throws {
        let checker = AgreementChecker(
            resolve: { _ in },
            request: { url, method in
                if method == "HEAD" { return .init(code: 405) }
                if url.path == "/privacy" { return .init(code: 302, location: "/en/privacy.html") }
                return .init(code: 206)
            })
        var item = Agreement(kind: "隐私政策", url: "https://example.com/privacy", confirmedAt: Date())
        item.record(try await checker.check(item.url))
        XCTAssertNil(item.confirmedAt)
        XCTAssertEqual(item.url, "https://example.com/privacy")
        XCTAssertEqual(item.check?.finalURL, "https://example.com/en/privacy.html")
        XCTAssertEqual(item.check?.status, PageResult.redirected)
        item.confirmedAt = Date()
        item.record(try await checker.check(item.url))
        XCTAssertTrue(item.isReady, "相同跳转已人工核对")
        item.record(LinkCheck(status: PageResult.redirected, code: 200, finalURL: "https://demo.example.com/"))
        XCTAssertFalse(item.isReady)
    }

    func testEachRedirectIsCheckedBeforeNetworkAccess() async throws {
        for redirect in [
            "http://demo.example.com", "https://127.0.0.1/private",
            "https://alice:secret@demo.example.com", "https://blocked.example.com",
        ] {
            let checker = AgreementChecker(
                resolve: { url in
                    if url.host == "blocked.example.com" { throw PublicPage.Blocked.unsafeAddress }
                },
                request: { url, _ in
                    XCTAssertEqual(url.host, "demo.example.com")
                    XCTAssertNil(url.user)
                    XCTAssertEqual(url.scheme, "https")
                    return .init(code: 302, location: redirect)
                })
            let result = try await checker.check(address)
            XCTAssertEqual(result.status, PageResult.failed)
            XCTAssertFalse(result.finalURL.contains("secret"))
        }
    }

    func testLoopAndNetworkErrors() async throws {
        let redirect = AgreementChecker(
            resolve: { _ in }, request: { url, _ in .init(code: 301, location: url.absoluteString) })
        let result = try await redirect.check(address)
        XCTAssertEqual(result.status, PageResult.failed)
        for code in [401, 403, 408, 429, 404] {
            let checker = AgreementChecker(resolve: { _ in }, request: { _, _ in .init(code: code) })
            let response = try await checker.check(address)
            XCTAssertEqual(response.status, code == 404 ? PageResult.failed : PageResult.unknown)
        }
        let timeout = AgreementChecker(resolve: { _ in }, request: { _, _ in throw URLError(.timedOut) })
        let unknown = try await timeout.check(address)
        XCTAssertEqual(unknown.status, PageResult.unknown)
    }

    @MainActor
    func testOldResultCannotOverwriteEditedRecordOrNewRequest() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LibraryStore(folder: directory)
        let item = Agreement(kind: "用户协议", url: address)
        let product = Product(name: "测试", agreements: [item])
        XCTAssertTrue(store.replaceLibrary(products: [product], roots: [], ignored: []))
        let checks = AgreementChecks(
            checker: AgreementChecker(resolve: { _ in }, request: { _, _ in .init(code: 404) }))
        let first = try XCTUnwrap(checks.start(item, product: product.id, store: store))
        store.update(product.id) {
            $0.agreements[0].url = "https://second.example.com"
            $0.agreements[0].prepareForSave(previous: item)
        }
        await first.value
        XCTAssertNil(store.products.first?.agreements.first?.check)
        let edited = try XCTUnwrap(store.products.first?.agreements.first)
        let second = try XCTUnwrap(checks.start(edited, product: product.id, store: store))
        let third = try XCTUnwrap(checks.start(edited, product: product.id, store: store))
        XCTAssertTrue(second.isCancelled)
        checks.cancel(product: product.id, id: item.id)
        await second.value
        await third.value
        XCTAssertNil(store.products.first?.agreements.first?.check)
        XCTAssertFalse(checks.running(product: product.id, id: item.id))
    }
}
