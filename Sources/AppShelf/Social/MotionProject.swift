import Foundation
import ImageIO

/// Local evidence stays in the inspector. The public files contain only semantic
/// verbs, selected timings, camera directions and advertising copy.
struct MotionProject: Sendable {
    let summary: String
    let details: [String]
    let directions: [String]
    let evidenceCount: Int
    let assetCount: Int
    let artwork: [URL]
    let brand: String
    let scan: InteractionScan
    let cuts: [MotionCut]
    let paper: PaperSequence?
    let imported: Set<URL>

    static func prepare(product: Product, draft: SocialDraft, files: SocialFiles) async throws -> Self {
        let scan: InteractionScan
        if let space = product.active {
            let result = await CampaignScan.read(within: .seconds(14)) { await InteractionScan.inspect(space) }
            try Task.checkCancellation()
            guard let result else { throw PromoFailure("工程读取超时，请检查当前目录后重试。") }
            scan = result
        } else {
            scan = InteractionScan()
        }
        try Task.checkCancellation()
        var brief = draft.brief
        if brief.name.trimmed.isEmpty { brief.name = product.name }
        if !scan.englishName.isEmpty, (brief.english?.name.trimmed ?? "").isEmpty {
            var english = brief.english ?? SocialEnglish()
            english.name = scan.englishName
            brief.english = english
        }
        // Never supplement an active project with stale files from a former workspace.
        let imports = product.active == nil ? (draft.media?.art ?? []) + draft.images : []
        return Self(brief: brief, scan: scan, imports: imports.map(files.source))
    }

    init(brief: SocialBrief, scan: InteractionScan, imports: [URL] = []) {
        self.scan = scan
        imported = Set(imports)
        let director = MotionDirector(brief: brief, scan: scan, imports: imports)
        brand = director.brand
        let engine = PaperSequence.match(scan: scan, brief: brief)
        paper = engine
        let movies = engine?.cuts.map(MotionCut.init) ?? director.movies()
        cuts = movies
        let scenes = movies.flatMap(\.chapters)
        let photos = scenes.flatMap { $0.layers + [$0.backdrop].compactMap { $0 } }
        var seen = Set<URL>()
        let candidates = (photos + scan.images + imports).filter { image in
            image.lastPathComponent.lowercased() != "background.png" && seen.insert(image).inserted
        }
        artwork = Array(candidates.prefix(6))
        assetCount = scan.images.count + scan.sounds.count + scan.fonts.count + imports.count
        evidenceCount = scan.signals.count
        let signals = scan.signals.filter { signal in
            if engine != nil {
                return ["burn.paper", "shake.jar", "longPress.paper", "drop.paper"]
                    .contains(signal.action + "." + signal.subject)
            }
            return scenes.contains { $0.action == signal.action && $0.subject == signal.subject }
        }
        details = signals.prefix(6).map { signal in
            let file = (signal.file as NSString).lastPathComponent
            return "\(MotionDirector.label(signal)) · \(file) 第 \(signal.line) 行"
        }
        let core = signals.prefix(4).map { MotionDirector.label($0) }.joined(separator: "、")
        if signals.isEmpty {
            summary = "未识别到可确认的核心交互。将用现有资料制作概念片，不推测具体功能。"
        } else {
            let note = photos.isEmpty && engine == nil ? "画面使用示例插画。" : ""
            summary = "已分析 \(scan.filesRead) 个源码文件。重点展示\(core)。" + note
        }
        directions = movies.map { cut in
            let moves = cut.chapters.map(\.camera).joined(separator: " → ")
            return cut.name + " · " + moves
        }
    }

    func image(_ url: URL, side: Int = 2560) -> CGImage? {
        if imported.contains(url) { return SocialFiles.thumbnail(url, side: side) }
        guard let data = scan.data(url, limit: 36_000_000),
            let source = CGImageSourceCreateWithData(data as CFData, nil)
        else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(
            source, 0,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: side,
            ] as CFDictionary)
    }

    func still(at index: Int, width: Int, chapter: Int = 0) async throws -> CGImage {
        guard cuts.indices.contains(index), cuts[index].chapters.indices.contains(chapter), (90...2160).contains(width)
        else { throw CocoaError(.fileReadUnknown) }
        try Task.checkCancellation()
        if let paper { return try paper.still(at: index, width: width, chapter: chapter) }
        let cut = cuts[index]
        return try MotionFilm(project: self, cut: cut).still(at: cut.chapters[chapter].still, width: width)
    }
}

struct MotionCut: Sendable, Encodable {
    let name: String
    let brand: String
    let title: String
    let body: String
    let chapters: [MotionShot]
    let style: Int
    let duration = 18.0
    let fps = 48
    let reference: CampaignReference?
    var text: String { title + "\n\n" + body }
    var accent: SIMD3<Float> { chapters[0].accent }
    init(platform: SocialPlatform, brand: String, title: String, body: String, chapters: [MotionShot], style: Int) {
        name = platform.title
        self.brand = brand
        self.title = title
        self.body = body
        self.chapters = chapters
        self.style = style
        reference = platform.reference
    }
    init(_ old: PaperDirection) {
        name = old.name
        brand = old.brand
        title = old.title
        body = old.body
        style = MotionDirector.platforms.firstIndex { $0.title == old.name } ?? 0
        reference = SocialPlatform.allCases.first { $0.title == old.name }?.reference
        chapters = old.chapters.map {
            .init(time: $0.time, title: $0.title, still: $0.still, camera: $0.camera, effect: .paper)
        }
    }
}

struct MotionShot: Sendable, Encodable {
    let time: Double
    let title: String
    let still: Double
    let camera: String
    let effect: MotionEffect
    var action = ""
    var subject = ""
    var detail = ""
    var lens = 0
    var values: [Int] = []
    var layers: [URL] = []
    var backdrop: URL?
    var accent = SIMD3<Float>(0.34, 0.89, 0.84)
    enum CodingKeys: CodingKey {
        case time, title, still, camera, effect, action, subject, detail, values, lens
    }
}

enum MotionEffect: Int, Sendable, Encodable, CaseIterable {
    case identity, choose, adjust, fill, reveal, typing, arrange, dial, swipe, tick, sound, trace, touch, develop, paper
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(String(describing: self))
    }
}
