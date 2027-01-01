import Observation
import SwiftUI
import XCTest

@testable import AppShelf

final class StoreDashboardTests: XCTestCase {
    @MainActor private func fixture() -> StoreDashboard {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return StoreDashboard(
            store: LibraryStore(folder: folder), studio: PromoStudio(directory: folder), filter: .constant(.all))
    }

    @MainActor func testMatchingProgressDoesNotRecomputeDashboard() async throws {
        let dashboard = fixture()
        let model = dashboard.studio.main
        model.matching.running = true
        @MainActor final class Change { var observed = false }
        let change = Change()
        withObservationTracking {
            _ = dashboard.body
        } onChange: {
            MainActor.assumeIsolated { change.observed = true }
        }
        model.matching.done += 1
        XCTAssertFalse(change.observed)
        model.book.add(Product(name: "新应用", platform: "iOS"))
        XCTAssertTrue(change.observed)
    }

    @MainActor func testFiltersPreserveLibraryOrderAndRespectCurrentIdentityAndEligibility() async throws {
        let dashboard = fixture()
        let products = (1...6).map { i in
            Product(name: "卡片 \(i)", platform: "iOS / Android", bundleID: "test.app\(i)")
        }
        var book = PromoNotebook()
        for (i, app) in products.enumerated().reversed() {
            let match = AppleSnapshot(
                bundleId: app.bundleID, trackId: 120_000 + i, trackName: app.name, version: "1.0", kind: "software",
                userRatingCount: nil, averageUserRating: nil, sellerName: nil, trackContentRating: nil,
                currentVersionReleaseDate: nil)
            book.register([StoreCheck(market: "cn", bundleID: app.bundleID, match: match)], product: app)
            let index = book.draft.resources.count - 1
            book.draft.resources[index][.ios].nextRelease = ReleasePlan(phase: i == 0 ? .deferred : .preparing)
            book.draft.resources[index].tickets = [
                GrowthTicket(source: "test", message: "反馈", date: "", stage: i == 0 ? .inbox : .working)
            ]
        }
        var current = products
        current[2].bundleID = "test.changed"
        current[3].archived = true
        current[4].platform = "macOS"
        current.append(Product(name: "新卡片", platform: "iOS"))
        XCTAssertEqual(ShelfStoreFilter.all.select(current, in: book), current)
        XCTAssertEqual(ShelfStoreFilter.live.select(current, in: book), [current[0], current[1], current[5]])
        XCTAssertEqual(ShelfStoreFilter.inbox.select(current, in: book), [current[0]])
        for filter in [ShelfStoreFilter.improvements, .queue] {
            XCTAssertEqual(filter.select(current, in: book), [current[1], current[2], current[5]])
        }
        dashboard.studio.main.book = book
        let summary = dashboard.summary(current, showTodos: true)
        XCTAssertEqual(summary.live, 3)
        XCTAssertEqual(summary.todos.map(\.id), [current[2].id, current[0].id, current[1].id, current[5].id])
        XCTAssertEqual(summary.todos.first?.title, "复核商店链接")
        let collapsed = dashboard.summary(current, showTodos: false)
        XCTAssertEqual(collapsed.live, summary.live)
        XCTAssertTrue(collapsed.todos.isEmpty)
    }

    @MainActor func testFeedbackPriorityAndCountsRecomputeAfterEditing() async throws {
        let dashboard = fixture()
        let app = Product(name: "手记", platform: "iOS")
        let model = dashboard.studio.main
        model.book.add(app)
        func top(_ rows: [GrowthTicket]) -> String? {
            model.book.draft.resources[0].tickets = rows
            return dashboard.summary([app], showTodos: true).todos.first?.title
        }
        let low = GrowthTicket(source: "test", message: "低分", date: "", stars: 2)
        let pending = GrowthTicket(source: "test", message: "待评估", date: "")
        let due = GrowthTicket(source: "test", message: "待复查", date: "", stage: .shipped)
        let active = GrowthTicket(source: "test", message: "改进", date: "", stage: .testing)
        let closed = GrowthTicket(source: "test", message: "搁置", date: "", stage: .closed, stars: 1)
        XCTAssertEqual(top([active, pending, due, closed, low]), "1 条低分评论")
        XCTAssertEqual(top([active, pending, due, closed]), "复查 1 项改进")
        XCTAssertEqual(top([active, pending, closed]), "评估 1 条反馈")
        XCTAssertEqual(top([active, closed]), "跟进 1 项改进")
        XCTAssertNil(top([closed]))
    }
}
