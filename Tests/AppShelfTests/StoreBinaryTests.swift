import Foundation
import XCTest

@testable import AppShelf

final class StoreBinaryTests: XCTestCase {
    private let listing = StoreListing(bundleID: "com.example.store", version: "1.0", build: "15")
    private var info: [String: Any] {
        [
            "CFBundleIdentifier": listing.bundleID, "CFBundleShortVersionString": listing.version,
            "CFBundleVersion": listing.build,
            "CFBundleExecutable": "Example", "CFBundlePackageType": "APPL", "CFBundleSupportedPlatforms": ["iPhoneOS"],
        ]
    }

    func testMatchingIOSBundleRequired() throws {
        XCTAssertEqual(try StoreBinary.checkInfo(info, listing: listing), "Example")
        for (key, value) in [
            ("CFBundleIdentifier", "com.example.other" as Any), ("CFBundleVersion", "015"),
            ("CFBundleShortVersionString", "1.0.0"), ("CFBundlePackageType", "FMWK"),
            ("CFBundleSupportedPlatforms", ["iPhoneSimulator"]), ("CFBundleExecutable", "../../other"),
            ("CFBundleExecutable", "*"), ("CFBundleExecutable", "file[01]"),
        ] {
            var wrong = info
            wrong[key] = value
            XCTAssertThrowsError(try StoreBinary.checkInfo(wrong, listing: listing), key)
        }
    }

    func testSinglePayloadWithNoTraversalLinksOrCollisions() throws {
        let row = "-rw-r--r--  0 501 0 48 Jan 1 11:53 "
        let root = "Payload/Example.app/"
        let info = row + root + "Info.plist\n"
        let valid = try StoreBinary.Index(info + row + root + "PlugIns/Example.appex/Info.plist")
        XCTAssertEqual(valid.main, root)
        XCTAssertEqual(valid.files.count, 2)
        for path in [
            root + "Info.plist", root + "INFO.PLIST", "Payload/Second.app/Info.plist", root + "../../escape",
            "/etc/passwd", "..\\..\\example", "Payload/A*.app/Info.plist", "Payload//Example.app/asset", "./other",
        ] {
            XCTAssertThrowsError(try StoreBinary.Index(info + row + path), path)
        }
        XCTAssertThrowsError(
            try StoreBinary.Index(info + "lrwxrwxrwx 0 501 0 10 Jan 1 11:53 " + root + "alias -> Info.plist"))
        XCTAssertThrowsError(try StoreBinary.Index(""))
    }

    func testDistributionProfileRequiresMatchingTeamCertificateAndApp() throws {
        let cert = Data([1, 2, 3])
        let team = "TEAM000123"
        let claims: [String: Any] = [
            "application-identifier": "PREFIX0001." + listing.bundleID, "com.apple.developer.team-identifier": team,
            "get-task-allow": false,
        ]
        let signing = StoreBinary.Signing(team: team, entitlements: claims, certificate: cert)
        let valid: [String: Any] = [
            "ExpirationDate": Date().addingTimeInterval(1000), "Platform": ["iOS"],
            "ApplicationIdentifierPrefix": ["PREFIX0001"],
            "TeamIdentifier": [team], "DeveloperCertificates": [cert], "Entitlements": claims,
        ]
        try StoreBinary.checkProfile(valid, signing: signing, id: listing.bundleID)
        XCTAssertThrowsError(try StoreBinary.checkProfile(valid, signing: signing, id: "com.example.other"))
        for (key, value) in [
            ("ExpirationDate", Date.distantPast as Any), ("Platform", ["tvOS"]), ("TeamIdentifier", ["OTHERTEAM"]),
            ("DeveloperCertificates", [Data([4])]), ("ProvisionsAllDevices", true), ("ProvisionedDevices", ["device"]),
            ("ApplicationIdentifierPrefix", ["WRONG"]), ("Entitlements", ["get-task-allow": true]),
        ] {
            var wrong = valid
            wrong[key] = value
            XCTAssertThrowsError(try StoreBinary.checkProfile(wrong, signing: signing, id: listing.bundleID), key)
        }
        var debugClaims = claims
        debugClaims["get-task-allow"] = true
        let debug = StoreBinary.Signing(team: team, entitlements: debugClaims, certificate: cert)
        XCTAssertThrowsError(try StoreBinary.checkProfile(valid, signing: debug, id: listing.bundleID))
    }

    func testRealZipIsInspectedReadOnlyAndUnsignedProfileRejected() async throws {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appending(path: UUID().uuidString)
        let bundle = directory.appending(path: "Payload/示例 App.app")
        try fm.createDirectory(at: bundle, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: directory) }
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
        try data.write(to: bundle.appending(path: "Info.plist"))
        try data.write(to: bundle.appending(path: "embedded.mobileprovision"))
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = directory
        zip.arguments = ["-qry", "example.ipa", "Payload"]
        try zip.run()
        zip.waitUntilExit()
        XCTAssertEqual(zip.terminationStatus, 0)
        let ipa = directory.appending(path: "example.ipa")
        let original = try Data(contentsOf: ipa)
        try fm.removeItem(at: directory.appending(path: "Payload"))
        var wrong = listing
        wrong.build = "16"
        do {
            try await StoreBinary.validate(ipa: ipa, listing: wrong)
            XCTFail("unexpected build")
        } catch { XCTAssertTrue(error.localizedDescription.contains("构建号"), error.localizedDescription) }
        do {
            try await StoreBinary.validate(ipa: ipa, listing: listing)
            XCTFail("unsigned profile")
        } catch { XCTAssertTrue(error.localizedDescription.contains("描述文件"), error.localizedDescription) }
        XCTAssertEqual(try Data(contentsOf: ipa), original)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: directory.path), ["example.ipa"])
        let link = directory.appending(path: "link.ipa")
        try fm.createSymbolicLink(at: link, withDestinationURL: ipa)
        do {
            try await StoreBinary.validate(ipa: link, listing: listing)
            XCTFail("linked archive")
        } catch { XCTAssertTrue(error.localizedDescription.contains("本机导出"), error.localizedDescription) }
    }
}
