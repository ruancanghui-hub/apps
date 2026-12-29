import Foundation
import XCTest

@testable import AppShelf

final class BackupTests: XCTestCase {
    private func root() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("资料 库+\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func sample(_ root: URL) throws -> Catalog {
        let worktree = root.appendingPathComponent("主仓/试用分支")
        let project = worktree.appendingPathComponent("工程")
        let legal = root.appendingPathComponent("独立协议")
        let url = "https://example.org/en/privacy/?locale=en#more"
        for dir in [project, legal] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try Data().write(to: legal.appendingPathComponent("privacy.html"))
        let workspace = Workspace(
            path: project.path, root: worktree.path, openRoot: true, identity: "old-device",
            progress: "手工进度", nextStep: "后续工作", acceptance: "验收内容",
            savedBranch: "feat/app", savedHead: "cafe", savedAt: Date())
        let page = Agreement(
            kind: "隐私政策", language: "en", sourceRoot: legal.path, sourceFile: "privacy.html",
            sourceNote: "发布工作流", url: url, confirmedAt: .now,
            check: .init(status: "可达", code: 200, finalURL: "https://example.org/redirect?token=test"),
            lastAttempt: .init(status: "超时", date: .now))
        let product = Product(
            name: "应用甲", bundleID: "test.dev", iconPath: project.path + "/icon.png",
            favorite: true, lastOpened: .now, preferredTool: .cursor,
            workspaces: [workspace], selectedWorkspaceID: workspace.id, agreements: [page])
        return Catalog(products: [product], roots: [root.path], ignored: ["legal:" + legal.path])
    }

    func testDefaultBackupContainsOnlyAnonymousReferencesAndPublicMetadata() throws {
        let folder = try root()
        let current = try sample(folder)
        let archive = try BackupArchive.make(from: current)
        let data = try archive.encoded()
        let json = String(decoding: data, as: UTF8.self)
        for value in [
            folder.path, "试用分支", "工程", "独立协议", "privacy.html", "手工进度", "验收内容",
            "发布工作流", "后续工作", "feat/app", "old-device", "icon.png", "?token=test",
        ] {
            XCTAssertFalse(json.contains(value), "泄露字段 \(value)")
        }
        XCTAssertEqual(archive.schemaVersion, 1)
        XCTAssertEqual(archive.products.first?.active?.id, current.products.first?.active?.id)
        XCTAssertEqual(archive.products.first?.agreements.first?.url, current.products.first?.agreements.first?.url)
        let decoded = try BackupArchive.decode(data)
        let plan = try RestorePlan(archive: decoded, current: Catalog(), mapping: [:])
        XCTAssertEqual(plan.orphanCount, 2)
        XCTAssertEqual(plan.entries.first?.product.active?.path, "")
        XCTAssertEqual(plan.entries.first?.product.agreements.first?.sourceRoot, "")
        XCTAssertEqual(plan.entries.first?.product.preferredTool, .cursor)
    }

