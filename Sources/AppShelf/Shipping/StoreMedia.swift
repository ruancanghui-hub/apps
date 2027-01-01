import Foundation
import ImageIO

/// App Store media is prepared from real, localized captures only. No UI is synthesized
/// and no image, social export or movie is reused across languages as a fallback.
enum StoreMedia {
    struct Input: Codable, Equatable, Sendable {
        var screenshots: [String] = []
        var recording: String = ""
        var captions: [String] = []
        var secondRecording: String?
        var recordings: [String] { [recording, secondRecording ?? ""].filter { !$0.trimmed.isEmpty } }
        // Optional for existing drafts. A manual reorder, removal or file selection
        // takes precedence over subsequent scans, separately for photos and movies.
        var discoveredScreenshots: [String]?
        var discoveredRecordings: [String]?

        mutating func refresh(from found: Input) {
            let followImages = discoveredScreenshots.map { $0 == screenshots }
                ?? (screenshots.isEmpty || found.screenshots.starts(with: screenshots))
            if followImages, screenshots != found.screenshots {
                let prior = self
                screenshots = found.screenshots
                if !captions.isEmpty {
                    captions = screenshots.map { path in
                        guard let i = prior.screenshots.firstIndex(of: path), prior.captions.indices.contains(i) else { return "" }
                        return prior.captions[i]
                    }
                }
            }
            if followImages { discoveredScreenshots = found.discoveredScreenshots }
            let followMovies = discoveredRecordings.map { $0 == recordings }
                ?? (recordings.isEmpty || found.recordings.starts(with: recordings))
            if followMovies {
                recording = found.recording
                secondRecording = found.secondRecording
                discoveredRecordings = found.discoveredRecordings
            }
        }
    }

    struct Result: Equatable, Sendable {
        let screenshots: [URL]
        let preview: URL?
        let issues: [String]
    }

    private static let locales = ["zh-Hans", "en-US"]
    private static let imageExtensions = ["png", "jpg", "jpeg", "heic", "heif", "webp"]
    static let movieExtensions = ["mov", "mp4", "m4v"]

