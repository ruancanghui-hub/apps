import XCTest

@testable import AppShelf

final class StorePagesTests: XCTestCase {
    private let product = Product(
        name: "A & B", platform: "iOS", bundleID: "app.acme.alpha",
        workspaces: [Workspace(path: "/project", remoteWeb: "https://github.com/owner/alpha.git")])
    private let input = StorePagesInput(
        owner: "owner", repository: "alpha-legal", developer: "Acme & Co", email: "support@acme.app",
        privacyZH: String(repeating: "这是一份为单元测试准备的隐私政策。", count: 6),
        privacyEN: String(repeating: "Privacy policy fixture for this test. ", count: 4),
        termsZH: String(repeating: "这是一份为单元测试准备的使用协议。", count: 6),
        termsEN: String(repeating: "Terms of use fixture for this test. ", count: 4))
    private func directory() -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func prepare(
        _ value: StorePagesInput? = nil, in folder: URL? = nil, app: Product? = nil, others: [Product] = []
    ) throws -> StorePagesPlan {
        try StorePages.prepare(
            product: app ?? product, products: others, version: "1.0", input: value ?? input,
            directory: folder ?? directory())
    }

    func testDraftHasBilingualGuidanceAndBlockedPublication() async throws {
        let draft = StorePages.suggested(product: product, products: [product], version: "1.0")
        XCTAssertEqual(draft.owner, "ruancanghui-hub")
        XCTAssertEqual(draft.repository, "app-private")
        XCTAssertTrue(draft.privacyEN.contains("Retention"))
        XCTAssertTrue(draft.termsZH.contains("续费"))
        let plan = try prepare(draft)
        XCTAssertEqual(plan.issues.count, 6)
        XCTAssertFalse(plan.verified)
        XCTAssertTrue(try String(contentsOf: plan.previewURL, encoding: .utf8).contains("草稿"))
        let api = MockGitHub()
        await reject(try await StorePagesPublisher(api: api.request).deploy(plan, confirmed: true))
        XCTAssertTrue(api.calls.isEmpty)
        var template = input
        template.privacyEN += " [insert provider here]"
        template.email = "user@example.com"
        XCTAssertEqual(try prepare(template).issues.count, 2)
        template = input
        template.termsZH += " token: abcdef"
        XCTAssertTrue(try prepare(template).issues.joined().contains("凭据"))
    }

    func testPagesAreEscapedNavigableAndIdempotentWithoutOverwritingEdits() throws {
        let folder = directory()
        let plan = try prepare(in: folder)
        XCTAssertEqual(plan.issues, [])
        XCTAssertEqual(Set(plan.agreements.map(\.url)).count, 6)
        XCTAssertEqual(plan.agreements.compactMap(\.sourceURL).count, 6)
        let english = try XCTUnwrap(plan.agreements[3].sourceURL)
        let html = try String(contentsOf: english, encoding: .utf8)
        XCTAssertTrue(html.contains("A &amp; B"))
        XCTAssertTrue(html.contains("mailto:support@acme.app"))
        XCTAssertTrue(html.contains("privacy-zh.html"))
        XCTAssertTrue(html.contains("Terms of Use"))
        XCTAssertFalse(html.contains("Draft for review"))
        XCTAssertEqual(try prepare(in: folder).directory, plan.directory)
        try Data("local edits".utf8).write(to: english)
        XCTAssertNotEqual(try prepare(in: folder).directory, plan.directory)
        XCTAssertEqual(try String(contentsOf: english, encoding: .utf8), "local edits")
    }

    func testProjectSharedRepoAndHubAreNeverUsed() throws {
        var value = input
        value.repository = "Alpha"
        XCTAssertTrue(try prepare(value).agreements.allSatisfy { $0.url.isEmpty })
        for unsafe in ["owner.github.io", "../alpha", "alpha?test", "alpha.git"] {
            value.repository = unsafe
            XCTAssertNil(try prepare(value).repoURL)
        }
        var other = Product(name: "Other")
        other.agreements = [Agreement(kind: "技术支持", url: "https://owner.github.io/alpha-legal/")]
        XCTAssertFalse(try prepare(others: [other]).issues.isEmpty)
        var app = product
        app.agreements = try prepare().agreements
        let shared = try prepare(app: app, others: [other])
        XCTAssertFalse(shared.reusesExisting)
        XCTAssertTrue(shared.agreements.allSatisfy { $0.url.isEmpty })
    }

