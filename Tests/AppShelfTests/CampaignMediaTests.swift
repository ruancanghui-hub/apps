import XCTest

@testable import AppShelf

final class CampaignMediaTests: XCTestCase {
    private let brief = SocialBrief(name: "小记", summary: "用一页写下今天", highlights: [], audience: "", link: "")

    func testLocalTextClassificationDoesNotRevealRecognizedStrings() {
        let local = CampaignSubject.flags(["隐私政策", "林小明", "private@email.test", "专注计时 24:57"])
        XCTAssertTrue(local.nonLatin)
        XCTAssertTrue(local.wholeImage)
        XCTAssertTrue(local.label.contains("设置页"))
        XCTAssertTrue(local.label.contains("计时器"))
        XCTAssertFalse(local.label.contains("小明"))
        XCTAssertFalse(local.label.contains("private"))
        XCTAssertFalse(local.label.contains("24:57"))
        let english = CampaignSubject.flags(["Happy Birthday", "Ravi"])
        XCTAssertFalse(english.nonLatin)
        XCTAssertTrue(english.wholeImage)
        XCTAssertTrue(english.label.contains("生日"))
        XCTAssertFalse(english.label.contains("Ravi"))
        XCTAssertFalse(CampaignSubject.flags([]).wholeImage)
    }

    func testLocalizedSelectionNeverIncludesUnpairedScreensAndKeepsPhotoOrder() {
        let first = UUID()
        let second = UUID()
        let localized = UUID()
        let art = UUID()
        let other = UUID()
        var draft = SocialDraft(brief: brief, images: [first, second], media: CampaignMedia(art: [art]))
        for platform in SocialPlatform.allCases where platform.isEnglish {
            XCTAssertEqual(draft.assets(for: platform).map(\.id), [art, first, second])
        }
        draft.media?.englishArt = [other]
        for platform in SocialPlatform.allCases where platform.isEnglish {
            XCTAssertEqual(draft.assets(for: platform).map(\.id), [other])
        }
        draft.englishImages = [second: localized]
        for platform in SocialPlatform.allCases {
            let ids = platform.isEnglish ? [other, localized] : [art, first, second]
            XCTAssertEqual(draft.assets(for: platform).map(\.id), ids)
            XCTAssertEqual(
                draft.assets(for: platform).map(\.artwork), platform.isEnglish ? [true, false] : [true, false, false])
        }
        draft.images.reverse()
        for platform in SocialPlatform.allCases where platform.isEnglish {
            XCTAssertEqual(draft.assets(for: platform).map(\.id), [other, localized])
        }
    }

    func testSavedSelectionAndMusicSurviveScanAndRemainIsolatedByProduct() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = SocialFiles(base: directory, productID: UUID())
        let other = SocialFiles(base: directory, productID: UUID())
        let media = CampaignMedia(art: [UUID()], englishArt: [UUID()], recording: UUID(), music: false)
        let initial = SocialDraft(brief: brief, images: [UUID()], media: media)
        var result = CampaignDiscovery.Result()
        result.summary = "来自另一个来源"
        result.highlights = ["写一行日记"]
        let updated = try await first.suggestedDraft(initial, result: result)
        try first.save(updated)
        XCTAssertEqual(updated.brief.summary, brief.summary)
        XCTAssertEqual(updated.brief.highlights, result.highlights)
        XCTAssertEqual(updated.media?.art, media.art)
        XCTAssertEqual(updated.media?.englishArt, media.englishArt)
        XCTAssertEqual(updated.media?.recording, media.recording)
        XCTAssertEqual(updated.media?.music, false)
        XCTAssertEqual(updated.media?.scanned, true)
        XCTAssertEqual(updated.images, initial.images)
        XCTAssertEqual(try first.load(), updated)
        XCTAssertNil(try other.load())
    }

    func testSlowScanDoesNotHoldTheStudioOpenOrOverrideLaterSuggestions() async throws {
        let delayed = await CampaignScan.read(within: .milliseconds(20)) {
            try? await Task.sleep(for: .seconds(10))
            return "stale"
        }
        XCTAssertNil(delayed)
        let newer = await CampaignScan.read { "new" }
        XCTAssertEqual(newer, "new")
    }

    func testCampaignResourceBundleIncludesAllThreeTracks() throws {
        let tracks = Set(CampaignStyle.allCases.map { CampaignResources.music(for: $0) })
        XCTAssertEqual(tracks.count, 3)
        for track in tracks {
            XCTAssertGreaterThan(try Data(contentsOf: track).count, 1024)
        }
    }
}
