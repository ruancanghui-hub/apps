import CoreText
import Foundation
import ImageIO
import XCTest

@testable import AppShelf

final class SocialFilesTests: XCTestCase {
    private let fm = FileManager.default
    private let brief = SocialBrief(
        name: "拾色/工具:箱", summary: "保存配色", highlights: ["复制色值"], audience: "设计师", link: "")

    private func temporaryFolder() throws -> URL {
        let folder = fm.temporaryDirectory.appending(path: "推广文件测试 \(UUID().uuidString)")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder.resolvingSymlinksInPath()
    }

    private func entries(_ folder: URL) throws -> Set<String> {
        Set(try fm.contentsOfDirectory(atPath: folder.path))
    }

    func testDraftRoundTripChangesAndIsolationByProductID() throws {
        let root = try temporaryFolder()
        let id = UUID()
        let files = SocialFiles(base: root, productID: id)
        let other = SocialFiles(base: root, productID: UUID())
        XCTAssertNil(try files.load())
        let images = [UUID(), UUID()]
        let pack = SocialPack(brief: brief, images: images, codex: true)
        var draft = SocialDraft(brief: brief, images: images, latest: pack)
        XCTAssertFalse(draft.changed)
        try files.save(draft)
        XCTAssertNil(try other.load())
        XCTAssertNotEqual(files.source(images[0]), other.source(images[0]))
        XCTAssertNotEqual(files.output(pack), other.output(pack))
        draft.images.reverse()
        XCTAssertTrue(draft.changed)
        try other.save(draft)
        XCTAssertEqual(try other.load(), draft)
        draft.images.reverse()
        XCTAssertEqual(try SocialFiles(base: root, productID: id).load(), draft)
        draft.brief.audience = "插画师"
        XCTAssertTrue(draft.changed)
        try files.save(draft)
        XCTAssertEqual(try files.load(), draft)
        XCTAssertEqual(try other.load()?.brief, brief)
    }

    func testInvalidDraftImageReferencesAreRejected() throws {
        let files = SocialFiles(base: try temporaryFolder(), productID: UUID())
        let id = UUID()
        for images in [[id, id], (0..<7).map { _ in UUID() }] {
            try files.save(SocialDraft(brief: brief, images: images))
            XCTAssertThrowsError(try files.load())
        }
    }

