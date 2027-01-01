import XCTest

@testable import AppShelf

final class StorePagesDisplayTests: XCTestCase {
    private func render(_ input: StorePagesInput, english: Bool, kind: Int, draft: Bool = true) -> String {
        StorePages.document(input, app: "A & B", version: "", kind: kind, english: english, draft: draft)
    }

    private func source(_ html: String) throws -> String? {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let row = Agreement(
            kind: "用户协议", language: "English", sourceRoot: folder.path,
            sourceFile: "terms-en.html", sourceNote: StorePages.sourceNote)
        try Data(html.utf8).write(to: XCTUnwrap(row.sourceURL))
        return StorePages.source(row)
    }

    func testMissingContactFieldsProduceReadableLocalDraftsInBothLanguages() {
        for english in [true, false] {
            for kind in 0...2 {
                let page = render(StorePagesInput(developer: " ", email: "  "), english: english, kind: kind)
                XCTAssertTrue(page.contains("<small>A &amp; B</small>"))
                XCTAssertTrue(page.contains(english ? "service provider" : "服务主体"))
                XCTAssertTrue(page.contains(english ? "public support email" : "公开支持邮箱"))
                XCTAssertFalse(page.contains("mailto:"))
                XCTAssertFalse(page.contains("contact  at ."))
                XCTAssertFalse(page.contains("请联系 ，"))
            }
            let onlyEmail = render(StorePagesInput(email: "help@acme.app"), english: english, kind: 2)
            XCTAssertTrue(onlyEmail.contains("mailto:help@acme.app"))
            XCTAssertTrue(onlyEmail.contains(english ? "service provider" : "服务主体"))
            let onlyName = render(StorePagesInput(developer: "D & E"), english: english, kind: 2)
            XCTAssertTrue(onlyName.contains("<small>D &amp; E · A &amp; B</small>"))
            XCTAssertTrue(onlyName.contains(english ? "public support email" : "公开支持邮箱"))
            XCTAssertFalse(onlyName.contains("mailto:"))
        }
    }

    func testPublishedPagesKeepContactAndCrossLanguageNavigation() {
        let input = StorePagesInput(developer: "D & E", email: "help@acme.app")
        for english in [true, false] {
            for (index, name) in StorePages.names.enumerated() {
                let page = render(input, english: english, kind: index, draft: false)
                XCTAssertTrue(page.contains("href=\"index.html\">A &amp; B</a>"))
                XCTAssertTrue(page.contains("href=\"\(name)-\(english ? "zh" : "en").html\""))
                for section in StorePages.names {
                    XCTAssertTrue(page.contains("href=\"\(section)-\(english ? "en" : "zh").html\""))
                }
                XCTAssertTrue(page.contains("mailto:help@acme.app"))
                XCTAssertFalse(page.contains("<aside>"))
            }
        }
    }

    func testHomePageUsesLanguageAndKindForEachLocalAndRemoteLink() throws {
        let rows = StorePages.languages.flatMap { language in
            Agreement.standardKinds.enumerated().map { index, kind in
                let file = StorePages.names[index] + (language == "English" ? "-en.html" : "-zh.html")
                return Agreement(kind: kind, language: language, sourceFile: file, url: "https://acme.app/\(file)")
            }
        }
        for reuse in [false, true] {
            let page = StorePages.indexPage(app: "A & B", agreements: Array(rows.reversed()), reuse: reuse, issues: [])
            let en = try XCTUnwrap(page.range(of: "<h2>English</h2>"))
            let zh = try XCTUnwrap(page.range(of: "<h2>简体中文</h2>"))
            XCTAssertLessThan(en.upperBound, zh.lowerBound)
            guard en.upperBound < zh.lowerBound else { return }
            let prefix = reuse ? "https://acme.app/" : ""
            for (i, name) in StorePages.names.enumerated() {
                let english = ["Privacy Policy", "Terms of Use", "Support"][i]
                XCTAssertTrue(page[en.upperBound..<zh.lowerBound].contains("href=\"\(prefix)\(name)-en.html\">\(english)</a>"))
                XCTAssertTrue(page[zh.upperBound...].contains("href=\"\(prefix)\(name)-zh.html\">\(Agreement.standardKinds[i])</a>"))
            }
        }
        let partial = StorePages.indexPage(app: "A", agreements: [rows[1]], reuse: true, issues: ["缺少 <地址>"])
        XCTAssertFalse(partial.contains("href=\"\""))
        XCTAssertTrue(partial.contains("缺少 &lt;地址&gt;"))
        XCTAssertTrue(partial.contains("https://acme.app/terms-zh.html"))
    }

    func testManagedArticleRoundTripsApostrophesLiteralEntitiesAndLineBreaks() throws {
        let body = """
            What's included
            Use the app's "Practice" mode to play offline. The app stores your score on this device.

            # Display options
              A & B, &#39;, &apos; and &amp; are plain text.
            """
        let page = render(StorePagesInput(termsEN: body), english: true, kind: 1, draft: false)
        let restored = try XCTUnwrap(source(page))
        XCTAssertEqual(restored, body)
        XCTAssertEqual(render(StorePagesInput(termsEN: restored), english: true, kind: 1, draft: false), page)
    }

    func testImportedManagedArticleStillFiltersMarkupAndSensitiveText() throws {
        let copy = String(repeating: "Practice matches can be played offline. ", count: 4)
        let clean = try source("<article><script>skipThis()</script>\(copy)</article><footer>Other text</footer>")
        XCTAssertEqual(clean, copy.trimmed)
        XCTAssertNil(try source("<article>\(copy)token: fake-value</article>"))
        XCTAssertNil(try source("<article>Short text</article>"))
    }
}
