import AVFoundation
import XCTest

@testable import AppShelf

final class ShippingCreativeTests: XCTestCase {
    private var base: URL!
    private let files = FileManager.default
    private var draft: ShippingDraft!

    override func setUpWithError() throws {
        base = files.temporaryDirectory.resolvingSymlinksInPath().appending(path: UUID().uuidString)
        try files.createDirectory(at: base, withIntermediateDirectories: false)
        draft = ShippingDraft(workspaceID: UUID(), path: base.path, identity: "test", listing: .init(), pages: .init())
        draft.listing.bundleID = "com.test.notebook"
        draft.listing.zh.name = "手记"
        draft.listing.zh.subtitle = "记下今天"
        draft.listing.en.name = "Notebook"
        draft.listing.en.subtitle = "Remember today"
    }

    override func tearDownWithError() throws { if let base { try files.removeItem(at: base) } }

    func testTwoPromptSetsAndTimelineExistWithoutAnySourceFiles() async throws {
        let package = base.appending(path: "package")
        draft.facts = "Internal approval notes"
        draft.english.captions = ["/Users/private/notes.txt"]
        let problems = try await ShippingCreative.prepare(draft: draft, base: base, output: package)
        XCTAssertTrue(problems.contains { $0.contains("录屏") })
        XCTAssertFalse(problems.contains { $0.contains("iPad") })
        let root = package.appending(path: "creative")
        for (language, phrase) in [("zh-Hans", "记下今天"), ("en", "Remember today")] {
            let prompt = try String(contentsOf: root.appending(path: "prompts-\(language).md"), encoding: .utf8)
            for required in [phrase, "image2", "8K", "1206 × 2622", "2064 × 2752", "886 × 1920", "3840 × 1646", "1920 × 1280", "H.264"] {
                XCTAssertTrue(prompt.contains(required), required)
            }
            XCTAssertFalse(prompt.contains("/Users"))
            XCTAssertFalse(prompt.contains("Internal approval notes"))
        }
        let storyboard = try String(contentsOf: root.appending(path: "storyboards.md"), encoding: .utf8)
        for phrase in ["App Preview", "5 s", "Product Page Header", "Search Results", "记下今天", "Remember today"] {
            XCTAssertTrue(storyboard.contains(phrase))
        }
        XCTAssertFalse(files.fileExists(atPath: package.appending(path: "media").path))
        XCTAssertFalse(files.fileExists(atPath: StoreCreativeProject(base: base).brief.path))
    }

    func testScopedDiscoveryMatchesDualDeviceRecordingsAndRejectsAmbiguousInput() throws {
        let dir = base.appending(path: "ios/fastlane/screenshots/en-US")
        try files.createDirectory(at: dir, withIntermediateDirectories: true)
        for name in ["iPhone.mov", "iPad.mp4", "review-iPad.mov"] {
            try Data("sample".utf8).write(to: dir.appending(path: name))
        }
        let input = StoreMedia.discover(project: base, locale: "en-US")
        XCTAssertEqual(input.recordings.map { URL(fileURLWithPath: $0).lastPathComponent }, ["iPhone.mov", "iPad.mp4"])
        XCTAssertTrue(StoreMedia.discover(project: base, locale: "zh-Hans").recordings.isEmpty)
        try Data("extra".utf8).write(to: dir.appending(path: "second-iPhone.mov"))
        XCTAssertTrue(StoreMedia.discover(project: base, locale: "en-US").recordings.isEmpty)
        let legacy = try JSONDecoder().decode(StoreMedia.Input.self, from: Data(#"{"screenshots":[],"recording":"clip.mov","captions":[]}"#.utf8))
        XCTAssertEqual(legacy.recordings, ["clip.mov"])
    }

    func testVideoOnlyProducesFourRealDeviceFramesWithoutBorrowingAnotherLanguage() async throws {
        let movie = base.appending(path: "phone-en.mp4")
        try await CampaignRenderer.writeVideo(to: movie, size: CGSize(width: 360, height: 780), fps: 6, frames: 90) { buffer, index in
            CVPixelBufferLockBaseAddress(buffer, [])
            defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
            memset(CVPixelBufferGetBaseAddress(buffer), Int32(index + 80), CVPixelBufferGetBytesPerRow(buffer) * 780)
        }
        draft.english.recording = movie.path
        let project = StoreCreativeProject(base: base)
        let supplemented = try await project.supplement(draft)
        XCTAssertEqual(supplemented.english.screenshots.count, 4)
        XCTAssertTrue(supplemented.chinese.screenshots.isEmpty)
        let frames = try supplemented.english.screenshots.map { try ShippingManifest.digest(URL(fileURLWithPath: $0)) }
        XCTAssertEqual(Set(frames).count, 4)
        let status = try await project.prepare(supplemented)
        XCTAssertEqual(status.screens, 4)
        XCTAssertEqual(status.movies, 1)
        XCTAssertTrue(status.problems.contains { $0.contains("中文 iPhone") })
    }

    func testProjectForOtherApplicationIsNeitherImportedNorOverwritten() async throws {
        let project = StoreCreativeProject(base: base)
        let other = StoreCreativeProject.Brief(product: "com.test.wrong")
        try project.createDirectories()
        let old = try JSONEncoder().encode(other)
        try old.write(to: project.brief)
        let package = base.appending(path: "package")
        let issues = try await ShippingCreative.prepare(draft: draft, base: base, output: package)
        XCTAssertTrue(issues.contains { $0.contains("其他 Bundle ID") })
        XCTAssertEqual(try Data(contentsOf: project.brief), old)
        XCTAssertFalse(files.fileExists(atPath: package.appending(path: "media").path))
    }
}
