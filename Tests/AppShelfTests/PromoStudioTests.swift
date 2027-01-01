import AppKit
import XCTest

@testable import AppShelf

final class PromoStudioTests: XCTestCase {
    @MainActor private func workspace(demo: Bool = false) async throws -> PromoWorkspace {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let model = PromoWorkspace(folder: root, demo: demo)
        await model.load()
        XCTAssertTrue(model.ready, model.error)
        return model
    }

    @MainActor private func done(_ workspace: PromoWorkspace) async throws {
        for _ in 0..<300 where workspace.busy { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(workspace.busy)
        XCTAssertEqual(workspace.error, "")
    }

    @MainActor func testProductReferenceAndFragmentSurviveReopen() async throws {
        let model = try await workspace()
        var product = Product(name: "新应用", iconPath: "/Users/private/icon.png")
        model.book.add(product)
        product.name = "重命名"
        product.workspaces.append(Workspace(path: "/Users/private"))
        model.book.add(product)
        XCTAssertEqual(model.book.draft.resources.count, 1)
        model.book.address = "https://studio.test/v1/"
        let first = try XCTUnwrap(model.book.draft.resources.first)
        let link = model.book.link(first, .ios)
        XCTAssertEqual(link, "https://studio.test/v1/#s=\(first.code)&c=ios-main&p=home")
        model.book.draft.resources[0].name = "公开名称"
        model.book.draft.resources[0][.ios].source = true
        model.book.draft[source: first.key(.ios)].first = .game
        model.flush()
        let restored = PromoWorkspace(folder: model.files.folder)
        await restored.load()
        XCTAssertEqual(restored.book.draft, model.book.draft)
        let resource = try XCTUnwrap(restored.book.draft.resources.first)
        XCTAssertEqual(restored.book.link(resource, .ios), link)
        XCTAssertFalse(try String(contentsOf: model.files.data, encoding: .utf8).contains("/Users/"))
    }

    @MainActor func testCorruptNotebookNeverOverwritesOriginal() async throws {
        let workspace = try await workspace()
        let data = Data("broken".utf8)
        try data.write(to: workspace.files.data)
        let reopened = PromoWorkspace(folder: workspace.files.folder)
        await reopened.load()
        XCTAssertFalse(reopened.ready)
        XCTAssertFalse(reopened.error.isEmpty)
        reopened.book.draft.developer = "Another name"
        reopened.flush()
        XCTAssertEqual(try Data(contentsOf: workspace.files.data), data)
    }

    @MainActor func testDraftToStaticSiteEmergencyStopAndHistoryReplayBothStores() async throws {
        let model = try await workspace(demo: true)
        XCTAssertEqual(model.build.issues, [])
        let first = model.build.catalog
        XCTAssertEqual(first.items.count, 4)
        XCTAssertEqual(first.views.count, 4)
        model.publish(first, restore: false)
        try await done(model)
        let previous = try XCTUnwrap(model.book.latest)
        XCTAssertTrue(previous.verified)
        model.nextDemo()
        let list = model.book.draft.resources
        let game = list[0].key(.ios)
        let target = list[2]
        let extra = list[4]
        model.book.draft[template: .game].move(extra.code, relativeTo: list[0].code, after: false)
        let second = model.build.catalog
        XCTAssertEqual(second.views[game]?.first?.items, [extra.code, target.code])
        XCTAssertEqual(second.changes(from: first).count, 4)
        model.publish(second, restore: false)
        try await done(model)
        model.restrict(target.key(.ios), source: false, pause: true)
        try await done(model)
        let history = second.restoringOrder(of: previous.catalog)
        XCTAssertEqual(history.validate(), [])
        XCTAssertNil(history.items[extra.code])
        model.publish(history, restore: true)
        try await done(model)
        let latest = try XCTUnwrap(model.book.latest)
        XCTAssertEqual(latest.pointer.blockedItems, [target.key(.ios)])
        XCTAssertNotEqual(latest.pointer.version, previous.pointer.version)
        let service = try await model.service(write: false)
        let publicData = try await service.verify(latest.pointer)
        let visible = publicData.applying(latest.pointer)
        XCTAssertEqual(visible.views[game]?.map(\.category), [.app])
        XCTAssertEqual(visible.views[list[0].key(.android)]?.first?.items, [target.code])
        model.sync()
        try await done(model)
        XCTAssertEqual(model.book.releases.count, 4)
        XCTAssertFalse(FileManager.default.fileExists(atPath: model.files.data.path))
        let assets = try FileManager.default.contentsOfDirectory(atPath: model.files.local.path)
        XCTAssertEqual(Set(assets), ["app.js", "index.html", "style.css", "current.json", "releases"])
    }

    @MainActor func testUnconfirmedFirstPublishRecoversWhenPointerActuallyAbsent() async throws {
        let model = try await workspace(demo: true)
        let candidate = model.build.catalog
        let entry = PromoRecord(
            endpoint: "local", action: "发布", catalog: candidate,
            pointer: PromoPointer(version: "attempt"), verified: false, detail: "等待核验", differences: [])
        model.book.releases = [entry]
        model.sync()
        try await done(model)
        XCTAssertNil(model.book.latest)
        XCTAssertEqual(model.book.releases.first?.didNotActivate, true)
        model.publish(candidate, restore: false)
        try await done(model)
        XCTAssertEqual(model.book.latest?.verified, true)
    }

    @MainActor func testRecoveryDropsRevokedTargetsAndUsesReapprovedDestinations() async throws {
        let model = try await workspace(demo: true)
        let old = model.build.catalog
        let target = model.book.draft.resources[2]
        model.book.draft.resources[2][.ios].target = false
        model.book.draft.resources[3][.ios].storeURL = "https://apps.apple.com/us/app/id123456789"
        XCTAssertFalse(model.build.issues.isEmpty)
        model.book.draft.resources[3][.ios].verifiedAt = .now
        XCTAssertEqual(model.build.issues, [])
        let restored = model.build.catalog.restoringOrder(of: old)
        XCTAssertEqual(restored.validate(), [])
        XCTAssertNil(restored.items[target.code]?.destinations["ios-main"])
        XCTAssertEqual(restored.items[model.book.draft.resources[3].code]?.destinations["ios-main"]?.id, "123456789")
    }

    func testPilotAddressContractDoesNotEnableEitherChannel() throws {
        var notebook = PromoNotebook()
        notebook.address = "https://aigrowpark.com/v1/"
        for (code, position) in [("orchard", "menu"), ("lessdo", "home")] {
            var r = PromoResource(product: Product(name: "私有名称"), reservedCode: code)
            for channel in PromoChannel.allCases {
                r[channel].position = position
                let url = try XCTUnwrap(notebook.link(r, channel))
                XCTAssertEqual(url, "https://aigrowpark.com/v1/#s=\(code)&c=\(channel.rawValue)&p=\(position)")
                XCTAssertFalse(r[channel].source)
                XCTAssertFalse(r[channel].target)
                XCTAssertNil(r[channel].verifiedAt)
            }
        }
        XCTAssertFalse(notebook.online)
    }

    func testInvalidProductionAddressesAreRejected() {
        for value in [
            "http://my.site/v1/", "https://user:pwd@my.site/v1/", "https://my.site/v1/?url=bad",
            "https://my.site/v1/#s=bad", "https://my.site/../v1/", "https://more.example.com/v1/",
        ] {
            XCTAssertNil(PromoNotebook.site(value))
        }
        XCTAssertNotNil(PromoNotebook.site("https://studio.test/apps/v1/"))
    }
}
