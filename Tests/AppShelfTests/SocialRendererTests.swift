import AVFoundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest

@testable import AppShelf

final class SocialRendererTests: XCTestCase {
    private let post = SocialPost(
        title: "一周回顾", body: "", tags: [],
        captions: ["看看你这一周的时间花在哪了 🌱", "See your progress 🎯"])

    func testPostersAndPlayableClipsPreserveScreenshotOrder() async throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let portrait = try screenshot(in: root, portrait: true)
        let landscape = try screenshot(in: root, portrait: false)
        let sizes: [SocialPlatform: CGSize] = [
            .rednote: CGSize(width: 1080, height: 1440),
            .bilibili: CGSize(width: 1920, height: 1080),
            .x: CGSize(width: 1600, height: 900),
            .facebook: CGSize(width: 1080, height: 1920),
            .douyin: CGSize(width: 1080, height: 1920),
            .kuaishou: CGSize(width: 1080, height: 1920),
            .youtube: CGSize(width: 1080, height: 1920),
        ]
        for platform in SocialPlatform.allCases {
            let size = try XCTUnwrap(sizes[platform])
            let folder = root.appending(path: platform.rawValue)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try await SocialRenderer.render(
                platform: platform, appName: "时光", post: post, screenshots: [portrait, landscape],
                icon: portrait, into: folder)
            XCTAssertEqual(
                try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(),
                ["clip.mp4", "slide-01.png", "slide-02.png"])
            let asset = AVURLAsset(url: folder.appending(path: "clip.mp4"))
            let video = try await asset.loadTracks(withMediaType: .video)
            let audio = try await asset.loadTracks(withMediaType: .audio)
            let duration = try await asset.load(.duration)
            XCTAssertTrue(audio.isEmpty)
            XCTAssertEqual(video.count, 1)
            XCTAssertEqual(duration.seconds, 12, accuracy: 0.01)
            let track = try XCTUnwrap(video.first)
            let framesPerSecond = try await track.load(.nominalFrameRate)
            let formats = try await track.load(.formatDescriptions)
            XCTAssertEqual(framesPerSecond, 24, accuracy: 0.01)
            XCTAssertEqual(CMFormatDescriptionGetMediaSubType(try XCTUnwrap(formats.first)), kCMVideoCodecType_H264)
            let decoder = AVAssetImageGenerator(asset: asset)
            decoder.requestedTimeToleranceBefore = .zero
            decoder.requestedTimeToleranceAfter = .zero
            for index in 0...1 {
                let url = folder.appending(path: "slide-0\(index + 1).png")
                let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
                let poster = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
                let time = CMTime(seconds: index == 0 ? 3 : 9, preferredTimescale: 24)
                let (frame, _) = try await decoder.image(at: time)
                for image in [poster, frame] {
                    XCTAssertEqual(image.width, Int(size.width))
                    XCTAssertEqual(image.height, Int(size.height))
                    let x = index == 0 && size.width > size.height ? size.width * 0.725 : size.width / 2
                    let rgb = try sample(image, x: x, y: size.height / 2)
                    XCTAssertGreaterThan(rgb[index == 0 ? 0 : 2], 200)
                    XCTAssertLessThan(rgb[index == 0 ? 2 : 0], 50)
                }
            }
        }
    }

    func testTextPostersAndMoviesWithoutScreenshotsOrIcon() async throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let sizes: [SocialPlatform: CGSize] = [
            .rednote: CGSize(width: 1080, height: 1440),
            .bilibili: CGSize(width: 1920, height: 1080),
            .x: CGSize(width: 1600, height: 900),
            .facebook: CGSize(width: 1080, height: 1920),
            .douyin: CGSize(width: 1080, height: 1920),
            .kuaishou: CGSize(width: 1080, height: 1920),
            .youtube: CGSize(width: 1080, height: 1920),
        ]
        let english = SocialPost(
            title: "Time", body: "", tags: [],
            captions: ["See your day at a glance", "Spot a pattern", "Find your rhythm 🌱"])
        for platform in SocialPlatform.allCases {
            let size = try XCTUnwrap(sizes[platform])
            let folder = root.appending(path: platform.rawValue)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try await SocialRenderer.renderPosters(
                platform: platform, appName: platform.isEnglish ? "My Rhythm" : "光阴账本",
                post: platform.isEnglish ? english : post, icon: nil, into: folder)
            XCTAssertEqual(
                try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(),
                ["clip.mp4", "slide-01.png", "slide-02.png", "slide-03.png"])
            let asset = AVURLAsset(url: folder.appending(path: "clip.mp4"))
            let duration = try await asset.load(.duration)
            let audio = try await asset.loadTracks(withMediaType: .audio)
            XCTAssertEqual(duration.seconds, 12, accuracy: 0.01)
            XCTAssertTrue(audio.isEmpty)
            let decoder = AVAssetImageGenerator(asset: asset)
            for index in 1...3 {
                let url = folder.appending(path: "slide-0\(index).png")
                let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
                let poster = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
                let (frame, _) = try await decoder.image(at: CMTime(value: Int64(index * 4 - 2), timescale: 1))
                for image in [poster, frame] {
                    XCTAssertEqual(image.width, Int(size.width))
                    XCTAssertEqual(image.height, Int(size.height))
                }
            }
        }
    }

    func testSingleScreenshotStaysVisibleThroughCaptionChange() async throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let portrait = try screenshot(in: root, portrait: true)
        try await SocialRenderer.render(
            platform: .bilibili, appName: "时光", post: post, screenshots: [portrait], icon: nil, into: root)
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: root.path).sorted(),
            ["clip.mp4", "portrait.png", "slide-01.png"])
        let decoder = AVAssetImageGenerator(asset: AVURLAsset(url: root.appending(path: "clip.mp4")))
        decoder.requestedTimeToleranceBefore = .zero
        decoder.requestedTimeToleranceAfter = .zero
        // Halfway through the ten-frame transition, near both edges of the red phone screen.
        let (frame, _) = try await decoder.image(at: CMTime(value: 6 * 24 + 5, timescale: 24))
        for x in [1160, 1620] {
            let rgb = try sample(frame, x: CGFloat(x), y: 540)
            XCTAssertGreaterThan(rgb[0], 200)
            XCTAssertLessThan(rgb[2], 50)
        }
    }

    func testInvalidScreenshotsLeaveNoPartialOutput() async throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let valid = try screenshot(in: root, portrait: true)
        let invalid = root.appending(path: "broken.png")
        try Data("broken".utf8).write(to: invalid)
        for input in [[], [valid, invalid], Array(repeating: valid, count: 7)] {
            do {
                try await SocialRenderer.render(
                    platform: .x, appName: "时光", post: post, screenshots: input, icon: nil, into: root)
                XCTFail("Invalid input should fail")
            } catch is PromoFailure {
                XCTAssertEqual(
                    try FileManager.default.contentsOfDirectory(atPath: root.path).sorted(),
                    ["broken.png", "portrait.png"])
            }
        }
    }

    func testRenderDoesNotOverwriteExistingOutput() async throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let valid = try screenshot(in: root, portrait: true)
        let movie = root.appending(path: "clip.mp4")
        let contents = Data("keep me".utf8)
        try contents.write(to: movie)
        do {
            try await SocialRenderer.render(
                platform: .rednote, appName: "时光", post: post, screenshots: [valid], icon: nil, into: root)
            XCTFail("Existing clip must be preserved")
        } catch is PromoFailure {
            XCTAssertEqual(try Data(contentsOf: movie), contents)
        }
    }

    func testCancellationRemovesPartialOutput() async throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let valid = try screenshot(in: root, portrait: true)
        let job = Task {
            try await SocialRenderer.render(
                platform: .bilibili, appName: "时光", post: post, screenshots: [valid], icon: nil, into: root)
        }
        let deadline = ContinuousClock.now + .seconds(5)
        // Posters now stay private until the clip is finished. Cancel after the first staged PNG.
        let manager = FileManager.default
        func stagedPoster() throws -> Bool {
            try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).contains {
                $0.lastPathComponent.hasPrefix(".campaign-")
                    && manager.fileExists(atPath: $0.appending(path: "slide-01.png").path)
            }
        }
        while try !stagedPoster(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(try stagedPoster())
        XCTAssertFalse(manager.fileExists(atPath: root.appending(path: "slide-01.png").path))
        job.cancel()
        do {
            try await job.value
            XCTFail("Rendering should have been cancelled")
        } catch is CancellationError {
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["portrait.png"])
        }
    }

    private func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func screenshot(in folder: URL, portrait: Bool) throws -> URL {
        let url = folder.appending(path: portrait ? "portrait.png" : "landscape.png")
        let ctx = try XCTUnwrap(
            CGContext(
                data: nil, width: portrait ? 90 : 160, height: portrait ? 160 : 90, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(red: portrait ? 1 : 0, green: 0, blue: portrait ? 0 : 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
        let output = try XCTUnwrap(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(output, try XCTUnwrap(ctx.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(output))
        return url
    }

    private func sample(_ image: CGImage, x: CGFloat, y: CGFloat) throws -> [UInt8] {
        let crop = try XCTUnwrap(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        let ctx = try XCTUnwrap(
            CGContext(
                data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let bytes = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
        return [bytes[0], bytes[1], bytes[2]]
    }
}
