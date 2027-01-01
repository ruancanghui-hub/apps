import Foundation
import ImageIO
import XCTest

@testable import AppShelf

final class CampaignDiscoveryTests: XCTestCase {
    private func directory() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("推广 测试 \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func workspace(_ directory: URL) -> Workspace {
        Workspace(path: directory.path, identity: PathTools.identity(directory.path))
    }

    private func write(_ data: Data, _ path: String, in directory: URL) throws {
        let file = directory.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
    }

    private func picture(width: Int = 600, height: Int = 1000, blank: Bool = false) throws -> Data {
        let context = try XCTUnwrap(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if !blank {
            context.setFillColor(red: 0.3, green: 0.5, blue: 0.9, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        }
        let bytes = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(bytes, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return bytes as Data
    }

    func testPublicScreensSortedByLanguageAndQANotMixedWithStore() async throws {
        let root = try directory()
        let image = try picture()
        for path in [
            "docs/app_store_connect/screenshots/zh-Hans/iPhone 16/10.png",
            "docs/app_store_connect/screenshots/zh-Hans/iPhone 16/2.png",
            "ios/fastlane/screenshots/en-US/home.png", "screenshots/features_en.png",
            "android/fastlane/metadata/android/en-GB/images/phoneScreenshots/2-settings.png",
            "build/qa/feature/20261229/old.png", "build/qa234/ios-after/qa.png", "screenshots/private/photo.png",
            "store/gallery/review-account.png", "screenshots/.hidden.png", "assets/images/internal-test.png",
        ] { try write(image, path, in: root) }
        let result = await CampaignDiscovery.discover(in: workspace(root))
        XCTAssertEqual(result.screens.map(\.lastPathComponent), ["2.png", "10.png"])
        XCTAssertEqual(result.english.map(\.lastPathComponent), ["2-settings.png", "home.png", "features_en.png"])
        XCTAssertTrue(result.artworks.isEmpty)
    }

    func testQAUsesOneRecentRunAndIgnoresDuplicatesAndPrivateSubtrees() async throws {
        let root = try directory()
        let image = try picture()
        for path in [
            "build/qa/feature/20261230/enabled.png", "build/qa/feature/20261230/duplicate.png",
            "build/qa/feature/20261229/old.png", "build/qa/feature/20261230/login.png",
            "build/qa/feature/20261230/Bundle.app/screen.png", "build/debug/images/copy.png",
            "build/qa/feature/20261230/private/image.png",
        ] { try write(image, path, in: root) }
        try write(try picture(width: 640), "build/qa/feature/20261230/notes.png", in: root)
        let result = await CampaignDiscovery.discover(in: workspace(root))
        XCTAssertEqual(result.screens.map(\.lastPathComponent), ["duplicate.png", "notes.png"])
        XCTAssertTrue(result.screens.allSatisfy { $0.path.contains("20261230") })
        XCTAssertTrue(result.artworks.isEmpty)
    }

    func testArtPrioritizesBrandAndNewestNumberedCardsWithoutEmptyOrTinyFiles() async throws {
        let root = try directory()
        let image = try picture()
        try write(image, "assets/branding/hero.png", in: root)
        try write(try picture(width: 512, height: 512), "assets/branding/app_icon.png", in: root)
        for number in 0...18 { try write(image, "assets/cards/\(number).png", in: root) }
        try write(try picture(blank: true), "assets/cards/50.png", in: root)
        try write(try picture(width: 250, height: 250), "assets/cards/40.png", in: root)
        try write(Data("invalid picture".utf8), "assets/cards/30.png", in: root)
        try write(image, "assets/branding/background.png", in: root)
        let result = await CampaignDiscovery.discover(in: workspace(root))
        XCTAssertEqual(result.artworks.map(\.lastPathComponent), ["hero.png"] + (8...18).reversed().map { "\($0).png" })
        XCTAssertEqual(result.icon?.lastPathComponent, "app_icon.png")
        XCTAssertTrue(result.screens.isEmpty)
    }

    func testPostersAreArtAndMoviesRequirePublicMarketingPaths() async throws {
        let root = try directory()
        let film = Data([0, 0, 0, 16]) + Data("ftypisom".utf8)
        try write(try picture(), "docs/宣传页/01.png", in: root)
        for path in ["build/qa/demo.mp4", "assets/images/demo.mov", "marketing/internal/test.mov", "other.mp4"] {
            try write(film, path, in: root)
        }
        try write(Data("broken video".utf8), "promo/invalid.mov", in: root)
        let initial = await CampaignDiscovery.discover(in: workspace(root))
        XCTAssertEqual(initial.artworks.map(\.lastPathComponent), ["01.png"])
        XCTAssertTrue(initial.screens.isEmpty)
        XCTAssertNil(initial.movie)
        try write(film, "marketing/videos/preview.m4v", in: root)
        let updated = await CampaignDiscovery.discover(in: workspace(root))
        XCTAssertEqual(updated.movie?.lastPathComponent, "preview.m4v")
    }

    func testOnlySafeDescriptionAndStoreTextAreEligible() async throws {
        let root = try directory()
        for value in [
            "A new Flutter project.", "App template source (minimal dual-platform Flutter app).", "私有测试项目",
            "password: secret", "My email is test@example.org",
            "https://example.org",
        ] {
            try write(Data("description: \(value)\n".utf8), "pubspec.yaml", in: root)
            let result = await CampaignDiscovery.discover(in: workspace(root))
            XCTAssertTrue(result.summary.isEmpty)
        }
        try write(
            Data("name: notes\ndescription: \"便签：随手记录、设置提醒。\" # 内部备注\ndependencies:\n  description: wrong".utf8),
            "pubspec.yaml", in: root)
        let manifest = await CampaignDiscovery.discover(in: workspace(root))
        XCTAssertEqual(manifest.summary, "便签：随手记录、设置提醒。")
        XCTAssertEqual(manifest.highlights, ["随手记录", "设置提醒"])
        try write(Data("简洁的记录工具".utf8), "android/fastlane/metadata/android/zh-CN/short_description.txt", in: root)
        let store = await CampaignDiscovery.discover(in: workspace(root))
        XCTAssertEqual(store.summary, "简洁的记录工具")
    }

    func testRejectsCrossProjectLinksAndStaleIdentityAndStopsOnCancellation() async throws {
        let root = try directory()
        let other = try directory()
        try write(try picture(), "screenshots/home.png", in: other)
        try write(Data("description: another project".utf8), "pubspec.yaml", in: other)
        try write(try picture(), "assets/images/local.png", in: root)
        let manager = FileManager.default
        for path in ["screenshots", "pubspec.yaml"] {
            try manager.createSymbolicLink(
                at: root.appendingPathComponent(path), withDestinationURL: other.appendingPathComponent(path))
        }
        try manager.createSymbolicLink(
            at: root.appendingPathComponent("assets/images/escape.png"),
            withDestinationURL: other.appendingPathComponent("screenshots/home.png"))
        try manager.linkItem(
            at: other.appendingPathComponent("screenshots/home.png"),
            to: root.appendingPathComponent("assets/images/link.png"))
        var project = workspace(root)
        project.openRoot = true
        project.root = other.path
        let result = await CampaignDiscovery.discover(in: project)
        XCTAssertTrue(result.summary.isEmpty)
        XCTAssertTrue(result.screens.isEmpty)
        XCTAssertEqual(result.artworks.map(\.lastPathComponent), ["local.png"])
        for identity in ["", PathTools.identity(other.path)] {
            project.identity = identity
            let stale = await CampaignDiscovery.discover(in: project)
            XCTAssertTrue(stale.artworks.isEmpty)
        }
        let cancelled = await Task { [current = workspace(root)] in
            withUnsafeCurrentTask { $0?.cancel() }
            return await CampaignDiscovery.discover(in: current)
        }.value
        XCTAssertTrue(cancelled.artworks.isEmpty)
    }
}
