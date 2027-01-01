import XCTest

@testable import AppShelf

final class SocialCopyTests: XCTestCase {
    private let sample = SocialBrief(
        name: "微型 色板", summary: "把几种颜色放进一张卡片。", highlights: ["保存配色", "复制色值", " 保存配色 "],
        audience: "插画爱好者", link: "https://example.org/colours")

    func testLocalCopyUsesProductDetailsAcrossSevenDistinctPosts() throws {
        let posts = SocialCopy.local(sample)
        XCTAssertEqual(Set(posts.keys), Set(SocialPlatform.allCases))
        XCTAssertEqual(Set(posts.values.map(\.text)).count, 7)
        XCTAssertEqual(SocialPlatform.allCases.filter(\.isEnglish), [.x, .facebook, .youtube])
        for platform in SocialPlatform.allCases where !platform.isEnglish {
            let post = try XCTUnwrap(posts[platform])
            XCTAssertTrue(post.text.contains(sample.name))
            XCTAssertTrue(post.text.contains(sample.summary))
            if platform != .douyin { XCTAssertTrue(post.text.contains(sample.audience)) }
            XCTAssertTrue(post.text.contains("复制色值"))
            XCTAssertEqual(post.text.components(separatedBy: sample.link).count, 2)
            XCTAssertTrue(post.text.contains("#微型色板"))
            XCTAssertEqual(post.captions.filter { $0 == "保存配色" }.count, 1)
            XCTAssertTrue((3...6).contains(post.captions.count))
        }
        for platform in SocialPlatform.allCases where platform.isEnglish {
            let post = try XCTUnwrap(posts[platform])
            XCTAssertTrue(([post.title, post.body] + post.tags + post.captions).allSatisfy(SocialLanguage.isEnglish))
            XCTAssertEqual(post.text.components(separatedBy: sample.link).count, 2)
        }
        for platform in [SocialPlatform.douyin, .facebook, .kuaishou, .youtube] {
            let post = try XCTUnwrap(posts[platform])
            let source = try XCTUnwrap(post.reference)
            XCTAssertNotNil(source.sourceURL)
            XCTAssertGreaterThanOrEqual(source.likes, 1_000)
            XCTAssertFalse(source.live)
            XCTAssertFalse(post.text.contains(source.url))
            XCTAssertFalse(post.text.contains(String(source.likes)))
        }
        XCTAssertTrue(try XCTUnwrap(posts[.rednote]).body.contains("✓ 保存配色"))
        XCTAssertTrue(try XCTUnwrap(posts[.bilibili]).body.contains("2. 复制色值"))
    }

    func testMinimalAndLongBriefsKeepSlidesAndURLUsable() throws {
        let minimal = SocialBrief(name: "界面速览", summary: "", highlights: [], audience: "", link: "")
        for post in SocialCopy.local(minimal).values {
            XCTAssertFalse(post.title.isEmpty)
            XCTAssertFalse(post.body.isEmpty)
            XCTAssertGreaterThanOrEqual(post.captions.count, 3)
        }
        var long = sample
        long.summary = String(repeating: "颜色🎨", count: 150)
        long.highlights = (0..<10).map { "\($0) " + long.summary }
        let posts = SocialCopy.local(long)
        XCTAssertLessThanOrEqual(try XCTUnwrap(posts[.rednote]).title.count, 20)
        let x = try XCTUnwrap(posts[.x])
        XCTAssertTrue(x.body.hasSuffix(sample.link))
        XCTAssertLessThanOrEqual(x.text.replacingOccurrences(of: sample.link, with: "").count, 255)
        XCTAssertEqual(x.captions.count, 6)
        XCTAssertTrue(x.captions.allSatisfy { $0.count <= 34 && SocialLanguage.isEnglish($0) })
    }