    func testExistingDedicatedSiteVerifiedWithoutAnyRepoCalls() async throws {
        var app = product
        app.agreements = try prepare().agreements
        for i in app.agreements.indices {
            app.agreements[i].version = ""
            app.agreements[i].sourceNote = ""
            app.agreements[i].sourceRoot = ""
            app.agreements[i].sourceFile = ""
        }
        let suggested = StorePages.suggested(product: app, products: [app], version: "1.0")
        XCTAssertEqual(suggested.repository, "alpha-legal")
        let plan = try prepare(suggested, app: app)
        XCTAssertTrue(plan.reusesExisting)
        XCTAssertEqual(plan.agreements, app.agreements)
        XCTAssertTrue(plan.issues.isEmpty)
        let api = MockGitHub()
        try await StorePagesPublisher(api: api.request).deploy(plan, confirmed: true)
        XCTAssertTrue(api.calls.isEmpty)
        let result = try await StorePages.verify(plan) { _ in Data("<main>Policy</main>".utf8) }
        XCTAssertTrue(result.verified)
        await reject(try await StorePages.verify(plan) { _ in Data("not html".utf8) })
    }

    func testManagedSiteCanUpdateAfterVerifiedRowsAreMerged() async throws {
        let root = directory()
        let plan = try prepare(in: root)
        var app = product
        let verified = try await StorePages.verify(plan) { url in
            try Data(contentsOf: plan.directory.appending(path: url.lastPathComponent))
        }
        try ShippingRecord.mergeVerified(verified, into: &app)
        let suggested = StorePages.suggested(product: app, products: [app], version: "1.0")
        XCTAssertFalse(suggested.usesBoundSite)
        XCTAssertEqual(suggested.privacyEN, input.privacyEN.trimmed)
        let unchanged = try prepare(in: root, app: app)
        XCTAssertEqual(unchanged.digests, plan.digests)
        var changed = input
        changed.termsZH += "更新后的内容"
        let update = try prepare(changed, in: root, app: app)
        XCTAssertFalse(update.reusesExisting)
        XCTAssertTrue(update.issues.isEmpty)
        XCTAssertNotEqual(update.inputDigest, plan.inputDigest)
        XCTAssertNotEqual(update.digests["terms-zh.html"], plan.digests["terms-zh.html"])
        changed.repository = "other-legal"
        XCTAssertFalse(try prepare(changed, app: app).issues.isEmpty)
    }

    func testExactRemoteContentsRequiredForNewPages() async throws {
        let plan = try prepare()
        let result = try await StorePages.verify(plan) { url in
            try Data(contentsOf: plan.directory.appending(path: url.lastPathComponent))
        }
        XCTAssertTrue(result.verified)
        await reject(try await StorePages.verify(plan) { _ in Data("<body>Other HTML</body>".utf8) })
    }

    func testDeclineAndChangedDraftStopBeforeContactingGitHub() async throws {
        let plan = try prepare()
        let api = MockGitHub()
        let publisher = StorePagesPublisher(api: api.request)
        await reject(try await publisher.deploy(plan, confirmed: false))
        try Data("<html>modified</html>".utf8).write(to: plan.previewURL)
        await reject(try await publisher.deploy(plan, confirmed: true))
        XCTAssertTrue(api.calls.isEmpty)
    }

    func testCreatesOnlyDedicatedDocsOnceThenRejectsManualCommits() async throws {
        let plan = try prepare()
        try Data("private".utf8).write(to: plan.directory.appending(path: ".env"))
        let api = MockGitHub()
        let publisher = StorePagesPublisher(api: api.request)
        try await publisher.deploy(plan, confirmed: true)
        try await publisher.deploy(plan, confirmed: true)
        XCTAssertEqual(api.calls.filter { $0 == "POST user/repos" }.count, 1)
        XCTAssertEqual(api.calls.filter { $0.hasSuffix("/git/commits") }.count, 1)
        XCTAssertEqual(api.calls.filter { $0.hasPrefix("PATCH") }.count, 1)
        XCTAssertEqual(api.calls.filter { $0 == "POST repos/owner/alpha-legal/pages" }.count, 1)
        XCTAssertEqual(Set(api.paths), Set(StorePages.pageFiles.map { "docs/" + $0 } + ["docs/.nojekyll"]))
        api.calls = []
        api.message = "user edits"
        await reject(try await publisher.deploy(plan, confirmed: true))
        XCTAssertTrue(api.calls.allSatisfy { $0.hasPrefix("GET") })
    }

