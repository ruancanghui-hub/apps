import ImageIO
import XCTest

@testable import AppShelf

@MainActor final class SocialStudioTests: XCTestCase {
    private func temporaryDirectory() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func waitForIdle(_ studio: SocialStudio, timeout: Duration = .seconds(10)) async throws {
        let deadline = ContinuousClock.now + timeout
        while studio.busy && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(studio.busy)
    }

    private func waitForMotion(_ studio: SocialStudio) async throws -> MotionProject {
        try await waitForIdle(studio)
        let deadline = ContinuousClock.now + .seconds(10)
        while studio.preparingMotion && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(studio.preparingMotion)
        return try XCTUnwrap(studio.motionProject, studio.motionIssue)
    }

    private func motionWorkspace(_ source: String) throws -> Workspace {
        let root = try temporaryDirectory()
        try source.write(to: root.appending(path: "main.dart"), atomically: true, encoding: .utf8)
        return Workspace(path: root.path, identity: PathTools.identity(root.path))
    }

    func testMotionAutomaticallyReanalyzesScannedDraftAndChangedWorkspace() async throws {
        let base = try temporaryDirectory()
        let hydration = try motionWorkspace("GestureDetector(onTap: () => addWater(250));")
        let focus = try motionWorkspace("GestureDetector(onLongPress: () => startTimer());")
        var product = Product(name: "工作间", workspaces: [hydration, focus], selectedWorkspaceID: hydration.id)
        let promotion = PromoStudio(directory: base)
        let first = SocialStudio(product: product, base: base)
        first.start(product, promotion: promotion.main)
        let initial = try await waitForMotion(first)
        XCTAssertTrue(initial.scan.signals.contains { $0.action == "record" && $0.subject == "water" })
        XCTAssertEqual(initial.directions.count, 4)
        XCTAssertEqual(first.draft.media?.scanned, true)
        first.edit("保留已校对文案", for: .douyin)
        product.selectedWorkspaceID = focus.id
        let restored = SocialStudio(product: product, base: base)
        restored.start(product, promotion: promotion.main)
        let selected = try await waitForMotion(restored)
        XCTAssertTrue(selected.scan.signals.contains { $0.action == "timer" })
        XCTAssertFalse(selected.scan.signals.contains { $0.subject == "water" })
        XCTAssertEqual(restored.texts[.douyin], "保留已校对文案")
        let revision = restored.motionRevision
        try "GestureDetector(onTap: () => takePhoto());".write(
            to: URL(fileURLWithPath: focus.path).appending(path: "main.dart"), atomically: true, encoding: .utf8)
        restored.scan(focus)
        let updated = try await waitForMotion(restored)
        XCTAssertNotEqual(restored.motionRevision, revision)
        XCTAssertTrue(updated.scan.signals.contains { $0.action == "capture" })
        XCTAssertFalse(updated.scan.signals.contains { $0.action == "timer" })
        XCTAssertEqual(restored.texts[.douyin], "保留已校对文案")
    }

