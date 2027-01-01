import XCTest

@testable import AppShelf

final class GrowthInboxTests: XCTestCase {
    private func resource(market: String = "cn") -> PromoResource {
        var item = PromoResource(product: Product(name: "Test"), reservedCode: "sample")
        item[.ios].stage = .live
        item[.ios].market = market
        item[.ios].storeURL = "https://apps.apple.com/\(market)/app/id123456789"
        item[.ios].releaseVersion = "1.0"
        return item
    }

    private func comment(_ id: Int, stars: Int = 4) -> GrowthTicket {
        GrowthTicket(
            id: "apple:\(id)", source: "App Store · \(stars) 星",
            message: "Original review \(id)", date: "2026-12-19", stars: stars)
    }

    func testRecentPageStatsExcludeManualAndPreserveHistory() throws {
        var app = resource()
        let dest = try XCTUnwrap(app[.ios].destination(.ios))
        app.tickets = [
            GrowthTicket(
                source: "App Store · 补录", message: "Private app feedback",
                date: "2026-12-18", stars: 5)
        ]
        let rows = (1...11).map { comment($0, stars: $0 < 10 ? 4 : 2) }
        XCTAssertEqual(app.mergeReviews(rows + [rows[0]], for: dest), 11)
        XCTAssertEqual(app.recentReviews?.positive, 9)
        XCTAssertEqual(app.recentReviews?.total, 11)
        XCTAssertEqual(app.lowRatingCount, 2)
        XCTAssertEqual(app.pendingFeedbackCount, 12)
        XCTAssertEqual(app.mergeReviews([comment(1), comment(10, stars: 5)], for: dest), 0)
        XCTAssertEqual(app.recentReviews?.positive, 2)
        XCTAssertEqual(app.recentReviews?.total, 2)
        XCTAssertEqual(app.lowRatingCount, 1)
        XCTAssertEqual(app.mergeReviews([], for: dest), 0)
        XCTAssertEqual(app.recentReviews?.total, 0)
        XCTAssertEqual(app.tickets.count, 12)
    }

    func testChangingStorefrontIsolatesSampleAndLateResponses() throws {
        var app = resource()
        let first = try XCTUnwrap(app[.ios].destination(.ios))
        app.mergeReviews([comment(1)], for: first)
        app[.ios] = resource(market: "us")[.ios]
        XCTAssertNil(app.recentReviews)
        let second = try XCTUnwrap(app[.ios].destination(.ios))
        XCTAssertEqual(app.mergeReviews([comment(1, stars: 2)], for: second), 1)
        XCTAssertEqual(app.mergeReviews([comment(3)], for: first), 0)
        XCTAssertEqual(app.recentReviews?.market, "us")
        XCTAssertEqual(app.recentReviews?.positive, 0)
        XCTAssertEqual(app.tickets.count, 2)
        XCTAssertEqual(app.tickets.last?.stars, 4)
        app[.ios].storeURL = "https://apps.apple.com/us/app/id987654321"
        XCTAssertNil(app.recentReviews)
    }

    func testThreeSourcesOneTaskResyncAndUnlink() throws {
        var app = resource()
        let dest = try XCTUnwrap(app[.ios].destination(.ios))
        app.mergeReviews([comment(1), comment(2)], for: dest)
        app.merge([GrowthTicket(id: "h5:1", source: "H5", message: "Same issue", date: "2026-12-18", language: "en")])
        try app.tickets[0].advance(to: .planned)
        try app.tickets[0].advance(to: .working)
        app.tickets[0].action = "Preserve state on relaunch"
        try app.linkFeedback("apple:1", to: "h5:1")
        try app.linkFeedback("apple:2", to: "h5:1")
        XCTAssertEqual(app.activeImprovementCount, 1)
        XCTAssertEqual(app.pendingFeedbackCount, 0)
        XCTAssertEqual(app.originals(for: app.tickets[0]).count, 3)
        XCTAssertThrowsError(try app.linkFeedback("apple:1", to: "nonexistent"))
        XCTAssertThrowsError(try app.linkFeedback("h5:1", to: "h5:1"))
        var edit = comment(1, stars: 5)
        edit.message = "Updated review"
        XCTAssertEqual(app.mergeReviews([edit], for: dest), 0)
        XCTAssertEqual(app.tickets[1].parentID, "h5:1")
        XCTAssertEqual(app.tickets[1].message, "Updated review")
        XCTAssertEqual(app.tickets[0].action, "Preserve state on relaunch")
        app.unlinkFeedback("apple:1")
        XCTAssertEqual(app.pendingFeedbackCount, 1)
        XCTAssertEqual(app.originals(for: app.tickets[0]).count, 2)
        XCTAssertEqual(app.tickets[0].stage, .working)
        let bytes = try JSONEncoder().encode(app)
        XCTAssertEqual(try JSONDecoder().decode(PromoResource.self, from: bytes), app)
    }

