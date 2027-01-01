import AVFoundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import XCTest

@testable import AppShelf

@MainActor
final class ShippingRecoveryTests: XCTestCase {
    private typealias Fixture = ShippingAutomationTests.Fixture

    private func launch(_ t: Fixture) async throws {
        t.session.start(product: t.product, library: t.library, studio: t.studio, services: t.services)
        let job = try XCTUnwrap(t.session.operation)
        await job.value
        XCTAssertFalse(t.session.busy)
        XCTAssertEqual(t.session.problem, "")
    }

    private func image(_ path: String, in fixture: Fixture, width: Int = 390, height: Int = 844) throws -> URL {
        let file = URL(fileURLWithPath: fixture.product.active!.path).appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let context = try XCTUnwrap(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: SocialArtwork.colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.1, green: 0.6, blue: 0.4, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let output = try XCTUnwrap(
            CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(output, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(output))
        return file
    }

    func testOneClickFindsExportedStoreImagesAndShowsPartialResults() async throws {
        let t = try Fixture()
        defer { t.clean() }
        try await launch(t)
        let first = try XCTUnwrap(t.session.record?.package)
        let folder = "dist/Bookmarks-AppStore-ZH"
        for device in [
            "Extra/iPhone-Large-1320x2868", "Store/iPhone-1206x2622", "Store/iPad-2064x2752",
            "Store/Duo-Preview-886x1920", "Store/Artwork", "Masters-8K/iPhone-3532x7680",
        ] {
            _ = try image(
                folder + "/" + device + "/01-Launch.png", in: t, width: device.contains("iPad") ? 480 : 390,
                height: device.contains("iPad") ? 640 : 844)
        }
        _ = try image("dist/unrelated/screenshots/zh/02.png", in: t)
        _ = try image("dist/Bookmarks-AppStore-ZH/Store/iPhone-1206x2622/03-review.png", in: t)
        t.session.draft.pad = true
        try await launch(t)
        let package = try XCTUnwrap(t.session.record?.package)
        let screens = t.session.draft.chinese.screenshots
        XCTAssertEqual(screens.count, 2)
        XCTAssertTrue(screens.allSatisfy { $0.contains("iPhone") || $0.contains("iPad") })
        XCTAssertTrue(t.session.draft.english.screenshots.isEmpty)
        XCTAssertNotEqual(first.folder, package.folder)
        XCTAssertFalse(package.mediaIssues.isEmpty)
        let html = try String(contentsOf: package.overview, encoding: .utf8)
        for i in 1...2 {
            let path = "media/zh-Hans/screenshots/0\(i).png"
            XCTAssertNotNil(package.manifest.files[path])
            XCTAssertTrue(html.contains(path))
        }
        XCTAssertFalse(package.manifest.files.keys.contains { $0.hasPrefix("media/en-US/") })
        try first.validate()
        try package.validate()
    }

    func testAddingProjectImagesUpdatesAutoSelectionWithoutLosingCaptions() async throws {
        let t = try Fixture()
        defer { t.clean() }
        let first = try image("fastlane/screenshots/zh-Hans/01.png", in: t)
        try await launch(t)
        t.session.draft.chinese.captions = ["手写标题"]
        let second = try image("fastlane/screenshots/zh-Hans/02.png", in: t)
        try await launch(t)
        let selected = t.session.draft.chinese
        XCTAssertEqual(
            selected.screenshots.map { URL(fileURLWithPath: $0).lastPathComponent },
            [first.lastPathComponent, second.lastPathComponent])
        XCTAssertEqual(selected.captions.first, "手写标题")
        let custom = try image("custom/03.png", in: t)
        t.session.draft.chinese = .init(screenshots: [custom.path], captions: ["自选"])
        try await launch(t)
        XCTAssertEqual(t.session.draft.chinese.screenshots, [custom.path])
        XCTAssertEqual(t.session.draft.chinese.captions, ["自选"])
    }

    func testOpeningTheMediaFormDoesNotDiscardACompletedPackage() async throws {
        let t = try Fixture()
        defer { t.clean() }
        _ = try image("fastlane/screenshots/zh-Hans/01.png", in: t)
        try await launch(t)
        let saved = try XCTUnwrap(t.session.record)
        XCTAssertNotNil(saved.package)
        XCTAssertTrue(saved.draft.chinese.captions.isEmpty)
        _ = NSApplication.shared
        let desk = ShippingDesk(folder: t.root)
        desk.sessions[t.product.id] = t.session
        let editor = ShippingWindow(library: t.library, studio: t.studio, desk: desk, productID: t.product.id)
        let window = NSWindow(contentViewController: NSHostingController(rootView: editor))
        window.setContentSize(NSSize(width: 1090, height: 795))
        defer { window.orderOut(nil) }
        window.setFrameOrigin(CGPoint(x: -5000, y: -5000))
        window.orderBack(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertEqual(t.session.draft.chinese.captions, [])
        XCTAssertEqual(t.session.record?.package?.manifest.packageID, saved.package?.manifest.packageID)
        XCTAssertTrue(t.session.record?.progress?.done == true)
        XCTAssertEqual(
            try ShippingRecord.read(t.session.base, product: t.product)?.package?.manifest.packageID,
            saved.package?.manifest.packageID)
        t.session.draft.chinese.captions = ["新标题"]
        XCTAssertNil(t.session.record?.package)
        XCTAssertNil(try ShippingRecord.read(t.session.base, product: t.product)?.package)
    }

    func testLocalGenerationRescansAnExistingDraftAndSavesWithoutPublishing() async throws {
        let t = try Fixture()
        defer { t.clean() }
        try await launch(t)
        let before = t.library.products
        let previous = try XCTUnwrap(t.session.record?.package)
        let path = try image("fastlane/screenshots/zh-Hans/01.png", in: t)
        t.session.perform("本机生成素材") {
            try await t.session.generate(product: t.product, products: t.library.products)
        }
        let deadline = ContinuousClock.now + .seconds(15)
        while t.session.busy, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertFalse(t.session.busy)
        XCTAssertEqual(t.session.problem, "")
        let saved = try XCTUnwrap(ShippingRecord.read(t.session.base, product: t.product))
        let package = try XCTUnwrap(saved.package)
        XCTAssertNotEqual(previous.folder, package.folder)
        XCTAssertEqual(
            saved.draft.chinese.screenshots.map { URL(fileURLWithPath: $0).standardizedFileURL.path },
            [path.standardizedFileURL.path])
        XCTAssertNotNil(package.manifest.files["media/zh-Hans/screenshots/01.png"])
        XCTAssertEqual(t.library.products, before)
        try package.validate()
    }

    func testRealRecordingSurvivesMissingOtherLanguageAndIsVisibleInOverview() async throws {
        let t = try Fixture()
        defer { t.clean() }
        let movie = URL(fileURLWithPath: t.product.active!.path).appending(
            path: "fastlane/screenshots/en-US/iPhone.mp4")
        try FileManager.default.createDirectory(
            at: movie.deletingLastPathComponent(), withIntermediateDirectories: true)
        try await CampaignRenderer.writeVideo(to: movie, size: CGSize(width: 360, height: 780), fps: 6, frames: 90) {
            buffer, frame in
            CVPixelBufferLockBaseAddress(buffer, [])
            defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
            memset(CVPixelBufferGetBaseAddress(buffer), Int32(frame + 40), CVPixelBufferGetBytesPerRow(buffer) * 780)
        }
        try await launch(t)
        let package = try XCTUnwrap(t.session.record?.package)
        let clip = "media/en-US/previews/iPhone-Duo.mp4"
        XCTAssertNotNil(package.manifest.files[clip])
        XCTAssertFalse(package.manifest.files.keys.contains { $0.hasPrefix("media/zh-Hans/") })
        XCTAssertTrue(try String(contentsOf: package.overview, encoding: .utf8).contains(clip))
        try await StoreMedia.validatePreview(package.folder.appending(path: clip))
        try package.validate()
    }

    func testIconAndLocalizedCopyGiveRealPromotionalStillsWithoutFakingDeviceScreens() async throws {
        let t = try Fixture()
        defer { t.clean() }
        let icon = try image("assets/icon.png", in: t, width: 512, height: 512)
        XCTAssertTrue(t.library.update(t.product.id) { $0.iconPath = icon.path })
        try await launch(t)
        let package = try XCTUnwrap(t.session.record?.package)
        let html = try String(contentsOf: package.overview, encoding: .utf8)
        for language in ["zh-Hans", "en"] {
            for (name, size) in [
                ("header", CGSize(width: 3840, height: 1646)), ("search", CGSize(width: 1920, height: 1280)),
            ] {
                let path = "creative/\(language)/creative/\(name).png"
                XCTAssertNotNil(package.manifest.files[path])
                XCTAssertTrue(html.contains(path))
                XCTAssertEqual(try StoreMedia.dimensions(package.folder.appending(path: path)), size)
            }
        }
        XCTAssertFalse(package.mediaIssues.isEmpty)
        XCTAssertFalse(package.manifest.files.keys.contains { $0.hasPrefix("media/") || $0.hasSuffix(".mp4") })
        try package.validate()
    }
}
