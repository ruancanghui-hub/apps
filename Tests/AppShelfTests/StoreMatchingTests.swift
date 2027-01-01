import XCTest

@testable import AppShelf

final class StoreMatchingTests: XCTestCase {
    let app = Product(name: "First", platform: "iOS / Android", bundleID: "net.example.first")
    func record(_ market: String = "cn", version: String = "1.0", id: Int = 654_321_987, count: Int = 2) -> StoreCheck {
        StoreCheck(
            market: market, bundleID: app.bundleID,
            match: AppleSnapshot(
                bundleId: app.bundleID, trackId: id, trackName: "First", version: version, kind: "software",
                userRatingCount: count, averageUserRating: 5, sellerName: "Example", trackContentRating: "4+",
                currentVersionReleaseDate: nil))
    }
    func testLookupRequiresExactIdentityAndPhonePlatform() throws {
        let json =
            #"{"resultCount":1,"results":[{"kind":"software","trackId":123456789,"trackName":"App","bundleId":"net.example.first","version":"1.0"}]}"#
        func parse(_ s: String) throws -> StoreCheck {
            try StoreCheck.parse(Data(s.utf8), bundle: app.bundleID, market: "cn")
        }
        XCTAssertEqual(try parse(json).match?.ratingLabel, "评分未提供")
        XCTAssertThrowsError(try parse(json.replacingOccurrences(of: "net.example.first", with: "net.example.second")))
        XCTAssertThrowsError(try parse(json.replacingOccurrences(of: "software", with: "mac-software")))
        XCTAssertThrowsError(try parse(#"{"resultCount":1,"results":[]}"#))
        XCTAssertNil(try parse(#"{"resultCount":0,"results":[]}"#).match)
        XCTAssertThrowsError(try parse("<html></html>"))
    }
    func testMarketFallbackAndNoRatingAreIndependentFromZeroStars() throws {
        var book = PromoNotebook()
        let unavailable = StoreCheck(market: "cn", bundleID: app.bundleID)
        book.register([unavailable, record("us", count: 0)], product: app)
        let entry = try XCTUnwrap(book.entry(app.id))
        XCTAssertEqual(entry[.ios].publicLink?.absoluteString, "https://apps.apple.com/us/app/id654321987")
        XCTAssertEqual(entry[.ios].storefront?.ratingLabel, "暂无评分")
        XCTAssertEqual(entry[.ios].checks?.count, 2)
        XCTAssertTrue(book.queued([app]).isEmpty)
        XCTAssertFalse(entry[.ios].target)
        XCTAssertNil(entry[.ios].verifiedAt)
    }
    func testUnmatchedQueuedButNetworkFailureAndOtherPlatformsAreNot() throws {
        var book = PromoNotebook()
        let missing = StoreCheck(market: "cn", bundleID: app.bundleID)
        var mac = app
        mac.id = UUID()
        mac.platform = "macOS"
        var archived = app
        archived.id = UUID()
        archived.archived = true
        for p in [mac, archived] { book.register([missing], product: p) }
        XCTAssertTrue(book.draft.resources.isEmpty)
        book.register([StoreCheck(market: "cn", bundleID: app.bundleID, error: "offline")], product: app)
        XCTAssertTrue(book.queued([app]).isEmpty)
        book.register([missing], product: app)
        XCTAssertEqual(book.entry(app.id)?[.ios].plan?.phase, .verifying)
        XCTAssertEqual(book.queued([app, mac, archived]), [app])
        book.register([record()], product: app)
        XCTAssertTrue(book.queued([app]).isEmpty)
    }
    func testRefreshPreservesExistingLiveAndDraftAfterRejection() throws {
        var listing = PromoListing()
        XCTAssertTrue(listing.adopt(record()))
        listing.target = true
        listing.source = true
        listing.verifiedAt = .now
        listing.nextRelease = ReleasePlan(phase: .rejected, version: "1.1", note: "Update screenshot")
        let stamp = listing.verifiedAt
        listing.register([StoreCheck(market: "cn", bundleID: app.bundleID)], for: app.bundleID)
        XCTAssertTrue(listing.needsCheck)
        XCTAssertEqual(listing.releaseVersion, "1.0")
        XCTAssertEqual(listing.storefront?.ratingLabel, "5.0 · 2 个评分")
        XCTAssertEqual(listing.nextRelease?.phase, .rejected)
        XCTAssertEqual(listing.verifiedAt, stamp)
        XCTAssertTrue(listing.target && listing.source)
        listing.register([record(version: "1.1")], for: app.bundleID)
        XCTAssertEqual(listing.released?.first?.version, "1.1")
        XCTAssertNil(listing.nextRelease)
        XCTAssertEqual(listing.verifiedAt, stamp)
        XCTAssertEqual(listing.releaseVersion, "1.1")
        XCTAssertEqual(listing.status, .live)
    }
    func testConflictsDoNotOverwriteIdentityOrPublish() throws {
        var listing = PromoListing()
        XCTAssertTrue(listing.adopt(record()))
        listing.target = true
        listing.verifiedAt = .now
        XCTAssertFalse(listing.adopt(record(id: 456_789_123)))
        listing.register([record(id: 456_789_123)], for: app.bundleID)
        XCTAssertTrue(listing.needsCheck)
        XCTAssertEqual(listing.destination(.ios)?.id, "654321987")
        XCTAssertNil(listing.publicLink)
        listing.register([record()], for: app.bundleID)
        XCTAssertFalse(listing.needsCheck)
        XCTAssertFalse(listing.adopt(record("us")))
        XCTAssertEqual(listing.market, "cn")
        XCTAssertTrue(listing.target)
        XCTAssertNil(listing.publicLink(for: "net.example.other"))
        XCTAssertTrue(listing.adopt(record("us"), allowSwitch: true))
        XCTAssertFalse(listing.target)
        XCTAssertNil(listing.verifiedAt)
        listing.stage = .removed
        XCTAssertNil(listing.publicLink)
        XCTAssertFalse(listing.adopt(record("us")))
    }
    func testCampaignLinkGetsCleanCopyAndForeignCountriesAreRejected() {
        var listing = PromoListing(
            stage: .live, storeURL: "https://apps.apple.com/cn/app/sample/id123456789?pt=99&ct=src_123&mt=8")
        XCTAssertEqual(listing.publicLink?.absoluteString, "https://apps.apple.com/cn/app/id123456789")
        listing.storeURL = "https://apps.apple.com/us/app/id123456789"
        XCTAssertNil(listing.publicLink)
        listing.storeURL = "https://apps.apple.com.example.com/cn/app/id123456789"
        XCTAssertNil(listing.publicLink)
    }
    func testQueueOrderAndStableCodesSurviveReload() throws {
        var book = PromoNotebook()
        var other = app
        other.id = UUID()
        other.bundleID = "net.example.second"
        for p in [app, other] {
            book.register([StoreCheck(market: "cn", bundleID: p.bundleID)], product: p)
        }
        book.releaseOrder = [other.id, app.id]
        let restored = try JSONDecoder().decode(PromoNotebook.self, from: JSONEncoder().encode(book))
        XCTAssertEqual(restored.queued([app, other]), [other, app])
        XCTAssertEqual(restored.entry(app.id)?.code, book.entry(app.id)?.code)
        book.draft.resources[1][.ios].nextRelease?.phase = .deferred
        XCTAssertEqual(book.queued([app, other]), [app])
    }
    func testOldStudioDecodesAndReviewQueueSurvivesFirstLookup() throws {
        let data = Data(
            #"{"stage":"审核中","releaseVersion":"2.0","releaseNote":"screen","source":false,"target":false,"storeURL":"","market":"cn","age":-1,"position":"home","publisher":"","clientVersion":""}"#
                .utf8)
        var listing = try JSONDecoder().decode(PromoListing.self, from: data)
        XCTAssertTrue(listing.adopt(record()))
        XCTAssertEqual(listing.plan?.phase, .review)
        XCTAssertEqual(listing.plan?.version, "2.0")
        XCTAssertEqual(listing.releaseVersion, "1.0")
        XCTAssertEqual(listing.plan?.note, "screen")
    }
}
