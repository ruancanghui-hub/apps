import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// Each renderer owns its textures, interaction model and shot transitions. The
/// same playhead and draw function drive the preview, 48 fps movie and print plates.
protocol MotionFrameSource {
    func frame(at seconds: Double, width: Int, height: Int, bytes: UnsafeMutableRawPointer, stride: Int) throws
}

extension MotionFilm: MotionFrameSource {}
extension PaperFilm: MotionFrameSource {}

extension MotionFrameSource {
    func still(at seconds: Double, width: Int = 2160) throws -> CGImage {
        try Task.checkCancellation()
        guard (1...2160).contains(width), seconds.isFinite else { throw CocoaError(.fileReadUnknown) }
        let height = width * 16 / 9
        guard
            let canvas = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: SocialArtwork.colorSpace, bitmapInfo: SocialArtwork.bitmapInfo), let bytes = canvas.data
        else { throw PromoFailure("无法创建海报画布。") }
        try frame(at: seconds, width: width, height: height, bytes: bytes, stride: canvas.bytesPerRow)
        guard let image = canvas.makeImage() else { throw PromoFailure("无法生成海报。") }
        return image
    }
}

protocol MotionTimeline: Encodable {
    var fps: Int { get }
    var duration: Double { get }
    var text: String { get }
    var posterTimes: [Double] { get }
}

extension MotionCut: MotionTimeline {
    var posterTimes: [Double] { chapters.map(\.still) }
}
extension PaperDirection: MotionTimeline {
    var posterTimes: [Double] { chapters.map(\.still) }
}

enum MotionWriter {
    /// Write only to a new platform folder inside the export's staging directory.
    /// Keep each renderer's full storyboard, including its own additional cue data.
    static func write(
        _ film: some MotionFrameSource, story: some MotionTimeline, into folder: URL,
        soundtrack: (URL) throws -> Void
    ) async throws {
        try Task.checkCancellation()
        let posters = story.posterTimes
        guard folder.isFileURL, (1...120).contains(story.fps), (0.1...120).contains(story.duration),
            !posters.isEmpty, posters.allSatisfy({ $0 >= 0 && $0 < story.duration })
        else { throw PromoFailure("请检查交互短片的时间线。") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let silent = folder.appending(path: "silent.mp4")
        let sound = folder.appending(path: "mix.m4a")
        defer {
            try? FileManager.default.removeItem(at: silent)
            try? FileManager.default.removeItem(at: sound)
        }
        let size = CGSize(width: 1080, height: 1920)
        try await CampaignRenderer.writeVideo(
            to: silent, size: size, fps: Int32(story.fps), frames: Int((story.duration * Double(story.fps)).rounded())
        ) { buffer, index in
            guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { throw PromoFailure("无法写入画面。") }
            defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
            guard let data = CVPixelBufferGetBaseAddress(buffer) else { throw PromoFailure("内存不足，无法合成分镜。") }
            try film.frame(
                at: Double(index) / Double(story.fps), width: Int(size.width), height: Int(size.height), bytes: data,
                stride: CVPixelBufferGetBytesPerRow(buffer))
        }
        for (i, seconds) in posters.enumerated() {
            try autoreleasepool {
                let still = try film.still(at: seconds)
                let path = folder.appending(path: "slide-0\(i+1).png")
                guard
                    let writer = CGImageDestinationCreateWithURL(
                        path as CFURL, UTType.png.identifier as CFString, 1, nil)
                else { throw CocoaError(.fileWriteUnknown) }
                CGImageDestinationAddImage(writer, still, nil)
                guard CGImageDestinationFinalize(writer) else { throw CocoaError(.fileWriteUnknown) }
            }
        }
        try Task.checkCancellation()
        try soundtrack(sound)
        try await CampaignRenderer.mix(video: silent, soundtrack: sound, into: folder.appending(path: "clip.mp4"))
        try story.text.write(to: folder.appending(path: "文案.txt"), atomically: true, encoding: .utf8)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(story).write(to: folder.appending(path: "分镜.json"), options: .atomic)
    }
}
