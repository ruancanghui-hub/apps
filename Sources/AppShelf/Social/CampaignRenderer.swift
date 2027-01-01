import AVFoundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import VideoToolbox

enum CampaignRenderer {
    private static let fps: Int32 = 24
    private static let sceneFrames = 108
    private static let sceneCount = 4
    private static let duration = CMTime(value: Int64(sceneFrames * sceneCount), timescale: fps)

    static func render(
        platform: SocialPlatform, name: String, icon: URL?, plan: CampaignPlan, visuals: [CampaignVisual],
        movie: URL?, soundtrack: URL?, into folder: URL
    ) async throws {
        try Task.checkCancellation()
        guard plan.scenes.count == sceneCount else { throw PromoFailure("推广短片需要四个分镜。") }
        try await produce(
            platform: platform, name: name, icon: icon, plan: plan, visuals: visuals, movie: movie,
            soundtrack: soundtrack, local: false, into: folder)
    }

    static func renderLocal(
        platform: SocialPlatform, name: String, icon: URL?, plan: CampaignPlan, visuals: [CampaignVisual],
        into folder: URL, typography: Set<Int> = []
    ) async throws {
        guard (1...6).contains(plan.scenes.count) else { throw PromoFailure("本机短片需要 1 至 6 个分镜。") }
        try await produce(
            platform: platform, name: name, icon: icon, plan: plan, visuals: visuals, movie: nil,
            soundtrack: nil, local: true, into: folder, typography: typography)
    }

    private static func produce(
        platform: SocialPlatform, name: String, icon: URL?, plan: CampaignPlan, visuals: [CampaignVisual],
        movie: URL?, soundtrack: URL?, local: Bool, into folder: URL, typography: Set<Int> = []
    ) async throws {
        let job = Task.detached(priority: .userInitiated) {
            let size = platform.videoSize
            let still = local ? size : platform.posterSize
            let posterCount = local && !visuals.isEmpty ? visuals.count : plan.scenes.count
            let manager = FileManager.default
            let files = (0..<posterCount).map { poster($0) } + ["clip.mp4"]
            guard !files.contains(where: { manager.fileExists(atPath: folder.appending(path: $0).path) }) else {
                throw PromoFailure("此处已有推广素材，请选择新目录。")
            }
            let staging = folder.appending(path: ".campaign-\(UUID().uuidString)", directoryHint: .isDirectory)
            try manager.createDirectory(at: staging, withIntermediateDirectories: true)
            defer { try? manager.removeItem(at: staging) }

            let badge = icon.flatMap { SocialFiles.thumbnail($0, side: 1024) }
            var recording: Recording?
            if platform == .bilibili, let movie {
                guard movie.isFileURL, let input = try? await Recording(url: movie) else {
                    throw PromoFailure("录屏无法解码，请更换或移除后重试。")
                }
                recording = input
            }
            try Task.checkCancellation()
            let motion = CampaignMotion(plan: plan)
            let silent = staging.appending(path: soundtrack == nil ? "clip.mp4" : "silent.mp4")
            try await encode(
                to: silent, size: size, still: still, count: plan.scenes.count, posterCount: posterCount,
                frames: local ? 12 * Int(fps) : sceneFrames * sceneCount,
                continuous: local && visuals.count == 1, recording: recording
            ) { index in
                let scene = plan.scenes[index]
                var images = [CGImage]()
                var illustrated = false
                if !visuals.isEmpty && !typography.contains(scene.asset) {
                    let primary = visuals.indices.contains(scene.asset) ? scene.asset : index % visuals.count
                    illustrated = visuals[primary].isArtwork
                    var seen = Set<URL>()
                    for offset in visuals.indices {
                        let id = (primary + offset) % visuals.count
                        let url = visuals[id].url
                        guard seen.insert(url).inserted else { continue }
                        guard let image = SocialFiles.thumbnail(url, side: offset == 0 ? 4096 : 1800) else {
                            throw PromoFailure("第 \(id + 1) 张推广图片无法读取，请重新选择。")
                        }
                        images.append(image)
                        if images.count == 3 || scene.layout != .gallery { break }
                    }
                }
                let changed: CGPoint?
                if index == 2, !illustrated, images.count == 1, let image = images.first {
                    changed = CampaignFocus.change(
                        in: image,
                        comparedTo: visuals.indices.compactMap { i in
                            i == scene.asset || typography.contains(i) || visuals[i].isArtwork ? nil : visuals[i].url
                        })
                } else {
                    changed = nil
                }
                return try CampaignArtwork(
                    size: still, platform: platform, name: name, icon: badge, images: images, isArtwork: illustrated,
                    scene: scene, index: index, style: plan.style, hasRecording: recording != nil,
                    videoSize: size, continuous: local && visuals.count == 1, motion: motion, changed: changed)
            }
            if let soundtrack {
                try await mix(video: silent, soundtrack: soundtrack, into: staging.appending(path: "clip.mp4"))
            }
            // Publish the video last. Never remove anything that predates this render.
            var published = [URL]()
            do {
                for file in files {
                    try Task.checkCancellation()
                    let target = folder.appending(path: file)
                    try manager.moveItem(at: staging.appending(path: file), to: target)
                    published.append(target)
                }
            } catch {
                for url in published { try? manager.removeItem(at: url) }
                throw error
            }
        }
        try await withTaskCancellationHandler {
            try await job.value
        } onCancel: {
            job.cancel()
        }
    }

