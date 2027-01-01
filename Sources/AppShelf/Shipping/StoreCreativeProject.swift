import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Independent of the immutable release package. A customized brief or an imported
/// production folder is authoritative. Preparing again only fills vacant slots.
struct StoreCreativeProject: Sendable {
    struct Brief: Codable, Sendable {
        struct Locale: Codable, Sendable {
            var code: String
            var name: String
            var titles: [String]
            var details: [String]
            var phone: [String]
            var pad: [String]
            var captions: [String]
            var search: String
        }

        var product: String
        var theme = "product"
        var art = [String]()
        var locales = [String: Locale]()
    }

    struct Status: Sendable {
        var problems = [String]()
        var notes = [String]()
        var screens = 0
        var movies = 0
        var summary: String {
            let status = problems.isEmpty ? "工程已准备" : "素材待补"
            return (["\(status)，\(screens) 张截图、\(movies) 段录屏。"] + problems + notes).joined(separator: " ")
        }
    }

    let base: URL
    var root: URL { base.appending(path: "Creative") }
    var production: URL { root.appending(path: "production") }
    var exports: URL { root.appending(path: "exports") }
    var brief: URL { production.appending(path: "brief.json") }
    private var fm: FileManager { .default }

    private static let languages = [("zh-Hans", "zh", "中文"), ("en", "en", "英文")]
    static let devices = [("phone", "iPhone"), ("pad", "iPad")]

    private struct Shot {
        let url: URL
        let caption: String
    }

    private static func screenshots(_ input: StoreMedia.Input, notes: inout [String]) -> [String: [Shot]] {
        var shots = [String: [Shot]]()
        var used = Set<String>()
        for (i, path) in input.screenshots.enumerated() {
            let file = URL(fileURLWithPath: path)
            guard path.hasPrefix("/"), used.insert(file.standardizedFileURL.path).inserted,
                let size = try? StoreMedia.dimensions(file), let device = StoreMedia.Device(size), !device.landscape
            else {
                notes.append("已跳过无效、重复或横屏截图「\(file.lastPathComponent)」。")
                continue
            }
            let caption = input.captions.indices.contains(i) ? input.captions[i].trimmed : ""
            shots[device.pad ? "pad" : "phone", default: []].append(Shot(url: file, caption: caption))
        }
        return shots
    }

