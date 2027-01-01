import XCTest
@testable import AppShelf

final class ShippingDocumentSubmissionTests: XCTestCase {
    func testBilingualSectionsKeepMarkdownOrderAndShortTitles() {
        let listing = StoreListing()
        let media = """
        ## 宣传图与视频路径
        视频
        ## 上架包文件
        清单
        """
        let source = listing.submissionMarkdown(ShippingSubmission(), problems: ["补资料"]) + media
        let parsed = ShippingDocument.parse(source)
        let ordered = ShippingDocument.readingOrder(parsed)
        XCTAssertEqual(ordered.map(\.id), parsed.map(\.id))
        let titles = ordered.filter { $0.id != -1 }.map(\.navigationTitle)
        XCTAssertEqual(Array(titles.prefix(3)), ["一、英文填写", "二、中文对照", "三、提审前核对"])
        XCTAssertEqual(Array(titles.suffix(2)), ["宣传图与视频路径", "上架包文件"])
        XCTAssertEqual(ordered.filter(\.isEnglishEntry).count, 1)

        let legacy = ShippingDocument.parse(listing.markdown(problems: ["补资料"]) + media)
        let oldOrder = ShippingDocument.readingOrder(legacy)
        XCTAssertEqual(Array(oldOrder.prefix(5).map(\.title)),
                       ["应用与版本", "简体中文 · zh-Hans", "English · en-US", "宣传图与视频路径", "上架包文件"])
    }

    func testBannerVideosUseOnlyFourMainFilesAndRemainSearchable() throws {
        let results = [
            "creative/zh-Hans/creative/header.mp4", "creative/zh-Hans/creative/search.mp4",
            "creative/en/creative/header.mp4", "creative/en/creative/search.mp4",
        ]
        let excluded = [
            "creative/zh-Hans/level4-reference/header.mp4", "creative/en/level4-reference/search.mp4",
            "creative/zh-Hans/creative/header.png", "creative/en/previews/iPhone-Duo.mp4",
            "media/en-US/previews/iPad.mp4", "foreign/en/creative/search.mp4",
            "creative/en/creative/unrelated.mp4", "../creative/en/creative/header.mp4",
        ]
        let paths = excluded + results + [results[0]]
        let links = paths.map { "- 视频　[路径](\($0))" }.joined(separator: "\n")
        let section = try XCTUnwrap(ShippingDocument.parse("## 宣传图与视频路径\n### 标题与搜索结果\n" + links).first)
        let shown = section.filtered(by: "", group: nil, bannerVideosOnly: true)
        XCTAssertEqual(shown.map(\.value), results)
        XCTAssertTrue(shown.allSatisfy { $0.kind == .link })
        XCTAssertEqual(section.filtered(by: "中文", group: nil, bannerVideosOnly: true).map(\.value), Array(results.prefix(2)))
        XCTAssertEqual(section.filtered(by: "英文", group: nil, bannerVideosOnly: true).map(\.value), Array(results.suffix(2)))
        XCTAssertEqual(section.filtered(by: "header", group: nil, bannerVideosOnly: true).map(\.value), [results[0], results[2]])
        XCTAssertEqual(section.filtered(by: "", group: nil).filter { $0.kind == .link }.map(\.value), paths)
    }

    func testPartialPackagesDoNotSubstituteAlternateEncodes() throws {
        let source = """
        ## 宣传图与视频路径
        ### 英文 · H.264 Level 4 编码对照
        - 对照　[视频](creative/en/level4-reference/search.mp4)
        ## 内购与会员
        - 审核截图　[截图](iap/upgrade.png)
        """
        let sections = ShippingDocument.parse(source)
        let media = try XCTUnwrap(sections.first)
        let iap = try XCTUnwrap(sections.last)
        XCTAssertTrue(media.filtered(by: "", group: nil, bannerVideosOnly: true).isEmpty)
        XCTAssertEqual(iap.filtered(by: "", group: nil, bannerVideosOnly: true).map(\.value), ["iap/upgrade.png"])
    }
}
