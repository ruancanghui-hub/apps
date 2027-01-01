import XCTest
@testable import AppShelf

final class ShippingPackageTests: XCTestCase {
    private var base: URL!
    private var product: Product!
    private var draft: ShippingDraft!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let project = base.appending(path: "workspace")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let ws = Workspace(path: project.path, identity: PathTools.identity(project.path))
        product = Product(name: "单个应用", platform: "iOS", bundleID: "app.demo.race", workspaces: [ws], selectedWorkspaceID: ws.id)
        try "version: 1.0.1+19\n".write(to: project.appending(path: "pubspec.yaml"), atomically: true, encoding: .utf8)
        draft = try ShippingDraft.scan(product, products: [product], resource: nil)
        draft.pages.owner = "dev-acct"
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: base)
    }

    private func prepare() async throws -> ShippingPackage {
        try await ShippingPackage.prepare(draft: draft, product: product, products: [product], base: base.appending(path: "Packages"))
    }

    func testOneClickCreatesSeparatePackagesAndBindsTheSixLocalizedLinks() async throws {
        let first = try await prepare()
        let second = try await prepare()
        XCTAssertNotEqual(first.folder, second.folder)
        try first.validate()
        try second.validate()
        XCTAssertEqual(first.manifest.version, "1.0.1")
        XCTAssertEqual(first.manifest.build, "19")
        let text = try String(contentsOf: first.markdown, encoding: .utf8)
        XCTAssertFalse(first.pages.verified)
        XCTAssertFalse(first.manifest.pending.isEmpty)
        XCTAssertFalse(text.contains(base.path))
        XCTAssertEqual(first.pages.agreements.count, 6)
        for row in first.pages.agreements {
            XCTAssertFalse(row.url.isEmpty)
            XCTAssertTrue(text.contains(row.url))
        }
        XCTAssertTrue(first.manifest.files.keys.contains("Pages/index.html"))
        XCTAssertTrue(first.manifest.files.keys.contains("listing.json"))
        try "manual edit".write(to: first.markdown, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try first.validate())
        try second.validate()
    }

    func testPrivateSubmissionCopiesAndDisclosureBoundaries() async throws {
        XCTAssertEqual(draft.submission?.primaryLanguage, "English (U.S.)")
        var legacy = draft!
        legacy.submission = nil
        let old = try JSONEncoder().encode(legacy)
        XCTAssertNil((try JSONSerialization.jsonObject(with: old) as? [String: Any])?["submission"])
        XCTAssertNil(try JSONDecoder().decode(ShippingDraft.self, from: old).submission)
        var review = ShippingSubmission()
        review.signIn = "No"
        review.firstName = "ReviewOnlyName"
        review.lastName = "Example"
        review.phone = "+1 202 555 0199"
        review.email = "review@example.invalid"
        draft.submission = review
        let package = try await prepare()
        try package.validate()
        let short = "上架资料.md"
        XCTAssertEqual(package.manifest.files[short], package.manifest.files[ShippingMediaIndex.filename])
        let record = ShippingRecord(draft: draft, package: package)
        try record.save(base)
        XCTAssertEqual(try ShippingRecord.read(base, product: product)?.draft.submission, review)
        for name in package.manifest.files.keys {
            let url = package.folder.appending(path: name)
            let data = try Data(contentsOf: url)
            let isPrivate = [short, ShippingMediaIndex.filename].contains(name)
            for needle in [review.firstName, review.email, review.phone] {
                XCTAssertEqual(data.range(of: Data(needle.utf8)) != nil, isPrivate, name)
            }
            if isPrivate {
                let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
                XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o600)
            }
        }
    }

    func testStaleDraftCannotReuseReleaseOrSignature() async throws {
        let package = try await prepare()
        var record = ShippingRecord(draft: draft, package: package, ipa: base, binaryDigest: "old", qaConfirmed: true)
        try record.save(base)
        XCTAssertEqual(try ShippingRecord.read(base, product: product), record)
        var other = product!
        other.bundleID = "app.demo.other"
        XCTAssertNil(try ShippingRecord.read(base, product: other))
        other = product
        other.workspaces[0].identity += "-moved"
        XCTAssertNil(try ShippingRecord.read(base, product: other))
        draft.listing.build = "20"
        record.replace(with: draft)
        XCTAssertNil(record.ipa)
        XCTAssertNil(record.package)
        XCTAssertNil(record.binaryDigest)
        XCTAssertFalse(record.qaConfirmed)
        XCTAssertFalse(record.blockers.isEmpty)
    }

    func testPageMergeRequiresVerificationAndPreservesOtherVersions() async throws {
        draft.pages.developer = "Demo Studio"
        draft.pages.email = "support@demo.app"
        draft.pages.privacyZH = String(repeating: "设备进度仅保存在本机。", count: 10)
        draft.pages.termsZH = String(repeating: "请在许可的设备上使用本应用。", count: 10)
        draft.pages.privacyEN = String(repeating: "Progress is stored on your device. ", count: 4)
        draft.pages.termsEN = String(repeating: "Use only on supported devices. ", count: 4)
        var plan = try await prepare().pages
        var item = product!
        let older = Agreement(kind: "技术支持", version: "0.9", url: "https://example.org/help")
        item.agreements = [older]
        XCTAssertThrowsError(try ShippingRecord.mergeVerified(plan, into: &item))
        XCTAssertEqual(item.agreements, [older])
        let before = plan
        plan = try await StorePages.verify(before) { url in
            try Data(contentsOf: before.directory.appending(path: url.lastPathComponent))
        }
        try ShippingRecord.mergeVerified(plan, into: &item)
        XCTAssertEqual(item.agreements.count, 7)
        XCTAssertEqual(item.agreements.first, older)
        XCTAssertTrue(item.agreements.dropFirst().allSatisfy(\.isReady))
        try ShippingRecord.mergeVerified(plan, into: &item)
        XCTAssertEqual(item.agreements.count, 7)
        item.agreements[3].url = "https://example.org/changed"
        let saved = item
        XCTAssertThrowsError(try ShippingRecord.mergeVerified(plan, into: &item))
        XCTAssertEqual(item, saved)
    }

    func testInvalidInputsLeaveNoStagedFoldersOrMisattributedProducts() async throws {
        let output = base.appending(path: "Packages")
        draft.listing.reviewNotes = "/Users/Someone/Library/private"
        do { _ = try await prepare(); XCTFail("Private paths must not be exported") } catch {}
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty)
        draft.listing.reviewNotes = ""
        product.archived = true
        do { _ = try await prepare(); XCTFail("Archived product must not ship") } catch {}
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty)
    }

    func testManifestRejectsIntroducedSymlinkAndCrossLanguageMixup() async throws {
        draft.chinese.recording = base.appending(path: "clip.mov").path
        draft.english = draft.chinese
        let package = try await prepare()
        XCTAssertTrue(package.mediaIssues.contains(where: { $0.contains("相同的源文件") }))
        try FileManager.default.createSymbolicLink(at: package.folder.appending(path: "new"), withDestinationURL: base)
        XCTAssertThrowsError(try package.validate())
    }
}