    func testMotionExportReloadsSourceAndLatestBriefWithoutChangingOtherPack() async throws {
        let base = try temporaryDirectory()
        let space = try motionWorkspace("GestureDetector(onTap: () => startTimer());")
        let product = Product(name: "创作手记", workspaces: [space])
        let studio = SocialStudio(
            product: product, base: base,
            codexExecutable: {
                XCTFail("Unexpected model call")
                return nil
            })
        studio.start(product, promotion: PromoStudio(directory: base).main)
        let before = try await waitForMotion(studio)
        XCTAssertTrue(before.scan.signals.contains { $0.action == "timer" })
        studio.edit("保留工作室里的手写稿", for: .douyin)
        studio.media.music = false
        studio.draft.brief.name = "日常配图"
        let renamed = try await waitForMotion(studio)
        XCTAssertEqual(renamed.brand, "日常配图")
        try "GestureDetector(onTap: () => exportCard());".write(
            to: URL(fileURLWithPath: space.path).appending(path: "main.dart"), atomically: true, encoding: .utf8)
        let draft = studio.draft
        let copy = studio.texts
        let target = base.appending(path: "日常配图-交互短片")
        var opened: URL?
        studio.exportMotion(
            product, choose: { base },
            render: { project, parent, music, progress in
                XCTAssertEqual(project.brand, "日常配图")
                XCTAssertTrue(project.scan.signals.contains { $0.action == "export" })
                XCTAssertFalse(project.scan.signals.contains { $0.action == "timer" })
                XCTAssertEqual(parent, base)
                XCTAssertFalse(music)
                progress("正在合成四片同屏预览")
                XCTAssertEqual(studio.stage, "正在合成四片同屏预览")
                return target
            },
            open: { opened = $0 })
        try await waitForIdle(studio)
        XCTAssertTrue(studio.errorMessage.isEmpty, studio.errorMessage)
        XCTAssertEqual(studio.motionOutput, target)
        XCTAssertEqual(opened, target.appending(path: "index.html"))
        XCTAssertEqual(studio.draft, draft)
        XCTAssertEqual(try studio.files.load(), draft)
        XCTAssertEqual(studio.texts, copy)
        XCTAssertEqual(try studio.files.texts(XCTUnwrap(draft.latest)), copy)
    }

    func testMotionExportRejectsReplacedOrMismatchedWorkspace() async throws {
        let base = try temporaryDirectory()
        let space = try motionWorkspace("TextField();")
        let product = Product(name: "微型色板", workspaces: [space])
        let studio = SocialStudio(product: product, base: base)
        studio.start(product, promotion: PromoStudio(directory: base).main)
        _ = try await waitForMotion(studio)
        var changed = product
        changed.workspaces[0].path = base.path
        studio.exportMotion(
            changed,
            choose: {
                XCTFail("Stale export opened a panel")
                return nil
            })
        XCTAssertTrue(studio.errorMessage.contains("已切换"))
        let root = URL(fileURLWithPath: space.path)
        try FileManager.default.moveItem(at: root, to: base.appending(path: "original"))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        studio.exportMotion(
            product, choose: { base },
            render: { _, _, _, _ in
                XCTFail("Unexpected replacement workspace")
                return base
            }, open: { _ in XCTFail("Invalid preview") })
        try await waitForIdle(studio)
        XCTAssertTrue(studio.motionIssue.contains("替换"))
        XCTAssertNil(studio.motionProject)
        XCTAssertNil(studio.motionOutput)
    }

    func testMotionConceptWithoutSourceAndCancellationPreserveOriginalPack() async throws {
        let base = try temporaryDirectory()
        let product = Product(name: "微型色板")
        let studio = SocialStudio(product: product, base: base)
        studio.start(product, promotion: PromoStudio(directory: base).main)
        let project = try await waitForMotion(studio)
        XCTAssertEqual(project.evidenceCount, 0)
        XCTAssertEqual(project.directions.count, 4)
        let original = studio.draft
        studio.exportMotion(
            product, choose: { base },
            render: { _, parent, music, progress in
                XCTAssertEqual(parent, base)
                XCTAssertTrue(music)
                progress("等待取消")
                try await Task.sleep(for: .seconds(8))
                return base
            }, open: { _ in XCTFail("Cancelled preview") })
        let deadline = ContinuousClock.now + .seconds(3)
        while studio.busy && studio.stage != "等待取消" && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(studio.stage, "等待取消")
        studio.cancel()
        try await waitForIdle(studio)
        XCTAssertTrue(studio.message.contains("已取消"))
        XCTAssertNil(studio.motionOutput)
        XCTAssertEqual(studio.draft, original)
        XCTAssertEqual(try studio.files.load(), original)
        XCTAssertEqual(try studio.files.texts(XCTUnwrap(original.latest)), studio.texts)
    }

