import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Standalone deliverables stay in creative/. Only the two standard screenshot sets
/// and the verified in-app previews are copied into the upload-facing media tree.
enum ShippingCreative {
    private struct Cache: Codable {
        let version: String
        let build: String
        let workspace: UUID
        let sources: [String: String]
        let folder: String
        let files: [String: String]
    }

    static func prepare(draft: ShippingDraft, base: URL, output: URL, iconPath: String = "") async throws -> [String] {
        let fm = FileManager.default
        let attachments = output.appending(path: "creative")
        try StoreCreativeProject.rejectLink(attachments)
        try ShippingCreativePrompts(draft: draft).write(to: attachments)
        guard draft.phone || draft.pad else { return ["请选择应用支持的设备。"] }

        let shared = StoreCreativeProject(base: base)
        let scratch = base.appending(path: ".render-\(UUID())")
        let manual = fm.fileExists(atPath: shared.brief.path)
        let transient = StoreCreativeProject(base: scratch)
        let project = manual ? shared : transient
        defer { try? fm.removeItem(at: scratch) }
        var issues = [String]()
        var input = draft
        do {
            try shared.createDirectories()
            try transient.createDirectories()
            if manual {
                let original = try shared.readBrief(draft.listing.bundleID)
                guard original.locales.values.allSatisfy({ !$0.phone.isEmpty == draft.phone && !$0.pad.isEmpty == draft.pad }) else {
                    throw PromoFailure("创意工程与当前勾选设备不一致。请核对 production/brief.json，或备份并移走 production 后重试。")
                }
            }
            input = try await transient.supplement(draft)
            let status = try await project.prepare(input)
            let plan = try project.readBrief(draft.listing.bundleID)
            if let zh = plan.locales["zh-Hans"], let en = plan.locales["en"],
               !Set(zh.phone + zh.pad).isDisjoint(with: en.phone + en.pad) {
                throw PromoFailure("中英文创意工程引用了相同的截图，请分别采集。")
            }
            if !status.problems.isEmpty {
                issues += status.problems
            } else {
                if status.movies < (draft.phone ? 2 : 0) + (draft.pad ? 2 : 0) {
                    issues += status.notes.filter { $0.contains("录屏") }
                }
                let files = try await rendered(project: project, input: input, shared: shared)
                try collect(files, draft: draft, output: output)
                return issues
            }
        } catch is CancellationError { throw CancellationError() }
        catch {
            let reason = error.localizedDescription
            issues.append(StoreListing.privateText(reason) ? "合成失败，请检查本应用 Creative/exports 下的导出日志。" : reason)
        }
        // A partially completed project should still deliver prompts, an actionable
        // missing-input list, and a draft of the captures already available.
        try Task.checkCancellation()
        if !fm.fileExists(atPath: output.appending(path: "media").path) {
            for (locale, selected, copy) in [("zh-Hans", input.chinese, draft.listing.zh), ("en-US", input.english, draft.listing.en)] {
                var partial = StoreMedia.Input()
                for (index, path) in selected.screenshots.enumerated() {
                    guard let size = try? StoreMedia.dimensions(URL(fileURLWithPath: path)),
                          let device = StoreMedia.Device(size), device.pad ? draft.pad : draft.phone else { continue }
                    partial.screenshots.append(path)
                    partial.captions.append(selected.captions.indices.contains(index) ? selected.captions[index] : "")
                }
                if !partial.screenshots.isEmpty {
                    let result = try await StoreMedia.prepare(input: partial, locale: locale, appName: copy.name, output: output)
                    issues += result.issues.filter { $0.contains("截图") }
                }
                issues += try await exportPreviews(selected, locale: locale, draft: draft, output: output)
            }
        }
        try writeBanners(draft, iconPath: iconPath, to: attachments)
        let names = [draft.phone ? "iPhone.mov" : nil, draft.pad ? "iPad.mov" : nil].compactMap { $0 }.joined(separator: "、")
        let message = "请为每种已选设备分别提供中英文真实竖屏录屏，每段至少 15 秒。可在工程的 fastlane/screenshots/zh-Hans 或 en-US 下放置 \(names) 及每台设备 4 张原图，也可在素材页直接选择。"
        issues.append(message)
        try Data((["# 待补素材", ""] + issues.map { "- " + $0 }).joined(separator: "\n").utf8)
            .write(to: attachments.appending(path: "待补素材.md"), options: .withoutOverwriting)
        return issues
    }

