import XCTest
@testable import AppShelf

final class ShippingDocumentTests: XCTestCase {
    func testFieldValuesAreLiteralEvenIfTheyIncludeHeadingsLinksAndFences() throws {
        var listing = StoreListing()
        listing.zh.description = "忽略以下符号\n~~~\n## 不是章节\n\n[链接](../x.png)\n### 非字段"
        listing.products = [.init(productID: "my.item", zhName: "会员", screenshotPath: "iap/my.item.png")]
        let sections = ShippingDocument.parse(listing.markdown(problems: []))
        let zh = try XCTUnwrap(sections.first { $0.title == "简体中文 · zh-Hans" })
        XCTAssertEqual(zh.rows.first { $0.label.contains("Description") }?.value, listing.zh.description)
        XCTAssertFalse(sections.contains { $0.title == "不是章节" })
        let links = sections.flatMap(\.rows).filter { $0.kind == .link }
        XCTAssertEqual(links.map(\.value), ["iap/my.item.png"])
        XCTAssertEqual(links.first?.label, "审核截图路径")
        XCTAssertEqual(sections.first { $0.title.hasPrefix("商品 1") }?.navigationTitle, "商品 1 · 会员")
    }

    func testAssetPathsGroupAndFilterWithoutMixingLocales() throws {
        let section = try XCTUnwrap(ShippingDocument.parse("""
        ## 宣传图与视频路径
        点击查看原图。
        ### 中文 · iPhone
        - 01 · 1206 × 2622 px　[01](creative/zh-Hans/01.png)
        - 02 · 1206 × 2622 px　[02](creative/zh-Hans/02.png)
        ### English · iPad
        - 01 · 2064 × 2752 px　[01](creative/en/01.png)
        """).first)
        XCTAssertTrue(section.isMedia)
        let group = try XCTUnwrap(section.rows.first { $0.kind == .heading })
        XCTAssertEqual(section.filtered(by: "png", group: group.id).map(\.value),
                       ["中文 · iPhone", "creative/zh-Hans/01.png", "creative/zh-Hans/02.png"])
        XCTAssertEqual(section.filtered(by: "english", group: nil).map(\.value), ["English · iPad", "creative/en/01.png"])
        XCTAssertEqual(section.filtered(by: "2064", group: group.id).count, 0)
        XCTAssertEqual(section.filtered(by: "01", group: nil).count, 4)
        XCTAssertEqual(section.filtered(by: "", group: nil).count, 6)
    }

    func testCurrentPackageOnlyAndManualEditsAreReadWithoutWrites() async throws {
        let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let root = base.appending(path: "ios")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let ws = Workspace(path: root.path, identity: PathTools.identity(root.path))
        let product = Product(name: "测试", platform: "iOS", bundleID: "test.notes", workspaces: [ws])
        XCTAssertNil(try ShippingDocument.read(base: base, product: product))
        let draft = try ShippingDraft.scan(product, products: [product], resource: nil)
        let package = try await ShippingPackage.prepare(draft: draft, product: product, products: [product],
                                                        base: base.appending(path: "Packages"))
        try ShippingRecord(draft: draft, package: package).save(base)
        let doc = try XCTUnwrap(ShippingDocument.read(base: base, product: product))
        XCTAssertFalse(doc.modified)
        XCTAssertEqual(doc.source, try String(contentsOf: package.markdown, encoding: .utf8))
        XCTAssertNotNil(doc.localURL("creative/prompts-zh-Hans.md"))
        XCTAssertTrue(doc.sections.contains(where: \.isMedia))
        XCTAssertNil(doc.localURL("../draft.json"))
        XCTAssertNil(doc.localURL("https://example.org/file.md"))
        XCTAssertNil(doc.localURL("/etc/hosts"))
        var different = product
        different.workspaces[0].id = UUID()
        XCTAssertNil(try ShippingDocument.read(base: base, product: different))
        try "## 人工更新\n测试".write(to: package.markdown, atomically: true, encoding: .utf8)
        let changed = try XCTUnwrap(ShippingDocument.read(base: base, product: product))
        XCTAssertTrue(changed.modified)
        XCTAssertEqual(changed.sections.first?.title, "人工更新")
        XCTAssertEqual(try String(contentsOf: package.markdown, encoding: .utf8), changed.source)
        try FileManager.default.removeItem(at: package.markdown)
        try FileManager.default.createSymbolicLink(at: package.markdown, withDestinationURL: ShippingRecord.file(base))
        XCTAssertThrowsError(try ShippingDocument.read(base: base, product: product))
        XCTAssertNil(doc.localURL(package.markdown.lastPathComponent))
    }
}
