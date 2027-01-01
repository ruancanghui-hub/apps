import XCTest

@testable import AppShelf

final class FeedbackRouteTests: XCTestCase {
    func testDashboardOpensProtectedAppShelfPageWithoutCredentials() {
        XCTAssertEqual(GrowthAPI.feedbackDashboard.absoluteString, "https://h5.aigrowpark.com/admin/appshelf")
    }

    func testSyncThroughNextReleaseRetainsBothLanguageSourcesOnRefresh() throws {
        var item = PromoResource(product: Product(name: "Demo", platform: "iOS"))
        let rows = ["zh", "en"].map {
            GrowthAPI.Feedback.Entry(id: $0, appCode: item.code, content: "Version " + $0,
                                     createdAt: "2027-01-01", problemType: "suggestion", language: $0)
        }
        let reply = GrowthAPI.Feedback(list: rows, unassigned: 0)
        XCTAssertEqual(try item.syncWebFeedback(reply), 2)
        try item.tickets[0].advance(to: .planned)
        item.tickets[0].version = "2.1.1"
        try item.linkFeedback("h5:en", to: "h5:zh")
        try item.queueImprovement("h5:zh")
        XCTAssertEqual(try item.syncWebFeedback(reply), 0)
        XCTAssertEqual(item.originals(for: item.tickets[0]).compactMap(\.language), ["zh", "en"])
        XCTAssertEqual(item.activeImprovementCount, 1)
        XCTAssertEqual(item[.ios].plan?.version, "2.1.1")
        let stamp = item.feedbackSyncedAt
        XCTAssertThrowsError(try item.syncWebFeedback(.init(list: [], unassigned: nil)))
        XCTAssertEqual(item.feedbackSyncedAt, stamp)
    }
}