    func testLocalizedFieldsStayOnEnglishPlatformsAndOnlyXLimitsWholePost() throws {
        var brief = sample
        brief.english = SocialEnglish(
            name: "Tiny Palette",
            summary: String(repeating: "Save the colors from your sketches. ", count: 10),
            highlights: ["Capture a palette", "Copy color codes", "中文不应混入"])
        let posts = SocialCopy.local(brief, imageCount: 2)
        let x = try XCTUnwrap(posts[.x])
        XCTAssertEqual(x.title, "Tiny Palette")
        XCTAssertTrue(x.body.hasPrefix("Save the colors"))
        XCTAssertTrue(x.text.contains("#TinyPalette"))
        XCTAssertTrue(x.body.hasSuffix(sample.link))
        XCTAssertLessThanOrEqual(x.text.count, 280)
        XCTAssertEqual(x.captions, ["Capture a palette", "Copy color codes"])
        XCTAssertFalse(SocialLanguage.containsHan(x.text))
        for platform in [SocialPlatform.facebook, .youtube] {
            let post = try XCTUnwrap(posts[platform])
            XCTAssertTrue(post.title.contains("Tiny Palette"))
            XCTAssertTrue(post.body.hasSuffix(sample.link))
            XCTAssertEqual(post.captions, x.captions)
            XCTAssertGreaterThan(post.text.count, 280)
            XCTAssertFalse(SocialLanguage.containsHan(post.text))
        }
        for platform in SocialPlatform.allCases where !platform.isEnglish {
            let post = try XCTUnwrap(posts[platform])
            XCTAssertFalse(post.text.contains("Tiny Palette"))
            XCTAssertEqual(post.captions, ["保存配色", "复制色值"])
        }
    }

    func testEnglishOnlyInputDoesNotReplaceChinesePlatformCopy() throws {
        let brief = SocialBrief(
            name: "Note", summary: "Save a thought.", highlights: ["Start writing", "Find a note"],
            audience: "Writers", link: "")
        let posts = SocialCopy.local(brief, imageCount: 2)
        let x = try XCTUnwrap(posts[.x])
        XCTAssertEqual(x.captions, brief.highlights)
        XCTAssertEqual(x.body, brief.summary)
        for platform in SocialPlatform.allCases where !platform.isEnglish {
            let post = try XCTUnwrap(posts[platform])
            XCTAssertTrue(SocialLanguage.containsHan(post.body))
            XCTAssertFalse(post.body.contains(brief.summary))
            XCTAssertTrue(post.captions.allSatisfy(SocialLanguage.containsHan))
        }
    }

    func testCodexResponseRequiresSevenCompletePostsAndNoInjectedLink() throws {
        let chinese = SocialPost(title: "标题", body: "看图选色", tags: ["#色板", "App"], captions: ["一", "二", "三"])
        let english = SocialPost(
            title: "Save your colors", body: "Keep a palette on one card.", tags: ["#Palette", " Palette "],
            captions: ["Choose a color", "Save your palette", "Copy a color value"])
        var response = ["rednote": chinese, "x": english]
        func decode() throws -> [SocialPlatform: SocialPost] {
            try SocialCodex.decode(JSONEncoder().encode(response), link: sample.link)
        }
        XCTAssertThrowsError(try decode())
        response["bilibili"] = chinese
        XCTAssertThrowsError(try decode())
        for platform in [SocialPlatform.douyin, .kuaishou, .facebook, .youtube] {
            response[platform.rawValue] = platform.isEnglish ? english : chinese
        }
        let result = try XCTUnwrap(decode()[.x])
        XCTAssertEqual(result.tags, ["Palette"])
        XCTAssertEqual(result.body, english.body + "\n\n" + sample.link)
        for key in ["rednote", "bilibili", "douyin", "kuaishou"] {
            response[key] = english
            XCTAssertThrowsError(try decode())
            response[key] = chinese
        }
        let invalid: [(inout SocialPost) -> Void] = [
            { $0.title = "微型色板" }, { $0.body = "Try it 试一下" }, { $0.tags = ["Colors", "配色"] },
            { $0.captions[1] = "选择颜色" }, { $0.captions = ["Copy", "Save", "Save"] },
            { $0.captions[0] = String(repeating: "a", count: 35) },
            { $0.body = "Try it at https://example.org/unexpected" },
        ]
        for platform in SocialPlatform.allCases where platform.isEnglish {
            let key = platform.rawValue
            for change in invalid {
                var post = english
                change(&post)
                response[key] = post
                XCTAssertThrowsError(try decode())
            }
            response[key] = english
            response[key]?.title = String(repeating: "a", count: platform.titleLimit + 1)
            XCTAssertThrowsError(try decode())
            response[key] = english
        }
    }

