import XCTest

@testable import AppShelf

final class PromoRulesTests: XCTestCase {
    private func resource(_ index: Int, _ category: PromoCategory, source: Bool = false) -> PromoResource {
        let name = ["果园蛇蛇", "LessDo", "麻薯连连看", "365 Till", "星狐弹弹"][safePromoIndex: index] ?? "作品\(index)"
        var product = Product(name: name, aliases: "localCodename", iconPath: "/Users/dev/private.png")
        product.workspaces = [
            Workspace(path: "/Users/dev/work", remoteWeb: "https://github.com/owner/repo", progress: "private note"),
            Workspace(path: "/Users/dev/work2"),
        ]
        var result = PromoResource(product: product)
        result.summary = "作品介绍\(index)"
        result.icon = "icon-\(index).png"
        result.category = category
        result.authorized = true
        result[.ios] = PromoListing(
            source: source, target: true, storeURL: "https://apps.apple.com/cn/app/id\(800_000_000 + index)",
            publisher: "纸风车", age: 9, verifiedAt: .now, position: category == .game ? "menu" : "home",
            clientVersion: "1.0.0", testedAt: .now)
        return result
    }

    private var pilot: PromoDraft {
        PromoDraft(
            developer: "纸风车", feedback: "help@example.com",
            resources: [
                resource(0, .game, source: true), resource(1, .app, source: true), resource(2, .game),
                resource(3, .app),
            ])
    }

    private func compile(_ draft: PromoDraft) -> PromoBuild {
        draft.compile(
            version: "r1", availableIcons: Set(draft.resources.map(\.icon)),
            activeProductIDs: Set(draft.resources.map(\.id)))
    }

    func testPrivateOperationsAndExplicitRemoval() throws {
        var draft = pilot
        draft.resources[0].tickets = [GrowthTicket(source: "H5", message: "private-text", date: "2026")]
        draft.resources[0][.ios].releaseNote = "private-note"
        let output = String(decoding: try JSONEncoder().encode(compile(draft).catalog), as: UTF8.self)
        XCTAssertFalse(output.contains("private-"))
        draft.resources[0][.ios].stage = .removed
        let result = compile(draft)
        XCTAssertFalse(result.issues.isEmpty)
        XCTAssertNil(result.catalog.views[draft.resources[0].key(.ios)])
        XCTAssertNil(result.catalog.items[draft.resources[0].code])
    }

    func testT01AndT02BothDirectionsExcludeSelfEvenWhenSourceAlsoTarget() throws {
        let draft = pilot
        let result = compile(draft)
        XCTAssertEqual(result.issues, [])
        XCTAssertEqual(result.warnings, [])
        let codes = draft.resources.map(\.code)
        let game = draft.resources[0].key(.ios)
        let app = draft.resources[1].key(.ios)
        XCTAssertEqual(
            result.catalog.views[game],
            [
                PromoSection(category: .game, items: [codes[2]]),
                PromoSection(category: .app, items: [codes[1], codes[3]]),
            ])
        XCTAssertEqual(
            result.catalog.views[app],
            [
                PromoSection(category: .app, items: [codes[3]]),
                PromoSection(category: .game, items: [codes[0], codes[2]]),
            ])
        XCTAssertEqual(result.reasons[game]?[codes[0]], "来源自身")
        XCTAssertEqual(result.reasons[app]?[codes[1]], "来源自身")
        XCTAssertEqual(result.catalog.changes(from: nil).count, 2)
        XCTAssertEqual(result.catalog.changes(from: result.catalog), [])
        XCTAssertEqual(try JSONDecoder().decode(PromoDraft.self, from: JSONEncoder().encode(draft)), draft)
    }

    func testT03AndT04TemplatesLocalOverridesAndReset() {
        var draft = pilot
        let game = draft.resources[0].key(.ios)
        let app = draft.resources[1].key(.ios)
        let before = compile(draft).catalog
        draft[template: .game].enabled[.app] = false
        var result = compile(draft)
        XCTAssertEqual(result.catalog.views[game]?.map(\.category), [.game])
        XCTAssertEqual(result.catalog.views[app], before.views[app])
        XCTAssertEqual(result.reasons[game]?[draft.resources[3].code], "应用栏目已关闭")
        draft[source: game].enabled[.app] = true
        draft[source: game].first = .app
        result = compile(draft)
        XCTAssertEqual(result.catalog.views[game]?.map(\.category), [.app, .game])
        XCTAssertEqual(result.catalog.views[app], before.views[app])
        XCTAssertEqual(result.catalog.changes(from: before).map(\.id), [game])
        draft[source: game] = PromoPlan()
        XCTAssertTrue(draft.overrides.isEmpty)
        draft[template: .game].enabled[.app] = true
        XCTAssertEqual(compile(draft).catalog, before)
    }

