import Darwin
import Foundation
import ImageIO

/// Read-only suggestions for the selected application. Never search the enclosing repository or sibling apps.
enum CampaignDiscovery {
    struct Result: Sendable {
        var summary = ""
        var highlights: [String] = []
        var artworks: [URL] = []
        var screens: [URL] = []
        var english: [URL] = []
        var movie: URL?
        var icon: URL?
    }

    static func discover(in workspace: Workspace) async -> Result {
        let path = workspace.path
        let parts = path.split(separator: "/")
        guard !Task.isCancelled, !workspace.identity.isEmpty, path.hasPrefix("/"), !parts.isEmpty,
            path.rangeOfCharacter(from: .controlCharacters) == nil, !parts.contains(".."), !parts.contains(".")
        else { return Result() }
        let alias = path.hasPrefix("/tmp/") || path.hasPrefix("/var/")
        let root = alias ? "/private" + path : path
        let directory = open(root, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_DIRECTORY)
        guard directory >= 0 else { return Result() }
        defer { close(directory) }
        var info = stat()
        guard fstat(directory, &info) == 0, workspace.identity == "\(info.st_dev):\(info.st_ino)" else {
            return Result()
        }
        var scan = Scan(directory: directory, root: URL(fileURLWithPath: root, isDirectory: true))
        scan.collect()
        return Task.isCancelled ? Result() : scan.result
    }

    private enum Folder {
        case marketing, gallery, assets, artwork, icons, qa, builds, releases, release
    }

    private enum Kind: CaseIterable {
        case icon, english, artwork, screen, movie
    }

    private struct Candidate {
        let path: String
        let priority: Int
        let number: Int
        let qa: Bool
    }

    private struct Scan {
        let directory: Int32
        let root: URL
        var result = Result()
        var candidates: [Kind: [Candidate]] = [:]
        var foldersLeft = 120
        var entriesLeft = 6000

        mutating func collect() {
            readDescription()
            for folder in [
                "docs/app_store_connect", "app_store_connect", "store", "googleplay", "marketing",
                "promo", "docs/marketing", "docs/promo", "推广", "推广素材", "宣传素材", "商店素材", "docs/宣传素材",
                "商店", "上架", "上架素材",
            ] { visit(folder, .marketing) }
            for folder in [
                "screenshots", "screenshot", "app_screenshots", "store_screenshots", "appstore_screenshots",
                "appstore", "playstore", "docs/screenshots", "images/screenshots", "docs/appstore", "docs/playstore",
                "fastlane/screenshots", "ios/fastlane/screenshots", "ios/screenshots", "android/screenshots",
                "macos/screenshots",
                "截图", "应用截图", "上架截图", "商店截图", "推广截图", "docs/商店截图", "应用商店截图", "产品截图", "宣传截图", "App截图",
            ] { visit(folder, .gallery) }
            for base in ["fastlane", "android/fastlane"] {
                for language in ["zh-CN", "zh-Hans", "en-US", "en-GB"] {
                    visit("\(base)/metadata/android/\(language)/images", .gallery)
                }
            }
            visit("assets", .assets)
            for folder in ["branding", "artwork", "illustrations", "docs/宣传页", "宣传页", "原画", "插画"] {
                visit(folder, .artwork)
            }
            visit("ios/Runner/Assets.xcassets/AppIcon.appiconset", .icons)
            for folder in ["qa", "docs/qa", "build"] { visit(folder, folder == "build" ? .builds : .qa) }
            for kind in Kind.allCases {
                select(kind)
            }
        }

