import AVFoundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import AppShelf

final class ShippingMediaIndexTests: XCTestCase {
    private var folder: URL!
    private let fm = FileManager.default
    private let listingName = ShippingMediaIndex.filename

    override func setUpWithError() throws {
        folder = fm.temporaryDirectory.resolvingSymlinksInPath().appending(path: UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("# 原始资料\n".utf8).write(to: folder.appending(path: listingName))
    }

    override func tearDownWithError() throws {
        if let folder { try fm.removeItem(at: folder) }
    }

    private func path(_ relative: String) throws -> URL {
        let file = folder.appending(path: relative)
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        return file
    }

    private func image(_ relative: String, _ width: Int, _ height: Int) throws {
        let file = try path(relative)
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: SocialArtwork.colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let type = file.pathExtension == "jpg" ? UTType.jpeg : .png
        let output = try XCTUnwrap(CGImageDestinationCreateWithURL(file as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(output, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(output))
    }

    private func listing() throws -> String {
        try String(contentsOf: folder.appending(path: listingName), encoding: .utf8)
    }

    func testEachArtifactUsesOnePortableLinkAndReportsActualDimensions() async throws {
        for path in ["index.html", "Pages/index.html", "listing.json", "准备检查.md",
                     "creative/prompts-zh-Hans.md", "creative/prompts-en.md", "creative/specs-check.md",
                     "creative/storyboards.md", "creative/rendered-storyboards.md"] {
            try Data("file".utf8).write(to: self.path(path))
        }
        // Pad is first, in landscape, and the phone gallery is incomplete.
        try image("media/zh-Hans/screenshots/01.png", 1024, 768)
        try image("media/zh-Hans/screenshots/02.png", 390, 844)
        try image("media/en-US/screenshots/01.png", 1320, 2868)
        try image("creative/zh-Hans/screenshots/iPhone/01.png", 1206, 2622)
        try image("creative/zh-Hans/8K/iPhone/01.jpg", 384, 768)
        try image("creative/en/screenshots/iPad/01.png", 768, 1024)
        try image("creative/en/screenshots/DuoOuter/01.png", 699, 1017)
        try image("creative/en/creative/search.png", 1920, 1280)
        try image("creative/en/creative/header.png", 1920, 823)
        try image("creative/en/previews/iPhone-Duo-5s.png", 886, 1920)
        // Render outside the package, just like ShippingCreative. AVFoundation
        // can leave temporary sidecars beside the movie until the pool drains.
        let source = folder.deletingLastPathComponent().appending(path: UUID().uuidString)
        try fm.createDirectory(at: source, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: source) }
        let preview = source.appending(path: "preview.mp4")
        try await CampaignRenderer.writeVideo(to: preview, size: CGSize(width: 360, height: 780), fps: 30, frames: 3) { buffer, _ in
            CVPixelBufferLockBaseAddress(buffer, [])
            defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
            memset(CVPixelBufferGetBaseAddress(buffer), 30, CVPixelBufferGetBytesPerRow(buffer) * 780)
        }
        for copy in ["media/en-US/previews/iPhone-Duo.mp4", "creative/en/previews/iPhone-Duo.mp4", "creative/en/creative/header.mp4",
                     "creative/en/level4-reference/search.mp4"] {
            try fm.copyItem(at: preview, to: path(copy))
        }
        let files = Set(try ShippingManifest.inventory(folder).keys)
        try await ShippingMediaIndex.append(in: folder, files: files, devices: ["iPhone", "iPad"])
        let text = try listing()
        for file in files where file != listingName {
            XCTAssertEqual(text.components(separatedBy: "[\(file)](\(file))").count, 2, file)
        }
        XCTAssertTrue(text.hasPrefix("# 原始资料\n"))
        XCTAssertFalse(text.contains(folder.path))
        XCTAssertTrue(text.contains("App 预览 · 360 × 780 px"))
        XCTAssertTrue(text.contains("商店截图 1 · 1024 × 768 px"))
        XCTAssertTrue(text.contains("商店截图 1 · 390 × 844 px"))
        XCTAssertTrue(text.contains("iPhone 宣传图 01 · 1206 × 2622 px"))
        XCTAssertTrue(text.contains("待补 3 张"))
        XCTAssertFalse(text.contains("尺寸待核验"))
        XCTAssertFalse(text.contains("creative/zh-Hans/creative/search.png"))
        XCTAssertTrue(text.contains("## 上架包文件"))
        try await ShippingMediaIndex.append(in: folder, files: files, devices: ["iPhone", "iPad"])
        XCTAssertEqual(try listing(), text)
    }

    func testMissingUnexpectedAndSymlinkPathsCannotGenerateLinks() async throws {
        let prompt = try path("creative/prompts-en.md")
        try Data("present".utf8).write(to: prompt)
        let excluded = ["creative/prompts-zh-Hans.md", "creative/zh-Hans/creative/header.png", "media/en-US/screenshots/01.png",
                        "../private", "creative/en/creative/](https://example.org).png", "creative/待补素材.md"]
        try fm.createSymbolicLink(at: path(excluded[1]), withDestinationURL: prompt)
        try fm.createSymbolicLink(at: path(excluded[2]), withDestinationURL: prompt)
        try await ShippingMediaIndex.append(in: folder, files: Set([listingName, "creative/prompts-en.md"] + excluded), devices: ["iPad"])
        let text = try listing()
        for missing in excluded { XCTAssertFalse(text.contains(missing), missing) }
        XCTAssertTrue(text.contains("[creative/prompts-en.md](creative/prompts-en.md)"))
        XCTAssertTrue(text.contains("待补 iPad"))
        XCTAssertFalse(text.contains("iPhone"))
        XCTAssertFalse(text.contains("## 上架包文件"))
    }

    func testPrepareIncludesMediaIndexInTheManifestAndDoesNotPublishIt() async throws {
        let workspace = Workspace(path: folder.path, identity: PathTools.identity(folder.path))
        let product = Product(name: "日记", platform: "iOS", bundleID: "org.example.diary",
                              workspaces: [workspace], selectedWorkspaceID: workspace.id)
        let draft = ShippingDraft(workspaceID: workspace.id, path: folder.path, identity: workspace.identity,
                                  listing: .init(bundleID: product.bundleID, version: "1.0", build: "1"), pages: .init())
        let package = try await ShippingPackage.prepare(draft: draft, product: product, products: [product],
                                                        base: folder.appending(path: "Packages"))
        try package.validate()
        let text = try String(contentsOf: package.markdown, encoding: .utf8)
        XCTAssertTrue(text.contains("## 宣传图与视频路径"))
        XCTAssertTrue(text.contains("[creative/待补素材.md](creative/待补素材.md)"))
        XCTAssertTrue(text.contains("[Pages/index.html](Pages/index.html)"))
        XCTAssertTrue(text.contains("待补 4 张"))
        XCTAssertFalse(text.contains("](media/"))
        XCTAssertFalse(text.contains(folder.path))
        let page = try String(contentsOf: package.pages.previewURL, encoding: .utf8)
        XCTAssertFalse(page.contains("creative/"))
        XCTAssertFalse(page.contains("宣传图与视频路径"))
        XCTAssertEqual(package.manifest.files[listingName], try ShippingManifest.digest(package.markdown))
    }
}
