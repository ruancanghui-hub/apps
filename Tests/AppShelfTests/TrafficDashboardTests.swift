import Foundation
import XCTest

@testable import AppShelf

final class TrafficDashboardTests: XCTestCase {
    private func row(
        _ date: Date, offset: Int, total: Int, from: String = "a/ios-main", to: String = "", covered: Bool? = true
    ) -> TrafficRow {
        TrafficRow(
            day: TrafficWindow.utcDay(date.addingTimeInterval(86400 * Double(offset))),
            source: from, target: to, total: total, covered: covered)
    }

    private func full(_ date: Date, before: Int = 100, after: Int = 160) -> [TrafficRow] {
        (-14 ... -1).map { offset in
            row(date, offset: offset, total: offset == -14 ? before : (offset == -7 ? after : 0))
        }
    }

    func testUTCDayAndTwoWindowsExcludeTodayAndWrongChannel() throws {
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-01-01T00:01:00Z"))
        let rows =
            full(date) + [
                row(date, offset: 0, total: 999), row(date, offset: -1, total: 888, from: "a/android-main"),
                row(date, offset: -1, total: 42, to: "b"),
                row(date, offset: -2, total: 16, from: "b/ios-main", to: "a"),
                row(date, offset: -30, total: 1000, to: "c"), row(date, offset: -12, total: 19, to: "b"),
            ]
        let stats = TrafficWindow(rows: rows, code: "a", asOf: date)
        XCTAssertEqual(stats.days.count, 30)
        XCTAssertEqual(stats.week.first?.id, "2025-12-25")
        XCTAssertEqual(stats.week.last?.id, "2025-12-31")
        XCTAssertEqual(stats.before, 100)
        XCTAssertEqual(stats.now, 160)
        XCTAssertEqual(stats.change, "+60.0%")
        XCTAssertNotNil(stats.opportunity)
        XCTAssertEqual(stats.ranking(.sent, monthly: false).map(\.value), [42])
        XCTAssertEqual(stats.ranking(.received, monthly: false).map(\.value), [16])
        XCTAssertEqual(stats.ranking(.all, monthly: true).map(\.value), [61, 16])
        XCTAssertEqual(stats.days.last?.views, 999)
    }

    func testMissingCoverageAndSmallNumbersNeverTriggerRecommendations() {
        let date = Date()
        var rows = full(date)
        rows[6].covered = nil
        func stats(_ rows: [TrafficRow]) -> TrafficWindow { TrafficWindow(rows: rows, code: "a", asOf: date) }
        XCTAssertNil(stats(rows).opportunity)
        XCTAssertNil(stats(Array(full(date).dropFirst())).change)
        XCTAssertEqual(stats(full(date, before: 0)).change, "新增访问")
        XCTAssertNil(stats(full(date, before: 0)).opportunity)
        XCTAssertNil(stats(full(date, before: 19)).opportunity)
        XCTAssertNil(stats(full(date, before: 20, after: 29)).opportunity)
        XCTAssertNil(stats(full(date, after: 129)).opportunity)
        XCTAssertNotNil(stats(full(date, after: 130)).opportunity)
    }

    @MainActor func testCacheIsEndpointScopedAndBadRefreshPreservesPreviousCounts() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let service = TrafficDashboard(folder: folder)
        let url = try XCTUnwrap(URL(string: "https://mock.invalid/v1/"))
        let rows = full(.now)
        await service.refresh(root: url) { _ in rows }
        XCTAssertTrue(service.error.isEmpty)
        XCTAssertNotNil(service.opportunity(for: "a", endpoint: url.absoluteString))
        XCTAssertNil(service.opportunity(for: "a", endpoint: "local"))
        let restored = TrafficDashboard(folder: folder)
        await restored.loadCache()
        XCTAssertNotNil(restored.opportunity(for: "a", endpoint: url.absoluteString))
        await restored.refresh(root: url) { _ in rows + rows }
        XCTAssertFalse(restored.error.isEmpty)
        XCTAssertNil(restored.opportunity(for: "a", endpoint: url.absoluteString))
        XCTAssertEqual(restored.snapshot?.rows.count, 14)
    }

    @MainActor func testTargetPinIsLocalOnlyAndStopRemainsInForce() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let studio = PromoWorkspace(folder: folder, demo: true)
        await studio.load()
        let original = studio.build.catalog
        let items = studio.book.draft.resources
        let source = items[0].key(.ios)
        let other = items[1].key(.ios)
        let target = items[3].code
        var pointer = PromoPointer(version: original.version, blockedItems: [items[3].key(.ios)])
        XCTAssertFalse(studio.book.draft.pin(target, for: source, in: original.applying(pointer)))
        XCTAssertTrue(studio.book.draft.pin(target, for: source, in: original))
        XCTAssertNil(studio.book.latest)
        XCTAssertEqual(studio.build.catalog.views[source]?.first?.items.first, target)
        XCTAssertEqual(studio.build.catalog.views[other], original.views[other])
        XCTAssertEqual(studio.build.catalog.views[items[0].key(.android)], original.views[items[0].key(.android)])
        pointer.blockedItems = []
        studio.book.address = "https://mock.invalid/v1/"
        studio.book.online = true
        var record = PromoRecord(
            endpoint: studio.book.address, action: "发布", catalog: original,
            pointer: pointer, verified: true, detail: "", differences: [])
        studio.book.releases = [record]
        var removed = items[0]
        XCTAssertNil(studio.book.promoRisk(for: removed))
        removed[.ios].stage = .removed
        XCTAssertNotNil(studio.book.promoRisk(for: removed))
        record.pointer.blockedItems = [source]
        studio.book.releases = [record]
        XCTAssertNotNil(studio.book.promoRisk(for: removed))
        record.pointer.blockedSources = [source]
        studio.book.releases = [record]
        XCTAssertNil(studio.book.promoRisk(for: removed))
        record.verified = false
        studio.book.releases = [record]
        XCTAssertNotNil(studio.book.promoRisk(for: removed))
    }
}
