import CoreGraphics
import XCTest

@testable import AppShelf

final class CampaignArtworkTests: XCTestCase {
    private let wide = CGSize(width: 640, height: 360)
    private let tall = CGSize(width: 360, height: 480)
    private let red = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
    private let blue = CGColor(red: 0, green: 0, blue: 1, alpha: 1)
    private let green = CGColor(red: 0, green: 1, blue: 0, alpha: 1)

    func testLiveFrameReplacesArtworkAndRetainsAllFourCorners() throws {
        let screen = try markedScreen()
        let cover = try image(red)
        let scene = try artwork(images: [cover], immersive: true)
        let before = try render(scene)
        XCTAssertGreaterThan(before.pixel(520, 170).red, 180)
        for time: CGFloat in [0, 0.55, 1] {
            let live = try render(scene, time: time, frame: screen)
            try assertWholeScreen(live)
        }
    }

    func testScreenshotIsNotCroppedOrCoveredByParticles() throws {
        let scene = try artwork(images: [markedScreen()])
        for time: CGFloat in [0, 0.55, 1] {
            try assertWholeScreen(render(scene, time: time))
        }
    }

    func testGalleryShowsAllCardsWithPrimaryInFront() throws {
        let scene = try artwork(layout: .gallery, images: [image(red), image(green), image(blue)], vertical: true)
        let output = try render(scene, vertical: true)
        XCTAssertGreaterThan(output.pixel(180, 330).red, 235)
        XCTAssertGreaterThan(output.pixel(88, 330).green, 235)
        XCTAssertGreaterThan(output.pixel(270, 330).blue, 235)
    }

    func testPaletteSamplesBothArtworkAndIcon() throws {
        for useIcon in [false, true] {
            func corner(_ color: CGColor) throws -> Pixel {
                let source = try image(color)
                let scene = try artwork(images: useIcon ? [] : [source], style: .vivid, icon: useIcon ? source : nil)
                return try render(scene).pixel(10, 10)
            }
            let warm = try corner(red)
            let cool = try corner(blue)
            XCTAssertGreaterThan(warm.red, warm.blue + 30)
            XCTAssertGreaterThan(cool.blue, cool.red + 30)
        }
    }

    func testMissingIconAndScreensAreAnimatedAndRepeatableAcrossStyles() throws {
        for style in CampaignStyle.allCases {
            let scene = try artwork(layout: .finale, images: [], style: style)
            let first = try render(scene)
            let second = try render(scene)
            let later = try render(scene, time: 0.83)
            XCTAssertEqual(first.bytes, second.bytes)
            XCTAssertNotEqual(first.bytes, later.bytes)
            XCTAssertTrue(first.bytes.enumerated().allSatisfy { $0.offset % 4 != 3 || $0.element == 255 })
        }
    }

    func testNoImageSequenceUsesTimeCalloutAndFullWidthHeadlineWithoutHidingLiveFrames() throws {
        let icon = try image(red)
        let scene = CampaignScene(
            headline: "Finish a draft", detail: "Start a 25-minute timer", layout: .focus, asset: 0)
        func stage(_ index: Int, live: Bool = false) throws -> CampaignArtwork {
            try CampaignArtwork(
                size: wide, platform: .x, name: "Timer", icon: icon, images: [], isArtwork: false, scene: scene,
                index: index, style: .night, hasRecording: live)
        }
        let timer = try render(stage(1))
        let branded = try render(stage(1, live: true))
        let text = try render(stage(2))
        XCTAssertNotEqual(timer.bytes, branded.bytes)
        XCTAssertNotEqual(timer.bytes, text.bytes)
        try assertWholeScreen(render(stage(2, live: true), frame: markedScreen()))
    }

    private func artwork(
        layout: CampaignLayout = .hero, images: [CGImage], immersive: Bool = false,
        style: CampaignStyle = .festive, icon: CGImage? = nil, vertical: Bool = false
    ) throws -> CampaignArtwork {
        let scene = CampaignScene(
            headline: vertical ? "把生活节奏还给自己" : "Your time. Your rhythm.",
            detail: "一天的时间去哪了？🌱", layout: layout, asset: 0)
        return try CampaignArtwork(
            size: vertical ? tall : wide, platform: vertical ? .rednote : .x,
            name: "光阴账本", icon: icon, images: images, isArtwork: immersive,
            scene: scene, index: 1, style: style)
    }

    private func canvas(_ size: CGSize) throws -> CGContext {
        try XCTUnwrap(
            CGContext(
                data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                bytesPerRow: Int(size.width) * 4, space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    }

    private func image(_ color: CGColor) throws -> CGImage {
        let size = CGSize(width: 90, height: 160)
        let context = try canvas(size)
        context.setFillColor(color)
        context.fill(CGRect(origin: .zero, size: size))
        return try XCTUnwrap(context.makeImage())
    }

    private func markedScreen() throws -> CGImage {
        let context = try canvas(CGSize(width: 90, height: 160))
        let srgb = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        context.setFillColor(try XCTUnwrap(CGColor(colorSpace: srgb, components: [0, 1, 0, 1])))
        context.fill(CGRect(x: 0, y: 0, width: 90, height: 160))
        context.setFillColor(try XCTUnwrap(CGColor(colorSpace: srgb, components: [0, 0, 1, 1])))
        for x in [0, 78] {
            for y in [0, 148] { context.fill(CGRect(x: x, y: y, width: 12, height: 12)) }
        }
        return try XCTUnwrap(context.makeImage())
    }

    private func assertWholeScreen(_ output: Bitmap) throws {
        var corners = [CGPoint]()
        for y in 0..<Int(wide.height) {
            for x in 0..<Int(wide.width) {
                let pixel = output.pixel(x, y)
                if pixel.blue > 235 && pixel.green < 25 && pixel.red < 25 {
                    corners.append(CGPoint(x: x, y: y))
                }
            }
        }
        let x = corners.map(\.x)
        let y = corners.map(\.y)
        let width = try XCTUnwrap(x.max()) - XCTUnwrap(x.min())
        let height = try XCTUnwrap(y.max()) - XCTUnwrap(y.min())
        XCTAssertGreaterThan(height, wide.height * 0.78)
        XCTAssertEqual(width / height, 9.0 / 16.0, accuracy: 0.012)
        for left in [true, false] {
            for top in [true, false] {
                XCTAssertTrue(corners.contains { ($0.x < 467) == left && ($0.y < 180) == top })
            }
        }
        XCTAssertGreaterThan(output.pixel(467, 180).green, 235)
    }

    private typealias Pixel = (red: Int, green: Int, blue: Int)
    private struct Bitmap {
        let bytes: Data
        let stride: Int
        func pixel(_ x: Int, _ y: Int) -> Pixel {
            let i = y * stride + x * 4
            return (Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2]))
        }
    }

    private func render(
        _ scene: CampaignArtwork, vertical: Bool = false, time: CGFloat = 0.55,
        frame: CGImage? = nil
    ) throws -> Bitmap {
        let context = try canvas(vertical ? tall : wide)
        scene.draw(in: context, progress: time, movieFrame: frame)
        return Bitmap(
            bytes: Data(bytes: try XCTUnwrap(context.data), count: context.bytesPerRow * context.height),
            stride: context.bytesPerRow)
    }
}
