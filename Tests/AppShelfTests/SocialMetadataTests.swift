import Foundation
import XCTest

@testable import AppShelf

final class SocialMetadataTests: XCTestCase {
    private let listing = "docs/app_store_connect/zh-Hans.txt"
    private let englishListing = "docs/app_store_connect/en-US.txt"
    private let appStore = "https://apps.apple.com/cn/app/id123456789"
    private let playStore = "https://play.google.com/store/apps/details?id=com.example.notes"

    private func directory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("商店资料 \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    private func write(_ text: String, _ path: String, in folder: URL) throws {
        let file = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    private func product(at url: URL) -> Product {
        let workspace = Workspace(path: url.path, identity: PathTools.identity(url.path))
        return Product(name: "笔记", workspaces: [workspace])
    }

    func testReadsOnlyPublicFieldsFromActiveProjectAndLimitsDistinctHighlights() async throws {
        let folder = try directory()
        let app = folder.appendingPathComponent("当前")
        try write("=== 推广文本 ===\n无关项目", listing, in: folder)
        try write(
            """
            === 应用信息 ===
            名称: 不替换卡片
            副标题: 便签与专注
            === 推广文本 ===
            留一点时间给自己。
            === 描述 ===
            一段详细说明。它不适合作为标题。
            便签与专注
            留 25 分钟给一件事
            • 设置重复规则和本地提醒
            标记已完成
            按自己的习惯使用
            === 审核备注 ===
            不公开的内容
            """, listing, in: app)
        var card = product(at: folder)
        var active = try XCTUnwrap(product(at: app).active)
        active.openRoot = true
        active.root = folder.path
        card.workspaces.append(active)
        card.selectedWorkspaceID = active.id
        let brief = await SocialMetadata.brief(for: card, resource: nil)
        XCTAssertEqual(
            brief,
            SocialBrief(
                name: "笔记", summary: "留一点时间给自己。", highlights: ["便签与专注", "留 25 分钟给一件事", "设置重复规则和本地提醒", "标记已完成"],
                audience: "", link: ""))
    }

    func testHonorsAuthorizationAndVerificationIndependently() async throws {
        let folder = try directory()
        try write("=== 推广文本 ===\n工作区简介", listing, in: folder)
        var card = product(at: folder)
        var resource = PromoResource(product: card)
        resource.summary = "已授权简介"
        resource[.ios].storeURL = appStore
        resource[.android].storeURL = playStore
        let denied = await SocialMetadata.brief(for: card, resource: resource)
        XCTAssertEqual(denied.summary, "工作区简介")
        resource.authorized = true
        let unverified = await SocialMetadata.brief(for: card, resource: resource)
        XCTAssertEqual(unverified.summary, "已授权简介")
        XCTAssertTrue(unverified.link.isEmpty)
        resource[.ios].verifiedAt = Date()
        resource[.android].verifiedAt = Date()
        let verified = await SocialMetadata.brief(for: card, resource: resource)
        XCTAssertEqual(verified.link, appStore)
        card.platform = "Android"
        let android = await SocialMetadata.brief(for: card, resource: resource)
        XCTAssertEqual(android.link, playStore)
        card.id = UUID()
        let unrelated = await SocialMetadata.brief(for: card, resource: resource)
        XCTAssertEqual(unrelated, denied)
        card.id = resource.id
        resource.authorized = false
        let revoked = await SocialMetadata.brief(for: card, resource: resource)
        XCTAssertEqual(revoked, denied)
    }

    func testDropsPrivateFieldsAndUntrustedLinks() async throws {
        let folder = try directory()
        try write(
            """
            === 应用信息 ===
            副标题：我的每日清单
            === 推广文本 ===
            登录邮箱：example@example.com
            === 描述 ===
            身份验证
            • 密码：123456
            • token=secret
            /Users/private/file
            === 审核资料 ===
            机密内容
            """, listing, in: folder)
        let card = product(at: folder)
        var resource = PromoResource(product: card)
        resource.summary = "API_KEY: test"
        resource.authorized = true
        resource[.ios].storeURL = "https://example.invalid/app"
        resource[.ios].verifiedAt = Date()
        let brief = await SocialMetadata.brief(for: card, resource: resource)
        XCTAssertEqual(brief.summary, "我的每日清单")
        XCTAssertEqual(brief.highlights, ["身份验证"])
        XCTAssertTrue(brief.link.isEmpty)
    }

    func testUsesFastlanePublicFilesWhenStoreDocumentIsMissing() async throws {
        let folder = try directory()
        let locale = "ios/fastlane/metadata/zh-Hans/"
        try write("我的便签\n", locale + "subtitle.txt", in: folder)
        try write("记录每一天。\n", locale + "promotional_text.txt", in: folder)
        try write("• 摇一摇回顾\n- 个性化设置", locale + "description.txt", in: folder)
        try write("内部说明", locale + "review_notes.txt", in: folder)
        let brief = await SocialMetadata.brief(for: product(at: folder), resource: nil)
        XCTAssertEqual(brief.summary, "记录每一天。")
        XCTAssertEqual(brief.highlights, ["我的便签", "摇一摇回顾", "个性化设置"])
    }

    func testEnglishStoreFieldsStaySeparateAndInOrder() async throws {
        let folder = try directory()
        try write("=== 推广文本 ===\n记录每一天。", listing, in: folder)
        try write(
            """
            === App Information ===
            Name: NotePad
            Subtitle: Tasks, reminders and focus
            Bundle ID: com.example.notes
            === Promotional Text ===
            Choose three things for today. Keep your notes in one place.
            === Description ===
            What would you like to finish today? Pick a task from a list.
            Tasks, reminders and focus
            Give one task 25 minutes
            Finish a task with a flicker
            See your week in a jar
            Make notes your own
            • Add dates, repeating tasks, local reminders and subtasks.
            • Use custom lists.
            === Keywords ===
            many unrelated keywords
            """, englishListing, in: folder)
        let card = product(at: folder)
        let workspace = try XCTUnwrap(card.active)
        let english = await SocialMetadata.english(in: workspace)
        XCTAssertEqual(
            english,
            SocialEnglish(
                name: "NotePad", summary: "Choose three things for today. Keep your notes in one place.",
                highlights: [
                    "Tasks, reminders and focus", "Give one task 25 minutes", "Finish a task with a flicker",
                    "See your week in a jar", "Make notes your own",
                    "Add dates, repeating tasks, local reminders and subtasks.",
                ]))
        let brief = await SocialMetadata.brief(for: card, resource: nil)
        XCTAssertEqual(brief.name, "笔记")
        XCTAssertEqual(brief.summary, "记录每一天。")
        XCTAssertTrue(brief.highlights.isEmpty)
        XCTAssertEqual(brief.english, english)
    }

    func testEnglishRejectsOtherLanguagesAndPrivateSections() async throws {
        let folder = try directory()
        try write(
            """
            === App Information ===
            Name: 笔记 Notes
            Subtitle: Bonjour tout le monde
            === Promotional Text ===
            快速记录你的 Notes
            === Description ===
            • Review account for testing
            • Organiza tus tareas cada dia
            • user@example.com
            • Attach a photo to any note.
            === App Review ===
            For internal testing only
            """, englishListing, in: folder)
        let brief = await SocialMetadata.brief(for: product(at: folder), resource: nil)
        XCTAssertEqual(brief.english, SocialEnglish(highlights: ["Attach a photo to any note."]))
    }

    func testEnglishFastlaneFallbackWithMissingOrUntrustedSources() async throws {
        let folder = try directory()
        let outside = try directory()
        try write("=== Promotional Text ===\nDifferent project", englishListing, in: outside)
        try FileManager.default.createSymbolicLink(
            at: folder.appendingPathComponent("docs"), withDestinationURL: outside.appendingPathComponent("docs"))
        var workspace = try XCTUnwrap(product(at: folder).active)
        let missing = await SocialMetadata.english(in: workspace)
        XCTAssertNil(missing)
        let locale = "fastlane/metadata/en-US/"
        try write("QuickNotes\n", locale + "name.txt", in: folder)
        try write("Quick capture\n", locale + "subtitle.txt", in: folder)
        try write("• Quick capture\n- Set a reminder", locale + "description.txt", in: folder)
        try write("For internal testing only", locale + "review_notes.txt", in: folder)
        let loaded = await SocialMetadata.english(in: workspace)
        XCTAssertEqual(
            loaded, SocialEnglish(name: "QuickNotes", summary: "Quick capture", highlights: ["Set a reminder"]))
        workspace.identity = PathTools.identity(outside.path)
        let stale = await SocialMetadata.english(in: workspace)
        XCTAssertNil(stale)
    }

    func testRejectsMissingOrStaleIdentityAndSymlinkEscapes() async throws {
        let root = try directory()
        let outside = try directory()
        let metadata = "fastlane/metadata/zh-Hans/"
        try write("=== 推广文本 ===\n另一个项目", listing, in: outside)
        try write("另一个应用", metadata + "subtitle.txt", in: outside)
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("docs"), withDestinationURL: outside.appendingPathComponent("docs"))
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent(metadata), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent(metadata + "subtitle.txt"),
            withDestinationURL: outside.appendingPathComponent(metadata + "subtitle.txt"))
        let empty = SocialBrief(name: "笔记", summary: "", highlights: [], audience: "", link: "")
        let linked = await SocialMetadata.brief(for: product(at: root), resource: nil)
        XCTAssertEqual(linked, empty)
        var card = product(at: outside)
        for identity in ["", PathTools.identity(root.path)] {
            card.workspaces[0].identity = identity
            let stale = await SocialMetadata.brief(for: card, resource: nil)
            XCTAssertEqual(stale, empty)
        }
    }
}