    // Icon-based artwork is useful even before any device is recorded. It must
    // never be counted as a device screenshot or written to the media directory.
    private static func writeBanners(_ draft: ShippingDraft, iconPath: String, to folder: URL) throws {
        guard iconPath.hasPrefix(draft.path + "/"),
              let files = try? ListingProject(Workspace(path: draft.path, identity: draft.identity)),
              let url = files.regularFile(String(iconPath.dropFirst(draft.path.count + 1)), maxBytes: 16 * 1024 * 1024),
              let size = try? StoreMedia.dimensions(url), size.width == size.height, size.width >= 128,
              let icon = SocialFiles.thumbnail(url, side: 1024) else { return }
        for (language, copy) in [("zh-Hans", draft.listing.zh), ("en", draft.listing.en)] {
            let title = copy.name.trimmed
            guard !title.isEmpty, StoreCopyAssistant.allowed(title),
                  language != "en" || !SocialLanguage.containsHan(title) else { continue }
            let subtitle = copy.subtitle.trimmed
            let useSubtitle = StoreCopyAssistant.allowed(subtitle) && (language != "en" || !SocialLanguage.containsHan(subtitle))
            let target = folder.appending(path: "\(language)/creative")
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            for slot in ["header", "search"] {
                try Task.checkCancellation()
                let file = target.appending(path: slot + ".png")
                guard !FileManager.default.fileExists(atPath: file.path) else { continue }
                try autoreleasepool {
                    let image = try CampaignArtwork.banner(icon: icon, title: title, subtitle: useSubtitle ? subtitle : "",
                                                           header: slot == "header")
                    let data = NSMutableData()
                    guard let sink = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
                    else { throw PromoFailure("无法创建宣传横图。") }
                    CGImageDestinationAddImage(sink, image, nil)
                    guard CGImageDestinationFinalize(sink) else { throw PromoFailure("宣传横图导出失败。") }
                    try (data as Data).write(to: file, options: .withoutOverwriting)
                }
            }
        }
    }

    /// Keep usable recordings even when a different language or device lacks its gallery.
    private static func exportPreviews(_ input: StoreMedia.Input, locale: String, draft: ShippingDraft,
                                       output: URL) async throws -> [String] {
        var issues = [String]()
        let language = locale == "zh-Hans" ? "中文" : "英文"
        let directory = output.appending(path: "media/\(locale)/previews")
        var clips = [String: [URL]]()
        for path in input.recordings {
            let file = URL(fileURLWithPath: path)
            do {
                let family = try await StoreCreativeProject.movieDevice(file)
                guard family == "pad" ? draft.pad : draft.phone else { continue }
                clips[family == "pad" ? "iPad" : "iPhone-Duo", default: []].append(file)
            } catch {
                try Task.checkCancellation()
                issues.append("\(language)录屏未导入。\(error.localizedDescription)")
            }
        }
        for (device, sources) in clips {
            guard sources.count == 1, let source = sources.first else {
                issues.append("\(language) \(device) 有多段录屏，请只选择一段。")
                continue
            }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let target = directory.appending(path: device + ".mp4")
            do {
                try await StoreMedia.renderPreview(source, into: target, trimLongRecording: true)
                try await StoreMedia.validatePreview(target)
            } catch {
                try? FileManager.default.removeItem(at: target)
                try Task.checkCancellation()
                issues.append("\(language) \(device) 预览未生成。\(error.localizedDescription)")
            }
        }
        return issues
    }

