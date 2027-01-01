import Foundation
import ImageIO
import UniformTypeIdentifiers

struct SocialDraft: Codable, Equatable, Sendable {
    var brief: SocialBrief
    var images: [UUID] = []
    var latest: SocialPack?
    // Pair by source ID so reordering the gallery preserves the matching English screen.
    var englishImages: [UUID: UUID]?
    var media: CampaignMedia?

    var changed: Bool {
        latest?.brief != brief || latest?.images != images || latest?.englishImages != englishImages
            || (latest?.plans != nil && latest?.media != media)
    }
}

struct SocialPack: Codable, Equatable, Sendable {
    var id = UUID()
    var created = Date()
    let brief: SocialBrief
    let images: [UUID]
    let codex: Bool
    var englishImages: [UUID: UUID]?
    var codexModel: String?
    var textPosters: Bool?
    var plans: [String: CampaignPlan]?
    var media: CampaignMedia?
    var references: [String: CampaignReference]?
    var englishTextSlides: [Int]?
    // A missing manifest identifies packs created before the four additional platforms shipped.
    var includedPlatforms: [SocialPlatform]? = SocialPlatform.allCases
    var platforms: [SocialPlatform] { includedPlatforms ?? [.rednote, .bilibili, .x] }

    var slideCount: Int { plans != nil ? 4 : images.isEmpty && textPosters == true ? 3 : images.count }
    var outputSummary: String {
        let count = platforms.count
        return slideCount == 0
            ? "已生成 \(count) 份文案"
            : "已生成 \(count) 个视频、\(slideCount * count) 张配图和 \(count) 份文案"
    }
    func dimensions(_ platform: SocialPlatform, movie: Bool) -> String {
        let size = movie || plans == nil || includedPlatforms == nil ? platform.videoSize : platform.posterSize
        return "\(Int(size.width)) × \(Int(size.height))"
    }
    var movieInfo: String {
        plans == nil ? "12 秒  ·  MP4  ·  无声" : "18 秒  ·  MP4  ·  " + (media?.music == false ? "无声" : "原创配乐")
    }
    var sourceTitle: String {
        if codexModel == SocialCodex.model { return SocialCodex.modelTitle }
        return codex ? "Codex" : "本机"
    }
}

struct SocialFiles: Sendable {
    let folder: URL

    init(base: URL, productID: UUID) {
        folder = base.appending(path: "Social/\(productID.uuidString)", directoryHint: .isDirectory)
    }

    private var draftURL: URL { folder.appending(path: "draft.json") }
    func source(_ id: UUID) -> URL { folder.appending(path: "Sources/\(id.uuidString).png") }
    func output(_ pack: SocialPack) -> URL { folder.appending(path: "Packs/\(pack.id.uuidString)") }
    func directory(_ pack: SocialPack, _ platform: SocialPlatform) -> URL {
        output(pack).appending(path: platform.title)
    }

    func load() throws -> SocialDraft? {
        guard FileManager.default.fileExists(atPath: draftURL.path) else { return nil }
        let draft = try JSONDecoder().decode(SocialDraft.self, from: Data(contentsOf: draftURL))
        if let platforms = draft.latest?.includedPlatforms,
            platforms.isEmpty || Set(platforms).count != platforms.count
        {
            throw PromoFailure("成品的平台清单异常，请检查草稿。")
        }
        if let pack = draft.latest, let indexes = pack.englishTextSlides,
            !indexes.allSatisfy(pack.images.indices.contains)
        {
            throw PromoFailure("英文版的配图顺序异常，请检查草稿。")
        }
        guard draft.media?.valid != false, draft.images.count <= 6, Set(draft.images).count == draft.images.count,
            (draft.englishImages ?? [:]).allSatisfy({
                draft.images.contains($0.key) && !draft.images.contains($0.value)
            })
        else {
            throw PromoFailure("截图记录异常，请检查草稿。")
        }
        return draft
    }