    private static func poster(_ index: Int) -> String { String(format: "slide-%02d.png", index + 1) }

    private static func encode(
        to url: URL, size: CGSize, still: CGSize, count: Int, posterCount: Int, frames: Int,
        continuous: Bool, recording: Recording?, scene: (Int) throws -> CampaignArtwork
    ) async throws {
        var outgoing: CampaignArtwork?
        var current: CampaignArtwork?
        var index = -1
        var start = 0
        var end = 0
        try await writeVideo(to: url, size: size, fps: fps, frames: frames) { buffer, frame in
            if frame == end {
                index += 1
                outgoing = current
                current = try scene(index)
                start = end
                end = frames * (index + 1) / count
            }
            guard let artwork = current else { throw PromoFailure("缺少分镜画面。") }
            let length = end - start
            let step = frame - start
            let screen = index == 0 ? nil : recording?.frame(at: (index - 1) * sceneFrames + step)
            let progress = CGFloat(step) / CGFloat(length - 1)
            let camera = continuous ? CGFloat(start + step) / CGFloat(frames - 1) : progress
            let transition = outgoing == nil ? 1 : min(1, CGFloat(step) / 10)
            try draw(
                buffer, current: artwork, outgoing: outgoing, index: index, transition: transition,
                progress: progress, camera: camera, screen: screen)
            if index < posterCount, step == Int(CGFloat(length) * 0.55) {
                let posterURL = url.deletingLastPathComponent().appending(path: poster(index))
                try writePoster(artwork, size: still, screen: screen, to: posterURL)
            }
        }
    }

