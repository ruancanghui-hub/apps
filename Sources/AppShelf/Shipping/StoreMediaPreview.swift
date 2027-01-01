import AVFoundation
import CoreImage
import Foundation

extension StoreMedia {
    // https://developer.apple.com/help/app-store-connect/reference/app-information/app-preview-specifications/
    private static let durationError = PromoFailure("请提供 15 到 30 秒的应用内真实操作录屏。")

    private static func recording(_ file: URL) -> AVURLAsset {
        AVURLAsset(
            url: file,
            options: [
                AVURLAssetPreferPreciseDurationAndTimingKey: true,
                AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue,
            ])
    }

    static func validatePreview(_ url: URL) async throws {
        try verifyFile(url, extensions: ["mp4"], limit: 500_000_000)
        let asset = recording(url)
        let videos = try await asset.loadTracks(withMediaType: .video)
        guard videos.count == 1, let video = videos.first,
            try await asset.loadTracks(withMediaType: .audio).isEmpty
        else { throw PromoFailure("请重新生成只含一条视频轨的商店预览。") }
        let (length, dimensions, transform, rate) = try await video.load(
            .timeRange, .naturalSize, .preferredTransform, .nominalFrameRate)
        guard (15...30).contains(length.duration.seconds), (15...30).contains(try await asset.load(.duration).seconds)
        else { throw durationError }
        guard let device = Device(dimensions), device.preview == dimensions, transform == .identity,
            rate > 0, rate <= 30.001,
            let format = try await video.load(.formatDescriptions).first,
            CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_H264
        else { throw PromoFailure("请重新生成 H.264 商店预览，确认分辨率和帧率。") }
    }

    /// Convert a localized recording without voice, music, transitions or speed changes.
    /// Re-encoding removes source metadata, preserves orientation and normalizes variable frame rates.
    static func renderPreview(_ url: URL, into target: URL, trimLongRecording: Bool = false) async throws {
        try Task.checkCancellation()
        try verifyFile(url, extensions: movieExtensions, limit: 2_000_000_000)
        let source = recording(url)
        let tracks = try await source.loadTracks(withMediaType: .video)
        guard tracks.count == 1, let video = tracks.first else { throw PromoFailure("请选择只有一条视频轨的应用录屏。") }
        let (original, natural, transform) = try await video.load(.timeRange, .naturalSize, .preferredTransform)
        var range = original
        if trimLongRecording && range.duration.seconds > 30 {
            range.duration = CMTime(seconds: 18, preferredTimescale: 600)
        }
        guard (15...30).contains(range.duration.seconds) else { throw durationError }
        let rect = CGRect(origin: .zero, size: natural).applying(transform)
        guard let device = Device(rect.size) else { throw PromoFailure("未识别到 iPhone 或 iPad 录屏的画面比例。") }
        let size = device.preview
        let scale = min(size.width / rect.width, size.height / rect.height)
        let offset = CGAffineTransform(
            translationX: (size.width - rect.width * scale) / 2,
            y: (size.height - rect.height * scale) / 2)
        // Decode the source track directly. VideoComposition may block while
        // compiling Metal pipelines on headless or heavily loaded build hosts.
        let context = CIContext(options: [.useSoftwareRenderer: true, .cacheIntermediates: false])
        let targetBounds = CGRect(origin: .zero, size: size)
        let background = CIImage(color: .black).cropped(to: targetBounds)
        let colorSpace = CGColorSpace(name: CGColorSpace.itur_709)
        let toTopLeft = CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: 0, y: -natural.height)
        let toBottomLeft = CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: 0, y: -size.height)
        let matrix = toTopLeft.concatenating(transform)
            .concatenating(CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale)).concatenating(offset)
            .concatenating(toBottomLeft)
        let reader = try AVAssetReader(asset: source)
        reader.timeRange = range
        let output = AVAssetReaderTrackOutput(track: video, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        output.alwaysCopiesSampleData = false
        let writer = try AVAssetWriter(outputURL: target, fileType: .mp4)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width),
                AVVideoHeightKey: Int(size.height),
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: 11_000_000, AVVideoExpectedSourceFrameRateKey: 30,
                    AVVideoAllowFrameReorderingKey: false,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264High40, AVVideoMaxKeyFrameIntervalKey: 30,
                ],
            ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height),
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
        ])
        let failure = PromoFailure("录屏转码未完成，请检查文件、编码格式和磁盘空间。")
        guard reader.canAdd(output), writer.canAdd(input) else { throw failure }
        reader.add(output)
        writer.add(input)
        writer.shouldOptimizeForNetworkUse = true
        defer {
            if reader.status == .reading { reader.cancelReading() }
            if writer.status == .writing { writer.cancelWriting() }
        }
        guard reader.startReading(), writer.startWriting() else { throw failure }
        writer.startSession(atSourceTime: .zero)
        guard let pool = adaptor.pixelBufferPool else { throw failure }
        // copyNextSampleBuffer can block inside the decoder. Cancel the reader
        // independently of the thread waiting on it if the source never advances.
        let watchdog = DispatchWorkItem { [weak reader] in
            if reader?.status == .reading { reader?.cancelReading() }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 180, execute: watchdog)
        defer { watchdog.cancel() }
        let frames = Int((range.duration.seconds * 30).rounded(.down))
        var pending: CMSampleBuffer?
        var frame: CVPixelBuffer?
        for index in 0..<frames {
            try Task.checkCancellation()
            let deadline = ContinuousClock.now + .seconds(20)
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing, ContinuousClock.now < deadline else { throw failure }
                try await Task.sleep(for: .milliseconds(5))
            }
            try autoreleasepool {
                let time = CMTime(value: Int64(index), timescale: 30)
                let point = CMTimeAdd(range.start, time)
                while let sample = pending ?? (reader.status == .reading ? output.copyNextSampleBuffer() : nil) {
                    if frame != nil, CMSampleBufferGetPresentationTimeStamp(sample) > point {
                        pending = sample
                        break
                    }
                    pending = nil
                    if let next = CMSampleBufferGetImageBuffer(sample) { frame = next }
                }
                guard reader.status != .failed, reader.status != .cancelled, let frame else { throw failure }
                var owned: CVPixelBuffer?
                guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &owned) == kCVReturnSuccess,
                    let owned else { throw failure }
                let image = CIImage(cvPixelBuffer: frame).transformed(by: matrix)
                context.render(image.composited(over: background), to: owned, bounds: targetBounds, colorSpace: colorSpace)
                guard adaptor.append(owned, withPresentationTime: time) else { throw failure }
            }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: Int64(frames), timescale: 30))
        await writer.finishWriting()
        try Task.checkCancellation()
        guard writer.status == .completed else { throw failure }
    }
}
