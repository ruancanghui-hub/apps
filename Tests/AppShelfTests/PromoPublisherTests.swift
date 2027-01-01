import AppKit
import XCTest

@testable import AppShelf

final class PromoPublisherTests: XCTestCase {
    private var root: URL!
    private var site: URL { root.appending(path: "shell") }
    private var icons: URL { root.appending(path: "icons") }
    private var publicRoot: URL { root.appending(path: "public/v1") }
    private var pointerURL: URL { publicRoot.appending(path: "current.json") }
    private var remoteIcon: URL { publicRoot.appending(path: "releases/r1/icons/berry.png") }
    private var catalog: PromoCatalog {
        PromoCatalog(
            version: "r1", developer: "试验室", feedback: "",
            views: ["orchard/ios-main": [PromoSection(category: .game, items: ["berry"])]],
            items: [
                "berry": PromoItem(
                    name: "草莓对对碰", summary: "连接同色草莓", icon: "icons/berry.png",
                    destinations: ["ios-main": PromoDestination(store: "appstore", id: "123456789", market: "cn")])
            ])
    }

    private func publisher() throws -> PromoPublisher {
        try PromoPublisher(root: publicRoot, site: site, icons: icons)
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        for folder in [site, icons] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        for file in ["index.html", "app.js", "style.css", "private-token"] {
            try Data(file.utf8).write(to: site.appending(path: file))
        }
        let canvas = try XCTUnwrap(
            CGContext(
                data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        canvas.setFillColor(CGColor(red: 0.7, green: 0.2, blue: 0.3, alpha: 1))
        canvas.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(canvas.makeImage()))
        var png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        png.append(Data("private-token".utf8))
        try png.write(to: icons.appending(path: "berry.png"))
        try png.write(to: icons.appending(path: "unreferenced.png"))
    }

    override func tearDownWithError() throws {
        if let root { try FileManager.default.removeItem(at: root) }
        try super.tearDownWithError()
    }

    private func rejected(_ operation: () async throws -> Void, line: UInt = #line) async {
        do {
            try await operation()
            XCTFail("Unexpected success", line: line)
        } catch {}
    }

    func testLocalPublishRoundTripWhitelistsShellAndStripsPNGMetadata() async throws {
        let service = try publisher()
        let receipt = try await service.publish(catalog, expected: nil)
        XCTAssertTrue(receipt.verified)
        XCTAssertEqual(receipt.pointer, PromoPointer(version: "r1"))
        let result = try await service.verify(receipt.pointer)
        XCTAssertEqual(result, catalog)
        XCTAssertEqual(
            Set(try FileManager.default.contentsOfDirectory(atPath: publicRoot.path)),
            ["app.js", "style.css", "index.html", "releases", "current.json"])
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: remoteIcon.deletingLastPathComponent().path),
            ["berry.png"])
        let image = try Data(contentsOf: remoteIcon)
        XCTAssertNil(image.range(of: Data("private-token".utf8)))
        XCTAssertNil(image.range(of: Data("eXIf".utf8)))
        XCTAssertEqual(NSBitmapImageRep(data: image)?.pixelsWide, 32)
    }

    func testPausePersistsAcrossReleaseRollbackAndStaleAttempts() async throws {
        let service = try publisher()
        let first = try await service.publish(catalog, expected: nil)
        var second = catalog
        second.version = "r2"
        second.items["berry"]?.summary = "已更新"
        let active = try await service.publish(second, expected: first.pointer)
        let stopped = try await service.updateBlocks(
            items: ["berry/ios-main"], sources: ["orchard/ios-main"], expected: active.pointer)
        XCTAssertTrue(stopped.verified)
        await rejected { _ = try await service.updateBlocks(items: [], sources: [], expected: active.pointer) }
        await rejected { _ = try await service.publish(catalog, expected: first.pointer) }
        await rejected { _ = try await service.publish(catalog, expected: nil) }
        let history = try await service.catalog(version: "r1")
        let rollback = try await service.publish(history, expected: stopped.pointer)
        XCTAssertTrue(rollback.verified)
        XCTAssertEqual(rollback.pointer.blockedItems, ["berry/ios-main"])
        XCTAssertEqual(rollback.pointer.blockedSources, ["orchard/ios-main"])
        let restored = try await service.verify(rollback.pointer)
        XCTAssertEqual(restored, catalog)
        let resumed = try await service.updateBlocks(items: [], sources: [], expected: rollback.pointer)
        XCTAssertEqual(resumed.pointer, first.pointer)
    }

    func testBeforeSwitchFailuresKeepOldVersionAndPartialUploadCanRetry() async throws {
        let service = try publisher()
        let initial = try await service.publish(catalog, expected: nil)
        var next = catalog
        next.version = "r2"
        for fault in [Fault.interrupted, .wrongReadback] {
            let broken = PromoPublisher(store: Faults(root: publicRoot, fault: fault), site: site, icons: icons)
            await rejected { _ = try await broken.publish(next, expected: initial.pointer) }
            let current = try await service.verify(initial.pointer)
            XCTAssertEqual(current, catalog)
        }
        let retry = try await service.publish(next, expected: initial.pointer)
        XCTAssertTrue(retry.verified)
    }

    func testConcurrentPauseBetweenReadAndCommitWinsAcrossWriters() async throws {
        let service = try publisher()
        let first = try await service.publish(catalog, expected: nil)
        var next = catalog
        next.version = "r2"
        let other = PromoPublisher(store: Faults(root: publicRoot, fault: .pauseDuringWrite), site: site, icons: icons)
        await rejected { _ = try await other.publish(next, expected: first.pointer) }
        let current = try await service.current()
        XCTAssertEqual(current, PromoPointer(version: "r1", blockedItems: ["berry/ios-main"]))
    }

    func testUncertainFinalWriteNeverReportedVerified() async throws {
        for fault in [Fault.lostResponse, .lostVerification] {
            let broken = PromoPublisher(store: Faults(root: publicRoot, fault: fault), site: site, icons: icons)
            let expected = try await publisher().current()
            let receipt = try await broken.publish(catalog, expected: expected)
            XCTAssertFalse(receipt.verified)
            let restored = try await publisher().verify(receipt.pointer)
            XCTAssertEqual(restored, catalog)
        }
    }

    func testFreshMacRestoresOnlyReferencedImagesWithoutOverwritingFiles() async throws {
        let service = try publisher()
        let first = try await service.publish(catalog, expected: nil)
        let copy = root.appending(path: "fresh")
        let other = try PromoPublisher(root: publicRoot, site: site, icons: copy)
        let verified = try await other.verify(first.pointer)
        try await other.downloadIcons(verified)
        let local = copy.appending(path: "berry.png")
        XCTAssertEqual(try Data(contentsOf: local), try Data(contentsOf: remoteIcon))
        let privateData = Data("unrelated".utf8)
        try privateData.write(to: local)
        await rejected { try await other.downloadIcons(verified) }
        XCTAssertEqual(try Data(contentsOf: local), privateData)
    }

    func testMalformedPathsMetadataAndSymbolicLinksAreRejectedBeforeActivation() async throws {
        let service = try publisher()
        for path in ["icons/../../private.png", "/tmp/berry.png", "icons/berry.png\n", "http://example.org/a.png"] {
            var invalid = catalog
            invalid.items["berry"]?.icon = path
            await rejected { _ = try await service.publish(invalid, expected: nil) }
        }
        await rejected { _ = try await service.catalog(version: "../../outside") }
        var privateFields = catalog
        privateFields.items["berry"]?.summary = "/Users/test/secret.swift"
        await rejected { _ = try await service.publish(privateFields, expected: nil) }
        let name = icons.appending(path: "berry.png")
        try FileManager.default.removeItem(at: name)
        try FileManager.default.createSymbolicLink(
            at: name, withDestinationURL: icons.appending(path: "unreferenced.png"))
        await rejected { _ = try await service.publish(self.catalog, expected: nil) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: pointerURL.path))
    }

    func testExistingWebsiteAndPriorReleasesAreImmutable() async throws {
        let service = try publisher()
        try FileManager.default.createDirectory(at: publicRoot, withIntermediateDirectories: true)
        let page = publicRoot.appending(path: "index.html")
        let otherSite = Data("existing".utf8)
        try otherSite.write(to: page)
        await rejected { _ = try await service.publish(self.catalog, expected: nil) }
        XCTAssertEqual(try Data(contentsOf: page), otherSite)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: publicRoot.path), ["index.html"])
        try FileManager.default.removeItem(at: page)
        let first = try await service.publish(catalog, expected: nil)
        var changed = catalog
        changed.items["berry"]?.name = "未审核名称"
        await rejected { _ = try await service.publish(changed, expected: first.pointer) }
        let original = try await service.verify(first.pointer)
        XCTAssertEqual(original, catalog)
    }

    func testInvalidManifestCannotBeConfirmedButEmergencyStopWorks() async throws {
        let service = try publisher()
        let initial = try await service.publish(catalog, expected: nil)
        let manifest = publicRoot.appending(path: "releases/r1/catalog.json")
        var data = try JSONEncoder().encode(catalog)
        data.removeLast()
        data.append(Data(#","extra":"private"}"#.utf8))
        try data.write(to: manifest)
        await rejected { _ = try await service.verify(initial.pointer) }
        let stopped = try await service.updateBlocks(
            items: [], sources: ["orchard/ios-main"], expected: initial.pointer)
        XCTAssertTrue(stopped.verified)
        await rejected { _ = try await service.updateBlocks(items: ["x/web"], sources: [], expected: stopped.pointer) }
    }

    func testHTTPSUsesPublicReadsConditionalAuthenticatedWritesAndNoRedirects() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ObjectProtocol.self]
        let transport = try PromoHTTPS(
            root: XCTUnwrap(URL(string: "https://mock.invalid/v1/")), token: "test-token", configuration: config)
        let old = try await transport.read("current.json")
        XCTAssertEqual(old?.etag, #""r1""#)
        await rejected { _ = try await transport.read("releases/html/catalog.json") }
        let body = Data("new".utf8)
        try await transport.write(body, to: "current.json", replacing: old)
        try await transport.write(body, to: "releases/r2/catalog.json", replacing: nil)
        await rejected { _ = try await transport.read("redirect") }
        await rejected { try await transport.write(body, to: "current.json", replacing: PromoObject(data: body)) }
        let weak = PromoObject(data: body, etag: #"W/"r1""#)
        await rejected { try await transport.write(body, to: "current.json", replacing: weak) }
        let stale = PromoObject(data: body, etag: #""old""#)
        await rejected { try await transport.write(body, to: "current.json", replacing: stale) }
        for address in ["http://mock.invalid/v1/", "https://mock.invalid/v1/?key=abc", "https://user@mock.invalid/v1/"]
        {
            XCTAssertThrowsError(try PromoHTTPS(root: XCTUnwrap(URL(string: address)), token: "token"))
        }
    }
}

private enum Fault { case interrupted, wrongReadback, pauseDuringWrite, lostResponse, lostVerification }

private actor Faults: PromoTransport {
    let folder: PromoFolder
    let fault: Fault
    var switched = false

    init(root: URL, fault: Fault) {
        self.folder = PromoFolder(root: root)
        self.fault = fault
    }

    func read(_ path: String) async throws -> PromoObject? {
        if fault == .lostVerification, switched { throw URLError(.timedOut) }
        let value = try await folder.read(path)
        if fault == .wrongReadback, path == "releases/r2/catalog.json", value != nil {
            return PromoObject(data: Data("wrong".utf8))
        }
        return value
    }

    func write(_ bytes: Data, to path: String, replacing existing: PromoObject?) async throws {
        if fault == .interrupted, path == "releases/r2/catalog.json" { throw URLError(.networkConnectionLost) }
        if fault == .pauseDuringWrite, path == "current.json" {
            let stop = PromoPointer(version: "r1", blockedItems: ["berry/ios-main"])
            try await folder.write(JSONEncoder().encode(stop), to: path, replacing: existing)
        }
        try await folder.write(bytes, to: path, replacing: existing)
        if path == "current.json" {
            switched = true
            if fault == .lostResponse { throw URLError(.timedOut) }
        }
    }
}

private final class ObjectProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let auth = request.value(forHTTPHeaderField: "Authorization")
        let match = request.value(forHTTPHeaderField: "If-Match")
        let noMatch = request.value(forHTTPHeaderField: "If-None-Match")
        let status: Int
        switch (request.httpMethod, url.path) {
        case ("GET", "/v1/current.json") where auth == nil: status = 200
        case ("GET", "/v1/releases/html/catalog.json") where auth == nil: status = 200
        case ("GET", "/v1/redirect"): status = 307
        case ("PUT", "/v1/current.json") where auth == "Bearer test-token" && noMatch == nil:
            status = match == #""r1""# ? 204 : 412
        case ("PUT", "/v1/releases/r2/catalog.json")
        where auth == "Bearer test-token" && noMatch == "*" && match == nil:
            status = 201
        default: status = 400
        }
        guard
            let reply = HTTPURLResponse(
                url: url, statusCode: status, httpVersion: "HTTP/1.1",
                headerFields: [
                    "ETag": #""r1""#, "Content-Type": url.path.contains("/html/") ? "text/html" : "application/json",
                ])
        else { return }
        client?.urlProtocol(self, didReceive: reply, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }
}
