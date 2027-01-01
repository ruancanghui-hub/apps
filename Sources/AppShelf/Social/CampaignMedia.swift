import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct CampaignMedia: Codable, Equatable, Sendable {
    var art: [UUID] = []
    var englishArt: [UUID] = []
    var recording: UUID?
    var music = true
    var scanned = false

    var valid: Bool {
        let all = art + englishArt
        return art.count <= 6 && englishArt.count <= 6 && Set(all).count == all.count
    }
}

struct CampaignAsset: Sendable {
    let id: UUID
    let artwork: Bool
}

extension SocialDraft {
    func assets(for platform: SocialPlatform) -> [CampaignAsset] {
        let media = self.media ?? CampaignMedia()
        let english = platform.isEnglish
        let screens = images.map { english ? englishImages?[$0] ?? $0 : $0 }
        let useAlternate = english && (!media.englishArt.isEmpty || englishImages?.isEmpty == false)
        let art = useAlternate ? media.englishArt : media.art
        let selected = useAlternate ? images.compactMap { englishImages?[$0] } : screens
        return art.map { CampaignAsset(id: $0, artwork: true) }
            + selected.map { CampaignAsset(id: $0, artwork: false) }
    }
}

enum CampaignResources {
    static var folder: URL {
        if let url = Bundle.main.url(forResource: "CampaignResources", withExtension: nil) { return url }
        return Bundle.module.bundleURL.appending(path: "CampaignResources")
    }

    static func music(for style: CampaignStyle) -> URL {
        let track =
            switch style {
            case .festive: "festive"
            case .calm, .minimal: "calm"
            case .vivid, .night: "vivid"
            }
        return folder.appending(path: track + ".m4a")
    }
}

extension SocialFiles {
    func recording(_ id: UUID) -> URL { folder.appending(path: "Sources/\(id.uuidString).mov") }

    func importRecording(_ file: URL) async throws -> UUID {
        let error = PromoFailure("请选择可播放的 MP4、MOV 或 M4V 录屏，文件不超过 500 MB。")
        guard file.isFileURL, ["mov", "m4v", "mp4"].contains(file.pathExtension.lowercased()),
            let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
            info.isRegularFile == true, info.isSymbolicLink == false,
            let size = info.fileSize, (1...500 * 1024 * 1024).contains(size)
        else { throw error }
        let asset = AVURLAsset(url: file)
        guard try await asset.load(.isPlayable), try await asset.load(.duration).seconds > 0,
            try await !asset.loadTracks(withMediaType: .video).isEmpty
        else { throw error }
        try Task.checkCancellation()
        let id = UUID()
        let target = recording(id)
        try FileManager.default.createDirectory(
            at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: file, to: target)
        return id
    }

    /// Import public materials once per product. Manual selections always take precedence.
    func suggestedDraft(_ draft: SocialDraft, result: CampaignDiscovery.Result) async throws -> SocialDraft {
        var next = draft
        var media = draft.media ?? CampaignMedia()
        if next.brief.summary.trimmed.isEmpty { next.brief.summary = result.summary }
        if next.brief.highlights.allSatisfy({ $0.trimmed.isEmpty }) { next.brief.highlights = result.highlights }
        func importValid(_ urls: [URL], limit: Int) async throws -> [UUID] {
            var ids = [UUID]()
            for url in urls.prefix(8) {
                try Task.checkCancellation()
                if let id = try? await add([url]).first { ids.append(id) }
                if ids.count == limit { break }
            }
            try Task.checkCancellation()
            return ids
        }
        if next.images.isEmpty { next.images = try await importValid(result.screens, limit: 4) }
        if media.art.isEmpty { media.art = try await importValid(result.artworks, limit: 4) }
        if media.englishArt.isEmpty && next.englishImages == nil {
            if !next.images.isEmpty, result.english.count >= next.images.count {
                let localized = try await importValid(result.english, limit: next.images.count)
                if !localized.isEmpty {
                    next.englishImages = Dictionary(uniqueKeysWithValues: zip(next.images, localized))
                }
            } else if !result.english.isEmpty {
                media.englishArt = try await importValid(result.english, limit: 4)
            }
        }
        if media.recording == nil, let url = result.movie { media.recording = try? await importRecording(url) }
        try Task.checkCancellation()
        media.scanned = true
        next.media = media
        return next
    }
}

struct CampaignContext: Sendable {
    var assets: [String: [String]] = [:]
    var previews: [Data] = []
    var hasMovie = false
    var galleries: [String: [CampaignFrame]] = [:]

    // Only a fixed vocabulary of visual categories leaves the device by default.
    // OCR, filenames, local paths and recording frames are never appended to the prompt.
    static func prepare(draft: SocialDraft, files: SocialFiles, shareThumbnails: Bool) async throws -> Self {
        var context = Self()
        context.hasMovie = draft.media?.recording != nil
        var labels = [UUID: CampaignSubject]()
        var indices = [UUID: Int]()
        for platform in SocialPlatform.allCases {
            var catalog = [String]()
            var gallery = [CampaignFrame]()
            for (index, item) in draft.assets(for: platform).enumerated() {
                try Task.checkCancellation()
                if labels[item.id] == nil {
                    let url = files.source(item.id)
                    if PathTools.contains(files.folder.path, url.path),
                        let image = SocialFiles.thumbnail(url, side: 640)
                    {
                        labels[item.id] = CampaignSubject.inspect(image, artwork: item.artwork)
                        if shareThumbnails, let data = jpeg(image) {
                            indices[item.id] = context.previews.count + 1
                            context.previews.append(data)
                        }
                    } else {
                        labels[item.id] = CampaignSubject(label: "素材待修复")
                    }
                }
                guard let subject = labels[item.id] else { continue }
                if platform.isEnglish && subject.nonLatin { continue }
                let attachment = indices[item.id].map { "，附件\($0)" } ?? ""
                let type = item.artwork ? (subject.wholeImage ? "宣传图" : "原画") : "应用截图"
                catalog.append("\(catalog.count) \(type) \(subject.label)\(attachment)")
                gallery.append(CampaignFrame(index: index, wholeImage: subject.wholeImage))
            }
            context.assets[platform.rawValue] = catalog
            context.galleries[platform.rawValue] = gallery
        }
        return context
    }

    private static func jpeg(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(writer, image, [kCGImageDestinationLossyCompressionQuality: 0.76] as CFDictionary)
        return CGImageDestinationFinalize(writer) ? data as Data : nil
    }
}