    func testWrongOwnerAndExistingUnmanagedRepoAreReadOnly() async throws {
        let plan = try prepare()
        let api = MockGitHub()
        let publisher = StorePagesPublisher(api: api.request)
        api.login = "another"
        await reject(try await publisher.deploy(plan, confirmed: true))
        XCTAssertEqual(api.calls, ["GET user"])
        api.login = "owner"
        api.repository = ["full_name": "owner/alpha-legal", "private": false, "default_branch": "main"]
        await reject(try await publisher.deploy(plan, confirmed: true))
        XCTAssertTrue(api.calls.allSatisfy { $0.hasPrefix("GET") })
    }

    func testGHDistinguishesNotFoundFromFailedRequests() throws {
        func parse(_ code: Int, _ method: String = "GET") throws -> [String: Any]? {
            let response = "HTTP/2.0 \(code) Status\r\nHeader: value\r\n\r\n{\"login\":\"owner\"}"
            return try StorePagesCLI.parse(Data(response.utf8), status: code == 200 ? 0 : 1, method: method)
        }
        XCTAssertEqual(try parse(200)?["login"] as? String, "owner")
        XCTAssertNil(try parse(404))
        XCTAssertThrowsError(try parse(404, "POST"))
        XCTAssertThrowsError(try parse(403))
        XCTAssertThrowsError(try StorePagesCLI.parse(Data(), status: 1, method: "GET"))
    }

    private func reject<T>(
        _ operation: @autoclosure () async throws -> T, file: StaticString = #filePath, line: UInt = #line
    ) async {
        do {
            _ = try await operation()
            XCTFail("Expected rejection", file: file, line: line)
        } catch {}
    }
}

private final class MockGitHub {
    typealias JSON = [String: Any]
    var calls = [String]()
    var login = "owner"
    var repository: JSON?
    var pages: JSON?
    var paths = [String]()
    var message = "Initial commit"
    let next = String(repeating: "c", count: 40)
    var head = String(repeating: "a", count: 40)
    var treeID = String(repeating: "b", count: 40)

    func request(_ method: String, _ endpoint: String, _ body: JSON?) async throws -> JSON? {
        calls.append(method + " " + endpoint)
        let path = endpoint.replacingOccurrences(of: "repos/owner/alpha-legal", with: "")
        switch (method, path) {
        case ("GET", "user"): return ["login": login]
        case ("GET", ""): return repository
        case ("POST", "user/repos"):
            XCTAssertEqual(body?["private"] as? Bool, false)
            repository = body
            repository?["full_name"] = "owner/alpha-legal"
            repository?["default_branch"] = "main"
            return repository
        case ("GET", "/pages"): return pages
        case ("GET", "/commits/main"):
            return ["sha": head, "commit": ["tree": ["sha": treeID], "message": message], "parents": []]
        case ("GET", "/git/trees/" + treeID + "?recursive=1"):
            var entries = (["README.md"] + paths).map { ["path": $0, "type": "blob", "mode": "100644"] }
            if !paths.isEmpty { entries.append(["path": "docs", "type": "tree", "mode": "040000"]) }
            return ["tree": entries, "truncated": false]
        case ("POST", "/git/trees"):
            paths = try XCTUnwrap(body?["tree"] as? [JSON]).compactMap { $0["path"] as? String }
            return ["sha": next]
        case ("POST", "/git/commits"):
            XCTAssertEqual(body?["parents"] as? [String], [head])
            message = try XCTUnwrap(body?["message"] as? String)
            return ["sha": String(repeating: "d", count: 40)]
        case ("PATCH", "/git/refs/heads/main"):
            XCTAssertEqual(body?["force"] as? Bool, false)
            head = try XCTUnwrap(body?["sha"] as? String)
            treeID = next
            return [:]
        case ("POST", "/pages"):
            pages = body
            pages?["html_url"] = "https://owner.github.io/alpha-legal/"
            XCTAssertEqual((body?["source"] as? JSON)?["path"] as? String, "/docs")
            return pages
        default:
            XCTFail("Unexpected request \(method) \(endpoint)")
            return nil
        }
    }
}
