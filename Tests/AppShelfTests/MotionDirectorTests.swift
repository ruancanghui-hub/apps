import CoreGraphics
import XCTest

@testable import AppShelf

final class MotionDirectorTests: XCTestCase {
    private func project(_ name: String, actions: [(String, String)], amounts: [Int] = []) -> MotionProject {
        let cues = actions.enumerated().map { i, pair in
            InteractionScan.Signal(
                action: pair.0, subject: pair.1, file: "src/private/LocalTitle.swift", line: i + 10, weight: 96 - i)
        }
        let facts = InteractionScan(signals: cues, filesRead: 4, amounts: amounts, englishName: "Vista")
        let brief = SocialBrief(
            name: name, summary: "", highlights: [], audience: "", link: "", english: .init(name: "Vista"))
        return MotionProject(brief: brief, scan: facts)
    }
    private let actions = [("record", "water"), ("drag", "water"), ("fill", "pet"), ("export", "postcard")]
    func testAllFourPlatformsChooseDifferentLeadsCamerasAndTimelines() throws {
        let movies = project("源泉", actions: actions, amounts: [100, 315, 420, 600]).cuts
        XCTAssertEqual(movies.map(\.name), ["抖音", "Facebook", "快手", "YouTube"])
        XCTAssertEqual(Set(movies.map { $0.chapters[0].effect }).count, 4)
        XCTAssertEqual(Set(movies.map { $0.chapters.map(\.time) }).count, 4)
        XCTAssertEqual(Set(movies.map { $0.chapters.map(\.lens) }).count, 4)
        for movie in movies {
            XCTAssertEqual(movie.chapters.count, 4)
            XCTAssertEqual(movie.chapters.first?.time, 0)
            XCTAssertEqual(movie.fps, 48)
            for (i, beat) in movie.chapters.enumerated() {
                XCTAssertGreaterThan(beat.still, beat.time)
                XCTAssertLessThan(beat.still, i == 3 ? movie.duration : movie.chapters[i + 1].time)
                XCTAssertTrue(actions.contains { $0 == (beat.action, beat.subject) })
            }
            let text = String(decoding: try JSONEncoder().encode(movie), as: UTF8.self)
            XCTAssertFalse(text.contains("LocalTitle"))
            XCTAssertTrue(movie.text.contains("315 mL"))
            XCTAssertFalse(movie.text.contains("250 mL"))
            if movie.style == 1 || movie.style == 3 {
                XCTAssertFalse(SocialLanguage.containsHan(movie.text))
                XCTAssertTrue(movie.chapters.allSatisfy { SocialLanguage.isEnglish($0.title + " " + $0.detail) })
            }
        }
    }

    func testSourceDrivesSelectionEvenWhenBrandIsUnchanged() throws {
        let a = project("Same", actions: actions)
        let b = project(
            "Same", actions: [("record", "audio"), ("draw", "canvas"), ("layout", "card"), ("timer", "timer")])
        let c = project("Renamed", actions: actions)
        XCTAssertEqual(a.cuts.map { $0.chapters.map(\.effect) }, c.cuts.map { $0.chapters.map(\.effect) })
        let other = Set(b.cuts.flatMap(\.chapters).map(\.effect))
        XCTAssertEqual(other, [.sound, .trace, .arrange, .dial])
        XCTAssertFalse(b.cuts.contains { $0.text.contains("mL") })
        XCTAssertFalse(a.cuts.contains { $0.text.contains("mL") })
        XCTAssertNil(a.paper)
        XCTAssertNil(b.paper)
    }

    func testPreviewCannotLeakPrivatePathsOrInterpretBrandAsMarkup() throws {
        let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let name = "../</script><script>injected</script>"
        let app = project(name, actions: [])
        XCTAssertTrue(app.summary.contains("概念片"))
        XCTAssertTrue(app.cuts.flatMap(\.chapters).allSatisfy { $0.action.isEmpty })
        XCTAssertFalse(MotionExport.safeName(name).contains("/"))
        try MotionExport.preview(app.cuts, in: base)
        let html = try String(contentsOf: base.appending(path: "index.html"), encoding: .utf8)
        XCTAssertFalse(html.contains("</script><script>injected"))
        XCTAssertFalse(html.contains("__MOTION_DATA__"))
        XCTAssertTrue(html.contains("textContent = brand"))
    }

    func testAlbumPickerAndNavigationAreNotCameraAndMap() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let code = """
            onTap: () => router.route(home)
            final a = ImagePicker().pickImage(source: ImageSource.gallery);
            onTap: () => list.map(transform)
            """
        try code.write(to: root.appending(path: "main.dart"), atomically: true, encoding: .utf8)
        let scan = await InteractionScan.inspect(.init(path: root.path, identity: PathTools.identity(root.path)))
        XCTAssertTrue(scan.signals.contains { $0.action == "select" && $0.subject == "photo" })
        XCTAssertFalse(scan.signals.contains { $0.action == "capture" || $0.subject == "map" })
    }

    func testEveryProceduralLayerRendersAndCanBeScrubbed() throws {
        let project = project("Echo", actions: [])
        for effect in MotionEffect.allCases where effect != .paper {
            let chapters = (0..<4).map { i in
                MotionShot(
                    time: 4.5 * Double(i), title: "Echo", still: 4.5 * Double(i) + 1.7, camera: "Follow",
                    effect: effect, detail: "A closer look")
            }
            let cut = MotionCut(
                platform: .youtube, brand: "Echo", title: "Motion", body: "Sample", chapters: chapters, style: 3)
            let scene = try MotionFilm(project: project, cut: cut)
            func sample(_ time: Double) throws -> Data {
                let image = try scene.still(at: time, width: 180)
                XCTAssertEqual(image.height, 320)
                return try XCTUnwrap(image.dataProvider?.data) as Data
            }
            let first = try sample(0.47)
            XCTAssertNotEqual(first, try sample(2.91), "\(effect)")
            XCTAssertEqual(first, try sample(0.47), "\(effect)")
        }
    }
}
