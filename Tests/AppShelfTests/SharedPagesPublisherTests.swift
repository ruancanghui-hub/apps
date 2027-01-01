import XCTest

@testable import AppShelf

final class SharedPagesPublisherTests: XCTestCase {
    private func plan() throws -> StorePagesPlan {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let product = Product(name: "Alpha", platform: "iOS", bundleID: "app.acme.Alpha")
        let input = StorePagesInput(
            owner: "ruancanghui-hub", repository: "app-private", developer: "Acme Inc", email: "support@acme.app",
            privacyZH: String(repeating: "这是一份为单元测试准备的隐私政策。", count: 6),
            privacyEN: String(repeating: "Privacy policy fixture for this test. ", count: 4),
            termsZH: String(repeating: "这是一份为单元测试准备的使用协议。", count: 6),
            termsEN: String(repeating: "Terms of use fixture for this test. ", count: 4))
        let plan = try StorePages.prepare(
            product: product, products: [product], version: "1.0", input: input, directory: dir)
        XCTAssertEqual(plan.issues, [])
        XCTAssertEqual(plan.site, "https://ruancanghui-hub.github.io/app-private/app.acme.alpha/")
        return plan
    }

    func testWritesOnlyApprovedFilesIntoNewOrReservedFolder() async throws {
        let plan = try plan()
        try Data("not a page".utf8).write(to: plan.directory.appending(path: ".private"))
        for reserved in [false, true] {
            let remote = Remote()
            if reserved { remote.reserve() }
            try await StorePagesPublisher(api: remote.request).deploy(plan, confirmed: true)
            XCTAssertEqual(remote.updates, 1)
            XCTAssertEqual(remote.bases, [Remote.initialTree])
            XCTAssertEqual(Set(remote.changes.keys), Set(StorePages.pageFiles.map { remote.folder + "/" + $0 }))
            for (path, content) in remote.changes {
                let name = (path as NSString).lastPathComponent
                XCTAssertEqual(StorePages.hash(Data(content.utf8)), plan.digests[name])
            }
        }
    }

    func testSameAppMayUpdateAfterUnrelatedCommitButManualEditsArePreserved() async throws {
        let plan = try plan()
        let remote = Remote()
        let publisher = StorePagesPublisher(api: remote.request)
        try await publisher.deploy(plan, confirmed: true)
        remote.addPages()
        remote.advanceOutsideFolder()
        remote.idempotent = true
        try await publisher.deploy(plan, confirmed: true)
        XCTAssertEqual(remote.updates, 1)
        remote.idempotent = false
        try await publisher.deploy(plan, confirmed: true)
        XCTAssertEqual(remote.updates, 2)
        remote.historyMessage = "manual change"
        await reject(try await publisher.deploy(plan, confirmed: true))
        XCTAssertEqual(remote.bases.count, 3)
        XCTAssertEqual(remote.updates, 2)
    }

    func testRejectsMissingOrMisconfiguredRepoAndUnknownFolderContentsWithoutWriting() async throws {
        let plan = try plan()
        let invalid: [(Remote) -> Void] = [
            { $0.repository = nil },
            { $0.repository?["private"] = true },
            { $0.repository?["default_branch"] = "other" },
            { $0.repository?["full_name"] = "someone/app-private" },
            { $0.pages = nil },
            { $0.pages?["source"] = ["branch": "main", "path": "/"] },
            { $0.pages?["html_url"] = plan.site },
            { $0.truncated = true },
            { $0.entries.append(["path": $0.folder, "type": "blob", "mode": "120000"]) },
            {
                $0.reserve()
                $0.entries.append(["path": $0.folder + "/extra", "type": "blob", "mode": "100644"])
            },
            {
                $0.reserve()
                $0.entries[$0.entries.count - 1]["size"] = 4
            },
            {
                $0.addPages()
                $0.historyMessage = "Initial commit"
            },
            {
                $0.addPages()
                $0.entries[$0.entries.count - 1]["mode"] = "120000"
            },
        ]
        for setup in invalid {
            let remote = Remote()
            setup(remote)
            await reject(try await StorePagesPublisher(api: remote.request).deploy(plan, confirmed: true))
            XCTAssertTrue(remote.bases.isEmpty)
        }
    }

    func testOnlyRetriesIfTheConflictingCommitLeavesThisDirectoryUnchanged() async throws {
        let plan = try plan()
        let remote = Remote()
        remote.reserve()
        remote.race = .sibling
        try await StorePagesPublisher(api: remote.request).deploy(plan, confirmed: true)
        XCTAssertEqual(remote.bases, [Remote.initialTree, Remote.siblingTree])
        XCTAssertEqual(remote.updates, 2)
        let other = Remote()
        other.reserve()
        other.race = .thisApp
        await reject(try await StorePagesPublisher(api: other.request).deploy(plan, confirmed: true))
        XCTAssertEqual(other.updates, 1)
        XCTAssertEqual(other.bases, [Remote.initialTree])
    }

