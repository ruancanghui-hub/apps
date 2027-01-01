import AVFoundation

/// Offline Foley for the paper film. Each render owns its buffers and reads only local, supplied audio.
enum PaperSound {
    enum Cue: String, CaseIterable, Sendable { case press, burn, impact, rustle, land }

    private static let rate = 48_000.0

    static func write(
        takes: [Cue: URL], bed: URL?, destination: URL, seed: Int,
        press: Double, burn: Double, release: Double, landing: Double, shakes: [Double], duration: Double
    ) throws {
        try Task.checkCancellation()
        let times = [press, burn, release, landing] + shakes
        guard (0.1...60).contains(duration), times.allSatisfy({ (0...duration).contains($0) }),
            press <= burn, burn <= release, release <= landing,
            takes.values.allSatisfy(\.isFileURL), bed?.isFileURL != false, destination.isFileURL,
            destination.pathExtension == "m4a"
        else { throw CocoaError(.fileWriteInvalidFileName) }

        func take(_ cue: Cue) -> AVAudioPCMBuffer? {
            guard let url = takes[cue] else { return nil }
            return try? read(url, seconds: 4)
        }
        let paper = take(.press)
        let fire = take(.burn)
        let grit = take(.impact)
        let brush = take(.rustle)
        let glass = take(.land)
        let mix = try Mix(duration: duration)
        // Douyin is close and quick, Kuaishou more tactile, YouTube wider, Facebook softer.
        let variant = (1...4).contains(seed) ? seed - 1 : 0
        let pace = [1.06, 0.96, 1.0, 0.91][variant]
        let side = [-0.29, 0.22, -0.41, 0.18][variant]
        let room = [0.13, 0.17, 0.22, 0.16][variant]

        mix.play(paper, press, 2.15, pace, side)
        mix.play(brush, press + 0.026, 0.91, 0.68 * pace, side * 0.6)
        // A quieter, slower layer carries the ember between ignition and the breaking edge.
        mix.play(fire, burn, 1.23, pace, side, until: release + 0.11)
        var ember = burn + 0.29
        var turn = 0
        while ember < release {
            let depth = (ember - burn) / (release - burn)
            mix.play(
                fire, ember, 0.55, [0.62, 0.83, 0.56][turn % 3] * pace, side * (1 - 2 * depth),
                attack: 0.13, until: release + 0.1)
            ember += [0.62, 0.47, 0.74][turn % 3] / pace
            turn += 1
        }
        mix.play(brush, release, 2.2, 1.08 * pace, -side)
        mix.play(grit, release + 0.025, 1.4, 0.69, -side * 0.6)
        mix.play(brush, (release + landing) / 2, 0.97, 0.54 * pace, side)

        // Light rim contact, then a deeper strike with short, opposing wall reflections.
        mix.play(glass, landing, 0.83, 1.12, -side)
        let floor = landing + 0.58
        mix.play(glass, floor, 2.35, 0.96, side * 0.4)
        mix.play(grit, floor + 0.013, 1.75, 0.64 * pace, side)
        mix.play(glass, floor + 0.038, 2.3 * room, 0.72, -side)
        mix.play(glass, floor + 0.103, room, 0.68, side)
        mix.play(grit, floor + 0.156, 0.78, 0.91, -side)

        for (index, start) in shakes.enumerated() {
            try Task.checkCancellation()
            let direction = index.isMultiple(of: 2) ? side : -side
            mix.play(brush, start, 1.58, 0.74 * pace, direction)
            // Rolling particles travel in groups with diminishing bounce intervals and energy.
            for (i, offset) in [0.045, 0.189, 0.34, 0.473, 0.582, 0.664, 0.719, 0.758].enumerated() {
                let pan = (i / 2).isMultiple(of: 2) ? direction : -direction
                let gain = [1.8, 1.24, 1.71, 1.12, 0.82, 0.58, 0.43, 0.24][i]
                let speed = [1.07, 0.84, 0.69, 0.95, 1.14][(index + i + variant) % 5]
                mix.play(grit, start + offset, gain, speed, pan)
                if i.isMultiple(of: 2) {
                    mix.play(glass, start + offset + 0.009, gain * 0.48, 0.9 + speed * 0.12, pan)
                }
            }
        }
        if let bed {
            try mix.music(read(bed, seconds: duration), target: [0.096, 0.087, 0.10, 0.08][variant])
        }
        try mix.finish(destination)
    }