    private static func locale(_ code: String, _ copy: StoreListing.Copy, _ draft: ShippingDraft,
                               _ shots: [String: [Shot]]) -> Brief.Locale {
        let name = copy.name.trimmed
        // Captions and copy always come from the same localization. When no feature
        // has been described, use the name instead of inventing product claims.
        let phrases = [copy.subtitle, copy.promotionalText, copy.description].flatMap {
            $0.components(separatedBy: CharacterSet(charactersIn: "\n。！？!?")).map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "•")))
            }
        }.filter { !$0.isEmpty && $0.count <= (code == "zh" ? 26 : 60) }
        var titles = [String]()
        var details = [String]()
        for index in 0..<4 {
            let caption = devices.compactMap { key, _ -> String? in
                guard (key == "pad" ? draft.pad : draft.phone), let list = shots[key],
                      list.indices.contains(index), !list[index].caption.isEmpty else { return nil }
                return list[index].caption
            }.first
            let phrase = phrases.indices.contains(index) ? phrases[index] : ""
            let title = caption ?? (phrase.isEmpty ? name : phrase)
            titles.append(title)
            details.append(title == phrase ? "" : phrase)
        }
        return Brief.Locale(
            code: code, name: name, titles: titles, details: details,
            phone: draft.phone ? slots("phone", code) : [], pad: draft.pad ? slots("pad", code) : [],
            captions: titles, search: copy.subtitle.trimmed.isEmpty ? name : copy.subtitle.trimmed)
    }

    private static func slots(_ family: String, _ code: String) -> [String] {
        (1...4).map { "screens/\(family)-\(code)-\($0).png" }
    }

    func prepare(_ draft: ShippingDraft) async throws -> Status {
        let product = draft.listing.bundleID.trimmed
        guard !product.isEmpty else { throw PromoFailure("请先填写此应用的 Bundle ID。") }
        try createDirectories()
        let existing = fm.fileExists(atPath: brief.path)
        var plan = try existing ? readBrief(product) : Brief(product: product)
        var status = Status()
        if !existing {
            guard draft.phone || draft.pad else { throw PromoFailure("请至少选择一种目标设备。") }
            guard !draft.listing.zh.name.trimmed.isEmpty, !draft.listing.en.name.trimmed.isEmpty else {
                throw PromoFailure("请先在商店资料填写中英文应用名称。")
            }
        }
        for (key, code, language) in Self.languages {
            let input = code == "zh" ? draft.chinese : draft.english
            let copy = code == "zh" ? draft.listing.zh : draft.listing.en
            let shots = Self.screenshots(input, notes: &status.notes)
            if !existing { plan.locales[key] = Self.locale(code, copy, draft, shots) }
            guard let locale = plan.locales[key] else { throw PromoFailure("brief.json 缺少\(language)资料。") }
            for recording in input.recordings {
                do { try await importMovie(recording, locale: locale) }
                catch { status.notes.append("\(language)录屏未导入。\(error.localizedDescription)") }
            }
            for (family, label) in Self.devices {
                try Task.checkCancellation()
                let files = family == "phone" ? locale.phone : locale.pad
                if files.isEmpty { continue }
                let defaults = Self.slots(family, code)
                let targets = try files.map(checkedFile)
                var vacant = [Int]()
                for (index, target) in targets.enumerated() where defaults[index] == files[index] && !fm.fileExists(atPath: target.path) {
                    if let list = shots[family], list.indices.contains(index) {
                        try Self.writePNG(list[index].url, to: target)
                    } else {
                        vacant.append(index)
                    }
                }
                let movies = try recordings(family: family, code: code)
                if movies.isEmpty {
                    status.notes.append("\(language) \(label) 缺少录屏 \(family)-\(code).mov。")
                } else if movies.count > 1 {
                    status.problems.append("\(language) \(label) 有多份同名录屏，请只保留一种格式。")
                } else {
                    do {
                        let device = try await Self.movieDevice(movies[0])
                        guard device == family else { throw PromoFailure("录屏的设备比例不符。") }
                        status.movies += 1
                        if !vacant.isEmpty {
                            // The standalone editor can receive footage directly in production,
                            // without ever passing through one-click draft supplementation.
                            let source = targets.filter { (try? StoreMedia.dimensions($0)) != nil }
                            _ = try await extractFrames(movies[0], indices: vacant, existing: source) { targets[$0] }
                        }
                    } catch is CancellationError { throw CancellationError() }
                    catch { status.problems.append("\(language) \(label) \(error.localizedDescription)") }
                }
                var missing = [String]()
                for (index, target) in targets.enumerated() {
                    guard let size = try? StoreMedia.dimensions(target), let device = StoreMedia.Device(size),
                          !device.landscape, device.label == label else {
                        missing.append("\(index + 1)")
                        continue
                    }
                    status.screens += 1
                }
                if !missing.isEmpty {
                    status.problems.append("\(language) \(label) 第 \(missing.joined(separator: "、")) 张缺失或尺寸不符，请补竖屏原图。")
                }
            }
        }
        if !existing {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try encoder.encode(plan).write(to: brief, options: .withoutOverwriting)
        }
        if status.movies == 0 { status.notes.append("无录屏时跳过 App 预览视频。") }
        return status
    }

    /// Extract four native frames when only a real screen recording is available.
    /// Never modify a hand-authored production folder or duplicate a still as a video.
    func supplement(_ draft: ShippingDraft) async throws -> ShippingDraft {
        var result = draft
        for key in [\ShippingDraft.chinese, \.english] {
            var input = result[keyPath: key]
            for source in input.recordings {
                let url = URL(fileURLWithPath: source)
                guard source.hasPrefix("/"), let family = try? await Self.movieDevice(url),
                      family == "pad" ? draft.pad : draft.phone else { continue }
                let prior = input.screenshots.filter {
                    guard let size = try? StoreMedia.dimensions(URL(fileURLWithPath: $0)), let device = StoreMedia.Device(size)
                    else { return false }
                    return !device.landscape && device.pad == (family == "pad")
                }
                guard prior.count < 4 else { continue }
                let existing = prior.map { URL(fileURLWithPath: $0) }
                let frames = try await extractFrames(url, indices: Array(prior.count..<4), existing: existing) { _ in
                    base.appending(path: UUID().uuidString + ".png")
                }
                input.screenshots += frames.map(\.path)
            }
            result[keyPath: key] = input
        }
        return result
    }

    /// Preserve the original slot's timestamp when repairing a previously prepared project.
    private func extractFrames(_ url: URL, indices: [Int], existing: [URL],
                               destination: (Int) -> URL) async throws -> [URL] {
        let asset = AVURLAsset(url: url, options: [AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue])
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 10)
        generator.requestedTimeToleranceAfter = generator.requestedTimeToleranceBefore
        let duration = min(18, try await asset.load(.duration).seconds)
        var seen = Set(try existing.map(ShippingManifest.digest))
        var frames = [URL]()
        for number in indices {
            try Task.checkCancellation()
            let moment = CMTime(seconds: (Double(number) + 0.5) * duration / 4, preferredTimescale: 600)
            let image = try await generator.image(at: moment).image
            let file = base.appending(path: ".frame-" + UUID().uuidString + ".png")
            defer { try? fm.removeItem(at: file) }
            guard let sink = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)
            else { throw PromoFailure("无法创建录屏截帧。") }
            CGImageDestinationAddImage(sink, image, nil)
            guard CGImageDestinationFinalize(sink) else { throw PromoFailure("录屏截帧写入失败。") }
            guard seen.insert(try ShippingManifest.digest(file)).inserted else { continue }
            try Task.checkCancellation()
            let target = destination(number)
            try fm.moveItem(at: file, to: target)
            frames.append(target)
        }
        return frames
    }

    private static func writePNG(_ file: URL, to target: URL) throws {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 8192,
              ] as CFDictionary) else { throw PromoFailure("无法解码截图 \(file.lastPathComponent)。") }
        let bytes = NSMutableData()
        guard let sink = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil)
        else { throw PromoFailure("无法创建 PNG。") }
        CGImageDestinationAddImage(sink, image, nil)
        guard CGImageDestinationFinalize(sink) else { throw PromoFailure("无法转换截图 \(file.lastPathComponent)。") }
        try (bytes as Data).write(to: target, options: .withoutOverwriting)
    }

    private func recordings(family: String, code: String) throws -> [URL] {
        try StoreMedia.movieExtensions.map { try checkedFile("footage/\(family)-\(code).\($0)") }
            .filter { fm.fileExists(atPath: $0.path) }
    }

    private func importMovie(_ path: String, locale: Brief.Locale) async throws {
        guard path.hasPrefix("/") else { throw PromoFailure("请选择本地录屏。") }
        let url = URL(fileURLWithPath: path)
        let family = try await Self.movieDevice(url)
        guard !(family == "phone" ? locale.phone : locale.pad).isEmpty else {
            throw PromoFailure("录屏与工程的目标设备不同。")
        }
        if try recordings(family: family, code: locale.code).isEmpty {
            let target = try checkedFile("footage/\(family)-\(locale.code).\(url.pathExtension.lowercased())")
            try fm.copyItem(at: url, to: target)
        }
    }

    static func movieDevice(_ url: URL) async throws -> String {
        try StoreMedia.verifyFile(url, extensions: StoreMedia.movieExtensions, limit: 2_000_000_000)
        let asset = AVURLAsset(url: url, options: [AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue])
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard tracks.count == 1, let track = tracks.first else { throw PromoFailure("请提供单个视频轨道的录屏。") }
        let (range, size, transform) = try await track.load(.timeRange, .naturalSize, .preferredTransform)
        let rect = CGRect(origin: .zero, size: size).applying(transform)
        guard range.duration.seconds >= 15, let device = StoreMedia.Device(rect.size), !device.landscape else {
            throw PromoFailure("请提供至少 15 秒的 iPhone 或 iPad 竖屏录屏。")
        }
        return device.pad ? "pad" : "phone"
    }
}
