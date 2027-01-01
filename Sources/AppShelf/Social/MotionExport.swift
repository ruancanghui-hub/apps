import AVFoundation
import ImageIO
import UniformTypeIdentifiers

enum MotionExport {
    static func make(
        project: MotionProject, parent: URL, music: Bool, progress: @escaping @MainActor @Sendable (String) -> Void
    )
        async throws -> URL
    {
        try Task.checkCancellation()
        guard parent.isFileURL, project.cuts.count == 4 else { throw PromoFailure("请检查导出位置与分镜。") }
        let task = Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let key = UUID().uuidString
            let staging = parent.appending(path: ".motion-\(key)", directoryHint: .isDirectory)
            let name = safeName(project.brand) + "-交互短片"
            let target = parent.appending(
                path: fm.fileExists(atPath: parent.appending(path: name).path) ? "\(name)-\(key.prefix(6))" : name,
                directoryHint: .isDirectory)
            try fm.createDirectory(at: staging, withIntermediateDirectories: false)
            defer { try? fm.removeItem(at: staging) }
            let stories = project.cuts
            for (i, story) in stories.enumerated() {
                try Task.checkCancellation()
                await progress("正在制作 \(story.name) 动作短片  \(i+1) / \(stories.count)")
                let folder = staging.appending(path: story.name)
                if let sequence = project.paper {
                    try await sequence.render(sequence.cuts[i], into: folder, music: music)
                } else {
                    try await render(story, project: project, into: folder, music: music)
                }
            }
            try Task.checkCancellation()
            await progress("正在合成四片同屏预览")
            try await compare(stories, in: staging)
            try preview(stories, in: staging)
            try Task.checkCancellation()
            try fm.moveItem(at: staging, to: target)
            return target
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    static func safeName(_ input: String) -> String {
        let parts = input.components(separatedBy: CharacterSet(charactersIn: "/\\:.").union(.controlCharacters))
        let name = parts.filter { !$0.isEmpty }.joined(separator: "-").trimmed
        let prefix = String(name.unicodeScalars.prefix(40))
        return prefix.isEmpty ? "App" : prefix
    }

    private static func render(_ story: MotionCut, project: MotionProject, into folder: URL, music: Bool) async throws {
        let film = try MotionFilm(project: project, cut: story)
        try await MotionWriter.write(film, story: story, into: folder) { sound in
            try MotionFoley.write(cut: story, music: music, destination: sound)
        }
    }

    static func preview(_ directions: [MotionCut], in folder: URL) throws {
        let template = try String(
            contentsOf: CampaignResources.folder.appending(path: "MotionPreview.html"), encoding: .utf8)
        let data = String(decoding: try JSONEncoder().encode(directions), as: UTF8.self)
            .replacingOccurrences(of: "<", with: "\\u003c")
        try template.replacingOccurrences(of: "__MOTION_DATA__", with: data)
            .write(to: folder.appending(path: "index.html"), atomically: true, encoding: .utf8)
    }

    private static func compare(_ cuts: [MotionCut], in folder: URL) async throws {
        let mix = AVMutableComposition()
        let instruction = AVMutableVideoCompositionInstruction()
        let range = CMTimeRange(start: .zero, duration: CMTime(value: 18, timescale: 1))
        instruction.timeRange = range
        instruction.backgroundColor = CGColor(gray: 0.043, alpha: 1)
        var layers = [AVMutableVideoCompositionLayerInstruction]()
        let error = PromoFailure("四片同屏合成失败，请检查可用空间。")
        for (i, cut) in cuts.enumerated() {
            let asset = AVURLAsset(url: folder.appending(path: cut.name + "/clip.mp4"))
            guard let orig = try await asset.loadTracks(withMediaType: .video).first,
                let video = mix.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { throw error }
            try video.insertTimeRange(range, of: orig, at: .zero)
            let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: video)
            let scale: CGFloat = 468.0 / 1080
            layer.setTransform(
                CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: CGFloat(6 + i * 480), ty: 8), at: .zero)
            layers.append(layer)
            // Keep one mix. Four overlapping action soundtracks obscure all four gestures.
            if i == 0 {
                guard let track = try await asset.loadTracks(withMediaType: .audio).first,
                    let audio = mix.addMutableTrack(
                        withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
                else { throw error }
                let audioTime = try await track.load(.timeRange)
                try audio.insertTimeRange(
                    CMTimeRange(start: audioTime.start, duration: min(audioTime.duration, range.duration)), of: track,
                    at: .zero)
            }
        }
        instruction.layerInstructions = layers
        let vc = AVMutableVideoComposition()
        vc.instructions = [instruction]
        vc.renderSize = CGSize(width: 1920, height: 848)
        vc.frameDuration = CMTime(value: 1, timescale: 24)
        vc.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        vc.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        vc.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        guard let exporter = AVAssetExportSession(asset: mix, presetName: AVAssetExportPresetHighestQuality) else {
            throw error
        }
        exporter.videoComposition = vc
        exporter.outputFileType = .mp4
        exporter.outputURL = folder.appending(path: "同屏.mp4")
        exporter.shouldOptimizeForNetworkUse = true
        try Task.checkCancellation()
        await exporter.export()
        try Task.checkCancellation()
        guard exporter.status == .completed else { throw exporter.error ?? error }
    }
}