    func testVerificationRejectsOtherAppsAndSwappedLanguagesBeforeFetching() async throws {
        let good = try plan()
        let verified = try await StorePages.verify(good) { url in
            try Data(contentsOf: good.directory.appending(path: url.lastPathComponent))
        }
        XCTAssertTrue(verified.verified)
        var rows = good.agreements
        for attempt in 0...1 {
            rows = good.agreements
            if attempt == 0 {
                rows[5].url = good.repositorySite + "app.acme.beta/support-en.html"
            } else {
                let english = rows[3].url
                rows[3].url = rows[0].url
                rows[0].url = english
            }
            let wrong = StorePagesPlan(
                owner: good.owner, repository: good.repository, directory: good.directory, issues: [],
                agreements: rows, reusesExisting: true, bundleID: good.bundleID, digests: good.digests,
                inputDigest: good.inputDigest)
            await reject(
                try await StorePages.verify(wrong) { _ in
                    XCTFail("No fetch should be made for a mismatched set")
                    return Data("<html></html>".utf8)
                })
        }
    }

    func testGitHubCLIParsesPathHistoryOnlyOnRead() throws {
        let bytes = Data("HTTP/2.0 200 OK\r\nHeader: value\r\n\r\n[{\"sha\":\"id\"}]".utf8)
        let response = try StorePagesCLI.parse(bytes, status: 0, method: "GET")
        XCTAssertEqual((response?["items"] as? [[String: String]])?.first?["sha"], "id")
        XCTAssertThrowsError(try StorePagesCLI.parse(bytes, status: 0, method: "POST"))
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

private final class Remote {
    typealias JSON = StorePagesPublisher.JSON
    enum Race { case sibling, thisApp }
    static let initialTree = String(repeating: "1", count: 40)
    static let siblingTree = String(repeating: "2", count: 40)
    let folder = "docs/app.acme.alpha"
    private let endpoint = "repos/ruancanghui-hub/app-private"
    private var head = String(repeating: "a", count: 40)
    private var treeID = initialTree
    var historyMessage = ""
    var entries: [JSON] = [
        ["path": "docs", "type": "tree", "mode": "040000"],
        ["path": "docs/.nojekyll", "type": "blob", "mode": "100644"],
        ["path": "docs/index.html", "type": "blob", "mode": "100644"],
        ["path": "docs/app.acme.alpha2", "type": "tree", "mode": "040000"],
        ["path": "docs/app.acme.alpha2/index.html", "type": "blob", "mode": "100644"],
    ]
    var repository: JSON? = [
        "full_name": "ruancanghui-hub/app-private", "private": false, "default_branch": "main",
        "description": "app隐私协议", "fork": false, "archived": false,
    ]
    var pages: JSON? = [
        "source": ["branch": "main", "path": "/docs"], "build_type": "legacy",
        "html_url": "https://ruancanghui-hub.github.io/app-private/",
    ]
    var truncated = false
    var idempotent = false
    var race: Race?
    var changes = [String: String]()
    var updates = 0
    var bases = [String]()
    private let nextTree = String(repeating: "3", count: 40)
    private let updatedHead = String(repeating: "d", count: 40)

    func reserve() {
        entries.append(["path": folder, "type": "tree", "mode": "040000", "sha": String(repeating: "0", count: 40)])
        entries.append(["path": folder + "/.gitkeep", "type": "blob", "mode": "100644", "size": 0])
    }

    func addPages() {
        reserve()
        for file in StorePages.pageFiles {
            entries.append(["path": folder + "/" + file, "type": "blob", "mode": "100644"])
        }
    }

    func advanceOutsideFolder() {
        head = String(repeating: "b", count: 40)
        treeID = Self.siblingTree
    }

    func request(_ method: String, _ path: String, _ body: JSON?) async throws -> JSON? {
        switch (method, path) {
        case ("GET", "user"): return ["login": "ruancanghui-hub"]
        case ("GET", endpoint): return repository
        case ("GET", endpoint + "/pages"): return pages
        case ("GET", endpoint + "/commits/main"):
            return ["sha": head, "commit": ["tree": ["sha": treeID], "message": "unrelated update"]]
        case ("GET", endpoint + "/git/trees/" + treeID + "?recursive=1"):
            return ["tree": entries, "truncated": truncated]
        case ("GET", endpoint + "/commits?sha=" + head + "&path=" + folder + "&per_page=1"):
            return ["items": [["commit": ["tree": ["sha": nextTree], "message": historyMessage]]]]
        case ("POST", endpoint + "/git/trees"):
            bases.append(try XCTUnwrap(body?["base_tree"] as? String))
            for change in try XCTUnwrap(body?["tree"] as? [JSON]) {
                let file = try XCTUnwrap(change["path"] as? String)
                changes[file] = try XCTUnwrap(change["content"] as? String)
                XCTAssertEqual(change["type"] as? String, "blob")
                XCTAssertEqual(change["mode"] as? String, "100644")
            }
            return ["sha": idempotent ? treeID : nextTree]
        case ("POST", endpoint + "/git/commits"):
            XCTAssertEqual(body?["parents"] as? [String], [head])
            historyMessage = try XCTUnwrap(body?["message"] as? String)
            return ["sha": updatedHead]
        case ("PATCH", endpoint + "/git/refs/heads/main"):
            updates += 1
            XCTAssertEqual(body?["force"] as? Bool, false)
            if let race {
                self.race = nil
                advanceOutsideFolder()
                if race == .thisApp {
                    let index = try XCTUnwrap(entries.firstIndex { $0["path"] as? String == folder })
                    entries[index]["sha"] = String(repeating: "5", count: 40)
                }
                throw PromoFailure("branch advanced")
            }
            head = updatedHead
            treeID = nextTree
            return [:]
        default:
            XCTFail("Unexpected request \(method) \(path)")
            return nil
        }
    }
}