    private func fixture(
        writing: String = "", firstDraft: String? = nil, settings: [String: Any] = [:],
        startupError: String? = nil, hang: Bool = false, rerouted: Bool = false
    ) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return try SocialServerFixture.install(
            in: folder, writing: writing, firstDraft: firstDraft, settings: settings,
            startupError: startupError, hang: hang, rerouted: rerouted)
    }

    private func samplePosts(badEnglish: Bool = false) throws -> String {
        let chinese = SocialPost(title: "配色", body: "色值", tags: ["配色"], captions: ["一", "二", "三"])
        let english = SocialPost(
            title: "Colors", body: "Save palettes.", tags: ["Colors"], captions: ["Pick", "Save", "Copy"])
        let posts = Dictionary(
            uniqueKeysWithValues: SocialPlatform.allCases.map {
                ($0.rawValue, $0.isEnglish && !badEnglish ? english : chinese)
            })
        return String(decoding: try JSONEncoder().encode(posts), as: UTF8.self)
    }

    func testCLIUsesIsolatedInputNoDownloadLinkAndSchemaOutput() async throws {
        let binary = try fixture(writing: samplePosts())
        var brief = sample
        brief.english = SocialEnglish(name: "LOCAL-ONLY")
        let result = try await SocialCodex.generate(brief, executable: binary)
        let turns = try SocialServerFixture.turns(binary)
        XCTAssertEqual(turns.map(\.mode), ["disabled"])
        let turn = try XCTUnwrap(turns.first)
        XCTAssertEqual(turn.model, "gpt-6.3-astra")
        XCTAssertEqual(turn.effort, "ultra")
        XCTAssertTrue(turn.images.isEmpty)
        XCTAssertEqual(Set(turn.outputKeys), Set(SocialPlatform.allCases.map(\.rawValue)))
        XCTAssertTrue(turn.prompt.contains(sample.name))
        for key in ["name", "summary", "highlights", "audience"] {
            XCTAssertTrue(turn.prompt.contains("\"\(key)\":"))
        }
        for secret in ["\"link\"", "\"english\"", "example.org", "LOCAL-ONLY"] {
            XCTAssertFalse(turn.prompt.contains(secret))
        }
        XCTAssertEqual(result.count, 7)
        for platform in SocialPlatform.allCases where platform.isEnglish {
            XCTAssertEqual(result[platform]?.title, "LOCAL-ONLY · Colors")
        }
        XCTAssertEqual(result[.rednote]?.title, "配色")
        XCTAssertEqual(result[.x]?.body, "Save palettes.\n\n" + sample.link)
        XCTAssertEqual(result[.rednote]?.body, "色值\n\n" + sample.link)
    }

    func testMissingOrMismatchedSettingsStopBeforeAnyProductDataIsSent() async throws {
        for settings: [String: Any] in [
            ["model": NSNull()], ["reasoningEffort": NSNull()],
            ["model": "wrong-model"], ["reasoningEffort": "max"],
            ["thread": ["id": "fixture", "ephemeral": false]],
            ["sandbox": ["type": "readOnly", "networkAccess": true]],
            ["approvalPolicy": "on-request"],
        ] {
            let binary = try fixture(writing: samplePosts(), settings: settings)
            do {
                _ = try await SocialCodex.generate(sample, executable: binary)
                XCTFail("Unverified session accepted")
            } catch let failure as SocialCodex.Failure {
                XCTAssertEqual(failure, .unverified)
            }
            let messages = try String(contentsOf: binary.appendingPathExtension("requests"), encoding: .utf8)
            XCTAssertTrue(messages.contains("thread/start"))
            XCTAssertFalse(messages.contains("turn/start"))
            XCTAssertFalse(messages.contains(sample.name))
            XCTAssertFalse(messages.contains(sample.summary))
            XCTAssertTrue(try SocialServerFixture.turns(binary).isEmpty)
        }
    }

    func testServerReroutingAndModelPauseMessagesCannotBecomePromotionalCopy() async throws {
        let valid = try samplePosts()
        let paused = valid.replacingOccurrences(of: "Save palettes.", with: "Creation paused. Verify the model.")
        for binary in [try fixture(writing: valid, rerouted: true), try fixture(writing: paused)] {
            do {
                _ = try await SocialCodex.generate(sample, executable: binary)
                XCTFail("A rerouted turn or model verification warning must halt generation")
            } catch let failure as SocialCodex.Failure {
                XCTAssertEqual(failure, .unverified)
            }
            XCTAssertEqual(try SocialServerFixture.turns(binary).count, 1)
        }
    }

    func testUnverifiedSearchDoesNotFallBackToAnotherModelOrSendThumbnail() async throws {
        let binary = try fixture(settings: ["reasoningEffort": "high"])
        let context = CampaignContext(previews: [Data("private".utf8)])
        do {
            _ = try await SocialCodex.campaign(sample, context: context, executable: binary)
            XCTFail("Unverified search must stop")
        } catch let failure as SocialCodex.Failure {
            XCTAssertEqual(failure, .unverified)
        }
        let messages = try String(contentsOf: binary.appendingPathExtension("requests"), encoding: .utf8)
        XCTAssertEqual(messages.components(separatedBy: "thread/start").count, 2)
        XCTAssertFalse(messages.contains("turn/start"))
        XCTAssertFalse(messages.contains("localImage"))
        XCTAssertFalse(messages.contains(sample.name))
    }

    func testBadLanguageTriggersOnlyOneRewrite() async throws {
        let binary = try fixture(writing: samplePosts(), firstDraft: samplePosts(badEnglish: true))
        let result = try await SocialCodex.generate(sample, executable: binary)
        XCTAssertEqual(result[.x]?.title, "Colors")
        let turns = try SocialServerFixture.turns(binary)
        XCTAssertEqual(turns.map(\.mode), ["disabled", "disabled"])
        XCTAssertTrue(try XCTUnwrap(turns.last).prompt.contains("重新撰写"))
        let bad = try fixture()
        do {
            _ = try await SocialCodex.generate(sample, executable: bad)
            XCTFail("An empty response is not a successful generation")
        } catch SocialCodex.Failure.malformed {}
        XCTAssertEqual(try SocialServerFixture.turns(bad).map(\.mode), ["disabled", "disabled"])
    }

    func testCLIErrorsGiveActionablePrivateDiagnostics() async throws {
        let cases: [(String, SocialCodex.Failure)] = [
            ("401 Unauthorized", .needsLogin), ("rate_limit_exceeded", .limit),
            ("model_not_found", .noModel), ("error sending request", .network),
            ("unexpected argument", .incompatible),
        ]
        for (line, expected) in cases {
            let binary = try fixture(startupError: "PRIVATE \(line)")
            do {
                _ = try await SocialCodex.generate(sample, executable: binary)
                XCTFail("Should report CLI failure")
            } catch let failure as SocialCodex.Failure {
                XCTAssertEqual(failure, expected)
                XCTAssertFalse(failure.localizedDescription.contains("PRIVATE"))
            }
        }
    }

    func testFailureTimeoutAndSensitiveInputAreReportedWithoutLeakingDiagnostics() async throws {
        let failing = try fixture(startupError: "PRIVATE")
        var unsafe = sample
        unsafe.summary = "api_key=sample"
        do {
            _ = try await SocialCodex.generate(unsafe, executable: failing)
            XCTFail("Should reject sensitive input before starting the command")
        } catch SocialCodex.Failure.sensitive {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: failing.appendingPathExtension("requests").path))
        do {
            _ = try await SocialCodex.generate(sample, executable: failing)
            XCTFail("Unexpected CLI success")
        } catch SocialCodex.Failure.failed {}
        let slow = try fixture(hang: true)
        do {
            _ = try await SocialCodex.generate(sample, executable: slow, timeout: .milliseconds(100))
            XCTFail("Missing timeout")
        } catch SocialCodex.Failure.timedOut {}
        let task = Task { try await SocialCodex.generate(sample, executable: slow) }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Cancelled request succeeded")
        } catch is CancellationError {}
    }
}