    func testOptionalRelativePathsRebindNestedWorktreeAndSeparateAgreement() throws {
        let origin = try root()
        let other = try root()
        let current = try sample(origin)
        _ = try sample(other)
        let backup = try BackupArchive.make(from: current, notes: true, paths: true)
        let data = try backup.encoded()
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(origin.path))
        let archive = try BackupArchive.decode(data)
        XCTAssertEqual(archive.roots.count, 1)
        let plan = try RestorePlan(archive: archive, current: Catalog(), mapping: ["1": other.path])
        let product = try XCTUnwrap(plan.entries.first?.product)
        XCTAssertEqual(product.active?.path, other.path + "/主仓/试用分支/工程")
        XCTAssertEqual(product.active?.target, other.path + "/主仓/试用分支")
        XCTAssertEqual(product.active?.progress, "手工进度")
        XCTAssertEqual(product.active?.savedBranch, "feat/app")
        XCTAssertEqual(product.active?.identity, PathTools.identity(other.path + "/主仓/试用分支/工程"))
        XCTAssertEqual(product.agreements.first?.sourceRoot, other.path + "/独立协议")
        XCTAssertEqual(product.agreements.first?.sourceFile, "privacy.html")
        XCTAssertEqual(product.agreements.first?.sourceNote, "发布工作流")
        XCTAssertEqual(product.iconPath, other.path + "/主仓/试用分支/工程/icon.png")
        XCTAssertEqual(plan.ignored, ["legal:" + other.path + "/独立协议"])
        XCTAssertEqual(plan.orphanCount, 0)
        XCTAssertEqual(plan.scanRoots, [other.path])
        XCTAssertNil(product.agreements.first?.check)
        XCTAssertNil(product.agreements.first?.lastAttempt)
    }

    func testAnonymousRootsCanBeReboundWithoutExportingRelativePaths() throws {
        let folder = try root()
        let current = try sample(folder)
        let archive = try BackupArchive.make(from: current, notes: true)
        let item = try XCTUnwrap(archive.products.first?.active)
        let assignment = [item.path: folder.path + "/主仓/试用分支/工程", item.root: folder.path + "/主仓/试用分支"]
        let plan = try RestorePlan(archive: archive, current: Catalog(), mapping: assignment)
        XCTAssertEqual(plan.entries.first?.product.active?.target, current.products.first?.active?.target)
        XCTAssertEqual(plan.entries.first?.product.active?.nextStep, "后续工作")
        XCTAssertTrue(plan.scanRoots.isEmpty)
    }

    func testCredentialsAreRedactedEvenWithOptionalFields() throws {
        var current = try sample(root())
        current.products[0].workspaces[0].remoteWeb = "https://demo:example@host.test/u/repo"
        current.products[0].workspaces[0].nextStep = "API_KEY=example-secret"
        current.products[0].agreements[0].url = "https://example.org/privacy?access_%74oken=sensitive-value"
        current.products[0].agreements[0].repoWeb = "https://example.org?x-amz-signature=sensitive-value"
        current.products[0].aliases = "路径：/Users/example/temp"
        let archive = try BackupArchive.make(from: current, notes: true, paths: true)
        let text = try String(decoding: archive.encoded(), as: UTF8.self)
        for value in ["demo:example", "example-secret", "sensitive-value", "/Users/example"] {
            XCTAssertFalse(text.contains(value))
        }
        XCTAssertNil(archive.products.first?.agreements.first?.confirmedAt)
    }

    func testRejectsUnsupportedDamagedOrInconsistentArchives() throws {
        XCTAssertThrowsError(try BackupArchive.decode(Data("broken".utf8)))
        XCTAssertThrowsError(try BackupArchive.decode(Data(#"{"schemaVersion":999}"#.utf8)))
        let original = try BackupArchive.make(from: sample(root()), paths: true)
        var archive = original
        archive.products[0].selectedWorkspaceID = UUID()
        XCTAssertThrowsError(try archive.validate())
        archive = original
        archive.products += archive.products
        XCTAssertThrowsError(try archive.validate())
        archive = original
        archive.products[0].agreements[0].url = "https://demo:password@example.org"
        XCTAssertThrowsError(try archive.validate())
        for invalid in ["/tmp/absolute", "1/../outside", "1//nested", "999/orphan", "1/./test"] {
            archive = original
            archive.products[0].workspaces[0].path = invalid
            XCTAssertThrowsError(try archive.validate())
        }
    }

    func testSymlinksCannotEscapeSelectedRoot() throws {
        let archive = try BackupArchive.make(from: sample(root()), paths: true)
        let replacement = try root()
        let outside = try root()
        _ = try sample(outside)
        try FileManager.default.createSymbolicLink(
            at: replacement.appendingPathComponent("主仓"),
            withDestinationURL: outside.appendingPathComponent("主仓"))
        XCTAssertThrowsError(try RestorePlan(archive: archive, current: Catalog(), mapping: ["1": replacement.path]))
    }

    func testConflictsRequireExplicitSelectionAndLeaveOtherCardsUntouched() throws {
        let current = try sample(root())
        var edited = current
        edited.products[0].name = "修改后"
        edited.products.append(Product(name: "本机其他"))
        let archive = try BackupArchive.make(from: current)
        let plan = try RestorePlan(archive: archive, current: edited, mapping: [:])
        XCTAssertEqual(plan.conflicts, [current.products[0].id])
        XCTAssertEqual(plan.entries.first?.replaces, true)
        XCTAssertThrowsError(try plan.result(selected: []))
        let result = try plan.result(selected: [current.products[0].id])
        XCTAssertEqual(result.products.count, 2)
        XCTAssertEqual(result.products[0].name, "应用甲")
        XCTAssertNotEqual(result.products[0].agreements[0].revision, current.products[0].agreements[0].revision)
        XCTAssertEqual(result.products[1], edited.products[1])
        let sameName = Catalog(products: [Product(name: "应用甲")])
        let second = try RestorePlan(archive: archive, current: sameName, mapping: [:])
        XCTAssertEqual(second.conflicts.count, 1)
        XCTAssertFalse(second.entries[0].replaces)
    }

    func testExistingDirectoryCreatesConflictEvenIfAppWasRenamed() throws {
        let location = try root()
        let current = try sample(location)
        let archive = try BackupArchive.make(from: current, paths: true)
        let path = try XCTUnwrap(current.products[0].active?.path)
        let local = Workspace(path: path, identity: PathTools.identity(path))
        let existing = Product(name: "本机改名", workspaces: [local])
        let plan = try RestorePlan(
            archive: archive, current: Catalog(products: [existing]),
            mapping: ["1": location.path])
        XCTAssertTrue(plan.conflicts.contains(current.products[0].id))
        XCTAssertFalse(plan.entries[0].replaces)
    }

    @MainActor
    func testSourceDirectoryReplacedAfterPreviewDoesNotChangeStore() async throws {
        let folder = try root()
        let store = try LibraryStore(folder: root())
        let archive = try BackupArchive.make(from: sample(folder), paths: true)
        let mapping = ["1": folder.path]
        let preview = try RestorePlan(archive: archive, current: store.library, mapping: mapping)
        let source = folder.appendingPathComponent("独立协议")
        try FileManager.default.moveItem(at: source, to: folder.appendingPathComponent("before"))
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: false)
        try Data().write(to: source.appendingPathComponent("privacy.html"))
        XCTAssertThrowsError(
            try preview.commit(
                to: store, archive: archive, mapping: mapping,
                selected: [archive.products[0].id]))
        XCTAssertEqual(store.library, Catalog())
    }

    @MainActor
    func testOnlyConfirmedUnchangedPreviewIsPersisted() async throws {
        let folder = try root()
        let db = try root()
        let store = LibraryStore(folder: db)
        defer { store.stopRefresh() }
        let current = try sample(folder)
        let archive = try BackupArchive.make(from: current, notes: true, paths: true)
        let mapping = ["1": folder.path]
        let before = try RestorePlan(archive: archive, current: store.library, mapping: mapping)
        XCTAssertTrue(store.products.isEmpty)
        let existing = Product(name: "其他卡片")
        XCTAssertTrue(store.replaceLibrary(products: [existing], roots: [], ignored: []))
        let selection: Set<UUID> = [current.products[0].id]
        XCTAssertThrowsError(try before.commit(to: store, archive: archive, mapping: mapping, selected: selection))
        XCTAssertEqual(store.products, [existing])
        let preview = try RestorePlan(archive: archive, current: store.library, mapping: mapping)
        try preview.commit(to: store, archive: archive, mapping: mapping, selected: selection)
        XCTAssertEqual(store.products.count, 2)
        let reopened = LibraryStore(folder: db)
        XCTAssertEqual(reopened.library, store.library)
        XCTAssertEqual(reopened.products[1].active?.nextStep, "后续工作")
        XCTAssertEqual(reopened.products[1].active?.target, current.products[0].active?.target)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path + "/独立协议/privacy.html"))
    }
}
