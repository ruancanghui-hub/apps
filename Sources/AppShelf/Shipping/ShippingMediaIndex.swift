import AVFoundation
import ImageIO

/// List only local export files. Relative links work after moving the package
/// and never disclose a user's source paths in the portable listing.
enum ShippingMediaIndex {
    static let filename = "上架AppStore填写资料.md"

    private struct Asset {
        let path: String
        let size: CGSize?
        var device: String? { size.flatMap { StoreMedia.Device($0)?.label } }
        func line(_ label: String) -> String {
            let pixels = size.map { "\(Int($0.width)) × \(Int($0.height)) px" } ?? "尺寸待核验"
            return "- \(label) · \(pixels)　[\(path)](\(path))"
        }
    }

    static func append(in folder: URL, files: Set<String>, devices: [String]) async throws {
        let root = folder.standardizedFileURL.resolvingSymlinksInPath()
        func local(_ path: String) -> URL? {
            guard files.contains(path) else { return nil }
            let url = root.appending(path: path)
            guard url.resolvingSymlinksInPath().path == url.path,
                  let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .linkCountKey]),
                  info.isRegularFile == true, info.linkCount == 1
            else { return nil }
            return url
        }
        guard let markdown = local(filename) else { throw PromoFailure("找不到上架填写资料。") }
        let original = try String(contentsOf: markdown, encoding: .utf8)
        var blocks = [
            "## 宣传图与视频路径",
            "点击路径查看文件。所有路径都从本资料所在的上架包开始，移动时请保留整个目录。商店主图和预览使用 media 目录，其他尺寸、母版及制作资料见 creative 目录。"
        ]
        func section(_ title: String, _ lines: [String], note: String = "") {
            guard !lines.isEmpty else { return }
            blocks.append(title)
            if !note.isEmpty { blocks.append(note) }
            blocks.append(lines.joined(separator: "\n"))
        }
        func documents(_ title: String, _ items: [(String, String)]) {
            section(title, items.compactMap { label, path in
                local(path) == nil ? nil : "- \(label)　[\(path)](\(path))"
            })
        }
        documents("### 提示词、分镜与核对报告", [
            ("简体中文提示词", "creative/prompts-zh-Hans.md"), ("英文提示词", "creative/prompts-en.md"),
            ("成片分镜", "creative/rendered-storyboards.md"), ("拍摄建议", "creative/storyboards.md"),
            ("素材规格检查", "creative/specs-check.md"), ("待补素材", "creative/待补素材.md")
        ])
        let families = ["iPhone", "iPad"].filter(devices.contains)
        if families.isEmpty { blocks.append("请先在应用架中选择支持的设备。") }
        for (language, locale, code) in [("英文", "en-US", "en"), ("简体中文", "zh-Hans", "zh-Hans")] {
            let title = "### \(language) · \(locale)"
            let primary = "media/\(locale)"
            let creative = "creative/\(code)"
            // In partial exports the device order can vary. Inspect every
            // media screenshot instead of assuming that 01–04 are iPhone.
            var assets = [String: Asset]()
            for path in files.sorted() where path.hasPrefix(primary + "/") || path.hasPrefix(creative + "/") {
                try Task.checkCancellation()
                guard path.range(of: #"^[a-zA-Z0-9_-]+(?:/[a-zA-Z0-9_-]+)+\.(png|jpg|mp4)$"#, options: .regularExpression) != nil,
                      let url = local(path) else { continue }
                assets[path] = Asset(path: path, size: await dimensions(url))
            }
            func images(_ subfolder: String, _ label: String) -> [String] {
                (1...4).compactMap { index in
                    let ext = subfolder.hasPrefix("8K/") ? "jpg" : "png"
                    return assets["\(creative)/\(subfolder)/0\(index).\(ext)"]?.line("\(label) 0\(index)")
                }
            }
            let shots = assets.values.filter { $0.path.hasPrefix(primary + "/screenshots/") }.sorted { $0.path < $1.path }
            for family in families {
                let phone = family == "iPhone"
                let clip = phone ? "iPhone-Duo" : "iPad"
                var lines = [String]()
                if let movie = assets["\(primary)/previews/\(clip).mp4"] {
                    lines.append(movie.line("App 预览"))
                } else {
                    lines.append("- 待补 \(family) 应用内预览视频")
                }
                if let poster = assets["\(creative)/previews/\(clip)-5s.png"] { lines.append(poster.line("第 5 秒封面参考")) }
                let deviceShots = shots.filter { $0.device == family }
                lines += deviceShots.enumerated().map { index, item in item.line("商店截图 \(index + 1)") }
                if deviceShots.count < 4 { lines.append("- 待补 \(4 - deviceShots.count) 张 \(family) 宣传图，当前目标为每组四张。") }
                if phone { lines += images("screenshots/iPhone", "iPhone 宣传图") }
                section("\(title) · \(family) 商店截图与预览", lines)
            }
            let other = shots.filter { !families.contains($0.device ?? "") }
            section("\(title) · 待核对设备", other.map { $0.line("商店截图") })
            var creatives = [String](), masters = [String](), references = [String](), copies = [String]()
            for (slot, label) in [("header", "产品页标题宣传栏"), ("search", "搜索结果")] {
                if let image = assets["\(creative)/creative/\(slot).png"] { creatives.append(image.line(label + "静图")) }
                if let movie = assets["\(creative)/creative/\(slot).mp4"] { creatives.append(movie.line(label + "视频")) }
                if let master = assets["\(creative)/8K/\(slot).jpg"] { masters.append(master.line(label + "母版")) }
                if let ref = assets["\(creative)/level4-reference/\(slot).mp4"] { references.append(ref.line(label + "编码对照")) }
            }
            section("\(title) · 标题宣传栏与搜索结果", creatives, note: "请先核对后台是否开放对应展示位置。")
            for family in families {
                let phone = family == "iPhone"
                let clip = phone ? "iPhone-Duo" : "iPad"
                if let video = assets["\(creative)/previews/\(clip).mp4"] { copies.append(video.line("\(family) 预览")) }
                copies += images("screenshots/" + (phone ? "iPhoneLarge" : "iPad"), phone ? "iPhone 大屏图" : "iPad 宣传图")
                masters += images("8K/" + family, family + " 母版")
            }
            section("\(title) · 按设备归档的商店素材", copies, note: "同组文件已收录在 media 目录，请勿重复上传。")
            section("\(title) · 8K 合成母版", masters, note: "保留用于后期制作。")
            let duo = images("screenshots/iPhoneDuo", "Duo 设计参考")
                + images("screenshots/DuoOuter", "Duo 外屏样稿") + images("screenshots/DuoInner", "Duo 内屏样稿")
            section("\(title) · iPhone Duo 设计参考", duo, note: "样稿使用手机素材，需在对应设备上核对实际界面。")
            section("\(title) · H.264 Level 4 编码对照", references, note: "仅作缩小尺寸的编码对照，请勿上传。")
        }
        documents("## 上架包文件", [
            ("英文（美国）商店文案", "AppStore-en-US.md"), ("简体中文商店文案", "AppStore-zh-Hans.md"),
            ("成品总览", "index.html"), ("复核清单", "准备检查.md"),
            ("双语协议与技术支持", "Pages/index.html"), ("商店资料数据", "listing.json")
        ])
        try Task.checkCancellation()
        let suffix = "\n" + blocks.joined(separator: "\n\n") + "\n"
        if !original.hasSuffix(suffix) { try (original + suffix).write(to: markdown, atomically: true, encoding: .utf8) }
    }

    /// Read headers only, including for 8K masters which can exceed the
    /// pixel budget used when decoding an actual App Store screenshot.
    private static func dimensions(_ url: URL) async -> CGSize? {
        if url.pathExtension == "mp4" {
            let asset = AVURLAsset(url: url, options: [AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue])
            guard let track = try? await asset.loadTracks(withMediaType: .video).first,
                  let (size, transform) = try? await track.load(.naturalSize, .preferredTransform) else { return nil }
            let display = CGRect(origin: .zero, size: size).applying(transform).size
            guard (1...16384).contains(display.width), (1...16384).contains(display.height) else { return nil }
            return display
        }
        guard let image = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
        let rotated = (props[kCGImagePropertyOrientation] as? Int ?? 1) > 4
        return CGSize(width: rotated ? height : width, height: rotated ? width : height)
    }
}
