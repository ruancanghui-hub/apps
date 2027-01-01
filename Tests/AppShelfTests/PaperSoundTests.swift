import AVFoundation
import XCTest

@testable import AppShelf

final class PaperSoundTests: XCTestCase {
    private func takes(in folder: URL) -> [PaperSound.Cue: URL] {
        Dictionary(
            uniqueKeysWithValues: PaperSound.Cue.allCases.map { ($0, folder.appending(path: $0.rawValue + ".wav")) })
    }

    private func fixtures() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        // Short broadband test impulses keep the suite independent of any external app's assets.
        for name in ["press", "burn", "impact", "rustle", "land"] {
            let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
            let file = try AVAudioFile(forWriting: folder.appending(path: name + ".wav"), settings: format.settings)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_410))
            buffer.frameLength = buffer.frameCapacity
            let samples = try XCTUnwrap(buffer.floatChannelData)[0]
            samples.update(repeating: 0, count: Int(buffer.frameLength))
            for i in 120..<420 { samples[i] = (i < 270 ? 0.75 : -0.75) }
            try file.write(from: buffer)
        }
        return folder
    }

    func testAACMatchesCueTimesWithDistinctStereoPositionAndHeadroom() async throws {
        let folder = try fixtures()
        for seed in [1, 2] {
            let file = folder.appending(path: "\(seed).m4a")
            try PaperSound.write(
                takes: takes(in: folder), bed: nil, destination: file, seed: seed, press: 0.4, burn: 1,
                release: 1.6, landing: 2.3, shakes: [3.6], duration: 5)
            let duration = try await AVURLAsset(url: file).load(.duration)
            XCTAssertEqual(duration.seconds, 5, accuracy: 0.001)
            let decoded = try AVAudioFile(forReading: file)
            XCTAssertEqual(decoded.fileFormat.streamDescription.pointee.mFormatID, kAudioFormatMPEG4AAC)
            XCTAssertEqual(decoded.fileFormat.channelCount, 2)
            XCTAssertEqual(decoded.fileFormat.sampleRate, 48_000)
            let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: decoded.processingFormat, frameCapacity: 240_000))
            try decoded.read(into: pcm)
            XCTAssertEqual(pcm.frameLength, 240_000)
            let channels = try XCTUnwrap(pcm.floatChannelData)
            func peak(_ start: Double, _ end: Double, channel: Int = 0) -> Float {
                var level: Float = 0
                for i in Int(start * 48_000)..<Int(end * 48_000) {
                    level = max(level, abs(channels[channel][i]))
                }
                return level
            }
            for channel in 0...1 { XCTAssertLessThan(peak(0, 5, channel: channel), 1) }
            XCTAssertLessThan(peak(0, 0.36), 0.001)
            for cue in [0.4, 1.0, 1.6, 2.3, 2.88, 3.6, 3.94] {
                XCTAssertGreaterThan(peak(cue, cue + 0.025), 0.035, "No contact near \(cue)")
            }
            XCTAssertLessThan(peak(2.45, 2.83), 0.001)
            XCTAssertGreaterThan(peak(3.6, 3.7), peak(4.29, 4.42))
            XCTAssertLessThan(peak(4.6, 5), 0.001)
            XCTAssertEqual(peak(0.4, 0.42) > peak(0.4, 0.42, channel: 1), seed == 1)
        }
    }

    func testExistingDestinationSurvivesAndTemporaryFileIsRemoved() throws {
        let folder = try fixtures()
        let url = folder.appending(path: "existing.m4a")
        let marker = Data("existing".utf8)
        try marker.write(to: url)
        XCTAssertThrowsError(
            try PaperSound.write(
                takes: takes(in: folder), bed: nil, destination: url, seed: 4, press: 0.1, burn: 0.2,
                release: 0.3, landing: 0.4, shakes: [0.49], duration: 0.5))
        XCTAssertEqual(try Data(contentsOf: url), marker)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 6)
    }
}