    func testT05NewWorkInheritsOldSourceAndOnlyOneLocalMove() throws {
        var draft = pilot
        let game = draft.resources[0].key(.ios)
        let app = draft.resources[1].key(.ios)
        let baseline = compile(draft).catalog
        let codes = draft.resources.map(\.code)
        draft[source: game].hidden.insert(codes[3])
        let extra = resource(4, .game)
        draft.resources.append(extra)
        let middle = compile(draft)
        XCTAssertEqual(middle.catalog.views[game]?.first?.items, [codes[2], extra.code])
        XCTAssertEqual(middle.catalog.views[app]?.last?.items, [codes[0], codes[2], extra.code])
        XCTAssertEqual(middle.catalog.changes(from: baseline).filter { $0.summary.contains("首屏新增 星狐弹弹") }.count, 2)
        draft[source: game].move(extra.code, relativeTo: codes[2], after: false)
        let moved = compile(draft)
        XCTAssertEqual(moved.catalog.views[game]?.first?.items, [extra.code, codes[2]])
        XCTAssertEqual(moved.catalog.views[app], middle.catalog.views[app])
        XCTAssertEqual(moved.catalog.items[codes[3]]?.destinations.count, 1)
        XCTAssertEqual(moved.reasons[game]?[codes[3]], "此入口已隐藏")
        XCTAssertEqual(moved.catalog.changes(from: middle.catalog).map(\.id), [game])
        let encoded = try JSONEncoder().encode(draft)
        let restored = try JSONDecoder().decode(PromoDraft.self, from: encoded)
        XCTAssertEqual(compile(restored), moved)
    }

    func testT06FilterBeforeFirstThreeAndExpandDiff() throws {
        var draft = pilot
        draft.resources += [resource(4, .game), resource(5, .game)]
        let app = draft.resources[1].key(.ios)
        let codes = draft.resources.map(\.code)
        let baseline = compile(draft)
        XCTAssertEqual(baseline.catalog.views[app]?.last?.items, [codes[0], codes[2], codes[4], codes[5]])
        draft.resources[2][.ios].target = false
        var current = compile(draft)
        XCTAssertEqual(current.catalog.views[app]?.last?.items, [codes[0], codes[4], codes[5]])
        XCTAssertNil(current.catalog.items[codes[2]])
        let old = current.catalog
        draft.resources.append(resource(6, .game))
        current = compile(draft)
        let diff = try XCTUnwrap(current.catalog.changes(from: old).first { $0.id == app })
        XCTAssertEqual(diff.summary, "展开后新增 作品6")
    }

    func testT07ChannelEligibilityAndProtocolURLs() {
        var draft = pilot
        let game = draft.resources[0].key(.ios)
        let code = draft.resources[3].code
        draft.resources[3][.ios].target = false
        draft.resources[3][.android] = PromoListing(
            target: true, storeURL: "https://play.google.com/store/apps/details?id=org.sample.app",
            publisher: "纸风车", age: 4, verifiedAt: .now)
        let result = compile(draft)
        XCTAssertEqual(result.issues, [])
        XCTAssertEqual(result.reasons[game]?[code], "仅开放另一渠道")
        XCTAssertNil(result.catalog.items[code])
        draft.resources[3][.ios].target = true
        draft.resources[3][.ios].storeURL = "https://owner.github.io/app/privacy.html"
        draft.resources[3][.ios].verifiedAt = .now
        let wrong = compile(draft)
        XCTAssertFalse(wrong.issues.isEmpty)
        XCTAssertTrue(wrong.reasons[game]?[code]?.contains("官方详情地址") == true)
        XCTAssertNil(wrong.catalog.items[code])
    }

    func testT08StableCodeAndRejectDuplicateLocalAssociation() throws {
        var product = Product(name: "原名", workspaces: [Workspace(path: "/old")])
        let original = PromoResource(product: product)
        XCTAssertFalse(original[.ios].source)
        XCTAssertFalse(original[.ios].target)
        product.name = "新名称"
        product.workspaces.append(Workspace(path: "/new"))
        var draft = PromoDraft(resources: [original])
        draft.resources[0].name = product.name
        XCTAssertEqual(original.id, product.id)
        XCTAssertEqual(draft.resources[0].key(.ios), original.key(.ios))
        draft.resources.append(PromoResource(product: product))
        let result = compile(draft)
        XCTAssertTrue(result.issues.contains { $0.contains("冲突") })
        XCTAssertTrue(result.catalog.views.isEmpty)
    }

