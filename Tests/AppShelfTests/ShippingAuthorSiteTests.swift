import XCTest

@testable import AppShelf

final class ShippingAuthorSiteTests: XCTestCase {
    private let bundleID = "app.notes.Colors"
    private let shared = "https://ruancanghui-hub.github.io/app-private/app.notes.colors/"
    private let original = "https://demo-dev.github.io/Legacy-Policy/"
    private let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func writeSource(_ urls: [String]) throws {
        let source = urls.map { "\"\($0)\"" }.joined(separator: ", ")
        try Data(source.utf8).write(to: root.appending(path: "Settings.swift"))
    }

    private func links(_ prefix: String) -> [String] { StorePages.pageFiles.dropFirst().map { prefix + $0 } }

    private func draft() -> ShippingDraft {
        let input = StorePagesInput(owner: "ruancanghui-hub", repository: "app-private")
        var listing = StoreListing(bundleID: bundleID, version: "1.0", build: "3")
        listing.zh.name = "彩签"
        return ShippingDraft(
            workspaceID: UUID(), path: root.path, identity: PathTools.identity(root.path),
            listing: listing, pages: input, facts: "按颜色整理和筛选笔记")
    }

    func testAdoptsOnlyCurrentAppSharedDirectoryAndReusesItWithoutWritingPolicies() async throws {
        for source in [links(shared), [shared] + StorePages.pageFiles.dropFirst()] {
            try writeSource(source)
            let input = draft()
            let output = try await ShippingAuthor.fill(input) { prompt, schema in
                let object = try XCTUnwrap(JSONSerialization.jsonObject(with: schema) as? [String: Any])
                let keys = try XCTUnwrap(object["required"] as? [String])
                XCTAssertTrue(Set(keys).isDisjoint(with: ["privacyZH", "privacyEN", "termsZH", "termsEN"]))
                XCTAssertFalse(prompt.contains("privacyZH"))
                return try JSONEncoder().encode(Dictionary(uniqueKeysWithValues: keys.map { ($0, "") }))
            }
            XCTAssertTrue(output.pages.usesBoundSite)
            XCTAssertEqual(output.pages.privacyZH, "")
            XCTAssertEqual(output.listing.zh.supportURL, shared + "support-zh.html")
            XCTAssertEqual(output.listing.en.privacyURL, shared + "privacy-en.html")
            XCTAssertEqual(ShippingAuthor.existingSite(output)?.repository, "app-private")
            XCTAssertEqual(ShippingAuthor.importLocal(output), output)
        }
    }

    func testRejectsMissingForeignMixedAndAmbiguousDirectories() throws {
        let other = shared.replacingOccurrences(of: "app.notes.colors/", with: "app.notes.photos/")
        var mixed = links(shared)
        mixed[3] = links(other)[3]
        for source in [
            links("https://ruancanghui-hub.github.io/app-private/"), links(other), mixed,
            links(shared + "nested/"), links(shared + "../app.notes.colors/"),
            [links(shared)[0] + "?a=b"] + links(shared).dropFirst(), Array(links(shared).dropLast()),
        ] {
            try writeSource(source)
            let input = draft()
            XCTAssertNil(ShippingAuthor.projectSite(input), "\(source)")
            let result = ShippingAuthor.importLocal(input)
            XCTAssertFalse(result.pages.usesBoundSite)
            XCTAssertTrue(result.listing.zh.supportURL.isEmpty)
        }
    }

    func testAuthoritativeLegacyLinksWinOverSharedSuggestionWithoutChangingEditedText() throws {
        try writeSource(links(original))
        var input = draft()
        input.pages.privacyZH = "尚未发布的手工草稿"
        let result = ShippingAuthor.importLocal(input)
        XCTAssertEqual(result.pages.owner, "demo-dev")
        XCTAssertEqual(result.pages.repository, "Legacy-Policy")
        XCTAssertTrue(result.pages.usesBoundSite)
        XCTAssertEqual(result.pages.privacyZH, input.pages.privacyZH)
        XCTAssertEqual(result.listing.en.termsURL, original + "terms-en.html")
        try writeSource(links(shared))
        XCTAssertEqual(ShippingAuthor.importLocal(result), result)
        var manual = draft()
        manual.pages.repository = "my-custom-pages"
        let untouched = ShippingAuthor.importLocal(manual)
        XCTAssertEqual(untouched.pages.repository, "my-custom-pages")
        XCTAssertTrue(untouched.listing.zh.termsURL.isEmpty)
    }

