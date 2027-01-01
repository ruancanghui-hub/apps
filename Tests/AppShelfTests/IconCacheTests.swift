import AppKit
import XCTest

@testable import AppShelf

final class IconCacheTests: XCTestCase {
    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    private func draw(_ url: URL, width: Int = 600, height: Int = 300) throws {
        let bitmap = try XCTUnwrap(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.setFillColor(CGColor(red: 0.1, green: 0.5, blue: 1, alpha: 1))
        bitmap.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(bitmap.makeImage())
        let data = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try data.write(to: url, options: .atomic)
    }

    @MainActor func testRepeatedRequestsShareWorkAndRemountGetsImageSynchronously() async throws {
        let root = try folder()
        let url = root.appendingPathComponent("example.png")
        try draw(url)
        let cache = IconCache(directory: root.appendingPathComponent("cache"))
        let slot = cache.slot(for: url.path)
        let first = try XCTUnwrap(cache.request(slot))
        XCTAssertEqual(first, cache.request(cache.slot(for: url.path)))
        await first.value
        let image = try XCTUnwrap(slot.image)
        XCTAssertEqual(image.width, 128)
        XCTAssertEqual(image.height, 64)
        XCTAssertTrue(cache.slot(for: url.path).image === image)
        XCTAssertNil(cache.request(slot))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("cache").path))
    }

    @MainActor func testRestartRestoresFromDiskEvenWhenSourceIsOffline() async throws {
        let root = try folder()
        let url = root.appendingPathComponent("单独图标.png")
        let directory = root.appendingPathComponent("icons")
        try draw(url)
        let first = IconCache(directory: directory)
        first.prepare([url.path])
        await first.request(first.slot(for: url.path))?.value
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 1)
        let file = try XCTUnwrap(files.first)
        XCTAssertFalse(file.lastPathComponent.contains("单独图标"))
        XCTAssertNil(try Data(contentsOf: file).range(of: Data(url.path.utf8)))
        try FileManager.default.removeItem(at: url)
        let second = IconCache(directory: directory)
        second.prepare([url.path])
        let slot = second.slot(for: url.path)
        await second.request(slot)?.value
        XCTAssertEqual(slot.image?.width, 128)
        XCTAssertEqual(slot.image?.height, 64)
    }

    @MainActor func testReplacingIconAtSamePathAndRepairingCorruptCache() async throws {
        let root = try folder()
        let url = root.appendingPathComponent("shared.png")
        let directory = root.appendingPathComponent("icons")
        try draw(url)
        let cache = IconCache(directory: directory)
        cache.prepare([url.path])
        let slot = cache.slot(for: url.path)
        await cache.request(slot)?.value
        let original = try XCTUnwrap(slot.image)
        await cache.request(slot, force: true)?.value
        XCTAssertTrue(slot.image === original)
        try draw(url, width: 300, height: 600)
        let update = cache.request(slot, force: true)
        XCTAssertTrue(slot.image === original)
        await update?.value
        XCTAssertEqual(slot.image?.width, 64)
        XCTAssertEqual(slot.image?.height, 128)
        let urlOnDisk = try XCTUnwrap(
            FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil
            ).first)
        try Data("broken".utf8).write(to: urlOnDisk)
        let another = IconCache(directory: directory)
        another.prepare([url.path])
        let restored = another.slot(for: url.path)
        await another.request(restored)?.value
        XCTAssertEqual(restored.image?.width, 64)
        XCTAssertGreaterThan(try Data(contentsOf: urlOnDisk).count, 6)
    }

    @MainActor func testPruningOnlyRemovesUnreferencedThumbnails() async throws {
        let root = try folder()
        let a = root.appendingPathComponent("a.png")
        let b = root.appendingPathComponent("b.png")
        try draw(a)
        try draw(b)
        let directory = root.appendingPathComponent("icons")
        let cache = IconCache(directory: directory)
        cache.prepare([a.path, b.path])
        for path in [a.path, b.path] { await cache.request(cache.slot(for: path))?.value }
        func count() throws -> Int { try FileManager.default.contentsOfDirectory(atPath: directory.path).count }
        XCTAssertEqual(try count(), 2)
        let old = cache.slot(for: a.path)
        cache.prepare([b.path])
        let deadline = ContinuousClock.now + .seconds(3)
        while try count() != 1, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(try count(), 1)
        XCTAssertFalse(cache.slot(for: a.path) === old)
        XCTAssertNotNil(cache.slot(for: b.path).image)
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.path))
    }

    @MainActor func testMemoryLimitAndNegativeCacheDoNotMixPaths() async throws {
        let root = try folder()
        let a = root.appendingPathComponent("a.png")
        let b = root.appendingPathComponent("b.png")
        try draw(a)
        let cache = IconCache(directory: root.appendingPathComponent("icons"), limit: 1)
        let first = cache.slot(for: a.path)
        await cache.request(first)?.value
        XCTAssertNotNil(first.image)
        let second = cache.slot(for: b.path)
        await cache.request(second)?.value
        XCTAssertNil(second.image)
        XCTAssertNil(cache.request(second))
        XCTAssertFalse(first === cache.slot(for: a.path))
        XCTAssertNil(cache.request(cache.slot(for: "not-an-absolute-path")))
    }
}
