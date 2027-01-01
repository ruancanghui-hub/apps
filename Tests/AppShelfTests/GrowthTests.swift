import XCTest

@testable import AppShelf

final class GrowthTests: XCTestCase {
    func testFeedbackIsolationAndPersistence() throws {
        let data = Data(
            """
            {"list":[{"id":"one","appCode":"alpha","problemType":"suggestion","content":"A","createdAt":"2026-01-01"},
                     {"id":"two","appCode":"beta","problemType":"other","content":"B","createdAt":"2026-01-02"},
                     {"id":"three","problemType":"other","content":"old","createdAt":"2026-01-03"}]}
            """.utf8)
        var item = PromoResource(product: Product(name: "Private"), reservedCode: "alpha")
        let rows = try JSONDecoder().decode(GrowthAPI.Feedback.self, from: data).tickets(for: item.code)
        XCTAssertEqual(item.feedbackLink("en"), "https://h5.aigrowpark.com/#/feedback?app=alpha&lang=en")
        XCTAssertEqual(item.merge(rows + rows), 1)
        item.tickets[0].stage = .working
        item[.ios].stage = .review
        XCTAssertEqual(item.merge(rows), 0)
        XCTAssertEqual(item.tickets.first?.stage, .working)
        XCTAssertEqual(item.tickets.first?.message, "A")
        let encoded = try JSONEncoder().encode(item)
        XCTAssertEqual(try JSONDecoder().decode(PromoResource.self, from: encoded), item)
        XCTAssertEqual(item[.android].status, .preparing)
    }

    func testAppleReviews() throws {
        let data = Data(
            """
            {"feed":{"entry":[{"id":{"label":"app"}},{"id":{"label":"123"},"im:rating":{"label":"4"},
            "content":{"label":"Feedback"},"updated":{"label":"2026-01-01T00:00:00Z"}}]}}
            """.utf8)
        let rows = try JSONDecoder().decode(GrowthAPI.Reviews.self, from: data).tickets
        XCTAssertEqual(rows.map(\.id), ["apple:123"])
        XCTAssertEqual(rows.first?.source, "App Store · 4 星")
    }
}
