import CoreGraphics
import Foundation
import ImageIO
import Metal

/// One scene per cut. The playhead never resets when the on-screen copy changes.
final class PaperFilm {
    private let pipeline: MTLComputePipelineState
    private let queue: MTLCommandQueue
    private let art: [MTLTexture]
    private let typography: PaperType
    private var legend: (index: Int, texture: MTLTexture)?
    private var output: MTLTexture?
    private let simulation: PaperContents
    let story: PaperDirection
    private static let failed = PromoFailure("无法渲染纸张和玻璃材质，请检查 Metal 支持及当前工程的素材。")

    private static let kernel = Result<MTLComputePipelineState, Error> {
        guard let device = MTLCreateSystemDefaultDevice() else { throw failed }
        let file = CampaignResources.folder.appending(path: "Paper.metal")
        let library = try device.makeLibrary(source: String(contentsOf: file, encoding: .utf8), options: nil)
        guard let function = library.makeFunction(name: "burningPaper") else { throw failed }
        return try device.makeComputePipelineState(function: function)
    }

    init(_ story: PaperDirection, desk: CGImage, jar: CGImage, font: Data?) throws {
        pipeline = try Self.kernel.get()
        guard let queue = pipeline.device.makeCommandQueue() else { throw Self.failed }
        self.queue = queue
        self.story = story
        simulation = PaperContents(
            seed: story.seed, count: story.count, landing: story.landing, shakes: story.shakes, duration: story.duration
        )
        typography = PaperType(direction: story, font: font)
        art = try [desk, jar, typography.notes()].map { try CampaignFilm.upload($0, mipmapped: true) }
        guard let command = queue.makeCommandBuffer(), let mip = command.makeBlitCommandEncoder() else {
            throw Self.failed
        }
        for texture in art { mip.generateMipmaps(for: texture) }
        mip.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed else { throw command.error ?? Self.failed }
    }

    func frame(at t: Double, width: Int, height: Int, bytes: UnsafeMutableRawPointer, stride: Int) throws {
        try Task.checkCancellation()
        guard width > 0, height > 0, stride >= width * 4 else { throw Self.failed }
        let index = story.chapter(at: t)
        if legend?.index != index {
            legend = (index, try CampaignFilm.upload(typography.overlay(index: index)))
        }
        if output?.width != width || output?.height != height {
            output = try CampaignFilm.texture(width, height)
        }
        guard let output, let command = queue.makeCommandBuffer(), let encoder = command.makeComputeCommandEncoder()
        else { throw Self.failed }
        encoder.setComputePipelineState(pipeline)
        encoder.setTexture(output, index: 0)
        for (i, texture) in art.enumerated() { encoder.setTexture(texture, index: i + 1) }
        encoder.setTexture(legend?.texture, index: 4)
        // Camera.bits stores 19 triangles. A zero span suppresses unused pieces.
        let details = SIMD4<Float>(Float(story.sketch.rawValue), Float(story.count), 0, 0)
        var parameters = story.pose(at: t) + [details] + simulation.frame(at: t)
        guard parameters.count <= 9 + 19 * 2 else { throw Self.failed }
        parameters += Array(repeating: .zero, count: 9 + 19 * 2 - parameters.count)
        parameters.withUnsafeBytes { encoder.setBytes($0.baseAddress!, length: $0.count, index: 0) }
        let w = pipeline.threadExecutionWidth
        encoder.dispatchThreads(
            MTLSize(width: width, height: height, depth: 1),
            threadsPerThreadgroup: MTLSize(
                width: w, height: min(8, pipeline.maxTotalThreadsPerThreadgroup / w), depth: 1))
        encoder.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed else { throw command.error ?? Self.failed }
        output.getBytes(bytes, bytesPerRow: stride, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
    }
}

/// Material-specific physics are enabled only for a whole supported interaction chain.
/// The filenames can vary and the textures, fonts and Foley may live in different folders.
struct PaperSequence: Sendable {
    let cuts: [PaperDirection]
    private let scan: InteractionScan
    private let jar, desk: URL
    private let font: URL?
    private let audio: [PaperSound.Cue: URL]

