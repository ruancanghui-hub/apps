import Foundation

extension StoreCreativeProject {
    static func rejectLink(_ url: URL) throws {
        if (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil {
            throw PromoFailure("创意工程不支持符号链接，请检查 \(url.lastPathComponent)。")
        }
    }

    func createDirectories() throws {
        let manager = FileManager.default
        for folder in [base, root, production, production.appending(path: "screens"),
                       production.appending(path: "art"), production.appending(path: "footage"), exports] {
            try Self.rejectLink(folder)
            try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        try Self.rejectLink(brief)
        try Self.rejectLink(production.appending(path: "art/BarlowCondensed_700Bold.ttf"))
        for lang in ["zh", "en"] {
            for (family, _) in Self.devices {
                try Self.rejectLink(production.appending(path: "footage/\(family)-\(lang)-guide.json"))
            }
        }
    }

    func checkedFile(_ relative: String) throws -> URL {
        let parts = relative.components(separatedBy: "/")
        guard parts.count >= 2, ["screens", "art", "footage"].contains(parts[0]),
              parts.allSatisfy({ !["", ".", ".."].contains($0) }), !relative.contains("\0")
        else { throw PromoFailure("请在 brief.json 中使用工程内的相对素材路径。") }
        var file = production
        for part in parts {
            file = file.appending(component: part)
            try Self.rejectLink(file)
        }
        return file
    }

    func readBrief(_ product: String) throws -> Brief {
        try StoreMedia.verifyFile(brief, extensions: ["json"], limit: 2_000_000)
        guard let plan = try? JSONDecoder().decode(Brief.self, from: Data(contentsOf: brief)) else {
            throw PromoFailure("无法读取 brief.json，请核对双语字段和 JSON 格式。已保留原文件。")
        }
        guard plan.product == product else { throw PromoFailure("已有创意工程属于其他 Bundle ID，请先核对或移走 Creative 文件夹。") }
        guard Set(plan.locales.keys) == ["zh-Hans", "en"] else { throw PromoFailure("需要 zh-Hans 和 en 两种语言。") }
        for (key, value) in plan.locales {
            guard value.code == (key == "en" ? "en" : "zh"), !value.name.trimmed.isEmpty, !value.search.trimmed.isEmpty,
                  value.titles.count == 4, value.details.count == 4, (4...5).contains(value.captions.count),
                  (value.titles + value.captions).allSatisfy({ !$0.trimmed.isEmpty }),
                  [0, 4].contains(value.phone.count), [0, 4].contains(value.pad.count),
                  !value.phone.isEmpty || !value.pad.isEmpty
            else { throw PromoFailure("请核对 \(key) 的名称、4 组标题与说明、4–5 条视频文案，以及每种启用设备的 4 张截图。") }
        }
        for path in plan.art {
            let file = try checkedFile(path)
            if (try? StoreMedia.dimensions(file)) == nil {
                throw PromoFailure("插画 \(path) 缺失或无效。如需无插画版，请将 brief.json 中的 art 设为空数组。")
            }
        }
        return plan
    }

    static var modules: URL {
        URL.applicationSupportDirectory.appending(path: "AppShelf/CreativeRuntime/node_modules")
    }

    static func node(home: URL = URL.homeDirectory) -> URL? {
        let fm = FileManager.default
        var candidates = [home.appending(path: ".local/share/fnm/aliases/default/bin/node")]
        for (versions, binary) in [
            (".local/share/fnm/node-versions", "installation/bin/node"),
            ("Library/Application Support/fnm/node-versions", "installation/bin/node"),
            (".fnm/node-versions", "installation/bin/node"), (".nvm/versions/node", "bin/node"),
        ] {
            let root = home.appending(path: versions)
            let names = (try? fm.contentsOfDirectory(atPath: root.path)) ?? []
            candidates += names.filter { $0.hasPrefix("v") }.sorted {
                $0.compare($1, options: .numeric) == .orderedDescending
            }.map { root.appending(component: $0).appending(path: binary) }
        }
        candidates += [home.appending(path: ".volta/bin/node"), URL(filePath: "/opt/homebrew/bin/node"),
                       URL(filePath: "/usr/local/bin/node"), URL(filePath: "/opt/local/bin/node")]
        return candidates.first {
            fm.isExecutableFile(atPath: $0.path) &&
                (try? $0.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
    }

    private static var renderer: URL? {
        if let entry = Bundle.main.url(forResource: "start", withExtension: "cjs", subdirectory: "StoreCreative") {
            return entry
        }
        #if DEBUG
        // swift test has no app bundle. Only tests can use this checkout's bundled renderer.
        if Bundle.allBundles.contains(where: { $0.bundleURL.pathExtension == "xctest" }) {
            return URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
                .appending(path: "script/StoreCreative/start.cjs")
        }
        #endif
        return nil
    }

    /// Run only the renderer shipped in this signed application. User projects
    /// provide data, never executable entry points, environment variables or flags.
    func export(_ draft: ShippingDraft, destination: URL? = nil) async throws -> (folder: URL, message: String) {
        let status = try await prepare(draft)
        guard status.problems.isEmpty else { throw PromoFailure(status.problems.joined(separator: " ")) }
        guard let entry = Self.renderer
        else { throw PromoFailure("应用包缺少新版创意工具，请重新安装应用架。") }
        try Self.rejectLink(entry.deletingLastPathComponent())
        try Self.rejectLink(entry)
        guard let node = Self.node() else { throw PromoFailure("未找到 Node.js，请通过 fnm 或 Homebrew 安装后重试。") }
        let fm = FileManager.default
        guard fm.fileExists(atPath: Self.modules.path) else {
            throw PromoFailure("缺少导出依赖。请检查 ~/Library/Application Support/AppShelf/CreativeRuntime/node_modules。")
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let name = formatter.string(from: Date()) + "-" + UUID().uuidString.prefix(6)
        let folder = (destination ?? exports).appending(path: name)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let log = folder.appending(path: "export.log")
        try Data().write(to: log, options: .withoutOverwriting)
        let file = try FileHandle(forWritingTo: log)
        defer { try? file.close() }
        let child = Process()
        child.executableURL = node
        child.currentDirectoryURL = entry.deletingLastPathComponent()
        child.arguments = [entry.path, brief.path, folder.path]
        child.environment = [
            "PATH": node.deletingLastPathComponent().path + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin",
            "NODE_PATH": Self.modules.path, "HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory(),
            "LANG": "en_US.UTF-8",
        ]
        child.standardInput = FileHandle.nullDevice
        child.standardOutput = file
        child.standardError = file
        try Task.checkCancellation()
        try child.run()
        defer { if child.isRunning { child.terminate() } }
        let deadline = ContinuousClock.now + .seconds(1800)
        while child.isRunning {
            guard ContinuousClock.now < deadline else { throw PromoFailure("视频合成超过 30 分钟，请检查导出日志。") }
            try await Task.sleep(for: .milliseconds(400))
        }
        guard child.terminationStatus == 0 else {
            let reader = try FileHandle(forReadingFrom: log)
            defer { try? reader.close() }
            let end = try reader.seekToEnd()
            try reader.seek(toOffset: end > 4096 ? end - 4096 : 0)
            let tail = String(decoding: try reader.readToEnd() ?? Data(), as: UTF8.self)
            let detail = tail.split(separator: "\n").last(where: { $0.contains("Error:") }) ?? ""
            throw PromoFailure("创意导出失败。\(detail.prefix(220)) 请查看 \(log.path)。")
        }
        let files = (try fm.subpathsOfDirectory(atPath: folder.path)).map { ($0 as NSString).pathExtension.lowercased() }
        let images = files.filter { ["png", "jpg", "jpeg"].contains($0) }.count
        let videos = files.filter { $0 == "mp4" }.count
        guard images > 0, status.movies == 0 || videos > 0 else {
            throw PromoFailure("未找到预期的输出文件，请查看 \(log.path)。")
        }
        let info = ["本次导出 \(images) 张图片、\(videos) 个视频，含不同尺寸。"] + status.notes
        return (folder, info.joined(separator: " "))
    }
}
