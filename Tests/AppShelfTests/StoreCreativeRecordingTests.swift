import AVFoundation
import XCTest

@testable import AppShelf

final class StoreCreativeRecordingTests: XCTestCase {
    private func record(_ path: URL, offset: Int, still: Bool = false) async throws {
        try await CampaignRenderer.writeVideo(to: path, size: CGSize(width: 360, height: 780), fps: 6, frames: 90) { buffer, index in
            CVPixelBufferLockBaseAddress(buffer, [])
            defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
            memset(CVPixelBufferGetBaseAddress(buffer), Int32(offset + (still ? 0 : index)), CVPixelBufferGetBytesPerRow(buffer) * 780)
        }
    }

    private func draft(_ base: URL) -> ShippingDraft {
        var result = ShippingDraft(workspaceID: UUID(), path: base.path, identity: "fixture", listing: .init(), pages: .init())
        result.listing.bundleID = "test.shelf.demo"
        result.listing.zh.name = "本机示例"
        result.listing.en.name = "Local Example"
        return result
    }

    func testStandalonePreparationFillsOnlyMissingDefaultScreensFromMatchingFootage() async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.resolvingSymlinksInPath().appending(path: UUID().uuidString)
        let project = StoreCreativeProject(base: base)
        try project.createDirectories()
        defer { try? fm.removeItem(at: base) }
        let zh = base.appending(path: "中文.mp4")
        try await record(zh, offset: 60)
        try await record(project.production.appending(path: "footage/phone-en.mp4"), offset: 125)
        var input = draft(base)
        input.chinese.recording = zh.path
        let status = try await project.prepare(input)
        XCTAssertEqual(status.movies, 2)
        XCTAssertEqual(status.problems, [])
        XCTAssertEqual(status.screens, 8)
        let screens = project.production.appending(path: "screens")
        let originals = try ShippingManifest.inventory(screens)
        XCTAssertEqual(Set(originals.values).count, 8)
        guard status.screens == 8 else { return }

        let preserved = screens.appending(path: "phone-zh-1.png")
        let lost = screens.appending(path: "phone-zh-3.png")
        let custom = try Data(contentsOf: screens.appending(path: "phone-zh-2.png"))
        try custom.write(to: preserved)
        try fm.removeItem(at: lost)
        try fm.removeItem(at: zh)
        let restored = try await project.prepare(draft(base))
        XCTAssertTrue(restored.problems.isEmpty)
        XCTAssertEqual(try ShippingManifest.digest(lost), originals["phone-zh-3.png"])
        XCTAssertEqual(try Data(contentsOf: preserved), custom)
    }

    func testStaticRecordingDoesNotProduceFourIdenticalScreensEvenOnRetry() async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.resolvingSymlinksInPath().appending(path: UUID().uuidString)
        let project = StoreCreativeProject(base: base)
        try project.createDirectories()
        defer { try? fm.removeItem(at: base) }
        let clip = base.appending(path: "still.mp4")
        try await record(clip, offset: 60, still: true)
        var input = draft(base)
        input.english.recording = clip.path
        let supplemented = try await project.supplement(input)
        XCTAssertEqual(supplemented.english.screenshots.count, 1)
        for value in [supplemented, input] {
            let status = try await project.prepare(value)
            XCTAssertEqual(status.screens, 1)
            XCTAssertEqual(status.movies, 1)
            XCTAssertTrue(status.problems.contains { $0.contains("中文 iPhone 第 1、2、3、4") })
            XCTAssertTrue(status.problems.contains { $0.contains("英文 iPhone 第 2、3、4") })
        }
    }
}