    func testT14WhitelistExcludesDevelopmentMetadataAndUnreferencedTargets() throws {
        var draft = pilot
        draft.resources.append(resource(4, .game))
        let hidden = draft.resources[4].code
        for source in [draft.resources[0], draft.resources[1]] { draft[source: source.key(.ios)].hidden.insert(hidden) }
        let result = compile(draft)
        XCTAssertEqual(result.issues, [])
        XCTAssertNil(result.catalog.items[hidden])
        let bytes = try JSONEncoder().encode(result.catalog)
        let text = String(decoding: bytes, as: UTF8.self)
        for marker in [
            "Users", "github", "localCodename", "private", "verifiedAt", "publisher", "storeURL",
            "clientVersion", "星狐弹弹", draft.resources[0].id.uuidString,
        ] {
            XCTAssertFalse(text.contains(marker), marker)
        }
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        XCTAssertEqual(Set(raw.keys), ["schema", "version", "developer", "feedback", "items", "views"])
        for bad in ["<script>", "/Users/foo/.env", "https://bad.invalid/abc", "line\nbreak"] {
            draft.resources[2].summary = bad
            draft.resources[2].authorized = true
            XCTAssertFalse(compile(draft).issues.isEmpty, bad)
        }
    }

    func testParsingPreservesVerifiedIdentitiesAndRejectsRedirects() {
        var listing = PromoListing(storeURL: "https://apps.apple.com/cn/app/专注/id123456789?pt=123&ct=game-v1&mt=8")
        XCTAssertEqual(
            listing.destination(.ios),
            PromoDestination(
                store: "appstore", id: "123456789", market: "cn", campaign: ["pt": "123", "ct": "game-v1", "mt": "8"]))
        listing.storeURL = "https://apps.apple.com/app/id123456789"
        XCTAssertEqual(listing.destination(.ios)?.id, "123456789")
        let android = "https://play.google.com/store/apps/details?id=com.example.product"
        listing.storeURL = android + "&hl=zh_CN&gl=CN"
        XCTAssertEqual(
            listing.destination(.android),
            PromoDestination(store: "googleplay", id: "com.example.product", market: "cn"))
        for bad in [
            android + "&url=https://bad.invalid", android + "&gl=US", android + "&id=a.b", android + "%0A",
            android + "/../b", android + "#more", "https://play.google.com/store/apps/details?id=123.bad",
            "https://apps.apple.com/gb/app/id123456789", "https://apps.apple.com/cn/app/id000000000",
            "https://apps.apple.com/cn/app/id123456789?pt=1&ct=1&mt=8&pt=2",
            "https://apps.apple.com/cn/app/id123456789?redirect=bad", "https://apps.apple.com/cn/app/id123456789#abc",
            "https://apps.apple.com.evil/cn/app/id123456789", "https://u:p@apps.apple.com/cn/app/id123456789",
            "https://apps.apple.com:444/cn/app/id123456789", "http://apps.apple.com/cn/app/id123456789",
            "https://apps.apple.com/cn/app/id123456789\n", "javascript:alert('no')",
        ] {
            listing.storeURL = bad
            XCTAssertNil(listing.destination(.ios), bad)
            XCTAssertNil(listing.destination(.android), bad)
        }
    }

    func testAuthorizationAndReviewInvalidatedAfterEdits() {
        var value = resource(0, .game, source: true)
        XCTAssertNotNil(value[.ios].verifiedAt)
        value[.ios].market = "us"
        XCTAssertNil(value[.ios].verifiedAt)
        value[.ios].verifiedAt = .now
        value[.ios].storeURL = "https://apps.apple.com/us/app/id123456789"
        XCTAssertNil(value[.ios].verifiedAt)
        value[.ios].position = "profile"
        XCTAssertNil(value[.ios].testedAt)
        value.summary = "新文案"
        XCTAssertFalse(value.authorized)
        value.authorized = true
        value.icon = "another.png"
        XCTAssertFalse(value.authorized)
    }

