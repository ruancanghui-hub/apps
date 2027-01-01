import AVFoundation
import ImageIO
import XCTest

@testable import AppShelf

final class PaperFilmTests: XCTestCase {
    private let brief = SocialBrief(
        name: "墨笺", summary: "这周的待办", highlights: [], audience: "", link: "",
        english: SocialEnglish(name: "Ink Note"))

    private var example: [PaperDirection] {
        PaperDirection.design(
            brief: brief, subjects: ["paper", "jar", "task"], holdMilliseconds: 600,
            hero: "burn", hasRustle: true)
    }

    func testRequiresObservedActionsAndBothMaterialRolesRegardlessOfAppName() throws {
        let triggers = [("burn", "paper"), ("shake", "jar"), ("longPress", "paper"), ("drop", "paper")]
        let root = URL(fileURLWithPath: "/Project")
        var scan = InteractionScan()
        scan.images = [
            root.appending(path: "textures/natural-paper.png"), root.appending(path: "assets/greenJar.webp"),
        ]
        scan.signals = triggers.map { .init(action: $0.0, subject: $0.1, file: "Example.swift", line: 17, weight: 86) }
        scan.holdMilliseconds = 970
        let material = try XCTUnwrap(PaperSequence.match(scan: scan, brief: brief))
        XCTAssertEqual(material.cuts.map(\.brand), ["墨笺", "Ink Note", "墨笺", "Ink Note"])
        for story in material.cuts {
            XCTAssertEqual(story.burn - story.press, 0.97, accuracy: 1e-7)
            XCTAssertTrue(story.text.contains(story.brand))
            let export = String(decoding: try JSONEncoder().encode(story), as: UTF8.self)
            XCTAssertFalse(export.contains("Example.swift"))
            XCTAssertFalse(export.contains(root.path))
        }
        for i in scan.signals.indices {
            var missing = scan
            missing.signals.remove(at: i)
            XCTAssertNil(PaperSequence.match(scan: missing, brief: brief))
        }
        for i in scan.images.indices {
            var missing = scan
            missing.images.remove(at: i)
            XCTAssertNil(PaperSequence.match(scan: missing, brief: brief))
        }
        scan.images = [root.appending(path: "textures/paper-glass.png")]
        XCTAssertNil(PaperSequence.match(scan: scan, brief: brief))
    }

