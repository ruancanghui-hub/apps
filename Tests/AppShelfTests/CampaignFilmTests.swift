import CoreGraphics
import XCTest

@testable import AppShelf

final class CampaignFilmTests: XCTestCase {
    func testOnlyRelatedTextInTheSafeAreaCanTriggerMagnification() {
        let timer = CGRect(x: 0.3, y: 0.2, width: 0.4, height: 0.1)
        let action = CGRect(x: 0.2, y: 0.55, width: 0.3, height: 0.1)
        let clock = CGRect(x: 0.2, y: 0.96, width: 0.08, height: 0.03)
        let labels = [("12:12", clock), ("暂停", action), ("24:38", timer)]
        XCTAssertNil(CampaignFocus.target(in: labels, script: "选一张照片"))
        XCTAssertNil(CampaignFocus.target(in: [("12:12", clock)], script: "Focus timer"))
        XCTAssertEqual(CampaignFocus.target(in: labels, script: "给草稿留出 25 分钟"), CGPoint(x: 0.5, y: 0.75))
        XCTAssertEqual(CampaignFocus.target(in: labels, script: "Start a focus timer"), CGPoint(x: 0.5, y: 0.75))
        XCTAssertEqual(CampaignFocus.target(in: labels, script: "点暂停")?.x, action.midX)
    }

    func testChangedRegionDiscardsUnrelatedScreensAndIdenticalImages() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        let canvas = try surface(width: 384, height: 768)
        let original = try XCTUnwrap(canvas.makeImage())
        try XCTUnwrap(CampaignScan.imageData(original)).write(to: url)
        XCTAssertNil(CampaignFocus.change(in: original, comparedTo: [url]))
        canvas.setFillColor(gray: 0, alpha: 1)
        canvas.fill(CGRect(x: 132, y: 500, width: 120, height: 64))
        let point = try XCTUnwrap(CampaignFocus.change(in: XCTUnwrap(canvas.makeImage()), comparedTo: [url]))
        XCTAssertEqual(point.x, 0.5, accuracy: 0.02)
        XCTAssertEqual(point.y, 0.31, accuracy: 0.02)
        canvas.fill(CGRect(x: 0, y: 0, width: 384, height: 768))
        XCTAssertNil(CampaignFocus.change(in: try XCTUnwrap(canvas.makeImage()), comparedTo: [url]))
    }

    func testMetalSceneIsDeterministicAndCameraAndGestureAffectDistinctFrames() throws {
        guard CampaignFilm.available else { throw XCTSkip("Metal unavailable") }
        let source = try XCTUnwrap(surface(width: 96, height: 192).makeImage())
        let size = CGSize(width: 270, height: 480)
        let scene = CampaignScene(headline: "摇一摇", detail: "看看这一周的纸角", layout: .finale, asset: 0)
        let shot = try CampaignArtwork(
            size: size, platform: .douyin, name: "小纸桌", icon: nil, images: [source], isArtwork: false,
            scene: scene, index: 3, style: .night, videoSize: size,
            motion: CampaignMotion(plan: CampaignPlan(style: .night, scenes: [scene])))
        let film = try XCTUnwrap(shot.film)
        let canvas = try surface(width: 270, height: 480)
        func frame(_ t: CGFloat, still: Bool = false) throws -> Data {
            let bytes = try XCTUnwrap(canvas.data)
            try film.draw(
                into: bytes, stride: canvas.bytesPerRow, progress: t, camera: t, screen: nil, previous: nil,
                transition: 1, still: still)
            return Data(bytes: bytes, count: canvas.bytesPerRow * canvas.height)
        }
        let first = try frame(0.3)
        XCTAssertEqual(try frame(0.3), first)
        XCTAssertNotEqual(try frame(0.3, still: true), first)
        XCTAssertNotEqual(try frame(0.72), first)
        XCTAssertTrue(stride(from: 3, to: first.count, by: 4).allSatisfy { first[$0] == 255 })
    }

    func testAllShortFormCampaignsUseIndependentHighResolutionPosters() {
        for platform in [SocialPlatform.douyin, .kuaishou, .facebook, .youtube] {
            XCTAssertEqual(platform.videoSize, CGSize(width: 1080, height: 1920))
            XCTAssertEqual(platform.posterSize, CGSize(width: 2160, height: 3840))
        }
    }

    private func surface(width: Int, height: Int) throws -> CGContext {
        let canvas = try XCTUnwrap(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: SocialArtwork.colorSpace, bitmapInfo: SocialArtwork.bitmapInfo))
        canvas.setFillColor(gray: 1, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return canvas
    }
}