    func testConflictingListingDoesNotAdoptPartialLinks() throws {
        try writeSource(links(shared))
        var input = draft()
        input.listing.zh.termsURL = original + "terms-zh.html"
        let result = ShippingAuthor.importLocal(input)
        XCTAssertFalse(result.pages.usesBoundSite)
        XCTAssertEqual(result.listing.zh.termsURL, input.listing.zh.termsURL)
        XCTAssertTrue(result.listing.en.termsURL.isEmpty)
    }

    func testReviewMetadataCannotInsertAnotherSharedDirectoryOrLanguage() throws {
        let input = draft()
        let folder = root.appending(path: "store")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let metadata: [String: Any] = [
            "bundleID": bundleID, "version": "1.0", "build": "3",
            "en": [
                "privacyURL": "https://ruancanghui-hub.github.io/app-private/app.other/\(StorePages.pageFiles[2])",
                "termsURL": shared + "terms-zh.html", "supportURL": shared + "support-en.html",
            ],
        ]
        try JSONSerialization.data(withJSONObject: metadata).write(to: folder.appending(path: "listing.json"))
        let result = ShippingAuthor.importLocal(input)
        XCTAssertEqual(result.listing.en.privacyURL, "")
        XCTAssertEqual(result.listing.en.termsURL, "")
        XCTAssertEqual(result.listing.en.supportURL, shared + "support-en.html")
        XCTAssertFalse(result.pages.usesBoundSite)
    }

    func testUnlocalizedLegacyPrivacyURLBlocksNewDraftWithoutGuessingLanguage() async throws {
        let folder = root.appending(path: "lib/ui")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = original + "privacy.html"
        let dart = """
            static const policy = String.fromEnvironment(
                'NOTES_PRIVACY_URL',
                defaultValue: '\(url)',
            );
            """
        try Data(dart.utf8).write(to: folder.appending(path: "panels.dart"))
        var input = draft()
        input.listing.bundleID = ""
        let files = try ListingProject(Workspace(path: input.path, identity: input.identity))
        XCTAssertNil(ShippingAuthor.projectSite(input))
        XCTAssertEqual(ShippingAuthor.projectPrivacyURL(files, bundleID: ""), url)
        let result = try await ShippingAuthor.fill(input) { prompt, schema in
            XCTAssertFalse(prompt.contains(url))
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: schema) as? [String: Any])
            let keys = try XCTUnwrap(object["required"] as? [String])
            XCTAssertTrue(Set(keys).isDisjoint(with: ["privacyZH", "privacyEN", "termsZH", "termsEN"]))
            return try JSONEncoder().encode(Dictionary(uniqueKeysWithValues: keys.map { ($0, "") }))
        }
        XCTAssertEqual(result.pages.unboundPrivacyURL, url)
        XCTAssertTrue(result.listing.zh.privacyURL.isEmpty)
        XCTAssertTrue(result.listing.en.privacyURL.isEmpty)
        XCTAssertTrue(result.pages.privacyZH.isEmpty)
        XCTAssertFalse(result.pages.usesBoundSite)
    }

    func testCommentsAndExampleLinksDoNotEstablishPrivacyBindings() throws {
        let example = "let privacyURL = \"\(original)privacy.html\""
        let source = "// \(example)\nlet otherLink = \"\(original)privacy.html\""
        try Data(source.utf8).write(to: root.appending(path: "Notes.swift"))
        try Data(example.utf8).write(to: root.appending(path: "README.md"))
        XCTAssertNil(ShippingAuthor.importLocal(draft()).pages.unboundPrivacyURL)
    }

    func testLegacyPrivacyFileVariantsAreOnlyHints() throws {
        let files = try ListingProject(Workspace(path: root.path, identity: PathTools.identity(root.path)))
        for filename in ["PrivacyPolicy.html", "privacy-policy.html", "privacy_policy.html"] {
            let policy = original + filename
            let source = "let privacyURL = \"\(policy)\""
            try Data(source.utf8).write(to: root.appending(path: "Settings.swift"))
            let result = ShippingAuthor.projectBinding(files, bundleID: bundleID)
            XCTAssertNil(result.site)
            XCTAssertEqual(result.privacyURL, policy)
        }
    }
}
