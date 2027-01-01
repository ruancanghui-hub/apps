import AVFoundation

/// Short non-musical transients, synced to each animated control. The optional
/// music bed comes exclusively from the studio's existing local resources.
enum MotionFoley {
    static func write(cut: MotionCut, music: Bool, destination: URL) throws {
        let mix = try PaperSound.Mix(duration: cut.duration)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1) else {
            throw CocoaError(.fileWriteUnknown)
        }
        enum Sound { case click, drop, brush, paper }
        func effect(_ shape: Sound, _ length: Double) throws -> AVAudioPCMBuffer {
            let count = Int(48000 * length)
            guard let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
                let out = b.floatChannelData?[0]
            else { throw CocoaError(.fileWriteUnknown) }
            b.frameLength = b.frameCapacity
            var noise: UInt32 = 885331
            var low = 0.0
            var bass = 0.0
            for i in 0..<count {
                let t = Double(i) / 48000
                noise = noise &* 1_664_525 &+ 1_013_904_223
                let raw = Double(noise) / 2_147_483_648 - 1
                low += 0.24 * (raw - low)
                bass += 0.035 * (low - bass)
                let env = sin(.pi * t / length)
                let v: Double
                switch shape {
                case .click: v = (low * 0.76 + 0.54 * sin(4012 * t - 19120 * t * t)) * exp(-110 * t)
                case .drop:
                    let phase = 2 * Double.pi * (430 * t + 1078 * t * t)
                    v = (sin(phase) + 0.25 * sin(2.09 * phase) + low * 0.49) * exp(-22 * t) * min(1, 500 * t)
                case .brush: v = (bass * 1.55 + low * 0.12) * env * env
                case .paper: v = (low - bass) * env * env * (0.32 + 0.25 * cos(t * 234))
                }
                out[i] = Float(v)
            }
            return b
        }
        let click = try effect(.click, 0.08)
        let drop = try effect(.drop, 0.32)
        let brush = try effect(.brush, 0.75)
        let paper = try effect(.paper, 0.48)
        for (i, shot) in cut.chapters.enumerated() {
            try Task.checkCancellation()
            let start = shot.time
            let span = (i == 3 ? cut.duration : cut.chapters[i + 1].time) - start
            let side = i % 2 == 0 ? -0.32 : 0.32
            if i > 0 { mix.play(brush, start - 0.19, 0.42, 1.45, side) }
            switch shot.effect {
            case .adjust, .typing, .dial, .sound:
                for tick in 0...10 {
                    let x = Double(tick) / 10
                    let moment = 0.15 + 0.57 * acos(1 - 2 * x) / Double.pi
                    mix.play(
                        click, start + moment * span, 0.24, tick.isMultiple(of: 5) ? 0.94 : 1.41, side * (1 - 2 * x))
                }
            case .fill:
                mix.play(brush, start + 0.16 * span, 0.52, 0.48, side)
                for (j, x) in [0.19, 0.34, 0.42, 0.57, 0.69, 0.77].enumerated() {
                    mix.play(
                        drop, start + x * span, j == 5 ? 0.38 : 0.15, 0.53 + Double(j) * 0.108,
                        j % 2 == 0 ? side : -side)
                }
            case .choose, .touch, .tick:
                mix.play(click, start + 0.49 * span, 0.54, 0.75, side)
                if shot.subject == "water" { mix.play(drop, start + 0.505 * span, 0.4, 0.89, -side) }
            case .reveal, .arrange, .swipe, .develop:
                mix.play(paper, start + 0.12 * span, 0.62, 0.87, side)
                mix.play(paper, start + 0.32 * span, 0.46, 1.14, -side)
                mix.play(click, start + 0.62 * span, 0.38, 0.67, side)
            default: mix.play(brush, start + 0.25 * span, 0.45, 0.76, side)
            }
        }
        if music {
            let styles: [CampaignStyle] = [.vivid, .calm, .festive, .night]
            let url = CampaignResources.music(for: styles[cut.style])
            try mix.music(PaperSound.read(url, seconds: cut.duration), target: 0.093)
        }
        try mix.finish(destination)
    }
}