    func testRealHoldLengthAndSignalPriorityRetimeMotionAndChangeNarrative() throws {
        var journal = brief
        journal.summary = "随手写下想记住的事"
        for ms in [100, 850, 3000] {
            let alternate = PaperDirection.design(
                brief: journal, subjects: ["paper", "jar"], holdMilliseconds: ms,
                hero: "shake", hasRustle: false)
            for (current, next) in zip(example, alternate) {
                XCTAssertNotEqual(current.title + current.body, next.title + next.body)
                XCTAssertNotEqual(current.count, next.count)
                XCTAssertNotEqual(current.sketch, next.sketch)
                XCTAssertNotEqual(current.landing, next.landing)
                XCTAssertNotEqual(current.pose(at: 7.4), next.pose(at: 7.4))
                XCTAssertNotEqual(current.chapters.map(\.time), next.chapters.map(\.time))
                XCTAssertEqual(next.burn - next.press, Double(ms) / 1000, accuracy: 1e-7)
                XCTAssertEqual(next.pose(at: (next.burn + next.press) * 0.5)[6].y, 0.5, accuracy: 1e-5)
                XCTAssertLessThan(next.shakes.last ?? 0, next.duration)
                for (index, chapter) in next.chapters.enumerated() {
                    XCTAssertLessThan(chapter.still, next.duration)
                    XCTAssertEqual(next.chapter(at: chapter.still), index)
                }
                for frame in 0..<864 {
                    let p = next.pose(at: Double(frame) / 48)
                    XCTAssertTrue(p.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite && $0.w.isFinite })
                }
            }
        }
    }

    func testCutsHaveSeparateCameraAndCueSheets() {
        let all = example
        XCTAssertEqual(all.map(\.name), ["抖音", "Facebook", "快手", "YouTube"])
        XCTAssertEqual(Set(all.map { $0.chapters.map(\.time) }).count, 4)
        XCTAssertEqual(Set(all.map { $0.pose(at: 0)[1] }).count, 4)
        XCTAssertEqual(Set(all.map(\.press)).count, 4)
        XCTAssertEqual(Set(all.map(\.landing)).count, 4)
        XCTAssertEqual(Set(all.map(\.shakes)).count, 4)
        for story in all {
            XCTAssertEqual(story.burn - story.press, 0.6, accuracy: 1e-8)
            XCTAssertEqual(story.ignition(at: story.burn - 0.01), 0)
            XCTAssertEqual(story.ignition(at: story.release), 1, accuracy: 1e-7)
            XCTAssertTrue(story.release < story.landing && story.landing < story.shakes.last!)
            XCTAssertEqual(story.chapters.count, 4)
            for (i, c) in story.chapters.enumerated() { XCTAssertEqual(story.chapter(at: c.still), i) }
            if story.name == "Facebook" || story.name == "YouTube" {
                XCTAssertTrue(SocialLanguage.isEnglish(story.text))
            }
        }
        XCTAssertLessThan(all[2].shakes.first!, all[2].press)
    }
    func testReleasedFoldTravelsToTheExactSimulatedOpening() {
        for cut in example {
            let contents = PaperContents(
                seed: cut.seed, count: cut.count, landing: cut.landing, shakes: cut.shakes, duration: cut.duration)
            let first = contents.frame(at: cut.landing)
            let pose = cut.pose(at: cut.landing)
            let shape = pose[2]
            let scrap = pose[4]
            XCTAssertEqual(first[0].x, 0.5, accuracy: 1e-6)
            XCTAssertEqual(scrap.x, shape.x + shape.z * (0.5 - first[0].y) * sin(shape.w), accuracy: 1e-5)
            XCTAssertEqual(scrap.y, shape.y - shape.z * (0.5 - first[0].y) * cos(shape.w), accuracy: 1e-5)
            XCTAssertEqual(scrap.z, shape.z * first[0].w, accuracy: 1e-5)
            XCTAssertEqual(sin(scrap.w), sin(first[1].x), accuracy: 1e-5)
            for i in 0..<864 {
                let t = Double(i) / Double(cut.fps)
                let camera = cut.pose(at: t)
                XCTAssertEqual(camera.count, 8)
                if (cut.release...cut.landing).contains(t) {
                    let hero = camera[4]
                    XCTAssertTrue((0.04...0.96).contains(hero.x), "\(cut.name) \(t) \(hero)")
                    XCTAssertTrue((0.29...1.48).contains(hero.y), "\(cut.name) \(t) \(hero)")
                }
            }
        }
    }
    func testSharedWriterUsesExactPosterTimesAndKeepsStoryData() async throws {
        struct Timeline: MotionTimeline {
            let fps = 48, duration = 0.25
            let text = "展笺"
            let posterTimes = [0.125]
            let paperCorner = "right"
        }
        final class Source: MotionFrameSource {
            var times: [Double] = []
            var posterTimes: [Double] = []
            func frame(at seconds: Double, width: Int, height: Int, bytes: UnsafeMutableRawPointer, stride: Int) throws
            {
                if width == 1080 && height == 1920 {
                    times.append(seconds)
                } else if width == 2160 && height == 3840 {
                    posterTimes.append(seconds)
                } else {
                    XCTFail("Unexpected output dimensions")
                }
                memset(bytes, 200, stride * height)
            }
        }
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let film = Source()
        let story = Timeline()
        try await MotionWriter.write(film, story: story, into: folder) { output in
            try PaperSound.Mix(duration: story.duration).finish(output)
        }
        XCTAssertEqual(film.times, (0..<12).map { Double($0) / 48 })
        XCTAssertEqual(film.posterTimes, story.posterTimes)
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(),
            ["clip.mp4", "slide-01.png", "文案.txt", "分镜.json"].sorted())
        let still = try XCTUnwrap(CGImageSourceCreateWithURL(folder.appending(path: "slide-01.png") as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(still, 0, nil))
        XCTAssertEqual(image.width, 2160)
        XCTAssertEqual(image.height, 3840)
        let json =
            try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appending(path: "分镜.json")))
            as? [String: Any]
        XCTAssertEqual(json?["paperCorner"] as? String, "right")
        XCTAssertEqual(try String(contentsOf: folder.appending(path: "文案.txt"), encoding: .utf8), story.text)
        do {
            try await MotionWriter.write(film, story: story, into: folder) { _ in XCTFail("Reused folder") }
            XCTFail("Replaced existing files")
        } catch {
            XCTAssertEqual(film.times.count, 12)
        }
    }

    func testCompressedMovieKeeps48ExactTimestampsAfterMix() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let raw = folder.appending(path: "test.mp4")
        let final = folder.appending(path: "clip.mp4")
        try await CampaignRenderer.writeVideo(to: raw, size: CGSize(width: 160, height: 256), fps: 48, frames: 48) {
            buf, i in
            CVPixelBufferLockBaseAddress(buf, [])
            defer { CVPixelBufferUnlockBaseAddress(buf, []) }
            memset(
                CVPixelBufferGetBaseAddress(buf), Int32(i * 5),
                CVPixelBufferGetBytesPerRow(buf) * CVPixelBufferGetHeight(buf))
        }
        try await CampaignRenderer.mix(video: raw, soundtrack: CampaignResources.music(for: .calm), into: final)
        for file in [raw, final] {
            let asset = AVURLAsset(url: file)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let track = try XCTUnwrap(tracks.first)
            let scale = try await track.load(.naturalTimeScale)
            XCTAssertEqual(scale % 48, 0, file.lastPathComponent)
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(
                track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            reader.add(output)
            XCTAssertTrue(reader.startReading())
            var count: Int64 = 0
            while let buffer = output.copyNextSampleBuffer() {
                guard CMSampleBufferGetImageBuffer(buffer) != nil else { continue }
                XCTAssertEqual(
                    CMSampleBufferGetPresentationTimeStamp(buffer), CMTime(value: count, timescale: 48),
                    file.lastPathComponent)
                count += 1
            }
            XCTAssertEqual(count, 48)
        }
    }
}