    static func match(scan: InteractionScan, brief: SocialBrief) -> Self? {
        let evidence = scan.signals.filter { $0.line > 0 && $0.weight > 0 }
        let links = Set(evidence.map { $0.action + "." + $0.subject })
        guard !brief.name.trimmed.isEmpty,
            links.isSuperset(of: ["burn.paper", "drop.paper", "longPress.paper", "shake.jar"])
        else { return nil }

        func roles(_ files: [URL]) -> [String: URL] {
            var matches = [String: URL]()
            for url in files {
                let stem = url.deletingPathExtension().lastPathComponent
                let tokens = stem.replacingOccurrences(
                    of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression
                )
                .lowercased().split(whereSeparator: { !$0.isLetter })
                for role in tokens where matches[String(role)] == nil { matches[String(role)] = url }
            }
            return matches
        }
        func pick(_ files: [String: URL], _ words: [String]) -> URL? {
            words.lazy.compactMap { files[$0] }.first
        }
        let images = roles(scan.images)
        let sounds = roles(scan.sounds)

        guard let jar = pick(images, ["jar", "glass", "bottle", "罐子", "玻璃罐"]),
            let desk = pick(images, ["washi", "paper", "parchment", "stationery", "纸张", "和纸"]),
            jar != desk
        else { return nil }
        let font = pick(roles(scan.fonts), ["hand", "handwritten", "wenkai", "kai", "brush", "楷书"])
        var audio: [PaperSound.Cue: URL] = [:]
        audio[.press] = pick(sounds, ["press", "hold", "tap"])
        audio[.burn] = pick(sounds, ["burn", "flame", "fire", "crackle"])
        audio[.impact] = pick(sounds, ["impact", "bounce", "collision", "rattle"])
        audio[.rustle] = pick(sounds, ["rustle", "paper", "crinkle"])
        audio[.land] = pick(sounds, ["land", "drop", "clink", "glass"])
        let hero =
            evidence.filter { ["burn.paper", "shake.jar", "drop.paper"].contains($0.action + "." + $0.subject) }
            .max(by: { $0.weight < $1.weight })?.action ?? ""
        let cuts = PaperDirection.design(
            brief: brief, subjects: Set(evidence.map(\.subject)),
            holdMilliseconds: scan.holdMilliseconds, hero: hero, hasRustle: audio[.rustle] != nil)
        return Self(cuts: cuts, scan: scan, jar: jar, desk: desk, font: font, audio: audio)
    }

    private func film(_ story: PaperDirection) throws -> PaperFilm {
        func texture(_ file: URL) -> CGImage? {
            guard let data = scan.data(file, limit: 32_000_000),
                let source = CGImageSourceCreateWithData(data as CFData, nil)
            else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 2048,
                ] as CFDictionary)
        }
        try Task.checkCancellation()
        guard let paper = texture(desk), let glass = texture(jar) else {
            throw PromoFailure("纸张或玻璃素材已改变，请重新分析当前工程。")
        }
        let handwriting = font.flatMap { scan.data($0, limit: 32_000_000) }
        return try PaperFilm(story, desk: paper, jar: glass, font: handwriting)
    }

    func still(at index: Int, width: Int, chapter: Int = 0) throws -> CGImage {
        guard cuts.indices.contains(index), cuts[index].chapters.indices.contains(chapter), (90...2160).contains(width)
        else { throw CocoaError(.fileReadUnknown) }
        let story = cuts[index]
        return try film(story).still(at: story.chapters[chapter].still, width: width)
    }

    func render(_ story: PaperDirection, into folder: URL, music: Bool) async throws {
        let film = try film(story)
        try await MotionWriter.write(film, story: story, into: folder) { sound in
            try writeSound(for: story, in: folder, music: music, to: sound)
        }
    }

    private func writeSound(for story: PaperDirection, in folder: URL, music: Bool, to sound: URL) throws {
        let bed: CampaignStyle = story.seed == 4 ? .calm : story.seed == 2 ? .festive : .vivid
        // AVAudioFile requires file URLs. Decode private copies pinned by scan.data
        // instead of reopening potentially replaced paths in the source project.
        let stage = folder.appending(path: ".sounds-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: stage) }
        var takes: [PaperSound.Cue: URL] = [:]
        for (cue, file) in audio {
            try Task.checkCancellation()
            let ext = file.pathExtension.lowercased()
            guard ["wav", "aif", "aiff", "caf", "m4a", "mp3"].contains(ext),
                let data = scan.data(file, limit: 8_000_000)
            else { continue }
            let target = stage.appending(path: cue.rawValue + "." + ext)
            try data.write(to: target, options: .withoutOverwriting)
            takes[cue] = target
        }
        try PaperSound.write(
            takes: takes, bed: music ? CampaignResources.music(for: bed) : nil, destination: sound, seed: story.seed,
            press: story.press, burn: story.burn, release: story.release, landing: story.landing, shakes: story.shakes,
            duration: story.duration)
    }
}