    private func codexFixture(in base: URL) throws -> URL {
        let example = #"""
            {
              "rednote": {
                "title": "给插画存一组配色", "body": "画画时，想把哪些颜色放在一起？",
                "tags": ["插画配色"],
                "plan": {"style": "vivid", "scenes": [
                  {"headline":"挑一种主色","detail":"先从画面里选一抹蓝","layout":"hero","asset":0},
                  {"headline":"再添一抹暖色","detail":"试试傍晚的橘色","layout":"focus","asset":0},
                  {"headline":"把配色存成卡片","detail":"蓝和橘放到同一张卡上","layout":"gallery","asset":0},
                  {"headline":"你会怎么搭配","detail":"说说你的下一张插画","layout":"finale","asset":0}
                ]}
              },
              "bilibili": {
                "title": "色板使用演示", "body": "演示怎样整理一组颜色并复制色值。",
                "tags": ["配色演示"],
                "plan": {"style": "minimal", "scenes": [
                  {"headline":"从草图选色","detail":"找一块适合背景的浅色","layout":"hero","asset":0},
                  {"headline":"保存一组色板","detail":"把前景和背景放到一起","layout":"focus","asset":0},
                  {"headline":"复制需要的色值","detail":"在画布里复用这组颜色","layout":"gallery","asset":0},
                  {"headline":"换一张草图试试","detail":"看看同一组色值的效果","layout":"finale","asset":0}
                ]}
              },
              "x": {
                "title": "Colors for your next sketch", "body": "Keep your palette on one card.",
                "tags": ["ColorPalette"],
                "plan": {"style": "calm", "scenes": [
                  {"headline":"Pick a color","detail":"Start with a shade from your sketch","layout":"hero","asset":0},
                  {"headline":"Save your palette","detail":"Keep your colors together","layout":"focus","asset":0},
                  {"headline":"Copy a color value","detail":"Bring it back to the canvas","layout":"gallery","asset":0},
                  {"headline":"Try it in a new sketch","detail":"Which shade would you use first?","layout":"finale","asset":0}
                ]}
              }
            }
            """#
        var samples = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(example.utf8)) as? [String: [String: Any]])
        for (platform, title) in [
            ("douyin", "蓝和橘怎么搭配"), ("kuaishou", "一起给下张画存一组配色"),
            ("facebook", "Which colors remind you of home?"), ("youtube", "How to save a palette"),
        ] {
            let channel = try XCTUnwrap(SocialPlatform(rawValue: platform))
            samples[platform] = samples[channel.isEnglish ? "x" : "rednote"]
            samples[platform]?["title"] = title
        }
        let payload = String(decoding: try JSONSerialization.data(withJSONObject: samples), as: UTF8.self)
        return try SocialServerFixture.install(
            in: base, writing: payload,
            source: (
                "https://www.youtube.com/shorts/A1B2C3D4E5F", "1432 likes", CampaignResearch.Pattern.result.rawValue
            ))
    }

    private func campaignTurn(_ binary: URL, mode: String = "disabled") throws -> SocialServerFixture.Turn {
        let turn = try XCTUnwrap(SocialServerFixture.turns(binary).last { $0.mode == mode })
        XCTAssertEqual(turn.model, "gpt-6.3-astra")
        XCTAssertEqual(turn.effort, "ultra")
        return turn
    }

    func testOnlyAuthorizedScreensBecomeTemporaryCodexThumbnails() async throws {
        let base = try temporaryDirectory()
        let binary = try codexFixture(in: base)
        let studio = SocialStudio(product: Product(name: "微型色板"), base: base, codexExecutable: { binary })
        let original = base.appending(path: "private-source.png")
        let canvas = try XCTUnwrap(
            CGContext(
                data: nil, width: 800, height: 1280, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        canvas.setFillColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: 800, height: 1280))
        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithURL(original as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(canvas.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        studio.draft.images = try await studio.files.add([original])
        let id = try XCTUnwrap(studio.draft.images.first)
        let source = studio.files.source(id)
        let sourceBytes = try Data(contentsOf: source)

        XCTAssertFalse(studio.shareThumbnails)
        let local = try await CampaignContext.prepare(
            draft: studio.draft, files: studio.files, shareThumbnails: studio.shareThumbnails)
        XCTAssertTrue(local.previews.isEmpty)
        XCTAssertFalse(local.assets.values.flatMap { $0 }.contains { $0.contains("附件") })
        _ = try await SocialCodex.campaign(studio.draft.brief, context: local, executable: binary)
        XCTAssertTrue(try campaignTurn(binary).images.isEmpty)

        studio.shareThumbnails = true
        let shared = try await CampaignContext.prepare(
            draft: studio.draft, files: studio.files, shareThumbnails: studio.shareThumbnails)
        XCTAssertEqual(shared.previews.count, 1, "同一张图在七个平台共用一个附件")
        for platform in SocialPlatform.allCases {
            XCTAssertTrue(shared.assets[platform.rawValue]?.first?.contains("附件1") == true)
        }
        let data = try XCTUnwrap(shared.previews.first)
        let preview = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(preview) as String?, "public.jpeg")
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(preview, 0, nil))
        XCTAssertLessThanOrEqual(max(image.width, image.height), 640)
        _ = try await SocialCodex.campaign(studio.draft.brief, context: shared, executable: binary)
        let search = try campaignTurn(binary, mode: "live")
        XCTAssertTrue(search.images.isEmpty)
        XCTAssertFalse(search.prompt.contains(studio.draft.brief.name))
        XCTAssertFalse(search.prompt.contains(original.lastPathComponent))
        let writing = try campaignTurn(binary)
        let attachments = writing.images
        XCTAssertEqual(attachments.count, 1)
        let path = try XCTUnwrap(attachments.first)
        XCTAssertTrue(path.hasSuffix(".jpg"))
        XCTAssertNotEqual(path, source.path)
        XCTAssertNotEqual(path, original.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        let prompt = writing.prompt
        XCTAssertFalse(prompt.contains(base.path))
        XCTAssertFalse(prompt.contains(original.lastPathComponent))
        XCTAssertFalse(prompt.contains(id.uuidString))
        XCTAssertEqual(try Data(contentsOf: source), sourceBytes)
    }

    func testCodexWithoutScreenshotsExportsPostersVideosAndCopyAndReopens() async throws {
        let base = try temporaryDirectory()
        let binary = try codexFixture(in: base)
        let icon = base.appending(path: "original-icon.png")
        let surface = try XCTUnwrap(
            CGContext(
                data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        surface.setFillColor(red: 0.15, green: 0.52, blue: 0.85, alpha: 1)
        surface.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
        try XCTUnwrap(surface.makeImage().flatMap(CampaignScan.imageData)).write(to: icon)
        let product = Product(name: "微型色板", iconPath: icon.path)
        let slot = IconCache.shared.slot(for: icon.path)
        await IconCache.shared.request(slot)?.value
        XCTAssertLessThan(try XCTUnwrap(slot.image).width, 1024)
        let promotion = PromoStudio(directory: base)
        let studio = SocialStudio(product: product, base: base, codexExecutable: { binary })
        studio.start(product, promotion: promotion.main)
        try await waitForIdle(studio)
        XCTAssertFalse(FileManager.default.fileExists(atPath: binary.appendingPathExtension("requests").path))
        studio.generate(codex: true)
        try await waitForIdle(studio, timeout: .seconds(240))
        XCTAssertTrue(studio.errorMessage.isEmpty, studio.errorMessage)
        let pack = try XCTUnwrap(studio.draft.latest)
        XCTAssertTrue(pack.codex)
        let source = try XCTUnwrap(SocialFiles.thumbnail(studio.files.folder.appending(path: "brand.png"), side: 1024))
        XCTAssertEqual(source.width, 1024)
        XCTAssertEqual(pack.codexModel, SocialCodex.model)
        XCTAssertTrue(try campaignTurn(binary).images.isEmpty)
        XCTAssertEqual(pack.slideCount, 4)
        XCTAssertEqual(pack.plans?.count, 7)
        XCTAssertEqual(pack.platforms, SocialPlatform.allCases)
        XCTAssertEqual(pack.outputSummary, "已生成 7 个视频、28 张配图和 7 份文案")
        XCTAssertEqual(studio.reference(for: .youtube)?.likes, 1432)
        XCTAssertTrue(studio.reference(for: .youtube)?.live == true)
        XCTAssertEqual(studio.reference(for: .facebook), SocialPlatform.facebook.reference)
        XCTAssertEqual(pack.dimensions(.youtube, movie: true), "1080 × 1920")
        XCTAssertEqual(pack.dimensions(.youtube, movie: false), "2160 × 3840")
        XCTAssertEqual(pack.dimensions(.x, movie: false), "3200 × 1800")
        XCTAssertTrue(pack.images.isEmpty)
        XCTAssertTrue(studio.texts[.rednote]?.contains("给插画存一组配色") == true)
        XCTAssertTrue(studio.texts[.bilibili]?.contains("色板使用演示") == true)
        XCTAssertTrue(studio.texts[.x]?.contains("Keep your palette on one card.") == true)

        XCTAssertTrue(studio.texts[.youtube]?.contains("How to save a palette") == true)
        XCTAssertTrue(studio.texts[.facebook]?.contains("Which colors remind you of home?") == true)
        XCTAssertTrue(studio.texts[.douyin]?.contains("蓝和橘怎么搭配") == true)
        XCTAssertTrue(studio.texts[.kuaishou]?.contains("一起给下张画存一组配色") == true)
        studio.edit("My edited palette tutorial.", for: .youtube)
        let exported = try await studio.files.export(pack, to: temporaryDirectory())
        let fm = FileManager.default
        XCTAssertEqual(
            try Set(fm.contentsOfDirectory(atPath: exported.path)),
            Set(SocialPlatform.allCases.map(\.title) + ["index.html"]))
        let preview = try String(contentsOf: exported.appending(path: "index.html"), encoding: .utf8)
        XCTAssertFalse(preview.contains("__PAYLOAD__"))
        XCTAssertTrue(preview.contains(product.name))
        XCTAssertTrue(preview.contains("Keep your palette on one card."))
        XCTAssertTrue(preview.contains("My edited palette tutorial."))
        XCTAssertFalse(preview.contains("A1B2C3D4E5F"))
        let assets = ["clip.mp4", "slide-01.png", "slide-02.png", "slide-03.png", "slide-04.png", "文案.txt", "分镜.json"]
        for platform in SocialPlatform.allCases {
            let dir = exported.appending(path: platform.title)
            XCTAssertEqual(try Set(fm.contentsOfDirectory(atPath: dir.path)), Set(assets))
            for asset in assets {
                let info = try dir.appending(path: asset).resourceValues(forKeys: [.fileSizeKey])
                XCTAssertGreaterThan(info.fileSize ?? 0, 0)
            }
            let text = try String(contentsOf: dir.appending(path: "文案.txt"), encoding: .utf8)
            XCTAssertEqual(text, studio.texts[platform])
            let plan = try JSONDecoder().decode(
                CampaignPlan.self, from: Data(contentsOf: dir.appending(path: "分镜.json")))
            XCTAssertEqual(plan, pack.plans?[platform.rawValue])
            XCTAssertEqual(plan.scenes.map(\.layout), [.hero, .focus, .gallery, .finale])
            XCTAssertEqual(plan.scenes.map(\.asset), [0, 0, 0, 0])
        }
        let restored = SocialStudio(product: product, base: base, codexExecutable: { nil })
        restored.start(product, promotion: promotion.main)
        try await waitForIdle(restored)
        XCTAssertTrue(restored.errorMessage.isEmpty, restored.errorMessage)
        XCTAssertEqual(restored.draft.latest, pack)
        XCTAssertEqual(restored.reference(for: .youtube), studio.reference(for: .youtube))
        XCTAssertEqual(restored.texts, studio.texts)
    }

    func testUnavailableCodexKeepsEditedCopyAndOffersRetryWithoutLocalReplacement() async throws {
        let base = try temporaryDirectory()
        let product = Product(name: "微型色板")
        let studio = SocialStudio(product: product, base: base, codexExecutable: { nil })
        studio.start(product, promotion: PromoStudio(directory: base).main)
        try await waitForIdle(studio)
        let previous = try XCTUnwrap(studio.draft.latest)
        let edit = "保留这段手写的配色笔记"
        studio.edit(edit, for: .rednote)
        studio.generate(codex: true)
        try await waitForIdle(studio)
        XCTAssertTrue(studio.retryCodex)
        XCTAssertFalse(studio.errorMessage.isEmpty)
        XCTAssertEqual(studio.draft.latest, previous)
        XCTAssertEqual(try studio.files.load()?.latest, previous)
        XCTAssertEqual(studio.texts[.rednote], edit)
        XCTAssertEqual(studio.displayedTexts[.rednote], edit)
        XCTAssertEqual(try studio.files.texts(previous)[.rednote], edit)
    }

    func testRenderRetryReusesCodexPostsAfterRemovingMissingScreenshot() async throws {
        let base = try temporaryDirectory()
        let binary = try codexFixture(in: base)
        let product = Product(name: "微型色板")
        let studio = SocialStudio(product: product, base: base, codexExecutable: { binary })
        studio.start(product, promotion: PromoStudio(directory: base).main)
        try await waitForIdle(studio)
        let previous = try XCTUnwrap(studio.draft.latest)
        studio.searchReferences = false
        studio.draft.images = [UUID()]
        studio.generate(codex: true)
        try await waitForIdle(studio)
        XCTAssertTrue(studio.canRetryRender)
        XCTAssertEqual(try SocialServerFixture.turns(binary).map(\.mode), ["disabled"])
        XCTAssertEqual(studio.reference(for: .youtube), SocialPlatform.youtube.reference)
        XCTAssertFalse(studio.errorMessage.isEmpty)
        let pending = studio.pendingTexts
        XCTAssertTrue(pending[.x]?.contains("Keep your palette on one card.") == true)
        XCTAssertEqual(studio.displayedTexts, pending)
        XCTAssertEqual(studio.draft.latest, previous)
        XCTAssertEqual(try studio.files.load()?.latest, previous)
        studio.draft.images = []
        studio.retryRender()
        try await waitForIdle(studio, timeout: .seconds(240))
        XCTAssertTrue(studio.errorMessage.isEmpty, studio.errorMessage)
        XCTAssertFalse(studio.canRetryRender)
        let rendered = try XCTUnwrap(studio.draft.latest)
        XCTAssertNotEqual(rendered.id, previous.id)
        XCTAssertTrue(rendered.codex)
        XCTAssertEqual(rendered.slideCount, 4)
        XCTAssertEqual(studio.texts, pending)
        XCTAssertEqual(try studio.files.texts(rendered), pending)
        XCTAssertEqual(try SocialServerFixture.turns(binary).map(\.mode), ["disabled"])
    }

    func testReloadRestoresTemporarilyMissingCopyWithoutForgettingLastPack() async throws {
        let base = try temporaryDirectory()
        let product = Product(name: "微型色板")
        let promotion = PromoStudio(directory: base)
        let original = SocialStudio(product: product, base: base, codexExecutable: { nil })
        original.start(product, promotion: promotion.main)
        try await waitForIdle(original)
        original.edit("这是上次手动修改的内容", for: .bilibili)
        let previous = try XCTUnwrap(original.draft.latest)
        let file = original.files.directory(previous, .bilibili).appending(path: "文案.txt")
        let saved = try Data(contentsOf: file)
        try FileManager.default.removeItem(at: file)
        let studio = SocialStudio(product: product, base: base, codexExecutable: { nil })
        studio.start(product, promotion: promotion.main)
        try await waitForIdle(studio)
        XCTAssertTrue(studio.needsReload)
        XCTAssertFalse(studio.errorMessage.isEmpty)
        XCTAssertEqual(try studio.files.load()?.latest, previous)
        try saved.write(to: file)
        studio.reload()
        try await waitForIdle(studio)
        XCTAssertFalse(studio.needsReload)
        XCTAssertTrue(studio.errorMessage.isEmpty, studio.errorMessage)
        XCTAssertEqual(studio.draft.latest, previous)
        XCTAssertEqual(studio.texts, original.texts)
    }

    func testLocalFirstRunEditsAndReopeningKeepEachProductSeparate() async throws {
        let base = try temporaryDirectory()
        let promotion = PromoStudio(directory: base)
        let product = Product(name: "微型色板")
        let first = SocialStudio(product: product, base: base)
        first.start(product, promotion: promotion.main)
        try await waitForIdle(first)
        let initial = try XCTUnwrap(first.draft.latest)
        XCTAssertFalse(initial.codex)
        XCTAssertTrue(initial.images.isEmpty)
        XCTAssertTrue(first.errorMessage.isEmpty)
        XCTAssertEqual(first.texts.count, 7)
        first.edit("一张新的配色卡片", for: .x)
        first.draft.brief.highlights = ["随时取色"]
        XCTAssertTrue(first.draft.changed)
        let restored = SocialStudio(product: product, base: base)
        restored.start(product, promotion: promotion.main)
        try await waitForIdle(restored)
        XCTAssertEqual(restored.texts[.x], "一张新的配色卡片")
        XCTAssertEqual(restored.draft, first.draft)
        XCTAssertNil(try SocialFiles(base: base, productID: UUID()).load())
        restored.generate()
        try await waitForIdle(restored)
        XCTAssertFalse(restored.draft.changed)
        XCTAssertNotEqual(restored.draft.latest?.id, initial.id)
        XCTAssertTrue(restored.texts[.rednote]?.contains("随时取色") == true)
        XCTAssertEqual(try first.files.texts(initial)[.x], "一张新的配色卡片")
    }

    func testInvalidLinkAndFailedImportPreserveLastGoodPack() async throws {
        let base = try temporaryDirectory()
        let product = Product(name: "配色板")
        let studio = SocialStudio(product: product, base: base)
        studio.start(product, promotion: PromoStudio(directory: base).main)
        try await waitForIdle(studio)
        let pack = try XCTUnwrap(studio.draft.latest)
        studio.draft.brief.link = "https://user:password@example.com"
        studio.generate()
        try await waitForIdle(studio)
        XCTAssertTrue(studio.errorMessage.contains("HTTPS"))
        XCTAssertEqual(studio.draft.latest, pack)
        studio.add([base.appending(path: "missing.png")])
        try await waitForIdle(studio)
        XCTAssertFalse(studio.errorMessage.isEmpty)
        XCTAssertTrue(studio.draft.images.isEmpty)
        XCTAssertEqual(studio.draft.latest, pack)
        XCTAssertEqual(try studio.files.texts(pack), studio.texts)
    }

    func testMatchingHighlightsFollowImageOrderInsteadOfAddingGenericScenes() async {
        let highlights = ["选三件事", "开始专注", "查看这一周"]
        let brief = SocialBrief(name: "任务卡", summary: "每天三件事", highlights: highlights, audience: "", link: "")
        let posts = SocialCopy.local(brief, imageCount: 3)
        XCTAssertEqual(posts[.rednote]?.captions, highlights)
        XCTAssertEqual(posts[.bilibili]?.captions, highlights)
        XCTAssertTrue(posts[.x]?.captions.allSatisfy(SocialLanguage.isEnglish) == true)
    }
}