    /// A single constant-rate encoder serves both storyboard and continuous motion timelines.
    static func writeVideo(
        to url: URL, size: CGSize, fps: Int32, frames: Int,
        draw: (CVPixelBuffer, Int) throws -> Void
    ) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width),
                AVVideoColorPropertiesKey: [
                    AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                    AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
                ],
                AVVideoHeightKey: Int(size.height),
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: fps > 30 ? 25_000_000 : 18_000_000,
                    AVVideoExpectedSourceFrameRateKey: fps,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                    AVVideoMaxKeyFrameIntervalKey: fps,
                ],
            ])
        // A 600-unit timescale rounds every other 48 fps frame. Preserve exact frame
        // boundaries through the silent pass and the subsequent audio mux.
        writer.movieTimeScale = 48_000
        input.mediaTimeScale = 48_000
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(size.width), kCVPixelBufferHeightKey as String: Int(size.height),
                kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            ])
        let failure = PromoFailure("推广短片编码失败，请检查磁盘空间。")
        guard writer.canAdd(input) else { throw failure }
        writer.add(input)
        writer.shouldOptimizeForNetworkUse = true
        guard writer.startWriting() else { throw writer.error ?? failure }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime: .zero)
        guard let pool = adaptor.pixelBufferPool else { throw failure }
        for frame in 0..<frames {
            try Task.checkCancellation()
            let deadline = ContinuousClock.now + .seconds(20)
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing, ContinuousClock.now < deadline else {
                    throw writer.error ?? failure
                }
                try await Task.sleep(for: .milliseconds(5))
            }
            try autoreleasepool {
                var buffer: CVPixelBuffer?
                guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else {
                    throw failure
                }
                try draw(buffer, frame)
                let time = CMTime(value: Int64(frame), timescale: fps)
                guard adaptor.append(buffer, withPresentationTime: time) else { throw writer.error ?? failure }
            }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: Int64(frames), timescale: fps))
        await writer.finishWriting()
        try Task.checkCancellation()
        guard writer.status == .completed else { throw writer.error ?? failure }
    }

    private static func draw(
        _ buffer: CVPixelBuffer, current: CampaignArtwork, outgoing: CampaignArtwork?, index: Int,
        transition: CGFloat, progress: CGFloat, camera: CGFloat, screen: CGImage?
    ) throws {
        let failure = PromoFailure("无法合成推广画面。")
        guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { throw failure }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        guard let data = CVPixelBufferGetBaseAddress(buffer) else { throw failure }
        if let film = current.film {
            try film.draw(
                into: data, stride: stride, progress: progress, camera: camera, screen: screen,
                previous: outgoing?.film, transition: transition, still: false)
            return
        }
        guard
            let context = CGContext(
                data: data, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer),
                bitsPerComponent: 8, bytesPerRow: stride, space: SocialArtwork.colorSpace,
                bitmapInfo: SocialArtwork.bitmapInfo)
        else { throw failure }
        let scale = CGFloat(context.width) / current.size.width
        context.scaleBy(x: scale, y: scale)
        if let outgoing, transition < 1 {
            outgoing.draw(in: context, progress: 1, movieFrame: index == 1 ? nil : screen)
            context.setAlpha(transition * transition * (3 - 2 * transition))
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            current.draw(in: context, progress: progress, movieFrame: screen)
            context.endTransparencyLayer()
        } else {
            current.draw(in: context, progress: progress, movieFrame: screen)
        }
    }

    // Rasterize at the final print resolution, without video compression, motion blur or touch indicators.
    private static func writePoster(_ shot: CampaignArtwork, size: CGSize, screen: CGImage?, to url: URL) throws {
        let failure = PromoFailure("无法生成高清推广图。")
        guard
            let canvas = CGContext(
                data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                space: SocialArtwork.colorSpace, bitmapInfo: SocialArtwork.bitmapInfo), let data = canvas.data
        else { throw failure }
        if let film = shot.film {
            try film.draw(
                into: data, stride: canvas.bytesPerRow, progress: 0.55, camera: 0.55, screen: screen,
                previous: nil, transition: 1, still: true)
        } else {
            shot.draw(in: canvas, progress: 0.55, movieFrame: screen)
        }
        guard let image = canvas.makeImage(),
            let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw failure }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw failure }
    }

    /// The composition samples the recording at 24 fps over the final three scenes. Reading it
    /// sequentially avoids hundreds of random seeks and does not load the whole clip into memory.
    private final class Recording {
        private let reader: AVAssetReader
        private let output: AVAssetReaderVideoCompositionOutput
        private var lastFrame: CGImage?
        private var upcoming: CMSampleBuffer?

        init?(url: URL) async throws {
            let asset = AVURLAsset(url: url)
            guard let source = try await asset.loadTracks(withMediaType: .video).first else { return nil }
            let (range, size, transform) = try await source.load(.timeRange, .naturalSize, .preferredTransform)
            let bounds = CGRect(origin: .zero, size: size).applying(transform)
            guard range.duration.isNumeric, range.duration > .zero, bounds.width > 0, bounds.height > 0 else {
                return nil
            }
            let timeline = AVMutableComposition()
            guard
                let video = timeline.addMutableTrack(
                    withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { return nil }
            try video.insertTimeRange(range, of: source, at: .zero)
            let length = CMTime(value: Int64(sceneFrames * (sceneCount - 1)), timescale: fps)
            video.scaleTimeRange(CMTimeRange(start: .zero, duration: range.duration), toDuration: length)
            let factor = min(1, 2160 / max(bounds.width, bounds.height))
            let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: video)
            layer.setTransform(
                transform.concatenating(CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
                    .concatenating(CGAffineTransform(scaleX: factor, y: factor)), at: .zero)
            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = CMTimeRange(start: .zero, duration: length)
            instruction.layerInstructions = [layer]
            let composition = AVMutableVideoComposition()
            composition.instructions = [instruction]
            composition.renderSize = CGSize(width: ceil(bounds.width * factor), height: ceil(bounds.height * factor))
            composition.frameDuration = CMTime(value: 1, timescale: fps)
            composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
            composition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
            composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
            reader = try AVAssetReader(asset: timeline)
            output = AVAssetReaderVideoCompositionOutput(
                videoTracks: [video],
                videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            output.videoComposition = composition
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { return nil }
            reader.add(output)
            guard reader.startReading() else { return nil }
        }

        func frame(at index: Int) -> CGImage? {
            // Screen recordings often have variable frame rates. AVAssetReader can skip repeat
            // samples even with a fixed composition frameDuration, so follow timestamps.
            let time = CMTime(value: Int64(index), timescale: fps)
            while let sample = upcoming ?? (reader.status == .reading ? output.copyNextSampleBuffer() : nil) {
                if CMSampleBufferGetPresentationTimeStamp(sample) > time {
                    upcoming = sample
                    break
                }
                upcoming = nil
                guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
                var image: CGImage?
                if VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &image) == noErr {
                    lastFrame = image
                }
            }
            return lastFrame
        }

        deinit { if reader.status == .reading { reader.cancelReading() } }
    }

    static func mix(video: URL, soundtrack: URL, into url: URL) async throws {
        try Task.checkCancellation()
        let failure = PromoFailure("无法合成推广配乐，请检查音频文件。")
        guard soundtrack.isFileURL else { throw failure }
        let result = AVMutableComposition()
        for (file, type) in [(video, AVMediaType.video), (soundtrack, .audio)] {
            let asset = AVURLAsset(url: file)
            guard let source = try await asset.loadTracks(withMediaType: type).first,
                let track = result.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { throw failure }
            let range = try await source.load(.timeRange)
            guard range.duration.isNumeric, range.duration > .zero else { throw failure }
            let trimmed = CMTimeRange(start: range.start, duration: min(range.duration, duration))
            try track.insertTimeRange(trimmed, of: source, at: .zero)
        }
        guard let exporter = AVAssetExportSession(asset: result, presetName: AVAssetExportPresetPassthrough) else {
            throw failure
        }
        exporter.outputURL = url
        exporter.outputFileType = .mp4
        exporter.shouldOptimizeForNetworkUse = true
        try Task.checkCancellation()
        await exporter.export()
        try Task.checkCancellation()
        guard exporter.status == .completed else { throw exporter.error ?? failure }
    }
}
