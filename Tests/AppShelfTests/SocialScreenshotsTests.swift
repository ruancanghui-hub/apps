import Foundation
import ImageIO
import XCTest

@testable import AppShelf

final class SocialScreenshotsTests: XCTestCase {
    private let simulator = "8E61880D-033F-47E1-A280-0EE8A447C742"
    private let bundle = "com.example.notes"

    private func directory() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("宣传 测试 \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder.resolvingSymlinksInPath()
    }

    private func png(width: Int = 390, height: Int = 844) throws -> Data {
        let image = try XCTUnwrap(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .makeImage())
        let data = NSMutableData()
        let output = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(output, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(output))
        return data as Data
    }

    private func write(_ data: Data, _ path: String, in root: URL) throws {
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
    }

    func testFindsRealScreenshotsOnlyWithinTheSelectedProject() async throws {
        let root = try directory()
        let app = root.appendingPathComponent("笔记")
        let image = try png()
        for path in [
            "docs/app_store_connect/screenshots/01.PNG", "ios/fastlane/screenshots/zh-Hans/iPhone 16/02.png",
            "android/fastlane/metadata/android/zh-CN/images/phoneScreenshots/03.png", "商店截图/04.png",
            "docs/宣传页/广告.png", "build/screenshots/test.png", "screenshots/private/私人.png", "screenshots/.hidden.png",
            "src/images/icon.png",
        ] {
            try write(image, path, in: app)
        }
        try write(try png(width: 512, height: 512), "screenshots/图标.png", in: app)
        try write(Data("not a png".utf8), "screenshots/broken.png", in: app)
        try write(image, "screenshots/other.png", in: root)
        try FileManager.default.createSymbolicLink(
            at: app.appendingPathComponent("screenshots/link.png"),
            withDestinationURL: root.appendingPathComponent("screenshots/other.png"))
        try FileManager.default.createSymbolicLink(
            at: app.appendingPathComponent("应用截图"), withDestinationURL: root.appendingPathComponent("screenshots"))
        var workspace = Workspace(
            path: app.path, root: root.path, openRoot: true, identity: PathTools.identity(app.path))
        let found = await SocialScreenshots.discover(in: workspace)
        XCTAssertEqual(found.first?.lastPathComponent, "01.PNG")
        XCTAssertEqual(found.map(\.lastPathComponent).sorted(), ["01.PNG", "02.png", "03.png", "04.png"])
        workspace.identity = PathTools.identity(root.path)
        let replaced = await SocialScreenshots.discover(in: workspace)
        XCTAssertTrue(replaced.isEmpty)
        let alias = root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: app)
        let linked = await SocialScreenshots.discover(in: Workspace(path: alias.path))
        XCTAssertTrue(linked.isEmpty)
    }

    func testPrivateTemporaryFolderAlias() async throws {
        let root = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try write(try png(), "screenshots/1.png", in: root)
        for path in [root.path, root.resolvingSymlinksInPath().path] {
            let found = await SocialScreenshots.discover(in: Workspace(path: path, identity: PathTools.identity(path)))
            XCTAssertEqual(found.map(\.lastPathComponent), ["1.png"])
        }
    }

    func testDiscoveryReturnsABoundedNaturalSequence() async throws {
        let root = try directory()
        let image = try png()
        for i in (1...15).reversed() { try write(image, "screenshots/screen-\(i).png", in: root) }
        let found = await SocialScreenshots.discover(in: Workspace(path: root.path))
        XCTAssertEqual(found.map(\.lastPathComponent), (1...12).map { "screen-\($0).png" })
    }

    private func devices(count: Int) throws -> Data {
        let ios = (0..<count).map { index in
            ["state": "Booted", "udid": index == 0 ? simulator : UUID().uuidString]
        }
        let watch = [["state": "Booted", "udid": UUID().uuidString]]
        return try JSONSerialization.data(withJSONObject: [
            "devices": [
                "com.apple.CoreSimulator.SimRuntime.iOS-18-0": ios,
                "com.apple.CoreSimulator.SimRuntime.watchOS-11-0": watch,
            ]
        ])
    }

    func testCaptureTargetsOneInstalledAppAndPreservesExistingPages() async throws {
        let file = try directory().appendingPathComponent("截图.png")
        let image = try png()
        var calls: [[String]] = []
        try await SocialScreenshots.capture(bundleID: bundle, into: file, delay: .zero) { args, _ in
            calls.append(args)
            switch args.first {
            case "list": return try self.devices(count: 1)
            case "io":
                let path = try XCTUnwrap(args.last)
                XCTAssertTrue(path.hasSuffix("/screen.png"))
                XCTAssertTrue(PathTools.contains(FileManager.default.temporaryDirectory.path, path))
                try image.write(to: URL(fileURLWithPath: path))
                return Data()
            default: return Data()
            }
        }
        let staged = try XCTUnwrap(calls.last?.last)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged))
        XCTAssertEqual(
            calls,
            [
                ["list", "devices", "--json"], ["get_app_container", simulator, bundle, "app"],
                ["launch", simulator, bundle], ["io", simulator, "screenshot", "--type=png", staged],
            ])
        XCTAssertEqual(try Data(contentsOf: file), image)
        do {
            try await SocialScreenshots.capture(bundleID: bundle, into: file, delay: .zero) { _, _ in
                XCTFail("Existing screenshot must not be overwritten")
                return Data()
            }
            XCTFail("Expected a file conflict")
        } catch SocialScreenshots.Failure.write {}
        XCTAssertEqual(try Data(contentsOf: file), image)
    }

    func testCaptureRejectsAmbiguousDevicesInvalidIDsAndMissingApp() async throws {
        let file = try directory().appendingPathComponent("capture.png")
        for invalid in ["", "--help", "org.example; echo", "com..example", "com.test\nid"] {
            do {
                try await SocialScreenshots.capture(bundleID: invalid, into: file, delay: .zero) { _, _ in
                    XCTFail("Invalid identifier reached simctl")
                    return Data()
                }
                XCTFail("Expected an identifier error")
            } catch SocialScreenshots.Failure.bundle {}
        }
        for count in 0...2 {
            do {
                try await SocialScreenshots.capture(bundleID: bundle, into: file, delay: .zero) { args, failure in
                    if args.first == "list" { return try self.devices(count: count) }
                    XCTAssertEqual(count, 1)
                    XCTAssertEqual(args.first, "get_app_container")
                    throw failure
                }
                XCTFail("Unexpected capture")
            } catch let failure as SocialScreenshots.Failure {
                XCTAssertEqual(failure, [.noDevice, .notInstalled, .multiple][count])
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testInvalidCaptureDoesNotLeaveAnImageFile() async throws {
        let file = try directory().appendingPathComponent("capture.png")
        do {
            try await SocialScreenshots.capture(bundleID: bundle, into: file, delay: .zero) { args, _ in
                if args.first == "list" { return try self.devices(count: 1) }
                if args.first == "io", let path = args.last {
                    try Data("broken".utf8).write(to: URL(fileURLWithPath: path))
                }
                return Data("error".utf8)
            }
            XCTFail("Expected an image error")
        } catch SocialScreenshots.Failure.screenshot {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
}
