import AVFoundation
import ImageIO
import UniformTypeIdentifiers
import XCTest

@testable import AppShelf

final class StoreMediaTests: XCTestCase {
    private var directory: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        directory = fm.temporaryDirectory.resolvingSymlinksInPath().appending(path: UUID().uuidString)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws { if let directory { try? fm.removeItem(at: directory) } }

    private func image(_ path: String, _ width: Int = 390, _ height: Int = 844, alpha: Bool = false) throws -> URL {
        let dest = directory.appending(path: path)
        try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        let ctx = try XCTUnwrap(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: 0, space: SocialArtwork.colorSpace,
                bitmapInfo: (alpha ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue))
        ctx.setFillColor(CGColor(red: 0.1, green: 0.8, blue: 0.5, alpha: alpha ? 0.4 : 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let output = try XCTUnwrap(
            CGImageDestinationCreateWithURL(dest as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(output, try XCTUnwrap(ctx.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(output))
        return dest
    }

    func testDiscoverySeparatesLocalesAndIgnoresBackupsSymlinksAndUnlabeledFiles() throws {
        let second = try image("output/app-store/iPhone_1320x2868/zh-Hans/02.png", 1320, 2868)
        let tenth = try image("output/app-store/iPhone_1320x2868/zh-Hans/10.png", 1320, 2868)
        let tablet = try image("output/app-store/iPad_2064x2752/zh-Hans/01.png", 768, 1024)
        let english = try image("ios/fastlane/screenshots/en-US/iPhone-01.png")
        let movie = directory.appending(path: "ios/fastlane/screenshots/en-US/preview.mov")
        try Data("source".utf8).write(to: movie)
        for path in [
            "output/app-store/iPhone_1206x2622/zh-Hans/02.png",
            "docs/research/screenshots/zh-Hans/01.png", "docs/screenshots/01.png", "docs/screenshots/zh-Hant/01.png",
            "docs/app-store/zh-Hans/preview/en-US/01.png", "docs/screenshots/en-US/review/01.png",
        ] { _ = try image(path) }
        try fm.createSymbolicLink(
            at: movie.deletingLastPathComponent().appending(path: "untrusted.png"), withDestinationURL: second)
        let zh = StoreMedia.discover(project: directory, locale: "zh-Hans")
        XCTAssertEqual(
            zh.screenshots.map { URL(fileURLWithPath: $0).standardizedFileURL.path },
            [second.path, tenth.path, tablet.path])
        XCTAssertTrue(zh.recording.isEmpty)
        let en = StoreMedia.discover(project: directory, locale: "en-US")
        XCTAssertEqual(en.screenshots.map { URL(fileURLWithPath: $0).standardizedFileURL.path }, [english.path])
        XCTAssertEqual(URL(fileURLWithPath: en.recording).standardizedFileURL.path, movie.path)
        XCTAssertEqual(StoreMedia.discover(project: directory, locale: "../"), .init())
    }

    func testPrepareRendersLocalizedCaptionsKeepsOrientationAndNeverReplacesExistingOutput() async throws {
        let portrait = try image("source/phone.png", 390, 844, alpha: true)
        let landscape = try image("source/pad.png", 1024, 768)
        let data = try Data(contentsOf: portrait)
        let input = StoreMedia.Input(screenshots: [portrait.path, landscape.path], captions: ["测试标题", "横屏标题"])
        let result = try await StoreMedia.prepare(input: input, locale: "zh-Hans", appName: "Test", output: directory)
        XCTAssertEqual(result.screenshots.count, 2, result.issues.joined())
        XCTAssertNil(result.preview)
        XCTAssertEqual(result.issues.count, 1)
        let first = try XCTUnwrap(result.screenshots.first)
        let last = try XCTUnwrap(result.screenshots.last)
        XCTAssertEqual(try StoreMedia.dimensions(first), CGSize(width: 1320, height: 2868))
        XCTAssertEqual(try StoreMedia.dimensions(last), CGSize(width: 2752, height: 2064))
        XCTAssertTrue(StoreMedia.isPadScreenshot(last))
        XCTAssertFalse(StoreMedia.isPadScreenshot(first))
        let existing = try Data(contentsOf: first)
        do {
            _ = try await StoreMedia.prepare(input: input, locale: "zh-Hans", appName: "Fail", output: directory)
            XCTFail("A previous export must not be overwritten")
        } catch {}
        XCTAssertEqual(try Data(contentsOf: first), existing)
        XCTAssertEqual(try Data(contentsOf: portrait), data)
    }

    func testReviewScreenshotRejectsAlphaSquareAndDisguisedImage() throws {
        let valid = try image("good.png", 1290, 2796)
        try StoreMedia.validateReviewScreenshot(valid)
        XCTAssertThrowsError(try StoreMedia.validateReviewScreenshot(image("alpha.png", 1206, 2622, alpha: true)))
        XCTAssertThrowsError(try StoreMedia.validateReviewScreenshot(image("product.png", 1024, 1024)))
        let wrong = directory.appending(path: "wrong.jpg")
        try fm.copyItem(at: valid, to: wrong)
        XCTAssertThrowsError(try StoreMedia.validateReviewScreenshot(wrong))
    }

    func testMissingAndInvalidInputNeverCreatesPublishableMedia() async throws {
        let input = StoreMedia.Input(
            screenshots: [try image("icon.png", 1024, 1024).path], recording: "/tmp/missing-\(UUID()).mov")
        let result = try await StoreMedia.prepare(input: input, locale: "en-US", appName: "Sample", output: directory)
        XCTAssertTrue(result.screenshots.isEmpty)
        XCTAssertNil(result.preview)
        XCTAssertTrue(result.issues.count >= 2)
        XCTAssertFalse(fm.fileExists(atPath: directory.appending(path: "media/en-US").path))
        do {
            _ = try await StoreMedia.prepare(input: input, locale: "../../bad", appName: "Sample", output: directory)
            XCTFail()
        } catch {}
        let destination = directory.appending(path: "out")
        try fm.createSymbolicLink(at: destination, withDestinationURL: directory)
        do {
            _ = try await StoreMedia.prepare(input: input, locale: "zh-Hans", appName: "Sample", output: destination)
            XCTFail()
        } catch {}
    }

    func testRecordingReencodedWithRealFramesAndCheckedAgain() async throws {
        let clip = directory.appending(path: "input.mp4")
        let size = CGSize(width: 360, height: 780)
        try await CampaignRenderer.writeVideo(to: clip, size: size, fps: 6, frames: 90) { buffer, index in
            CVPixelBufferLockBaseAddress(buffer, [])
            defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
            memset(CVPixelBufferGetBaseAddress(buffer), Int32(index + 75), CVPixelBufferGetBytesPerRow(buffer) * 780)
        }
        let input = StoreMedia.Input(screenshots: [try image("phone.png").path], recording: clip.path)
        let result = try await StoreMedia.prepare(input: input, locale: "en-US", appName: "Test", output: directory)
        XCTAssertEqual(result.issues, [])
        let movie = try XCTUnwrap(result.preview)
        try await StoreMedia.validatePreview(movie)
        let asset = AVURLAsset(url: movie)
        let duration = try await asset.load(.duration)
        XCTAssertEqual(duration.seconds, 15, accuracy: 0.001)
        let generator = AVAssetImageGenerator(asset: asset)
        let begin = try await generator.image(at: .zero).image
        let end = try await generator.image(at: CMTime(value: 14, timescale: 1)).image
        XCTAssertEqual(begin.width, 886)
        XCTAssertEqual(end.height, 1920)
        let first = try XCTUnwrap(begin.dataProvider?.data)
        let second = try XCTUnwrap(end.dataProvider?.data)
        XCTAssertNotEqual(
            CFDataGetBytePtr(first)[CFDataGetLength(first) / 2 + 256],
            CFDataGetBytePtr(second)[CFDataGetLength(second) / 2 + 256])
        do {
            try await StoreMedia.validatePreview(clip)
            XCTFail()
        } catch {}
    }
}

extension StoreMediaTests {
    private func creativeDraft() throws -> ShippingDraft {
        var draft = ShippingDraft(workspaceID: UUID(), path: directory.path, identity: "example", listing: .init(), pages: .init())
        draft.listing.bundleID = "com.example.studio"
        draft.listing.zh.name = "画廊"
        draft.listing.en.name = "Gallery"
        draft.listing.zh.subtitle = "收藏照片"
        draft.listing.en.subtitle = "Save photos"
        draft.pad = true
        for index in 1...4 {
            for (kind, w, h) in [("tablet", 480, 640), ("phone", 390, 844)] {
                draft.chinese.screenshots.append(try image("来源/中文 \(kind) \(index).png", w, h).path)
                draft.english.screenshots.append(try image("source/en \(kind) \(index).png", w, h).path)
                draft.chinese.captions.append("作品 \(kind) \(index)")
                draft.english.captions.append("Photo \(kind) \(index)")
            }
        }
        return draft
    }

    func testCreativeLocalizesBothDevicesAndPreservesHandEditedProject() async throws {
        var draft = try creativeDraft()
        let project = StoreCreativeProject(base: directory.appending(path: "独立项目"))
        let status = try await project.prepare(draft)
        XCTAssertEqual(status.screens, 16)
        XCTAssertEqual(status.movies, 0)
        XCTAssertTrue(status.problems.isEmpty)
        var plan = try project.readBrief(draft.listing.bundleID)
        XCTAssertEqual(plan.product, draft.listing.bundleID)
        XCTAssertEqual(plan.theme, "product")
        XCTAssertTrue(plan.art.isEmpty)
        XCTAssertEqual(plan.locales["zh-Hans"]?.titles.first, "作品 phone 1")
        XCTAssertEqual(plan.locales["en"]?.captions.last, "Photo phone 4")
        XCTAssertEqual(plan.locales["en"]?.details.first, "Save photos")
        XCTAssertEqual(plan.locales["zh-Hans"]?.pad.last, "screens/pad-zh-4.png")
        XCTAssertEqual(plan.locales["en"]?.phone.last, "screens/phone-en-4.png")
        let target = project.production.appending(path: "screens/phone-zh-1.png")
        XCTAssertEqual(try StoreMedia.dimensions(target), CGSize(width: 390, height: 844))
        let customPath = "screens/special name.png"
        let custom = project.production.appending(path: customPath)
        try fm.moveItem(at: target, to: custom)
        plan.theme = "rift"
        plan.locales["zh-Hans"]?.phone[0] = customPath
        plan.locales["zh-Hans"]?.captions.append("自定义片尾")
        let saved = try JSONEncoder().encode(plan)
        try saved.write(to: project.brief)
        let bytes = try Data(contentsOf: custom)
        draft.chinese = .init()
        let refresh = try await project.prepare(draft)
        XCTAssertTrue(refresh.problems.isEmpty)
        XCTAssertEqual(try Data(contentsOf: project.brief), saved)
        XCTAssertEqual(try Data(contentsOf: custom), bytes)
        XCTAssertFalse(fm.fileExists(atPath: target.path))
        XCTAssertThrowsError(try project.readBrief("com.example.other"))
    }

    func testCreativeNamesMissingDeviceAndLanguageThenOnlyFillsGaps() async throws {
        var draft = try creativeDraft()
        draft.pad = false
        let complete = draft
        draft.english.screenshots.removeLast()
        draft.english.screenshots.append(try image("source/horizontal.png", 844, 390).path)
        let project = StoreCreativeProject(base: directory)
        let status = try await project.prepare(draft)
        XCTAssertEqual(status.screens, 7)
        XCTAssertEqual(status.problems.count, 1)
        XCTAssertTrue(status.problems[0].contains("英文 iPhone 第 4 张"))
        XCTAssertTrue(status.notes.contains { $0.contains("横屏") })
        XCTAssertEqual(try project.readBrief(draft.listing.bundleID).locales["en"]?.pad, [])
        let blank = project.production.appending(path: "screens/phone-en-4.png")
        XCTAssertFalse(fm.fileExists(atPath: blank.path))
        let refreshed = try await project.prepare(complete)
        XCTAssertEqual(refreshed.screens, 8)
        XCTAssertTrue(refreshed.problems.isEmpty)
        XCTAssertTrue(fm.fileExists(atPath: blank.path))
    }

    func testCreativeRejectsUnsafePathsMissingArtworkAndSymlinkedTargets() async throws {
        let draft = try creativeDraft()
        let project = StoreCreativeProject(base: directory)
        for file in ["/tmp/other.png", "screens/../other.png", "screens/other/../../other", "art//input.png"] {
            XCTAssertThrowsError(try project.checkedFile(file))
        }
        _ = try await project.prepare(draft)
        var plan = try project.readBrief(draft.listing.bundleID)
        plan.art = ["art/not-present.png"]
        try JSONEncoder().encode(plan).write(to: project.brief)
        XCTAssertThrowsError(try project.readBrief(draft.listing.bundleID))
        plan.art = []
        plan.locales["en"]?.pad.append("screens/extra.png")
        try JSONEncoder().encode(plan).write(to: project.brief)
        XCTAssertThrowsError(try project.readBrief(draft.listing.bundleID))
        let linked = project.production.appending(path: "screens/unsafe.png")
        try fm.createSymbolicLink(at: linked, withDestinationURL: project.brief)
        XCTAssertThrowsError(try project.checkedFile("screens/unsafe.png"))
        let nested = StoreCreativeProject(base: directory.appending(path: "nested"))
        try fm.createDirectory(at: nested.base, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: nested.root, withDestinationURL: directory)
        XCTAssertThrowsError(try nested.createDirectories())
    }

    func testCreativeCopiesRealRecordingToItsLocaleAndCorrectDeviceOnly() async throws {
        var draft = try creativeDraft()
        let input = directory.appending(path: "clip 1.mp4")
        try await CampaignRenderer.writeVideo(to: input, size: CGSize(width: 360, height: 780), fps: 6, frames: 90) { buffer, _ in
            CVPixelBufferLockBaseAddress(buffer, [])
            defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
            memset(CVPixelBufferGetBaseAddress(buffer), 66, CVPixelBufferGetBytesPerRow(buffer) * 780)
        }
        draft.english.recording = input.path
        let project = StoreCreativeProject(base: directory)
        let status = try await project.prepare(draft)
        XCTAssertEqual(status.movies, 1)
        XCTAssertTrue(status.problems.isEmpty)
        let files = try fm.contentsOfDirectory(atPath: project.production.appending(path: "footage").path)
        XCTAssertEqual(files, ["phone-en.mp4"])
        XCTAssertEqual(try Data(contentsOf: project.production.appending(path: "footage/phone-en.mp4")), try Data(contentsOf: input))
    }

    func testCreativeFindsLatestExecutableInFNMWithoutLoginShell() throws {
        for version in ["v8.1.0", "v22.1.0"] {
            let file = directory.appending(path: ".local/share/fnm/node-versions/\(version)/installation/bin/node")
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: file)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        }
        let node = try XCTUnwrap(StoreCreativeProject.node(home: directory))
        XCTAssertTrue(node.path.hasSuffix("/v22.1.0/installation/bin/node"))
    }
}