    func testReleaseGateDeferralReviewAndReopen() throws {
        var task = comment(1)
        let app = resource()
        let start = Date(timeIntervalSince1970: 1_750_000_000)
        XCTAssertThrowsError(try task.advance(to: .verified))
        try task.advance(to: .planned)
        try task.advance(to: .working)
        task.summary = "Sort order does not persist"
        task.version = "1.4.0"
        XCTAssertThrowsError(try task.advance(to: .testing))
        task.acceptance = "The order survives restart."
        try task.advance(to: .testing)
        XCTAssertThrowsError(try task.confirmRelease(app[.ios], version: "1.0"))
        try task.advance(to: .working)
        try task.advance(to: .testing)
        try task.advance(to: .verified)
        var listing = app[.ios]
        listing.stage = .removed
        XCTAssertThrowsError(try task.confirmRelease(listing, version: "1.0"))
        listing.stage = .live
        listing.releaseVersion = "1.4.1"
        XCTAssertThrowsError(try task.confirmRelease(listing, version: "1.4.0"))
        try task.confirmRelease(listing, version: "1.4.1", now: start)
        XCTAssertEqual(task.releases?.last?.target, "1.4.0")
        XCTAssertEqual(task.releases?.last?.version, "1.4.1")
        XCTAssertEqual(task.stage, .shipped)
        XCTAssertFalse(task.dueForReview(at: start.addingTimeInterval(6 * 86400)))
        XCTAssertTrue(task.dueForReview(at: start.addingTimeInterval(8 * 86400)))
        XCTAssertThrowsError(try task.recordReview("", reopen: false))
        try task.recordReview("Recurs after upgrade", reopen: true)
        XCTAssertEqual(task.stage, .working)
        XCTAssertEqual(task.releases?.last?.result, "Recurs after upgrade")
        XCTAssertEqual(task.version, "")
        XCTAssertFalse(task.handoff.contains("Original review"))
        XCTAssertTrue(task.handoff.contains("Sort order does not persist"))
        XCTAssertTrue(task.handoff.contains("The order survives restart."))
    }