    static func read(_ url: URL, seconds: Double) throws -> AVAudioPCMBuffer {
        guard url.isFileURL, seconds > 0, seconds <= 120 else { throw CocoaError(.fileReadCorruptFile) }
        let input = try AVAudioFile(forReading: url)
        let format = input.processingFormat
        guard (8000...192000).contains(format.sampleRate) else { throw CocoaError(.fileReadCorruptFile) }
        let capacity = min(input.length, AVAudioFramePosition(ceil(format.sampleRate * seconds)))
        guard capacity > 1, (1...2).contains(format.channelCount),
            let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(capacity))
        else { throw CocoaError(.fileReadCorruptFile) }
        try input.read(into: pcm)
        guard pcm.frameLength > 1, pcm.floatChannelData != nil else { throw CocoaError(.fileReadCorruptFile) }
        return pcm
    }

    final class Mix {
        let pcm: AVAudioPCMBuffer
        let frames: Int
        var duck: [Float]

        init(duration: Double) throws {
            guard (0.1...120).contains(duration) else { throw CocoaError(.fileWriteUnknown) }
            frames = Int((duration * rate).rounded())
            guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
                let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
                let channels = output.floatChannelData
            else { throw CocoaError(.fileWriteUnknown) }
            pcm = output
            pcm.frameLength = pcm.frameCapacity
            for channel in 0...1 { channels[channel].update(repeating: 0, count: frames) }
            duck = Array(repeating: 1, count: frames)
        }

        func play(
            _ take: AVAudioPCMBuffer?, _ time: Double, _ gain: Double, _ speed: Double, _ pan: Double,
            attack: Double = 0.001, until: Double = .infinity
        ) {
            guard let take, take.frameLength > 1, (0...Double(frames) / rate).contains(time),
                (0.01...100).contains(speed), (-1...1).contains(pan), gain.isFinite,
                attack > 0, until > time, (8000...192000).contains(take.format.sampleRate)
            else { return }
            let start = Int((time * rate).rounded())
            let stride = take.format.sampleRate * speed / rate
            let length = min(Int(Double(take.frameLength - 1) / stride), frames - start)
            let count = Int(min(Double(length), (until - time) * rate))
            guard count > 0, let sample = take.floatChannelData?[0], let out = pcm.floatChannelData else { return }
            let left = Float(gain * sqrt(1 - pan))
            let right = Float(gain * sqrt(1 + pan))
            for i in 0..<count {
                let position = Double(i) * stride
                let j = Int(position)
                let value = sample[j] + (sample[j + 1] - sample[j]) * Float(position - Double(j))
                let fade = min(1, Double(i) / (attack * rate), Double(count - i) / (0.038 * rate))
                out[0][start + i] += value * Float(fade) * left
                out[1][start + i] += value * Float(fade) * right
            }
            // Overlapping contacts share one music reduction, avoiding a pumping bed.
            let hold = start + min(count, 14_400)
            for i in max(0, start - 2_880)..<min(frames, hold + 14_400) {
                let envelope = min(1, Float(i - start + 2_880) / 2_880, Float(hold + 14_400 - i) / 14_400)
                duck[i] = min(duck[i], 1 - Float(min(0.56, gain * 0.35)) * envelope)
            }
        }

        func music(_ input: AVAudioPCMBuffer, target: Double) throws {
            guard let samples = input.floatChannelData, input.format.sampleRate == rate, let out = pcm.floatChannelData
            else { throw CocoaError(.fileReadCorruptFile) }
            let n = min(frames, Int(input.frameLength))
            guard n > 0 else { throw CocoaError(.fileReadCorruptFile) }
            let right = samples[Int(input.format.channelCount) - 1]
            var power = 0.0
            for i in 0..<n {
                power += Double(samples[0][i] * samples[0][i] + right[i] * right[i])
            }
            let gain = Float(min(2, target / sqrt(power / Double(n * 2))))
            for i in 0..<n {
                let volume = gain * duck[i] * min(1, Float(n - i) / 24_000)
                out[0][i] += samples[0][i] * volume
                out[1][i] += right[i] * volume
            }
        }

        func finish(_ destination: URL) throws {
            guard let out = pcm.floatChannelData else { throw CocoaError(.fileWriteUnknown) }
            var peak: Float = 0
            for i in 0..<frames {
                peak = max(peak, abs(out[0][i]), abs(out[1][i]))
            }
            // Keep stereo balance and leave headroom for AAC reconstruction.
            let gain = min(1.45, 0.76 / max(peak, 0.0001))
            for i in 0..<frames {
                let fade = gain * min(1, Float(i) / 960, Float(frames - i) / 14_400)
                out[0][i] *= fade
                out[1][i] *= fade
            }
            try Task.checkCancellation()
            let temp = destination.deletingLastPathComponent().appending(path: ".\(UUID().uuidString).m4a")
            defer { try? FileManager.default.removeItem(at: temp) }
            try autoreleasepool {
                let writer = try AVAudioFile(
                    forWriting: temp,
                    settings: [
                        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate,
                        AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 256_000,
                    ])
                try writer.write(from: pcm)
            }
            try Task.checkCancellation()
            try FileManager.default.moveItem(at: temp, to: destination)
        }
    }
}