    func testOldDraftAndPairedScreensSurviveReordering() throws {
        let files = SocialFiles(base: try temporaryFolder(), productID: UUID())
        let data = Data(
            #"{"brief":{"name":"测试","summary":"","highlights":[],"audience":"","link":""},"images":[]}"#.utf8)
        var draft = try JSONDecoder().decode(SocialDraft.self, from: data)
        XCTAssertNil(draft.englishImages)
        XCTAssertNil(draft.brief.english)
        let a = UUID()
        let b = UUID()
        let alternate = UUID()
        draft.images = [a, b]
        draft.englishImages = [a: alternate]
        draft.images.reverse()
        try files.save(draft)
        let restored = try XCTUnwrap(files.load())
        XCTAssertEqual(restored.images.map { restored.englishImages?[$0] ?? $0 }, [b, alternate])
        draft.englishImages = [a: b]
        try files.save(draft)
        XCTAssertThrowsError(try files.load())
    }

    func testImportsAtMostSixImagesAsIndependentPNGsAndRollsBackBadBatch() async throws {
        let root = try temporaryFolder()
        let files = SocialFiles(base: root, productID: UUID())
        let source = root.appending(path: "原始截图.jpg")
        let context = try XCTUnwrap(
            CGContext(
                data: nil, width: 240, height: 480, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let jpeg = try XCTUnwrap(CGImageDestinationCreateWithURL(source as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(jpeg, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(jpeg))
        let ids = try await files.add(Array(repeating: source, count: 7))
        XCTAssertEqual(ids.count, 6)
        XCTAssertEqual(Set(ids).count, 6)
        let folder = files.source(ids[0]).deletingLastPathComponent()
        let original = try entries(folder)
        XCTAssertEqual(original, Set(ids.map { files.source($0).lastPathComponent }))
        let invalid = root.appending(path: "损坏.png")
        try Data("bad".utf8).write(to: invalid)
        do {
            _ = try await files.add([source, invalid])
            XCTFail("Invalid screenshot was accepted")
        } catch is PromoFailure {}
        XCTAssertEqual(try entries(folder), original)
        try fm.removeItem(at: source)
        for id in ids {
            let url = files.source(id)
            let imported = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
            XCTAssertEqual(CGImageSourceGetType(imported) as String?, "public.png")
            let thumbnail = try XCTUnwrap(SocialFiles.thumbnail(url, side: 120))
            XCTAssertEqual(thumbnail.width, 60)
            XCTAssertEqual(thumbnail.height, 120)
        }
    }

    func testOfflineEnglishScreensKeepTheirIndexesWhenOCRFindsChinese() throws {
        let root = try temporaryFolder()
        func screenshot(_ line: String) throws -> URL {
            let bitmap = try XCTUnwrap(
                CGContext(
                    data: nil, width: 960, height: 640, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            bitmap.setFillColor(gray: 1, alpha: 1)
            bitmap.fill(CGRect(x: 0, y: 0, width: 960, height: 640))
            let heading = NSAttributedString(
                string: line,
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String):
                        CTFontCreateWithName("PingFangSC-Medium" as CFString, 64, nil)
                ])
            bitmap.textPosition = CGPoint(x: 90, y: 320)
            CTLineDraw(CTLineCreateWithAttributedString(heading), bitmap)
            let file = root.appending(path: UUID().uuidString + ".png")
            try XCTUnwrap(bitmap.makeImage().flatMap(CampaignScan.imageData)).write(to: file)
            return file
        }
        let chinese = try screenshot("欢迎使用每日专注计时器")
        let english = try screenshot("Daily Focus Timer")
        XCTAssertEqual(try SocialFiles.textOnlyScreens([chinese, english, chinese]), [0, 2])
        XCTAssertEqual(try SocialFiles.textOnlyScreens([english, chinese]), [1])
    }

    func testRenderPublishesOnlyCompletePacksAndPreservesPreviousOutput() async throws {
        let files = SocialFiles(base: try temporaryFolder(), productID: UUID())
        let pack = SocialPack(brief: brief, images: [], codex: false)
        let posts = SocialCopy.local(brief)
        try await files.render(pack, posts: posts, icon: nil) { _ in }
        let expected = posts.mapValues(\.text)
        XCTAssertEqual(try files.texts(pack), expected)
        let before = try entries(files.folder)
        for missing in SocialPlatform.allCases {
            let next = SocialPack(brief: brief, images: [], codex: false)
            var incomplete = posts
            incomplete[missing] = nil
            do {
                try await files.render(next, posts: incomplete, icon: nil) { _ in }
                XCTFail("Incomplete generation was published")
            } catch is PromoFailure {}
            XCTAssertEqual(try entries(files.folder), before)
            XCTAssertFalse(fm.fileExists(atPath: files.output(next).path))
            XCTAssertEqual(try files.texts(pack), expected)
        }
    }

    func testLegacyThreePlatformManifestReopensAndExportsWithoutMissingNewTracks() async throws {
        let files = SocialFiles(base: try temporaryFolder(), productID: UUID())
        let previous = SocialPack(brief: brief, images: [], codex: true, textPosters: true, includedPlatforms: nil)
        try files.save(SocialDraft(brief: brief, latest: previous))
        let pack = try XCTUnwrap(files.load()?.latest)
        XCTAssertEqual(pack.platforms, [.rednote, .bilibili, .x])
        XCTAssertEqual(pack.outputSummary, "已生成 3 个视频、9 张配图和 3 份文案")
        for platform in pack.platforms {
            let dir = files.directory(pack, platform)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for file in ["文案.txt", "clip.mp4", "slide-01.png", "slide-02.png", "slide-03.png"] {
                try Data(platform.title.utf8).write(to: dir.appending(path: file))
            }
        }
        XCTAssertEqual(try files.texts(pack), [.rednote: "小红书", .bilibili: "哔哩哔哩", .x: "X"])
        let exported = try await files.export(pack, to: temporaryFolder())
        XCTAssertEqual(try entries(exported), ["小红书", "哔哩哔哩", "X", "index.html"])
        let preview = try String(contentsOf: exported.appending(path: "index.html"), encoding: .utf8)
        XCTAssertTrue(preview.contains(#""slides":3"#))
        XCTAssertTrue(preview.contains(#""seconds":12"#))
        XCTAssertFalse(preview.contains("YouTube"))
    }

    func testNewPackRequiresAllSevenPostFilesOnReopen() async throws {
        let files = SocialFiles(base: try temporaryFolder(), productID: UUID())
        let pack = SocialPack(brief: brief, images: [], codex: false)
        try await files.render(pack, posts: SocialCopy.local(brief), icon: nil) { _ in }
        try files.save(SocialDraft(brief: brief, latest: pack))
        let loaded = try XCTUnwrap(files.load()?.latest)
        XCTAssertEqual(loaded.platforms.count, 7)
        XCTAssertEqual(loaded.outputSummary, "已生成 7 份文案")
        try fm.removeItem(at: files.directory(loaded, .facebook).appending(path: "文案.txt"))
        XCTAssertThrowsError(try files.texts(loaded))
        do {
            _ = try await files.export(loaded, to: temporaryFolder())
            XCTFail("Missing Facebook post was quietly ignored")
        } catch is PromoFailure {}
    }

    func testTextExportIsRepeatableAndSkipsUnrelatedFiles() async throws {
        let files = SocialFiles(base: try temporaryFolder(), productID: UUID())
        let parent = try temporaryFolder()
        let pack = SocialPack(brief: brief, images: [], codex: false)
        let posts = SocialCopy.local(brief)
        try await files.render(pack, posts: posts, icon: nil) { _ in }
        let secret = Data("private".utf8)
        try secret.write(to: files.output(pack).appending(path: "draft.json"))
        try secret.write(to: files.directory(pack, .x).appending(path: ".env"))
        let first = try await files.export(pack, to: parent)
        let second = try await files.export(pack, to: parent)
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(try entries(parent), [first.lastPathComponent, second.lastPathComponent])
        for folder in [first, second] {
            XCTAssertFalse(folder.lastPathComponent.contains(":"))
            XCTAssertEqual(try entries(folder), Set(SocialPlatform.allCases.map(\.title)))
            for platform in SocialPlatform.allCases {
                let dir = folder.appending(path: platform.title)
                XCTAssertEqual(try entries(dir), ["文案.txt"])
                let text = try String(contentsOf: dir.appending(path: "文案.txt"), encoding: .utf8)
                XCTAssertEqual(text, posts[platform]?.text)
            }
        }
    }

    func testMediaExportIncludesExpectedAssetsAndRollsBackIfOneEscapesPack() async throws {
        let root = try temporaryFolder()
        let files = SocialFiles(base: root, productID: UUID())
        let parent = try temporaryFolder()
        let first = UUID()
        let pack = SocialPack(brief: brief, images: [first, UUID()], codex: false, englishImages: [first: UUID()])
        let output = files.output(pack)
        // These stand-ins test the exported file manifest without running the video encoder.
        var manifest = ["截图/01.png", "截图/02.png", "X/screenshots/01.png"]
        for platform in SocialPlatform.allCases {
            manifest += ["文案.txt", "clip.mp4", "slide-01.png", "slide-02.png"].map { platform.title + "/" + $0 }
        }
        for path in manifest {
            let url = output.appending(path: path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(path.utf8).write(to: url)
        }
        try Data().write(to: output.appending(path: "截图/03.png"))
        let exported = try await files.export(pack, to: parent)
        XCTAssertEqual(try entries(exported.appending(path: "截图")), ["01.png", "02.png"])
        for path in manifest {
            XCTAssertEqual(try Data(contentsOf: exported.appending(path: path)), Data(path.utf8))
        }
        let last = output.appending(path: try XCTUnwrap(manifest.last))
        try fm.removeItem(at: last)
        let privateFile = root.appending(path: "private.png")
        try Data("private".utf8).write(to: privateFile)
        for linked in [false, true] {
            if linked { try fm.createSymbolicLink(at: last, withDestinationURL: privateFile) }
            do {
                _ = try await files.export(pack, to: parent)
                XCTFail("Missing or externally linked file was exported")
            } catch is PromoFailure {}
            XCTAssertEqual(try entries(parent), [exported.lastPathComponent])
        }
    }
}
