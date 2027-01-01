import CoreGraphics
import CoreText
import Foundation
import Metal

/// Retains only one shot's texture set. Moving controls, dynamic numeric glyphs,
/// object cutouts and scenery live on separate planes.
final class MotionFilm {
    private static let failure = PromoFailure("无法合成交互分镜，请检查 Metal 设备与应用资源。")
    private static let kernel = Result<MTLComputePipelineState, Error> {
        guard let device = MTLCreateSystemDefaultDevice() else { throw failure }
        let file = CampaignResources.folder.appending(path: "Motion.metal")
        let lib = try device.makeLibrary(source: String(contentsOf: file, encoding: .utf8), options: nil)
        guard let fn = lib.makeFunction(name: "motion") else { throw failure }
        return try device.makeComputePipelineState(function: fn)
    }
    private let project: MotionProject
    private let cut: MotionCut
    private let gpu: MTLComputePipelineState
    private let queue: MTLCommandQueue
    private var target: MTLTexture?
    private var cache = -1
    private var textures = [MTLTexture]()
    private var flags = SIMD4<Float>.zero

    init(project: MotionProject, cut: MotionCut) throws {
        self.project = project
        self.cut = cut
        gpu = try Self.kernel.get()
        guard let q = gpu.device.makeCommandQueue() else { throw Self.failure }
        queue = q
    }
    private func load(_ index: Int) throws {
        if cache == index { return }
        let shot = cut.chapters[index]
        let type = MotionType(cut: cut, shot: shot, index: index)
        let background = shot.backdrop.flatMap { project.image($0) }
        var assets = shot.layers.compactMap { project.image($0, side: 2048) }
        if assets.isEmpty && [.typing, .arrange, .reveal, .develop, .swipe].contains(shot.effect) {
            let count = shot.effect == .arrange || shot.effect == .swipe ? 3 : 1
            assets = try (0..<count).map { try type.illustration(variant: $0) }
        }
        let blank = try type.blank()
        let fallback = try type.object()
        var plates = [try type.titles(), try type.labels(), background ?? blank]
        for i in 0..<4 { plates.append(assets.isEmpty ? fallback : assets[i % assets.count]) }
        flags = SIMD4(
            background == nil ? 0 : 1, Float(assets.count), Float(shot.values.count), shot.subject == "water" ? 1 : 0)
        let new = try plates.map { try CampaignFilm.upload($0, mipmapped: true) }
        guard let command = queue.makeCommandBuffer(), let blit = command.makeBlitCommandEncoder() else {
            throw Self.failure
        }
        for t in new where t.mipmapLevelCount > 1 { blit.generateMipmaps(for: t) }
        blit.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed else { throw command.error ?? Self.failure }
        textures = new
        cache = index
    }