    static func discover(project: URL, locale: String) -> Input {
        let fm = FileManager.default
        let root = project.standardizedFileURL.resolvingSymlinksInPath()
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey]
        guard locales.contains(locale), root.isFileURL, root.path != "/", root.path != NSHomeDirectory(),
            (try? project.resourceValues(forKeys: keys).isSymbolicLink) == false,
            let paths = fm.enumerator(
                at: root, includingPropertiesForKeys: Array(keys),
                options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { return Input() }

        // Keep alternate resolutions, mockups and untranslated screenshots out of the first pass.
        // Pick one coherent gallery per device before numbering its slides.
        var sets: [String: [(path: String, rank: Int)]] = [:]
        var movies: [(path: String, relative: String)] = []
        var budget = 5_000
        let containers = ["ios", "docs", "store", "marketing", "output", "fastlane", "metadata", "workflow", "media"]
        let blocked = Set([
            "research", "tests", "test", "build", "vendor", "pods", "node_modules", "backups",
            "samples", "examples", "qa", "temp", "archive", "design", "artwork", "alternates",
        ])
        for case let file as URL in paths {
            guard !Task.isCancelled else { return Input() }
            budget -= 1
            guard budget >= 0 else { break }
            // FileManager may add /private to /var or /tmp while walking a directory.
            let components = file.pathComponents.suffix(paths.level).map { $0.lowercased() }
            guard let name = components.last,
                let attrs = try? file.resourceValues(forKeys: keys), attrs.isSymbolicLink != true
            else { continue }
            let relative = components.joined(separator: "/").replacingOccurrences(of: "_", with: "-")
            let store = matches(relative, #"app[ -]?store|screenshots?|preview[s]?|录屏|预览视频|应用截图|商店截图|上架截图|宣传图|宣传视频"#)
            // Published galleries may live next to unrelated builds in dist.
            // Only descend into explicitly named App Store exports there.
            let exported = components.first == "dist"
            if attrs.isDirectory == true {
                let productWorkflow = components.count == 3 && components.prefix(2).elementsEqual(["docs", "workflow"])
                let excluded = exported
                    ? (components.count == 2 && !matches(relative, #"app[ -]?store"#))
                        || matches(name, #"^(masters?(-8k)?|8k|artwork|duo|archive|backup)([-_. ]|$)"#)
                    : !store && !containers.contains(name) && !productWorkflow
                if components.count > 8 || blocked.contains(name) || excluded
                    || fm.fileExists(atPath: file.appending(path: ".git").path)
                {
                    paths.skipDescendants()
                }
                continue
            }
            guard store, attrs.isRegularFile == true, (attrs.fileSize ?? 0) > 0,
                !exported || matches(relative, #"^dist/[^/]+/(store|extra|screenshots?)/.*(iphone|ipad|screenshots?)[/ .-]"#),
                !matches(
                    relative,
                    #"(^|[/ -])(review|iap|purchase|subscription|thumbnail|alternate[s]?|creative|duo|prototypes?|mockups?|android|macos|icon|审核|内购|订阅)([/ .-]|$)"#
                )
            else { continue }
            let zh = matches(relative, #"(^|[/ .-])(zh(-hans|-cn)?|简体中文|中文)([/ .-]|$)"#)
            let en = matches(relative, #"(^|[/ .-])(en(-us)?|english|英文)([/ .-]|$)"#)
            guard zh != en, zh == (locale == "zh-Hans"),
                !matches(relative, #"(^|[/ .-])zh-(tw|hant|hk|mo)([/ .-]|$)"#)
            else { continue }
            let ext = file.pathExtension.lowercased()
            if movieExtensions.contains(ext) {
                movies.append((file.path, relative))
            } else if imageExtensions.contains(ext), (attrs.fileSize ?? 0) <= 64 * 1024 * 1024,
                let size = try? dimensions(file), let style = Device(size)
            {
                let rank = (exported ? 2 : 0) + (size == style.screenshot ? 0 : 1)
                let key = style.label + "/" + file.deletingLastPathComponent().path
                sets[key, default: []].append((file.path, rank))
            }
        }
        var input = Input()
        for label in ["iPhone", "iPad"] {
            let candidates = sets.keys.filter { $0.hasPrefix(label + "/") }.sorted()
            let best = candidates.min {
                (sets[$0]?.map(\.rank).min() ?? 2) < (sets[$1]?.map(\.rank).min() ?? 2)
            }
            if let best, let group = sets[best] {
                input.screenshots += group.map(\.path).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                    .prefix(10)
            }
        }
        // If several recordings compete, the operator should select the correct sequence.
        if movies.count == 1 { input.recording = movies[0].path }
        if movies.count == 2 {
            let devices = movies.map(\.relative)
            let phone = devices.indices.filter { matches(devices[$0], #"(^|[/ _.-])i?phone([/ _.-]|$)"#) }
            let pad = devices.indices.filter { matches(devices[$0], #"(^|[/ _.-])i?pad([/ _.-]|$)"#) }
            if phone.count == 1, pad.count == 1, phone[0] != pad[0] {
                input.recording = movies[phone[0]].path
                input.secondRecording = movies[pad[0]].path
            }
        }
        if !input.screenshots.isEmpty { input.discoveredScreenshots = input.screenshots }
        if !input.recordings.isEmpty { input.discoveredRecordings = input.recordings }
        return input
    }

    private static func matches(_ value: String, _ pattern: String) -> Bool {
        value.range(of: pattern, options: .regularExpression) != nil
    }

    static func prepare(input: Input, locale: String, appName: String, output: URL) async throws -> Result {
        try Task.checkCancellation()
        let fm = FileManager.default
        guard locales.contains(locale), output.isFileURL,
            !["/", NSHomeDirectory()].contains(output.standardizedFileURL.path)
        else { throw PromoFailure("请指定上架包目录和有效的商店语言。") }
        let localeName = locale == "zh-Hans" ? "简体中文" : "英文"
        let parent = output.appending(path: "media", directoryHint: .isDirectory)
        let dest = parent.appending(path: locale, directoryHint: .isDirectory)
        for url in [output, parent, dest] {
            if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
                || (try? fm.destinationOfSymbolicLink(atPath: url.path)) != nil
            {
                throw PromoFailure("素材目录不能使用符号链接。")
            }
        }
        guard !fm.fileExists(atPath: dest.path) else {
            throw PromoFailure("\(localeName)上架素材已经存在，请在新的上架包中重新生成。")
        }
        let staging = parent.appending(path: "." + UUID().uuidString, directoryHint: .isDirectory)
        let shots = staging.appending(path: "screenshots", directoryHint: .isDirectory)
        try fm.createDirectory(at: shots, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: staging) }
        var issues = [String]()
        var files = [URL]()
        var seen = Set<String>()
        var counts: [String: Int] = [:]
        var skipped = Set<String>()
        var preview: URL?
        for (idx, path) in input.screenshots.enumerated() {
            try Task.checkCancellation()
            let source = URL(fileURLWithPath: path)
            let name = String(format: "%02d.png", files.count + 1)
            let temp = shots.appending(path: name)
            do {
                try autoreleasepool {
                    guard path.hasPrefix("/"), seen.insert(source.standardizedFileURL.path).inserted else {
                        throw PromoFailure("请移除重复的截图或重新选择文件。")
                    }
                    guard let device = Device(try dimensions(source)) else {
                        throw PromoFailure("请选择完整的 iPhone 或 iPad 应用界面截图。")
                    }
                    guard counts[device.label, default: 0] < 10 else {
                        skipped.insert(device.label)
                        return
                    }
                    let title = input.captions.indices.contains(idx) ? input.captions[idx].trimmed : ""
                    try renderScreenshot(source, app: appName, caption: title, size: device.screenshot, into: temp)
                    try validateScreenshot(temp)
                    files.append(dest.appending(path: "screenshots/" + name))
                    counts[device.label, default: 0] += 1
                }
            } catch {
                try? fm.removeItem(at: temp)
                issues.append("\(localeName)第 \(idx + 1) 张截图未导出。\(error.localizedDescription)")
            }
        }
        for device in skipped.sorted() { issues.append("\(localeName)的 \(device) 截图超出 10 张，请调整选择。") }
        if files.isEmpty { issues.append("请导入\(localeName)实机或模拟器截图。") }
        if input.recording.trimmed.isEmpty {
            issues.append("请导入 15–30 秒的\(localeName)应用内录屏。")
        } else {
            let movie = staging.appending(path: "preview.mp4")
            do {
                guard input.recording.hasPrefix("/") else { throw PromoFailure("请选择本机录屏文件。") }
                try await renderPreview(URL(fileURLWithPath: input.recording), into: movie)
                try await validatePreview(movie)
                preview = dest.appending(path: "preview.mp4")
            } catch is CancellationError { throw CancellationError() } catch {
                try? fm.removeItem(at: movie)
                issues.append("\(localeName)预览视频未导出。\(error.localizedDescription)")
            }
        }
        try Task.checkCancellation()
        if !files.isEmpty || preview != nil { try fm.moveItem(at: staging, to: dest) }
        return Result(screenshots: files, preview: preview, issues: issues)
    }

    static func isPadScreenshot(_ url: URL) -> Bool {
        guard let size = try? dimensions(url) else { return false }
        return Device(size)?.pad == true
    }

    struct Device {
        let pad: Bool
        let landscape: Bool
        var label: String { pad ? "iPad" : "iPhone" }
        var screenshot: CGSize { oriented(pad ? 2064 : 1320, pad ? 2752 : 2868) }
        var preview: CGSize { oriented(pad ? 1200 : 886, pad ? 1600 : 1920) }
        init?(_ size: CGSize) {
            let short = min(size.width, size.height)
            let long = max(size.width, size.height)
            guard short >= 320, long <= 8192, (0.40...0.81).contains(short / long) else { return nil }
            pad = short / long > 0.62
            landscape = size.width > size.height
        }
        private func oriented(_ short: CGFloat, _ long: CGFloat) -> CGSize {
            landscape ? CGSize(width: long, height: short) : CGSize(width: short, height: long)
        }
    }

    static func verifyFile(_ url: URL, extensions: [String], limit: Int) throws {
        guard url.isFileURL, extensions.contains(url.pathExtension.lowercased()),
            let attrs = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey]),
            attrs.isSymbolicLink == false, attrs.isRegularFile == true,
            let bytes = attrs.fileSize, bytes > 0, bytes <= limit
        else { throw PromoFailure("文件不存在、格式不受支持、文件过大或为符号链接。") }
    }
}
