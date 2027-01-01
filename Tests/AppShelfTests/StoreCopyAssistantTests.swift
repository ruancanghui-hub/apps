import XCTest

@testable import AppShelf

final class StoreCopyAssistantTests: XCTestCase {
    private var sample: StoreListing {
        let zh = StoreListing.Copy(
            name: "小纸片", subtitle: "现有副标题", promotionalText: "已有宣传", description: "已有描述", keywords: "纸片")
        let en = StoreListing.Copy(
            name: "Paper Notes", subtitle: "Save ideas", promotionalText: "Record your ideas",
            description: "Keep your papers.", keywords: "")
        return StoreListing(
            bundleID: "app.secretprivate.notes", reviewNotes: "password: internal", zh: zh, en: en,
            products: [.init(productID: "another.product", screenshotPath: "/Users/secret/image.png")])
    }

    func testOnlyPublicFactsGoIntoRequestAndOnlyBlankFieldsChange() async throws {
        let input = sample
        var calls = 0
        let output = try await StoreCopyAssistant.fill(listing: input, facts: "用颜色区分笔记") { prompt, schema in
            calls += 1
            XCTAssertTrue(prompt.contains("用颜色区分笔记"))
            XCTAssertTrue(prompt.contains("小纸片"))
            XCTAssertTrue(prompt.contains("Paper Notes"))
            for value in ["secretprivate", "internal", "/Users/", "another.product", "现有副标题", "Save ideas"] {
                XCTAssertFalse(prompt.contains(value))
            }
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: schema) as? [String: Any])
            XCTAssertEqual(object["required"] as? [String], ["en"])
            let properties = try XCTUnwrap(object["properties"] as? [String: [String: Any]])
            XCTAssertEqual(properties["en"]?["required"] as? [String], ["keywords"])
            return Data(#"{"en":{"keywords":"color,notes"}}"#.utf8)
        }
        XCTAssertEqual(calls, 1)
        var expected = input
        expected.en.keywords = "color,notes"
        XCTAssertEqual(output, expected)
        let other = try await StoreCopyAssistant.fill(listing: output, facts: "") { _, _ in
            XCTFail("No blanks, so there must be no request")
            return Data()
        }
        XCTAssertEqual(other, output)
    }

    func testUpdatedVersionUsesExistingCopyWithoutInventingChanges() async throws {
        var listing = sample
        listing.isUpdate = true
        listing.en.keywords = "notes"
        listing.zh.whatsNew = "保留原文"
        let result = try await StoreCopyAssistant.fill(listing: listing, facts: "本次新增颜色筛选") { _, _ in
            Data(#"{"en":{"whatsNew":"Filter notes by color."}}"#.utf8)
        }
        XCTAssertEqual(result.zh.whatsNew, "保留原文")
        XCTAssertEqual(result.en.whatsNew, "Filter notes by color.")
    }

    func testBlankSensitiveOrLocalInputNeverInvokesRequest() async {
        for facts in [
            "", "password: demo", "Bearer credentials", "file:///secret", "/Users/me/folder", "~/Library/test",
            "项目在 /tmp/demo.txt", "https://example.org/private", "name@example.com",
        ] {
            do {
                _ = try await StoreCopyAssistant.fill(listing: sample, facts: facts) { _, _ in
                    XCTFail("This input must stay local")
                    return Data()
                }
                XCTFail("Expected a rejection")
            } catch {}
        }
    }

    func testUnexpectedFieldsOrInvalidCopyAreRejectedAsOneResponse() async {
        for response in [
            #"{"en":{"keywords":"notes","name":"replacement"}}"#,
            #"{"en":{"keywords":"关键词"}}"#,
            #"{"en":{"keywords":"secret: leak"}}"#,
            #"{"en":{"keywords":"https://example.org"}}"#,
            #"{"en":{"keywords":"\#(String(repeating:"a",count:101))"}}"#,
            #"{"en":{"keywords":""}}"#,
        ] {
            do {
                _ = try await StoreCopyAssistant.fill(listing: sample, facts: "分类笔记") { _, _ in Data(response.utf8) }
                XCTFail("Expected a rejection")
            } catch {}
        }
    }
}
