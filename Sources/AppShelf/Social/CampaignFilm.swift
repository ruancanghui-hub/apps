import CoreGraphics
import Foundation
import Metal
import Vision

/// All textures for a shot stay on the device. Only the flattened, color-managed BGRA frame
/// crosses into the writer. The last frame of the previous shot supplies a ten-frame transition.
final class CampaignFilm {
    private static let device = MTLCreateSystemDefaultDevice()
    static var available: Bool { device != nil }
    private static let failure = PromoFailure("无法渲染立体推广画面，请检查应用资源与可用内存。")
    private static let pipeline = Result<MTLComputePipelineState, Error> {
        guard let device else { throw failure }
        let file = CampaignResources.folder.appending(path: "Studio.metal")
        let library = try device.makeLibrary(source: String(contentsOf: file, encoding: .utf8), options: nil)
        guard let kernel = library.makeFunction(name: "studio") else { throw failure }
        return try device.makeComputePipelineState(function: kernel)
    }

    private let gpu: MTLComputePipelineState
    private let queue: MTLCommandQueue
    private let video: MTLTexture
    private let titles: MTLTexture
    private let images: [MTLTexture]
    private let settings: [SIMD4<Float>]

    init(
        videoSize: CGSize, stage: CGRect, platform: SocialPlatform, type: CGImage, plates: [CGImage],
        scene: CampaignScene, index: Int, style: CampaignStyle, tint: CGColor,
        immersive: Bool, icon: Bool, dial: Bool, continuous: Bool, paper: Bool, changed: CGPoint?
    ) throws {
        gpu = try Self.pipeline.get()
        guard let commands = gpu.device.makeCommandQueue() else { throw Self.failure }
        queue = commands
        video = try Self.texture(Int(videoSize.width), Int(videoSize.height))
        titles = try Self.upload(type)
        images = try plates.prefix(3).map { try Self.upload($0, mipmapped: true) }
        // Build the image pyramid once. Subpixel camera motion otherwise makes fine UI strokes flicker.
        if !images.isEmpty {
            guard let buffer = commands.makeCommandBuffer(), let blit = buffer.makeBlitCommandEncoder() else {
                throw Self.failure
            }
            for texture in images where texture.mipmapLevelCount > 1 { blit.generateMipmaps(for: texture) }
            blit.endEncoding()
            buffer.commit()
            buffer.waitUntilCompleted()
            guard buffer.status == .completed else { throw buffer.error ?? Self.failure }
        }
        let w = CGFloat(type.width)
        let h = CGFloat(type.height)
        let colors = (tint.components ?? []) + [0.5, 0.5, 0.5]
        let light = style == .calm || style == .minimal
        let accent: Float =
            switch platform {
            case .douyin: 1
            case .kuaishou: 2
            case .youtube: 3
            case .facebook: 4
            case .rednote: 5
            case .bilibili: 6
            case .x: 7
            }
        var focus = CGPoint(x: -1, y: -1)
        if !icon, !immersive, let plate = plates.first, scene.layout == .focus || index == 1 || index == 2 {
            if let match = CampaignFocus.locate(in: plate, script: scene.headline + " " + scene.detail) {
                focus = match
            }
        }
        let matched = focus.x >= 0
        if !matched, let changed { focus = changed }
        let script = (scene.headline + " " + scene.detail).lowercased()
        let shake = script.contains("摇") || script.contains("shake")
        let kind: Float =
            switch scene.layout {
            case .hero: 0
            case .focus: 1
            case .gallery: 2
            case .finale: 3
            }
        settings = [
            SIMD4(Float(stage.midX / w), Float(1 - stage.midY / h), Float(stage.width / w), Float(stage.height / h)),
            SIMD4(Float(colors[0]), Float(colors[1]), Float(colors[2]), light ? 1 : 0),
            SIMD4(Float(index), kind, accent, style == .festive ? 1 : style == .minimal ? 2 : style == .night ? 3 : 0),
            SIMD4(Float(images.count), immersive ? 1 : 0, icon ? 1 : 0, dial ? 1 : 0),
            SIMD4(Float(focus.x), Float(focus.y), continuous ? 1 : 0, scene.detail.trimmed.isEmpty ? 1 : 0),
            SIMD4(paper ? 1 : 0, shake ? 1 : 0, matched ? 1 : 0, 0),
        ]
    }

    func draw(
        into bytes: UnsafeMutableRawPointer, stride: Int, progress: CGFloat, camera: CGFloat,
        screen: CGImage?, previous: CampaignFilm?, transition: CGFloat, still: Bool
    ) throws {
        let target = still ? try Self.texture(titles.width, titles.height) : video
        let recording = try screen.map { try Self.upload($0) }
        let primary = recording ?? images.first ?? titles
        guard let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeComputeCommandEncoder() else {
            throw Self.failure
        }
        var params = settings
        if recording != nil {
            params[3] = SIMD4(1, 0, 0, 0)
            params[4].x = -1
        }
        params.append(SIMD4(Float(progress), Float(camera), Float(transition), still ? 1 : 0))
        encoder.setComputePipelineState(gpu)
        params.withUnsafeBytes { raw in
            if let address = raw.baseAddress { encoder.setBytes(address, length: raw.count, index: 0) }
        }
        encoder.setTexture(target, index: 0)
        encoder.setTexture(titles, index: 1)
        encoder.setTexture(primary, index: 2)
        encoder.setTexture(images.count > 1 ? images[1] : primary, index: 3)
        encoder.setTexture(images.count > 2 ? images[2] : primary, index: 4)
        encoder.setTexture(previous?.video ?? titles, index: 5)
        let groupWidth = gpu.threadExecutionWidth
        encoder.dispatchThreads(
            MTLSize(width: target.width, height: target.height, depth: 1),
            threadsPerThreadgroup: MTLSize(
                width: groupWidth, height: min(8, gpu.maxTotalThreadsPerThreadgroup / groupWidth), depth: 1))
        encoder.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()
        guard buffer.status == .completed else { throw buffer.error ?? Self.failure }
        target.getBytes(
            bytes, bytesPerRow: stride, from: MTLRegionMake2D(0, 0, target.width, target.height), mipmapLevel: 0)
    }