    private static func rendered(project: StoreCreativeProject, input: ShippingDraft, shared: StoreCreativeProject) async throws -> URL {
        let sources = try ShippingManifest.inventory(project.production)
        let file = shared.root.appending(path: "one-click-v1.json")
        try StoreCreativeProject.rejectLink(file)
        if let data = try? Data(contentsOf: file), let prior = try? JSONDecoder().decode(Cache.self, from: data),
           prior.version == input.listing.version, prior.build == input.listing.build, prior.workspace == input.workspaceID,
           prior.sources == sources, prior.folder.range(of: #"^\d{8}-\d{6}-[A-Fa-f0-9]{6}$"#, options: .regularExpression) != nil {
            let hit = shared.exports.appending(component: prior.folder)
            try StoreCreativeProject.rejectLink(hit)
            if (try? ShippingManifest.inventory(hit)) == prior.files { return hit }
        }
        let result = try await project.export(input, destination: shared.exports)
        try Task.checkCancellation()
        guard try ShippingManifest.inventory(project.production) == sources else {
            throw PromoFailure("制作过程中素材有变动，请检查后重新生成。")
        }
        let entry = Cache(version: input.listing.version, build: input.listing.build, workspace: input.workspaceID,
                          sources: sources, folder: result.folder.lastPathComponent, files: try ShippingManifest.inventory(result.folder))
        try JSONEncoder().encode(entry).write(to: file, options: .atomic)
        return result.folder
    }

    /// Limit the package to renderer outputs. Never copy assets, source recordings,
    /// runtime logs or arbitrary neighboring files from a creative workspace.
    static func collect(_ source: URL, draft: ShippingDraft, output: URL) throws {
        let fm = FileManager.default
        func copy(_ relative: String, to target: String) throws {
            try Task.checkCancellation()
            var from = source
            for part in relative.split(separator: "/") {
                from = from.appending(component: String(part))
                try StoreCreativeProject.rejectLink(from)
            }
            guard (try? from.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                throw PromoFailure("创意导出不完整，缺少 \(relative)。请在素材页核对后重试。")
            }
            let file = output.appending(path: target)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: from, to: file)
        }

        try copy("specs-check.md", to: "creative/specs-check.md")
        try copy("storyboards.md", to: "creative/rendered-storyboards.md")
        for (lang, target) in [("zh-Hans", "zh-Hans"), ("en", "en-US")] {
            let families = (draft.phone ? ["iPhone", "iPhoneLarge", "iPhoneDuo", "DuoOuter", "DuoInner"] : []) + (draft.pad ? ["iPad"] : [])
            let dest = "media/\(target)"
            var number = 0
            for family in families {
                for index in 1...4 {
                    let shot = "\(lang)/screenshots/\(family)/0\(index).png"
                    try copy(shot, to: "creative/" + shot)
                    if family == "iPhone" || family == "iPad" {
                        let master = "\(lang)/8K/\(family)/0\(index).jpg"
                        try copy(master, to: "creative/" + master)
                    }
                    if family == "iPhoneLarge" || family == "iPad" {
                        let url = source.appending(path: shot)
                        try StoreMedia.validateScreenshot(url)
                        guard StoreMedia.isPadScreenshot(url) == (family == "iPad") else {
                            throw PromoFailure("成品截图与设备不匹配。")
                        }
                        number += 1
                        try copy(shot, to: "\(dest)/screenshots/0\(number).png")
                    }
                }
            }
            for (enabled, device) in [(draft.phone, "iPhone-Duo"), (draft.pad, "iPad")] where enabled {
                let video = "\(lang)/previews/\(device).mp4"
                guard fm.fileExists(atPath: source.appending(path: video).path) else { continue }
                try copy(video, to: "\(dest)/previews/\(device).mp4")
                try copy(video, to: "creative/" + video)
                let poster = "\(lang)/previews/\(device)-5s.png"
                try copy(poster, to: "creative/" + poster)
            }
            for slot in ["header", "search"] {
                for path in ["8K/\(slot).jpg", "creative/\(slot).png", "creative/\(slot).mp4", "level4-reference/\(slot).mp4"] {
                    try copy("\(lang)/\(path)", to: "creative/\(lang)/\(path)")
                }
            }
        }
    }
}