        // Enumerate only known collections. QA may contain a complete app or source snapshot, so never
        // descend into arbitrary subfolders, even inside a collection.
        mutating func visit(_ path: String, _ folder: Folder, depth: Int = 0) {
            guard depth <= 5, foldersLeft > 0, entriesLeft > 0, !Task.isCancelled else { return }
            let fd = openat(directory, path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_DIRECTORY)
            guard fd >= 0 else { return }
            guard let stream = fdopendir(fd) else {
                close(fd)
                return
            }
            defer { closedir(stream) }
            foldersLeft -= 1
            var children: [(String, Folder)] = []
            var remaining = 1200
            while entriesLeft > 0, remaining > 0, !Task.isCancelled, let entry = readdir(stream) {
                remaining -= 1
                entriesLeft -= 1
                let count = Int(entry.pointee.d_namlen)
                guard
                    let name = withUnsafeBytes(
                        of: &entry.pointee.d_name, { String(bytes: $0.prefix(count), encoding: .utf8) }),
                    !name.hasPrefix("."), name.rangeOfCharacter(from: .controlCharacters) == nil
                else { continue }
                let lower = name.lowercased()
                guard !Self.excluded.contains(where: lower.contains),
                    !lower.replacingOccurrences(of: "preview", with: "").contains("review")
                else { continue }
                if entry.pointee.d_type == DT_DIR, let type = subfolder(lower, in: folder) {
                    children.append((name, type))
                } else if entry.pointee.d_type == DT_REG {
                    classify(name: name, path: path, folder: folder)
                }
            }
            for (name, type) in children.sorted(by: { $0.0.localizedStandardCompare($1.0) == .orderedDescending }) {
                visit(path + "/" + name, type, depth: depth + 1)
            }
        }

        private static let excluded = [
            "private", "internal", "secret", "password", "credential", "debug", "test-account",
            "login", "signin", "profile", "checkout", "receipt", "payment", "simulated", "token", "account",
            "审核", "账号", "密码", "登录", "内部", "隐私", "测试账户", "个人信息",
        ]