    func save(_ draft: SocialDraft) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(draft).write(to: draftURL, options: .atomic)
    }

    static func thumbnail(_ url: URL, side: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
        ]
        guard url.isFileURL, let image = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(image, 0, options as CFDictionary)
    }

    func add(_ urls: [URL]) async throws -> [UUID] {
        let fm = FileManager.default
        try fm.createDirectory(at: folder.appending(path: "Sources"), withIntermediateDirectories: true)
        var ids: [UUID] = []
        do {
            for url in urls.prefix(6) {
                try Task.checkCancellation()
                let id = UUID()
                try autoreleasepool {
                    guard url.isFileURL,
                        let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                        info.isRegularFile == true, let size = info.fileSize, size <= 40 * 1024 * 1024,
                        let image = Self.thumbnail(url, side: 4096)
                    else { throw PromoFailure("无法读取「\(url.lastPathComponent)」，请选择 40 MB 以内的图片。") }
                    let data = NSMutableData()
                    guard
                        let encoder = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
                    else { throw PromoFailure("无法创建截图。") }
                    CGImageDestinationAddImage(encoder, image, nil)
                    guard CGImageDestinationFinalize(encoder) else { throw PromoFailure("截图转换失败。") }
                    try (data as Data).write(to: source(id), options: .withoutOverwriting)
                }
                ids.append(id)
            }
            return ids
        } catch {
            for id in ids { try? fm.removeItem(at: source(id)) }
            throw error
        }
    }

    // Classify the paired sources once for all English outputs. Keep the original indexes so
    // every localized poster still corresponds to the same caption and screenshot.
    static func textOnlyScreens(_ screens: [URL]) throws -> Set<Int> {
        var indexes = Set<Int>()
        for (index, url) in screens.enumerated() {
            try Task.checkCancellation()
            let nonLatin = try autoreleasepool {
                guard let image = thumbnail(url, side: 1280) else {
                    throw PromoFailure("第 \(index + 1) 张英文候选截图无法读取，请重新导入。")
                }
                return CampaignSubject.inspect(image, artwork: false).nonLatin
            }
            if nonLatin { indexes.insert(index) }
        }
        return indexes
    }

    // Only expose a generation after every platform directory is complete.
    @discardableResult
    func render(
        _ pack: SocialPack, posts: [SocialPlatform: SocialPost], icon: URL?,
        progress: @MainActor @Sendable (SocialPlatform) -> Void
    ) async throws -> [Int] {
        let fm = FileManager.default
        let staging = folder.appending(path: ".render-\(pack.id.uuidString)")
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        func copyScreenshot(_ id: UUID, index: Int, directory: String) throws -> URL {
            try Task.checkCancellation()
            let file = source(id)
            guard PathTools.contains(folder.path, file.path),
                (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            else { throw PromoFailure("第 \(index + 1) 张截图已失效，请移除后重新导入。") }
            let target = staging.appending(path: directory).appending(path: String(format: "%02d.png", index + 1))
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: file, to: target)
            return target
        }
        let shots = try pack.images.enumerated().map {
            try copyScreenshot($0.element, index: $0.offset, directory: "截图")
        }
        let sources = SocialDraft(
            brief: pack.brief, images: pack.images, englishImages: pack.englishImages, media: pack.media)
        var screens = shots
        for (index, id) in pack.images.enumerated() {
            if let english = pack.englishImages?[id] {
                screens[index] = try copyScreenshot(english, index: index, directory: "X/screenshots")
            }
        }
        let typography = pack.plans == nil ? try Self.textOnlyScreens(screens) : []
        for platform in pack.platforms {
            try Task.checkCancellation()
            guard let post = posts[platform] else { throw PromoFailure("缺少\(platform.title)文案。") }
            await progress(platform)
            let dest = staging.appending(path: platform.title)
            // The historical X/screenshots archive may have already created this directory.
            try fm.createDirectory(at: dest, withIntermediateDirectories: true)
            try post.text.write(to: dest.appending(path: "文案.txt"), atomically: true, encoding: .utf8)
            let name = platform.isEnglish ? SocialLanguage.englishName(pack.brief) : pack.brief.name
            if let plans = pack.plans {
                guard let plan = plans[platform.rawValue] else { throw PromoFailure("缺少\(platform.title)分镜。") }
                let assets = sources.assets(for: platform)
                let gallery = plan.gallery ?? assets.indices.map { CampaignFrame(index: $0, wholeImage: false) }
                let visuals = try gallery.compactMap { frame -> CampaignVisual? in
                    guard assets.indices.contains(frame.index) else { return nil }
                    let asset = assets[frame.index]
                    let url = source(asset.id)
                    guard PathTools.contains(folder.path, url.path),
                        (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
                    else {
                        throw PromoFailure("素材已失效，请移除后重新导入。")
                    }
                    return CampaignVisual(url: url, isArtwork: asset.artwork && !frame.wholeImage)
                }
                let movie = platform == .bilibili ? pack.media?.recording.map(recording) : nil
                if let movie, !PathTools.contains(folder.path, movie.path) || !fm.fileExists(atPath: movie.path) {
                    throw PromoFailure("录屏已失效，请重新导入或移除录屏。")
                }
                try await CampaignRenderer.render(
                    platform: platform, name: name, icon: icon, plan: plan, visuals: visuals,
                    movie: movie,
                    soundtrack: pack.media?.music == false ? nil : CampaignResources.music(for: plan.style), into: dest)
                try JSONEncoder().encode(plan).write(to: dest.appending(path: "分镜.json"), options: .atomic)
            } else if shots.isEmpty && pack.textPosters == true {
                try await SocialRenderer.renderPosters(
                    platform: platform, appName: name, post: post, icon: icon, into: dest)
            } else if !shots.isEmpty {
                try await SocialRenderer.render(
                    platform: platform, appName: name, post: post, screenshots: platform.isEnglish ? screens : shots,
                    icon: icon, into: dest, typography: platform.isEnglish ? typography : []
                )
            }
        }
        try Task.checkCancellation()
        try fm.createDirectory(at: output(pack).deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.moveItem(at: staging, to: output(pack))
        return typography.sorted()
    }

    func texts(_ pack: SocialPack) throws -> [SocialPlatform: String] {
        var result: [SocialPlatform: String] = [:]
        for platform in pack.platforms {
            let file = directory(pack, platform).appending(path: "文案.txt")
            result[platform] = try String(contentsOf: file, encoding: .utf8)
        }
        return result
    }

    func export(_ pack: SocialPack, to parent: URL) async throws -> URL {
        let fm = FileManager.default
        let name = String(pack.brief.name.filter { !"/:\n\r".contains($0) }.prefix(48))
        let target = parent.appendingPathComponent("\(name) 推广素材 \(UUID().uuidString.prefix(6))")
        let staging = parent.appending(path: ".export-\(UUID().uuidString)")
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        // Copy only generated assets. A user may have added other files in Finder.
        var paths = pack.images.indices.map { String(format: "截图/%02d.png", $0 + 1) }
        for (index, id) in pack.images.enumerated() where pack.englishImages?[id] != nil {
            paths.append(String(format: "X/screenshots/%02d.png", index + 1))
        }
        for platform in pack.platforms {
            var files = ["文案.txt"]
            if pack.plans != nil { files.append("分镜.json") }
            if pack.slideCount > 0 {
                files.append("clip.mp4")
                files += (1...pack.slideCount).map { String(format: "slide-%02d.png", $0) }
            }
            paths += files.map { platform.title + "/" + $0 }
        }
        for path in paths {
            try Task.checkCancellation()
            let from = output(pack).appending(path: path)
            guard PathTools.contains(output(pack).path, from.path),
                (try? from.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            else { throw PromoFailure("缺少「\(path)」，请重新生成素材。") }
            let dest = staging.appending(path: path)
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: from, to: dest)
        }
        if pack.slideCount > 0 {
            try CampaignPreview.write(in: staging, name: pack.brief.name, pack: pack)
        }
        try fm.moveItem(at: staging, to: target)
        return target
    }
}