    func frame(at t: Double, width: Int, height: Int, bytes: UnsafeMutableRawPointer, stride: Int) throws {
        try Task.checkCancellation()
        guard width > 0, height > 0, stride >= width * 4 else { throw Self.failure }
        let i = cut.chapters.lastIndex(where: { $0.time <= t }) ?? 0
        try load(i)
        let shot = cut.chapters[i]
        let next = i < 3 ? cut.chapters[i + 1].time : cut.duration
        let elapsed = t - shot.time
        if target?.width != width || target?.height != height { target = try CampaignFilm.texture(width, height) }
        guard let target, let command = queue.makeCommandBuffer(), let encoder = command.makeComputeCommandEncoder()
        else { throw Self.failure }
        encoder.setComputePipelineState(gpu)
        encoder.setTexture(target, index: 0)
        for (j, texture) in textures.enumerated() { encoder.setTexture(texture, index: j + 1) }
        let values = shot.values + [0, 0, 0, 0]
        let params: [SIMD4<Float>] = [
            .init(Float(t), Float(elapsed / (next - shot.time)), Float(elapsed), Float(next - t)),
            .init(Float(cut.style), Float(shot.effect.rawValue), Float(shot.lens), Float(i)),
            .init(shot.accent, 1), flags,
            .init(Float(values[0]), Float(values[1]), Float(values[2]), Float(values[3])),
        ]
        params.withUnsafeBytes { encoder.setBytes($0.baseAddress!, length: $0.count, index: 0) }
        let w = gpu.threadExecutionWidth
        encoder.dispatchThreads(
            MTLSize(width: width, height: height, depth: 1),
            threadsPerThreadgroup: MTLSize(width: w, height: min(8, gpu.maxTotalThreadsPerThreadgroup / w), depth: 1))
        encoder.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed else { throw command.error ?? Self.failure }
        target.getBytes(bytes, bytesPerRow: stride, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
    }

}

struct MotionType {
    let cut: MotionCut
    let shot: MotionShot
    let index: Int
    func canvas(_ width: Int, _ height: Int, draw: (CGContext) -> Void) throws -> CGImage {
        guard
            let c = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: SocialArtwork.colorSpace, bitmapInfo: SocialArtwork.bitmapInfo)
        else { throw CocoaError(.fileWriteUnknown) }
        c.scaleBy(x: 2, y: 2)
        draw(c)
        guard let result = c.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return result
    }
    func type(
        _ c: CGContext, _ text: String, _ face: String, _ point: CGFloat, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat,
        _ color: Int = 0xFFFBF1, center: Bool = true, kern: CGFloat = 0, bold: CGFloat = 0, slant: CGFloat = 0
    ) {
        var transform = CGAffineTransform(a: 1, b: 0, c: slant, d: 1, tx: 0, ty: 0)
        let font = CTFontCreateWithName(face as CFString, point, &transform)
        let ink = CGColor(
            srgbRed: CGFloat(color >> 16) / 255, green: CGFloat((color >> 8) & 255) / 255,
            blue: CGFloat(color & 255) / 255, alpha: 1)
        let a =
            [
                kCTFontAttributeName: font, kCTForegroundColorAttributeName: ink, kCTKernAttributeName: kern,
                kCTStrokeWidthAttributeName: -bold,
            ] as CFDictionary
        let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, a))
        let r = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds, .excludeTypographicLeading])
        let ratio = min(1, width / max(1, r.width))
        c.saveGState()
        c.translateBy(x: x, y: CGFloat(c.height) / 2 - y)
        c.scaleBy(x: ratio, y: ratio)
        c.textPosition = CGPoint(x: -(center ? r.midX : r.minX), y: -r.midY)
        CTLineDraw(line, c)
        c.restoreGState()
    }
    func blank() throws -> CGImage { try canvas(4, 4) { _ in } }
    func object() throws -> CGImage {
        try canvas(1350, 1350) { c in
            type(c, cut.brand, "AvenirNext-Heavy", 170, 337, 337, 538)
        }
    }
    func labels() throws -> CGImage {
        try canvas(2000, 800) { c in
            for i in 0..<10 {
                type(c, "\(i)", "AvenirNext-DemiBold", 128, CGFloat(50 + 100 * i), 80, 90)
            }
            for (i, value) in shot.values.prefix(4).enumerated() {
                type(c, "\(value) mL", "AvenirNext-Bold", 48, CGFloat(i * 250 + 125), 216, 225)
            }
            type(c, shot.values.isEmpty ? "" : "mL", "AvenirNext-DemiBold", 62, 100, 341, 180)
            type(
                c, cut.brand, cut.style == 1 ? "Baskerville-Italic" : "AvenirNext-DemiBold", 62, 597, 341, 708, 0x143D44
            )
        }
    }

    func titles() throws -> CGImage {
        try canvas(2160, 3840) { c in
            let a = shot.accent
            let tint = (Int(a.x * 255) << 16) + (Int(a.y * 255) << 8) + Int(a.z * 255)
            let ink = 0xFFFCF3
            switch cut.style {
            case 0:
                type(c, cut.brand, "AvenirNext-HeavyItalic", 54, 78, 172, 420, tint, center: false, kern: 2, bold: 2)
                type(
                    c, shot.title, "PingFangSC-Semibold", 151, 69, 352, 926, ink, center: false, kern: -4, bold: 3.6,
                    slant: 0.14)
                type(c, shot.detail, "PingFangSC-Semibold", 52, 523, 1630, 862, ink, kern: 1, bold: 0.5)
            case 1:
                type(c, cut.brand.uppercased(), "AvenirNext-DemiBold", 36, 540, 163, 690, tint, kern: 10)
                let parts = shot.title.split(separator: " ")
                let count = max(1, parts.count / 2)
                let top = parts.prefix(count).joined(separator: " ")
                let lower = parts.dropFirst(count).joined(separator: " ")
                type(c, top, "Baskerville", 126, 535, lower.isEmpty ? 333 : 286, 887, ink, kern: -3)
                type(c, lower, "Baskerville-Italic", 144, 534, 421, 884, tint, kern: -3)
                type(c, shot.detail, "Baskerville", 57, 537, 1619, 890, ink)
            case 2:
                type(c, cut.brand, "Kaiti SC", 54, 540, 163, 674, tint, kern: 5, bold: 2)
                type(c, shot.title, "Kaiti SC", 121, 540, 333, 927, ink, kern: -2, bold: 3, slant: 0.025)
                type(c, shot.detail, "Kaiti SC", 63, 538, 1600, 881, ink, bold: 2)
            default:
                type(c, "0\(index+1)  /  04", "Menlo-Bold", 35, 76, 172, 270, tint, center: false, kern: 3)
                type(c, cut.brand, "AvenirNext-Bold", 42, 807, 172, 342, ink, kern: 1)
                type(
                    c, shot.title.uppercased(), "AvenirNextCondensed-Heavy", 147, 69, 339, 909, ink, center: false,
                    kern: -3)
                type(c, shot.detail, "AvenirNext-DemiBold", 53, 75, 1615, 897, ink, center: false, kern: -0.6)
            }
        }
    }
}