    @MainActor func testBilingualFeedbackPlansOneNextReleaseBeforeWorkAndSurvivesReload() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let model = PromoWorkspace(folder: folder)
        await model.load()
        XCTAssertTrue(model.ready, model.error)
        let product = Product(name: "LessDo", platform: "iOS", bundleID: "com.example.lessdo")
        var item = PromoResource(product: product, reservedCode: "lessdo")
        item[.ios] = resource(market: "us")[.ios]
        item[.ios].releaseVersion = "2.1.0"
        let url = item[.ios].publicLink
        let response = try JSONDecoder().decode(
            GrowthAPI.Feedback.self,
            from: Data(
                """
                {"list":[
                  {"id":"cn","appCode":"lessdo","content":"重启后请保留排序","problemType":"suggestion","language":"zh","createdAt":"2027-01-01"},
                  {"id":"us","appCode":"lessdo","content":"Keep sorting on relaunch","problemType":"suggestion","language":"en","createdAt":"2027-01-01"}
                ],"unassigned":0}
                """.utf8))
        try response.validate(for: item.code)
        let rows = response.tickets(for: item.code)
        XCTAssertEqual(item.merge(rows), 2)
        try item.tickets[0].advance(to: .planned)
        try item.linkFeedback("h5:us", to: "h5:cn")
        item.tickets[0].summary = "保留排序"
        item.tickets[0].version = " 2.1.1 "
        try item.queueImprovement("h5:cn")
        XCTAssertThrowsError(try item.queueImprovement("h5:us"))
        let listing = item[.ios]
        XCTAssertThrowsError(try item.tickets[0].confirmRelease(listing, version: "2.1.0"))
        XCTAssertEqual(item.merge(rows.reversed()), 0)
        model.book.draft.resources = [item]
        model.flush()
        let reopened = PromoWorkspace(folder: folder)
        await reopened.load()
        XCTAssertTrue(reopened.ready, reopened.error)
        XCTAssertEqual(reopened.book.queued([product]).map(\.id), [product.id])
        let result = try XCTUnwrap(reopened.book.entry(product.id))
        let task = try XCTUnwrap(result.tickets.first)
        XCTAssertEqual(result.activeImprovementCount, 1)
        XCTAssertEqual(result.pendingFeedbackCount, 0)
        XCTAssertEqual(result.originals(for: task).map(\.message), rows.map(\.message))
        XCTAssertEqual(result.originals(for: task).compactMap(\.language), ["zh", "en"])
        XCTAssertEqual(task.stage, .planned)
        XCTAssertEqual(task.version, "2.1.1")
        XCTAssertNil(task.releases)
        XCTAssertEqual(result[.ios].plan, ReleasePlan(version: "2.1.1"))
        XCTAssertNil(result[.ios].released)
        XCTAssertEqual(result[.ios].releaseVersion, "2.1.0")
        XCTAssertEqual(result[.ios].publicLink, url)
    }

    func testSchedulingPreservesExistingWorkAndRejectsConflictingPlans() throws {
        var item = resource()
        item.tickets = [comment(1), comment(2)]
        for i in item.tickets.indices {
            try item.tickets[i].advance(to: .planned)
            item.tickets[i].version = "1.1"
        }
        var existing = ReleasePlan(
            phase: .preparing, build: "9", note: "Keep this note", due: .now, completed: ["审核材料"])
        item[.ios].nextRelease = existing
        try item.queueImprovement("apple:1")
        existing.version = "1.1"
        XCTAssertEqual(item[.ios].nextRelease, existing)
        try item.queueImprovement("apple:2")
        XCTAssertEqual(item[.ios].nextRelease, existing)
        item.tickets[0].version = "1.2"
        XCTAssertThrowsError(try item.queueImprovement("apple:1"))
        XCTAssertEqual(item[.ios].nextRelease, existing)
        existing.phase = .deferred
        item[.ios].nextRelease = existing
        XCTAssertThrowsError(try item.queueImprovement("apple:2"))
        XCTAssertEqual(item[.ios].nextRelease, existing)
        item[.ios].nextRelease = nil
        for badTarget in ["", "1", "1.0", "1.0.0", "0.9", "invalid"] {
            item.tickets[0].version = badTarget
            XCTAssertThrowsError(try item.queueImprovement("apple:1"))
            XCTAssertNil(item[.ios].nextRelease)
        }
    }

    func testRejectMixedAppResponsesAndKeepOnlyMinimalFields() throws {
        let row = GrowthAPI.Feedback.Entry(
            id: "a", appCode: "first", content: "EN text", createdAt: "2026-12-04",
            problemType: "abnormal", language: "en")
        let second = GrowthAPI.Feedback.Entry(
            id: "b", appCode: "first", content: "中文原文", createdAt: "2026-12-04",
            problemType: "suggestion", language: "zh")
        let wrong = GrowthAPI.Feedback.Entry(
            id: "c", appCode: "second", content: "Other", createdAt: "2026-12-04",
            problemType: "other", language: nil)
        XCTAssertThrowsError(try GrowthAPI.Feedback(list: [row, wrong], unassigned: 0).validate(for: "first"))
        XCTAssertThrowsError(try GrowthAPI.Feedback(list: [row], unassigned: nil).validate(for: "first"))
        let response = GrowthAPI.Feedback(list: [row, second], unassigned: 3)
        try response.validate(for: "first")
        let rows = response.tickets(for: "first")
        XCTAssertEqual(rows.compactMap(\.language), ["en", "zh"])
        XCTAssertEqual(rows.map(\.message), ["EN text", "中文原文"])
        XCTAssertTrue(response.tickets(for: "second").isEmpty)
    }

    func testLegacySavedTaskAndNoRawTextInHandoff() throws {
        let json = Data(
            #"{"id":"h5:1","source":"H5","message":"user@example.org","date":"2026-12-02","stage":"已发布","priority":"紧急","action":"Fix order","version":"1.2"}"#
                .utf8)
        var ticket = try JSONDecoder().decode(GrowthTicket.self, from: json)
        XCTAssertTrue(ticket.dueForReview(at: .now))
        XCTAssertFalse(ticket.handoff.contains("user@example.org"))
        try ticket.recordReview("No reports yet", reopen: false)
        XCTAssertEqual(ticket.stage, .reviewed)
        XCTAssertNil(ticket.releases?.last?.date)
        XCTAssertFalse(ticket.isActive)
        try ticket.advance(to: .working)
        XCTAssertEqual(ticket.releases?.last?.version, "1.2")
    }

    func testRSSAcceptsSingleReviewOrEmptyMetadataAndRejectsWrongScope() throws {
        let destination = try XCTUnwrap(resource(market: "us")[.ios].destination(.ios))
        let url = "https://itunes.apple.com/us/rss/customerreviews/id=123456789/sortBy=mostRecent/json"
        func parse(_ raw: String) throws -> [GrowthTicket] {
            try JSONDecoder().decode(GrowthAPI.Reviews.self, from: Data(raw.utf8)).checkedPage(for: destination)
        }
        let single =
            #"{"feed":{"id":{"label":"\#(url)"},"entry":{"id":{"label":"93"},"im:rating":{"label":"4"},"im:version":{"label":"1.5"},"content":{"label":"User review"}}}}"#
        let rows = try parse(single)
        XCTAssertEqual(rows.first?.appVersion, "1.5")
        XCTAssertEqual(rows.first?.stars, 4)
        XCTAssertEqual(rows.count, 1)
        XCTAssertThrowsError(try parse(single.replacingOccurrences(of: "/us/", with: "/cn/")))
        XCTAssertThrowsError(try parse(single.replacingOccurrences(of: "123456789", with: "987654321")))
        XCTAssertThrowsError(try parse(single.replacingOccurrences(of: "im:rating", with: "unknown-key")))
        XCTAssertThrowsError(try parse(#"{"feed":{}}"#))
        XCTAssertThrowsError(try parse(#"{"feed":{"entry":{}}}"#))
        XCTAssertTrue(try parse(#"{"feed":{"id":{"label":"\#(url)"}}}"#).isEmpty)
        XCTAssertTrue(try parse(#"{"feed":{"entry":[]}}"#).isEmpty)
    }

    func testOutOfOrderPageCannotReplaceNewerRecords() throws {
        var item = resource()
        let destination = try XCTUnwrap(item[.ios].destination(.ios))
        let now = Date()
        item.mergeReviews([comment(7, stars: 5)], for: destination, now: now)
        item.mergeReviews([comment(7, stars: 1)], for: destination, now: now.addingTimeInterval(-60))
        XCTAssertEqual(item.recentReviews?.positive, 1)
        XCTAssertEqual(item.tickets.first?.stars, 5)
    }

    @MainActor func testDualLanguageInboxToReleaseQueueReviewAndReopenDatabase() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let model = PromoWorkspace(folder: folder)
        await model.load()
        XCTAssertTrue(model.ready, model.error)
        let product = Product(name: "Fixture", platform: "iOS", bundleID: "com.example.fixture")
        var item = PromoResource(product: product, reservedCode: "fixture")
        item[.ios] = resource()[.ios]
        let source = try XCTUnwrap(item[.ios].destination(.ios))
        let web = try JSONDecoder().decode(
            GrowthAPI.Feedback.self,
            from: Data(
                """
                {"list":[
                  {"id":"a","appCode":"fixture","content":"切换后排序消失","problemType":"abnormal","language":"zh","version":"1.0","createdAt":"2026-12-01","contact":"never-copy@example.org"},
                  {"id":"b","appCode":"fixture","content":"Sorting resets on launch","problemType":"abnormal","language":"en","createdAt":"2026-12-02","images":["private.png"]}
                ],"unassigned":0}
                """.utf8))
        try web.validate(for: item.code)
        XCTAssertEqual(item.merge(web.tickets(for: item.code)), 2)
        XCTAssertEqual(item.tickets.first?.appVersion, "1.0")
        XCTAssertEqual(item.mergeReviews([comment(1, stars: 2)], for: source), 1)
        XCTAssertEqual(item.pendingFeedbackCount, 3)
        XCTAssertEqual(item.lowRatingCount, 1)
        try item.tickets[0].advance(to: .planned)
        try item.linkFeedback("h5:a", to: "apple:1")
        try item.linkFeedback("h5:b", to: "apple:1")
        item.tickets[0].summary = "Persist sorting"
        item.tickets[0].acceptance = "Relaunch and compare the sequence."
        item.tickets[0].version = "1.1"
        try item.tickets[0].advance(to: .working)
        try item.tickets[0].advance(to: .testing)
        try item.tickets[0].advance(to: .verified)
        try item.queueImprovement("apple:1")
        item[.ios].nextRelease?.phase = .review
        model.book.draft.resources = [item]
        XCTAssertEqual(model.book.queued([product]).map(\.id), [product.id])
        XCTAssertEqual(item[.ios].releaseVersion, "1.0")
        XCTAssertEqual(item.pendingFeedbackCount, 0)
        XCTAssertEqual(item.activeImprovementCount, 1)
        let live = try StoreCheck.parse(
            Data(
                """
                {"resultCount":1,"results":[{"kind":"software","bundleId":"com.example.fixture",
                  "trackId":123456789,"trackName":"Fixture","version":"1.1"}]}
                """.utf8), bundle: product.bundleID, market: "cn")
        model.book.register([live], product: product)
        XCTAssertTrue(model.book.queued([product]).isEmpty)
        item = try XCTUnwrap(model.book.entry(product.id))
        let actual = item[.ios]
        let published = Date.now.addingTimeInterval(-9 * 86400)
        try item.tickets[0].confirmRelease(actual, version: "1.1", now: published)
        XCTAssertEqual(item.dueReviewCount, 1)
        try item.tickets[0].recordReview("Verified on 1.1", reopen: false)
        XCTAssertEqual(item.activeImprovementCount, 0)
        XCTAssertEqual(item.merge(web.tickets(for: item.code)), 0)
        model.book.draft.resources[0] = item
        model.flush()
        let privateJSON = try String(contentsOf: model.files.data, encoding: .utf8)
        XCTAssertFalse(privateJSON.contains("never-copy@example.org"))
        XCTAssertFalse(privateJSON.contains("private.png"))
        let again = PromoWorkspace(folder: folder)
        await again.load()
        let saved = try XCTUnwrap(again.book.entry(product.id))
        XCTAssertEqual(saved.tickets.first?.stage, .reviewed)
        XCTAssertEqual(saved.tickets.first?.releases?.last?.result, "Verified on 1.1")
        XCTAssertEqual(saved.recentReviews?.positive, 0)
        XCTAssertEqual(saved.originals(for: saved.tickets[0]).count, 3)
    }
}
