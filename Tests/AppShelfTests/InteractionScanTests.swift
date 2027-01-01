import Foundation
import XCTest

@testable import AppShelf

final class InteractionScanTests: XCTestCase {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(
            path: "互动分析 \(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    @discardableResult
    private func write(_ text: String, _ path: String, in root: URL) throws -> URL {
        let file = root.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
        return file
    }

    private func space(_ root: URL) -> Workspace {
        Workspace(path: root.path, identity: PathTools.identity(root.path))
    }

    private func observed(_ result: InteractionScan) -> Set<String> {
        Set(result.signals.map { $0.action + ":" + $0.subject })
    }

    func testResolvesGesturesFromHandlersEffectsAndQuantityChoices() async throws {
        let root = try folder()
        try write(
            """
            String get appTitle => tr('泊舟', 'Blue Bay', '港');
            """, "lib/l10n/app_localizations.dart", in: root)
        try write(
            """
            /* declarations in comments do not run
               onLongPress: burnTask */
            final label = "onShake = capturePhoto()";
            final amounts = metric ? [100, 200, 400] : [4, 8, 12];
            final int ml;
            onTap: _water,
            Future<void> _water(int value) => store.addIntake(value);
            onHorizontalDragUpdate: (drag) => choose(drag.delta.dx),
            exportPostcard(bitmap);
            """, "lib/modules/home/drink_amount.dart", in: root)
        try write(
            """
            final portrait = pet(character.id);
            final level = progress.clamp(0, 1);
            final tint = ColorFiltered(...);
            ClipPath(clipper: Wave(level), child: portrait)
            """, "lib/views/portrait.dart", in: root)
        let first = await InteractionScan.inspect(space(root))
        XCTAssertEqual(first.filesRead, 3)
        XCTAssertEqual(first.englishName, "Blue Bay")
        XCTAssertEqual(first.amounts, [100, 200, 400])
        XCTAssertEqual(observed(first), ["tap:water", "record:water", "drag:water", "fill:pet", "export:postcard"])
        XCTAssertEqual(first.signals.first(where: { $0.action == "tap" })?.line, 6)
        XCTAssertEqual(first.signals.first(where: { $0.action == "fill" })?.line, 4)
        XCTAssertEqual(first.signals.first(where: { $0.action == "fill" })?.file, "lib/views/portrait.dart")
        let second = await InteractionScan.inspect(space(root))
        XCTAssertEqual(first.signals, second.signals)
    }

    func testSwiftWebAndAndroidUseCodeSignalsWithoutProjectNameRules() async throws {
        let root = try folder()
        try write(
            """
            func begin() { startCountdown() }
            TextField("Shake", text: $draft)
                .onTapGesture { completeTask() }
            """, "Sources/Sessions/TimerView.swift", in: root)
        try write(
            """
            const title = 'startLayout()';
            const work = <button onClick={() => cropImage(photo)}>Save</button>;
            const masks = <div onPointerMove={dragCard}/>;
            """, "src/components/Filters.tsx", in: root)
        try write(
            """
            controls.setOnLongClickListener { startRecording() }
            gallery.setOnClickListener { exportImage() }
            """, "app/src/main/java/com/domain/ui/AudioActivity.kt", in: root)
        let result = await InteractionScan.inspect(space(root))
        let found = observed(result)
        XCTAssertTrue(
            found.isSuperset(of: [
                "timer:timer", "complete:task", "input:text", "crop:photo", "record:audio", "export:image", "drag:card",
                "longPress:audio",
            ]), "\(found)")
        XCTAssertFalse(found.contains("layout:card"))
        XCTAssertTrue(result.amounts.isEmpty)
    }

    func testDistinctFlowsWithSameFilenameAndSameAssets() async throws {
        let root = try folder()
        try write(
            """
            final paper = stickyNote();
            _press = Timer(const Duration(milliseconds: 740), () => burnTask(id));
            child: PaperFall(origin, jar);
            onTap: () => jar.shake(),
            """, "lib/main.dart", in: root)
        try write("asset", "assets/artwork/cover.png", in: root)
        let old = await InteractionScan.inspect(space(root))
        XCTAssertTrue(observed(old).isSuperset(of: ["longPress:paper", "burn:paper", "drop:paper", "shake:jar"]))
        XCTAssertEqual(old.holdMilliseconds, 740)
        try write(
            """
            final character = currentAvatar;
            final progress = controller.progress;
            Positioned.fill(child: background);
            TextField(onChanged: typeText)
            void startLayout() => generate();
            void onShake() => shuffle();
            void updateSticker() => save();
            """, "lib/main.dart", in: root)
        let revised = await InteractionScan.inspect(space(root))
        XCTAssertTrue(
            observed(revised).isSuperset(of: [
                "input:text", "layout:card", "shake:layout", "shuffle:card", "edit:sticker",
            ]))
        XCTAssertFalse(observed(revised).contains("fill:pet"))
        XCTAssertFalse(revised.signals.contains { $0.subject == "paper" })
        XCTAssertNil(revised.holdMilliseconds)
        XCTAssertEqual(old.images, revised.images)
    }

    func testMediaReferencesRankSequencesWithoutTreatingDesignSourcesAsAssets() async throws {
        let root = try folder()
        try write(
            """
            final frame = 'assets/frames/fish$index.png';
            final audio = 'assets/audio/splash.wav';
            final outsider = '../../ghost.png';
            """, "lib/home.dart", in: root)
        for path in [
            "assets/frames/fish10.png", "assets/frames/fish2.png", "assets/other.png", "assets/fonts/text.ttf",
            "assets/audio/splash.wav", "assets/voice/login.wav", "assets/boards/generated_sources/test.png",
            "assets/design_refs/prototype.jpg", "assets/uploads/copied.png", "assets/readme.md",
        ] { try write("example", path, in: root) }
        let result = await InteractionScan.inspect(space(root))
        XCTAssertEqual(result.images.map(\.lastPathComponent), ["fish2.png", "fish10.png", "other.png"])
        XCTAssertEqual(result.sounds.map(\.lastPathComponent), ["splash.wav"])
        XCTAssertEqual(result.fonts.map(\.lastPathComponent), ["text.ttf"])
        let frame = try XCTUnwrap(result.images.first)
        XCTAssertEqual(result.data(frame), Data("example".utf8))
        XCTAssertNil(result.data(frame, limit: 5))
        XCTAssertNil(result.data(root.appending(path: "lib/home.dart")))
    }

    func testRejectsHiddenPrivateGeneratedAndLinkedSourcesAndRechecksOnRead() async throws {
        let root = try folder()
        let elsewhere = try folder()
        let payload = "void startRecording() {}"
        for path in [
            "src/.hidden.js", "test/cases.dart", "build/home.dart", "lib/private/key.dart",
            "src/settings/Profile.swift", "lib/.env.dart", "node_modules/use.js", "src/secret_key.dart",
            "lib/generated/autogen.dart", "nested/pubspec.yaml", "nested/app/lib/home.dart",
        ] {
            try write(payload, path, in: root)
        }
        let original = try write(payload, "lib/entry.swift", in: elsewhere)
        let fm = FileManager.default
        try fm.createSymbolicLink(at: root.appending(path: "lib/alias.swift"), withDestinationURL: original)
        try fm.createSymbolicLink(at: root.appending(path: "src/sub"), withDestinationURL: elsewhere)
        try fm.linkItem(at: original, to: root.appending(path: "src/link.js"))
        let publicImage = try write("cover", "assets/art/first.png", in: root)
        try fm.createSymbolicLink(at: root.appending(path: "assets/link.png"), withDestinationURL: original)
        var current = space(root)
        current.root = elsewhere.path
        current.openRoot = true
        let result = await InteractionScan.inspect(current)
        XCTAssertTrue(result.signals.isEmpty)
        XCTAssertEqual(result.filesRead, 0)
        XCTAssertEqual(result.images.count, 1)
        let frame = try XCTUnwrap(result.images.first)
        XCTAssertEqual(result.data(frame), Data("cover".utf8))
        try fm.removeItem(at: publicImage)
        try fm.createSymbolicLink(at: publicImage, withDestinationURL: original)
        XCTAssertNil(result.data(frame))
        current.identity = space(elsewhere).identity
        let stale = await InteractionScan.inspect(current)
        XCTAssertNil(stale.workspace)
        let cancelled = await Task { [project = space(root)] in
            withUnsafeCurrentTask { $0?.cancel() }
            return await InteractionScan.inspect(project)
        }.value
        XCTAssertNil(cancelled.workspace)
    }

    func testDoesNotEmitCompilerGluePlaceholdersOrSensitiveStrings() async throws {
        let root = try folder()
        try write(
            """
            // onTap: () => recordWater()
            const appTitle = "profile@example.invalid";
            final icon = Icons.water_drop_outlined;
            final theme = style.paper;
            final mode = ScrollViewKeyboardDismissBehavior.onDrag;
            final title = 'addIntake() onTapGesture()';
            """, "lib/app.dart", in: root)
        try write(String(repeating: "captureImage();", count: 30_000), "src/oversized.js", in: root)
        let result = await InteractionScan.inspect(space(root))
        XCTAssertEqual(result.filesRead, 1)
        XCTAssertEqual(result.englishName, "")
        XCTAssertTrue(result.signals.isEmpty, "\(result.signals)")
    }
}