    static func texture(_ w: Int, _ h: Int, mipmapped: Bool = false) throws -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: mipmapped)
        descriptor.usage = [.shaderRead, .shaderWrite]
        descriptor.storageMode = .shared
        guard let texture = device?.makeTexture(descriptor: descriptor) else { throw failure }
        return texture
    }

    static func upload(_ image: CGImage, mipmapped: Bool = false) throws -> MTLTexture {
        let w = image.width
        let h = image.height
        guard
            let canvas = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: SocialArtwork.colorSpace,
                bitmapInfo: SocialArtwork.bitmapInfo), let bytes = canvas.data
        else { throw failure }
        canvas.setBlendMode(.copy)
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let texture = try texture(w, h, mipmapped: mipmapped)
        texture.replace(
            region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: bytes, bytesPerRow: canvas.bytesPerRow)
        return texture
    }
}

/// A macro shot may enlarge a detail already on screen. Never guess the position of a button,
/// fabricate a tap result or send a recognized string outside this function.
enum CampaignFocus {
    static func locate(in image: CGImage, script: String) -> CGPoint? {
        guard min(image.width, image.height) >= 240 else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: image).perform([request])
        let labels =
            request.results?.compactMap { observation -> (String, CGRect)? in
                guard let result = observation.topCandidates(1).first, result.confidence >= 0.5 else { return nil }
                return (result.string, observation.boundingBox)
            } ?? []
        return target(in: labels, script: script)
    }

    /// If two shots share nearly the entire interface, use the centre of the changed
    /// region for the detail insert. Reject global recolouring, navigation and status bar changes.
    static func change(in image: CGImage, comparedTo others: [URL]) -> CGPoint? {
        let n = 96
        func pixels(_ image: CGImage) -> [UInt8]? {
            guard
                let ctx = CGContext(
                    data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
                let bytes = ctx.data?.assumingMemoryBound(to: UInt8.self)
            else { return nil }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
            return Array(UnsafeBufferPointer(start: bytes, count: n * n))
        }
        guard !others.isEmpty, let base = pixels(image) else { return nil }
        var best: (point: CGPoint, count: Int)?
        for url in others.prefix(6) {
            guard let sample = SocialFiles.thumbnail(url, side: 384),
                abs(Double(sample.width) / Double(sample.height) - Double(image.width) / Double(image.height)) < 0.015,
                let other = pixels(sample)
            else { continue }
            var total = 0
            var x = 0
            var y = 0
            var energy = 0
            for i in (n * 9)..<(n * 87) {
                let diff = abs(Int(base[i]) - Int(other[i]))
                if diff > 29 {
                    total += 1
                    energy += diff
                    x += i % n * diff
                    y += i / n * diff
                }
            }
            guard (14...860).contains(total), total < best?.count ?? Int.max else { continue }
            let centre = CGPoint(x: CGFloat(x) / CGFloat(energy * n), y: CGFloat(y) / CGFloat(energy * n))
            guard (0.16...0.84).contains(centre.x), (0.15...0.85).contains(centre.y) else { continue }
            best = (centre, total)
        }
        return best?.point
    }

    static func target(in labels: [(String, CGRect)], script: String) -> CGPoint? {
        let copy = script.lowercased()
        var best: (point: CGPoint, score: Int)?
        for (text, box) in labels {
            guard (0.14...0.86).contains(box.midX), (0.10...0.90).contains(box.midY) else { continue }
            let line = text.trimmed.lowercased()
            let timer = line.range(of: #"^\d\d?:\d\d$"#, options: .regularExpression) != nil
            let timing = ["计时", "分钟", "timer", "minute", "专注", "focus"].contains(where: copy.contains)
            var score = timer && timing ? 20 : 0
            if line.count >= 2, copy.contains(line) { score += min(16, line.count) }
            for word in line.split(whereSeparator: { !$0.isLetter }) where word.count >= 5 {
                if copy.contains(String(word)) { score += 3 }
            }
            if score > best?.score ?? 0 { best = (CGPoint(x: box.midX, y: 1 - box.midY), score) }
        }
        return best?.point
    }
}

struct CampaignMotion {
    let paper: Bool

    init(plan: CampaignPlan) {
        let script = plan.scenes.map { $0.headline + " " + $0.detail }.joined(separator: " ").lowercased()
        paper = ["便利贴", "纸", "贺卡", "折角", "note", "folded", "paper", "greeting card"].contains(where: script.contains)
    }
}