        private func subfolder(_ name: String, in folder: Folder) -> Folder? {
            let key = name.filter { !"_- ".contains($0) }
            let locale = ["en", "enus", "engb", "english", "英文", "zh", "zhhans", "zhcn", "中文"].contains(key)
            let gallery = [
                "screenshots", "screenshot", "gallery", "storescreenshots", "appscreenshots", "appstorescreenshots",
                "phonescreenshots", "seveninchscreenshots", "teninchscreenshots", "截图", "商店截图", "应用截图",
                "应用商店截图", "app截图", "上架截图", "宣传截图", "推广截图", "产品截图",
            ].contains(key)
            let device =
                name.range(
                    of:
                        #"^(?:iphone|ipad|phone|ios|android|pixel|mac|final|after)(?:[-_ ]?(?:\d{1,3}|pro|max|plus|final|after|iphone|smooth|phone)){0,4}$"#,
                    options: .regularExpression) != nil
            switch folder {
            case .builds:
                if name == "releases" { return .releases }
                if name.range(of: #"^qa(?:[-_]?\d+)?$"#, options: .regularExpression) != nil { return .qa }
            case .releases:
                if name.range(of: #"^v?\d[\d._-]*$"#, options: .regularExpression) != nil { return .release }
            case .release:
                if name == "qa" { return .qa }
            case .qa:
                if locale || device || gallery || ["feature", "features", "verify"].contains(key)
                    || name.range(of: #"^\d{4}[-_]?\d{2}[-_]?\d{2}$"#, options: .regularExpression) != nil
                {
                    return .qa
                }
            case .gallery:
                if locale || device || gallery { return .gallery }
            case .marketing, .assets, .artwork:
                if gallery { return .gallery }
                if locale { return folder }
                if folder == .marketing && ["videos", "video", "movies", "recordings", "录屏", "视频"].contains(key) {
                    return .marketing
                }
                if [
                    "branding", "brand", "cards", "art", "artwork", "illustrations", "images", "templates",
                    "covers", "posters", "宣传页", "插画", "海报", "原画",
                ].contains(key) {
                    return .artwork
                }
                if key == "icons" { return .icons }
            case .icons: break
            }
            return nil
        }

        private mutating func classify(name: String, path: String, folder: Folder) {
            let file = path + "/" + name
            let ext = (name as NSString).pathExtension.lowercased()
            let stem = (name as NSString).deletingPathExtension.lowercased()
            var kind: Kind
            var priority = 0
            var number = 0
            if folder == .marketing, ["mov", "mp4", "m4v"].contains(ext) {
                kind = .movie
            } else {
                guard ["png", "jpg", "jpeg", "webp", "heic"].contains(ext),
                    ![
                        "background", "texture", "overlay", "splash", "blank", "placeholder", "mask", "pattern",
                        "thumbnail", "overview", "sprite", "背景", "纹理", "空白", "占位",
                    ].contains(where: stem.contains),
                    stem.range(
                        of: #"(?:^|[-_ ])(?:bg|thumb|small|empty|badge|button)(?:$|[-_ ])"#, options: .regularExpression
                    ) == nil
                else { return }
                if stem.range(
                    of: #"^(?:app[-_ ]?)?(?:icon|logo|ic_launcher|图标)(?:$|[-_ @\d])"#, options: .regularExpression)
                    != nil
                {
                    guard folder != .qa else { return }
                    kind = .icon
                    priority = stem.contains("1024") || stem.hasPrefix("app") ? 0 : 1
                } else if folder == .gallery || folder == .qa {
                    let english =
                        file.range(
                            of: #"(?:^|[/._ -])(?:en(?:[-_]?(?:us|gb))?|english|英文)(?:$|[/._ -])"#,
                            options: [.regularExpression, .caseInsensitive]) != nil
                    kind = english ? .english : .screen
                    if folder == .qa {
                        priority = path.contains("/releases/") ? 50 : 20
                        if path.contains("ipad") { priority += 10 }
                        if path.hasSuffix("after") || path.hasSuffix("final") { priority -= 4 }
                        if ["home", "main", "首页"].contains(stem) { priority -= 1 }
                    }
                } else if folder == .artwork || folder == .assets || folder == .marketing {
                    kind = .artwork
                    if path.hasSuffix("/cards"), let value = Int(stem), value >= 0 {
                        priority = 2
                        number = value
                    } else if stem.contains("hero") || path.hasSuffix("branding") {
                        priority = 1
                    } else {
                        priority = 3
                    }
                } else {
                    return
                }
            }
            candidates[kind, default: []].append(
                Candidate(path: file, priority: priority, number: number, qa: folder == .qa))
        }

        private mutating func select(_ kind: Kind) {
            guard !Task.isCancelled, var files = candidates[kind] else { return }
            files.sort {
                if $0.priority != $1.priority { return $0.priority < $1.priority }
                if $0.number != $1.number { return $0.number > $1.number }
                if $0.qa && $1.qa {
                    let lhs = ($0.path as NSString).deletingLastPathComponent
                    let rhs = ($1.path as NSString).deletingLastPathComponent
                    if lhs != rhs { return lhs.localizedStandardCompare(rhs) == .orderedDescending }
                }
                return $0.path.localizedStandardCompare($1.path) == .orderedAscending
            }
            var bytes = 96 * 1024 * 1024
            var selected = 0
            var qaFolder: URL?
            var qaImages = Set<Int>()
            for file in files.prefix(32) {
                guard !Task.isCancelled, selected < 12, bytes > 0 else { return }
                let url = root.appendingPathComponent(file.path, isDirectory: false)
                // Prefer a complete store gallery. A fallback uses one QA run to avoid mixing old builds.
                if file.qa && selected > 0 && qaFolder != url.deletingLastPathComponent() { continue }
                if kind == .movie {
                    guard let data = data(file.path, limit: 500 * 1024 * 1024, headerOnly: true),
                        ["ftyp", "moov", "mdat", "wide"].contains(String(decoding: data[4..<8], as: UTF8.self))
                    else { continue }
                    result.movie = url
                    return
                }
                guard let data = data(file.path, limit: min(bytes, 24 * 1024 * 1024)) else { continue }
                bytes -= data.count
                if file.qa {
                    var hash = Hasher()
                    data.withUnsafeBytes { hash.combine(bytes: $0) }
                    guard qaImages.insert(hash.finalize()).inserted else { continue }
                }
                guard autoreleasepool(invoking: { Self.validImage(data, kind) }) else { continue }
                if file.qa { qaFolder = url.deletingLastPathComponent() }
                selected += 1
                switch kind {
                case .icon:
                    result.icon = url
                    return
                case .english: result.english.append(url)
                case .screen: result.screens.append(url)
                case .artwork: result.artworks.append(url)
                case .movie: break
                }
            }
        }

        private static func validImage(_ data: Data, _ kind: Kind) -> Bool {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
                max(w, h) <= 8192, min(w, h) >= 128, w * h <= 28_000_000
            else { return false }
            switch kind {
            case .icon: guard w == h else { return false }
            case .screen, .english: guard w != h, min(w, h) >= 320, max(w, h) >= 540 else { return false }
            case .artwork: guard min(w, h) >= 480 else { return false }
            case .movie: return false
            }
            guard max(w, h) <= min(w, h) * 3, !Task.isCancelled,
                let image = CGImageSourceCreateThumbnailAtIndex(
                    source, 0,
                    [
                        kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 24,
                    ] as CFDictionary),
                let context = CGContext(
                    data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                let pixels = context.data?.assumingMemoryBound(to: UInt8.self)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: 16, height: 16))
            // Reject a transparent or solid-color placeholder even when it has a plausible filename.
            return (4..<1024).contains { abs(Int(pixels[$0]) - Int(pixels[$0 % 4])) > 18 }
        }

        private func data(_ file: String, limit: Int, headerOnly: Bool = false) -> Data? {
            guard !Task.isCancelled else { return nil }
            let fd = openat(directory, file, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
            guard fd >= 0 else { return nil }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? handle.close() }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
                info.st_size >= 8, info.st_size <= limit
            else { return nil }
            let size = headerOnly ? 8 : Int(info.st_size)
            guard let data = try? handle.read(upToCount: size), data.count == size else { return nil }
            return data
        }

        private mutating func readDescription() {
            for base in ["fastlane/metadata/android/zh-CN/", "android/fastlane/metadata/android/zh-CN/"] {
                if let bytes = data(base + "short_description.txt", limit: 1024),
                    let line = String(data: bytes, encoding: .utf8), let summary = Self.description(line)
                {
                    result.summary = summary
                    break
                }
            }
            if result.summary.isEmpty { result.summary = pubspecDescription() ?? "" }
            let details = result.summary.components(separatedBy: "：").last ?? ""
            guard details.contains("、") else { return }
            let list = details.trimmingCharacters(in: CharacterSet(charactersIn: "。")).components(separatedBy: "、")
            result.highlights = Array(list.map(\.trimmed).filter { (2...24).contains($0.count) }.prefix(6))
        }

        // Only the top-level description in the manifest header is eligible. Do not parse dependencies,
        // environment substitutions, nested configuration, YAML blocks or comments.
        private func pubspecDescription() -> String? {
            guard !Task.isCancelled else { return nil }
            let fd = openat(directory, "pubspec.yaml", O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
            guard fd >= 0 else { return nil }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
                let stream = fdopen(fd, "r")
            else {
                close(fd)
                return nil
            }
            defer { fclose(stream) }
            var buffer = [CChar](repeating: 0, count: 1024)
            for _ in 0..<24 {
                guard !Task.isCancelled, fgets(&buffer, 1024, stream) != nil,
                    let line = String(validatingUTF8: buffer),
                    line.hasSuffix("\n") || feof(stream) != 0
                else { break }
                if line.hasPrefix("description:") {
                    return Self.description(String(line.dropFirst("description:".count)))
                }
                if line.hasPrefix("dependencies:") || line.hasPrefix("environment:") { break }
            }
            return nil
        }

        private static func description(_ value: String) -> String? {
            let line = (value.components(separatedBy: " #").first ?? "").trimmed.trimmingCharacters(
                in: CharacterSet(charactersIn: "\"'")
            ).trimmed
            guard (5...170).contains(line.count), line.rangeOfCharacter(from: .controlCharacters) == nil,
                !ToolInstallation.containsSensitiveText(line),
                line.range(
                    of:
                        #"[@=<>{}#$]|://|/Users/|/Volumes/|~/|\d{10}|(?:new|sample|example|starter) flutter|(?:app|flutter) template source|TODO|private|internal|confidential|password|api[_ -]?key|secret|token|模板项目|内部|私有|测试项目|账号|密码|密钥|审核"#,
                    options: [.regularExpression, .caseInsensitive]) == nil
            else { return nil }
            return line
        }
    }
}
