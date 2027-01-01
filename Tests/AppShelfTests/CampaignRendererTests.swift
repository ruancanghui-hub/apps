import AVFoundation
import CoreGraphics
import ImageIO
import XCTest

@testable import AppShelf

final class CampaignRendererTests: XCTestCase {
    private let plan = CampaignPlan(
        style: .minimal,
        scenes: CampaignLayout.allCases.enumerated().map { index, layout in
            CampaignScene(headline: "Color \(index)", detail: "Choose a palette", layout: layout, asset: index)
        })
    private let colors = [[15, 245, 93], [245, 15, 230], [9, 211, 253]]

    func testBilibiliUsesRotatedRecordingAcrossThreeScenesAndMuxesSoundtrack() async throws {
        let root = try temporaryFolder()
        let folder = root.appending(path: "output")
        let recording = root.appending(path: "demo.mp4")
        let audio = root.appending(path: "audio.m4a")
        try await writeRecording(recording)
        try writeSilentAAC(audio)
        try await CampaignRenderer.render(
            platform: .bilibili, name: "Tiny Palette", icon: nil, plan: plan, visuals: [], movie: recording,
            soundtrack: audio, into: folder)
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(),
            ["clip.mp4", "slide-01.png", "slide-02.png", "slide-03.png", "slide-04.png"])
        let asset = AVURLAsset(url: folder.appending(path: "clip.mp4"))
        let duration = try await asset.load(.duration)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(duration.seconds, 18, accuracy: 0.01)
        XCTAssertEqual(tracks.count, 1)
        XCTAssertEqual(audioTracks.count, 1)
        let track = try XCTUnwrap(tracks.first)
        let (fps, formats) = try await track.load(.nominalFrameRate, .formatDescriptions)
        XCTAssertEqual(fps, 24, accuracy: 0.01)
        XCTAssertEqual(CMFormatDescriptionGetMediaSubType(try XCTUnwrap(formats.first)), kCMVideoCodecType_H264)
        let decoder = AVAssetImageGenerator(asset: asset)
        decoder.requestedTimeToleranceBefore = .zero
        decoder.requestedTimeToleranceAfter = .zero
        for scene in 0..<4 {
            let poster = folder.appending(path: "slide-0\(scene + 1).png")
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(poster as CFURL, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            let time = CMTime(value: Int64(scene * 108 + 59), timescale: 24)
            let frame = try await decoder.image(at: time).image
            for picture in [image, frame] {
                XCTAssertEqual(picture.width, picture === image ? 3840 : 1920)
                XCTAssertEqual(picture.height, picture === image ? 2160 : 1080)
                if scene > 0 {
                    let area = try coloredBounds(picture, rgb: colors[scene - 1])
                    XCTAssertGreaterThan(area.height, 25)
                    XCTAssertGreaterThan(area.width, 12)
                    XCTAssertLessThan(area.width, area.height)
                }
            }
        }
    }

    func testStillOnlyXHasNoAudioAndCanReuseAnImageWhenAssetNumberIsOutOfRange() async throws {
        let root = try temporaryFolder()
        let file = root.appending(path: "art.png")
        let png = try XCTUnwrap(
            Data(
                base64Encoded:
                    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
        try png.write(to: file)
        try await CampaignRenderer.render(
            platform: .x, name: "Tiny Palette", icon: nil, plan: plan,
            visuals: [CampaignVisual(url: file, isArtwork: true)], movie: nil, soundtrack: nil, into: root)
        let asset = AVURLAsset(url: root.appending(path: "clip.mp4"))
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertTrue(tracks.isEmpty)
        let decoder = AVAssetImageGenerator(asset: asset)
        let last = try await decoder.image(at: CMTime(value: 17, timescale: 1)).image
        XCTAssertEqual(last.width, 1600)
        XCTAssertEqual(last.height, 900)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appending(path: "slide-04.png").path))
    }

    func testBadImageAndExistingFilesLeaveFolderUntouched() async throws {
        let root = try temporaryFolder()
        let invalid = root.appending(path: "broken.png")
        let existing = root.appending(path: "slide-04.png")
        let original = Data("keep".utf8)
        for file in [invalid, existing] {
            try original.write(to: file)
            let visuals = file == invalid ? [CampaignVisual(url: invalid, isArtwork: false)] : []
            do {
                try await CampaignRenderer.render(
                    platform: .rednote, name: "微型色板", icon: nil, plan: plan, visuals: visuals, movie: nil,
                    soundtrack: nil, into: root)
                XCTFail("Unsafe render should fail")
            } catch is PromoFailure {
                XCTAssertEqual(try Data(contentsOf: file), original)
                XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [file.lastPathComponent])
            }
            try FileManager.default.removeItem(at: file)
        }
    }

    func testCancellingActiveRenderRemovesStagingFiles() async throws {
        let root = try temporaryFolder()
        let plan = self.plan
        let job = Task {
            try await CampaignRenderer.render(
                platform: .rednote, name: "测试", icon: nil, plan: plan, visuals: [], movie: nil,
                soundtrack: nil, into: root)
        }
        let deadline = ContinuousClock.now + .seconds(5)
        while try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        job.cancel()
        do {
            try await job.value
            XCTFail("Cancelled render should fail")
        } catch is CancellationError {
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
        }
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    // Three seconds of changing solid color. The encoded landscape pixels have a portrait display transform.
    private func writeRecording(_ url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180,
                AVVideoColorPropertiesKey: [
                    AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                    AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
                ],
            ])
        input.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 180, ty: 0)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 180,
            ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let pool = try XCTUnwrap(adaptor.pixelBufferPool)
        for (index, color) in colors.enumerated() {
            var pixel: CVPixelBuffer?
            XCTAssertEqual(CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixel), kCVReturnSuccess)
            let buffer = try XCTUnwrap(pixel)
            CVPixelBufferLockBaseAddress(buffer, [])
            let bytes = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer))
            let ctx = try XCTUnwrap(
                CGContext(
                    data: bytes, width: 320, height: 180, bitsPerComponent: 8,
                    bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                    space: SocialArtwork.colorSpace, bitmapInfo: SocialArtwork.bitmapInfo))
            ctx.setFillColor(
                red: CGFloat(color[0]) / 255, green: CGFloat(color[1]) / 255, blue: CGFloat(color[2]) / 255, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: 320, height: 180))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            XCTAssertTrue(adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(index), timescale: 1)))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: 3, timescale: 1))
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
    }

    private func writeSilentAAC(_ url: URL) throws {
        let file = try AVAudioFile(
            forWriting: url,
            settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1,
            ])
        let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 48000))
        pcm.frameLength = pcm.frameCapacity
        try XCTUnwrap(pcm.floatChannelData)[0].update(repeating: 0, count: Int(pcm.frameLength))
        for _ in 0..<18 { try file.write(from: pcm) }
    }

    // Inspect a low-resolution copy so the test is independent of the artist's exact placement.
    private func coloredBounds(_ image: CGImage, rgb: [Int]) throws -> CGRect {
        let context = try XCTUnwrap(
            CGContext(
                data: nil, width: 192, height: 108, bitsPerComponent: 8, bytesPerRow: 192 * 4,
                space: SocialArtwork.colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 192, height: 108))
        let values = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        var bounds = CGRect.null
        for i in 0..<192 * 108 where (0..<3).allSatisfy({ abs(Int(values[i * 4 + $0]) - rgb[$0]) < 35 }) {
            bounds = bounds.union(CGRect(x: i % 192, y: i / 192, width: 1, height: 1))
        }
        return bounds
    }
}