    func testOrphanedProductAndMissingAssetDoNotPublish() {
        let draft = pilot
        let removed = draft.resources[2]
        let result = draft.compile(
            version: "r2", availableIcons: [draft.resources[0].icon, draft.resources[1].icon],
            activeProductIDs: Set(draft.resources.map(\.id)).subtracting([removed.id]))
        XCTAssertEqual(result.issues.count, 2)
        XCTAssertEqual(result.catalog.items.count, 2)
        XCTAssertNil(result.catalog.items[removed.code])
        XCTAssertNil(result.catalog.items[draft.resources[3].code])
        XCTAssertTrue(result.issues.contains { $0.contains("归档") })
        XCTAssertTrue(result.issues.contains { $0.contains("图标") })
    }

    func testEligibilityAndDuplicateIdentity() {
        var draft = pilot
        let sourceKey = draft.resources[0].key(.ios)
        let code = draft.resources[2].code
        draft.resources[2][.ios].age = 12
        draft.resources[2][.ios].verifiedAt = .now
        XCTAssertEqual(compile(draft).reasons[sourceKey]?[code], "最低适龄高于入口")
        draft.resources[2][.ios].age = 4
        draft.resources[2][.ios].publisher = "其他主体"
        draft.resources[2][.ios].verifiedAt = .now
        XCTAssertFalse(compile(draft).issues.isEmpty)
        draft.resources[2][.ios] = draft.resources[3][.ios]
        let result = compile(draft)
        XCTAssertEqual(result.issues.filter { $0.contains("重复") }.count, 2)
        XCTAssertNil(result.catalog.items[code])
        XCTAssertNil(result.catalog.items[draft.resources[3].code])
    }

    func testInvalidAnchorsAndCategoryChange() {
        var draft = pilot
        let game = draft.resources[0].key(.ios)
        let a = draft.resources[1]
        let b = draft.resources[3]
        draft[source: game].move(a.code, relativeTo: b.code, after: true)
        XCTAssertEqual(compile(draft).catalog.views[game]?.last?.items, [b.code, a.code])
        draft[source: game].hidden.insert(b.code)
        XCTAssertTrue(compile(draft).warnings.contains { $0.contains("定位项") })
        XCTAssertEqual(compile(draft).catalog.views[game]?.last?.items, [a.code])
        draft[template: .app].move(a.code, relativeTo: b.code, after: true)
        draft.changeCategory(b.id, to: .game)
        XCTAssertEqual(draft[source: game].moves, [])
        XCTAssertEqual(draft[template: .app].moves, [])
        XCTAssertTrue(draft[source: game].hidden.contains(b.code))
    }

    func testChannelSpecificOrderAndStoreEntries() {
        var draft = pilot
        for index in draft.resources.indices {
            draft.resources[index][.android] = PromoListing(
                source: index == 0, target: true,
                storeURL: "https://play.google.com/store/apps/details?id=com.example.test\(index)",
                publisher: draft.developer, age: 9, verifiedAt: .now)
        }
        let android = draft.resources[0].key(.android)
        let ios = draft.resources[0].key(.ios)
        draft[source: android].first = .app
        let result = compile(draft)
        XCTAssertEqual(result.issues, [])
        XCTAssertEqual(result.catalog.views[ios]?.first?.category, .game)
        XCTAssertEqual(result.catalog.views[android]?.first?.category, .app)
        XCTAssertEqual(result.catalog.items[draft.resources[0].code]?.destinations.count, 1)
        XCTAssertEqual(result.catalog.items[draft.resources[1].code]?.destinations.count, 2)
        XCTAssertEqual(
            result.catalog.items[draft.resources[3].code]?.destinations["android-main"]?.id, "com.example.test3")
    }

    func testCatalogReadbackValidation() {
        let draft = pilot
        let catalog = compile(draft).catalog
        let source = draft.resources[0].key(.ios)
        let code = draft.resources[2].code
        var broken = catalog
        broken.views[source]?[0].items.append(draft.resources[0].code)
        XCTAssertFalse(broken.validate().isEmpty)
        broken = catalog
        broken.items[code]?.icon = "icons/../secrets.png"
        XCTAssertFalse(broken.validate().isEmpty)
        broken = catalog
        broken.items[code]?.destinations["ios-main"]?.id = "9999999?redirect=bad"
        XCTAssertFalse(broken.validate().isEmpty)
        broken = catalog
        broken.items[code]?.destinations["ios-main"]?.market = "us"
        XCTAssertFalse(broken.validate().isEmpty)
        broken = catalog
        broken.views[source] = []
        XCTAssertFalse(broken.validate().isEmpty)
    }
}

extension Array {
    fileprivate subscript(safePromoIndex index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
