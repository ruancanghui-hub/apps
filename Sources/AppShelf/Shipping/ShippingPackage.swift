import CryptoKit
import Foundation

struct ShippingDraft: Codable, Equatable, Sendable {
    var workspaceID: UUID
    var path: String
    var identity: String
    var listing: StoreListing
    var pages: StorePagesInput
    var chinese = StoreMedia.Input()
    var english = StoreMedia.Input()
    var phone = true
    var pad = false
    var facts = ""
    var generatedFacts: String?
    var submission: ShippingSubmission?

    mutating func refreshMedia() {
        let root = URL(fileURLWithPath: path, isDirectory: true)
        chinese.refresh(from: StoreMedia.discover(project: root, locale: "zh-Hans"))
        english.refresh(from: StoreMedia.discover(project: root, locale: "en-US"))
    }

    func matches(_ product: Product) -> Bool {
        guard let active = product.active else { return false }
        return product.iosCandidate && !product.archived && product.bundleID == listing.bundleID
            && active.id == workspaceID && active.path == path && active.identity == identity
    }

    static func scan(_ product: Product, products: [Product], resource: PromoResource?) throws -> Self {
        let listing = try StoreListing.discover(product: product, resource: resource)
        guard let ws = product.active, product.iosCandidate else { throw PromoFailure("请选择 iOS 应用。") }
        let root = URL(fileURLWithPath: ws.path, isDirectory: true)
        let input = StorePages.suggested(product: product, products: products, version: listing.version)
        var draft = Self(workspaceID: ws.id, path: ws.path, identity: ws.identity, listing: listing, pages: input)
        let files = try ListingProject(ws)
        ShippingAuthor.importPages(&draft, files: files)
        draft.importSubmission(from: files)
        draft.importAppleID(from: resource, product: product)
        draft.refreshFacts(from: files)
        try files.checkCurrent()
        draft.refreshMedia()
        for base in [root, root.appending(path: "ios")] {
            let projects = (try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)) ?? []
            for project in projects where project.pathExtension == "xcodeproj" {
                let file = project.appending(path: "project.pbxproj")
                guard file.resolvingSymlinksInPath().path.hasPrefix(root.resolvingSymlinksInPath().path + "/"),
                      let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
                let targets = text.components(separatedBy: "TARGETED_DEVICE_FAMILY = ").dropFirst().compactMap { $0.split(separator: ";").first }
                if targets.contains(where: { $0.contains("2") }) { draft.pad = true }
                if !targets.isEmpty && !targets.contains(where: { $0.contains("1") }) { draft.phone = false }
            }
        }
        return draft
    }
}

struct ShippingManifest: Codable, Equatable, Sendable {
    var schema = 1
    var packageID: UUID
    var bundleID: String
    var version: String
    var build: String
    var devices: [String]
    var locales = ["en-US", "zh-Hans"]
    var productIDs: [String]
    var pending: [String]
    var files: [String: String]

    static func digest(_ file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let part = try handle.read(upToCount: 1_048_576), !part.isEmpty { hash.update(data: part) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func inventory(_ directory: URL) throws -> [String: String] {
        var results = [String: String]()
        func walk(_ folder: URL, prefix: String) throws {
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]
            for path in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys)) {
                let props = try path.resourceValues(forKeys: keys)
                let name = prefix + path.lastPathComponent
                guard props.isSymbolicLink != true else { throw PromoFailure("资料目录含符号链接，请重新准备。") }
                if props.isDirectory == true {
                    try walk(path, prefix: name + "/")
                } else if props.isRegularFile == true {
                    if name != "manifest.json", path.lastPathComponent != ".DS_Store" {
                        results[name] = try digest(path)
                    }
                } else { throw PromoFailure("无法读取资料文件。") }
            }
        }
        try walk(directory, prefix: "")
        return results
    }
}

struct ShippingPackage: Codable, Equatable, Sendable {
    var folder: URL
    var pages: StorePagesPlan
    var manifest: ShippingManifest
    var mediaIssues: [String]
    var listingIssues: [String]
    var created = Date()
    var markdown: URL { folder.appending(path: ShippingMediaIndex.filename) }
    var overview: URL { folder.appending(path: "index.html") }
    var index: URL { folder.appending(path: "manifest.json") }
    var mediaSummary: String {
        let primary = manifest.files.keys.filter { $0.hasPrefix("media/") }
        let screenshots = primary.filter { $0.hasSuffix(".png") }.count
        let previews = primary.filter { $0.hasSuffix(".mp4") }.count
        let banners = manifest.files.keys.filter {
            $0.hasSuffix("/creative/header.png") || $0.hasSuffix("/creative/search.png")
        }.count
        return "\(screenshots) 张截图 · \(previews) 个预览 · \(banners) 张横图"
    }

    func validate() throws {
        let file = try JSONDecoder().decode(ShippingManifest.self, from: Data(contentsOf: index))
        guard file == manifest, try ShippingManifest.inventory(folder) == manifest.files else {
            throw PromoFailure("导出文件有改动。请保留修改稿，再重新生成上架包。")
        }
    }

    /// Only a deliberate launch from a card supplies these callbacks. Preview and
    /// window restoration are always local, even when a valid identity is present.
    struct Steps: Sendable {
        var publish: @MainActor @Sendable (StorePagesPlan) async throws -> StorePagesPlan
        var listing: @MainActor @Sendable ([String]) async throws -> Void
    }

    static func prepare(draft: ShippingDraft, product: Product, products: [Product], base: URL,
                        steps: Steps? = nil) async throws -> Self {
        guard draft.matches(product) else { throw PromoFailure("目标应用或工程发生变化，请重新载入。") }
        let id = UUID()
        let folder = base.appending(path: id.uuidString, directoryHint: .isDirectory)
        let fm = FileManager.default
        var complete = false
        try fm.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { if !complete { try? fm.removeItem(at: folder) } }
        let submission = draft.preparedSubmission
        try submission.validate()
        var listing = draft.listing
        var pages = try StorePages.prepare(product: product, products: products, version: listing.version,
                                           input: draft.pages, directory: folder, listing: listing)
        guard !listing.containsSensitiveContent else { throw PromoFailure("请移除商店资料中的凭据或私有路径。") }
        if let steps { pages = try await steps.publish(pages) }
        try Task.checkCancellation()
        for row in pages.agreements where !row.url.isEmpty {
            let language = ["英文", "英语", "english", "en", "en-us"].contains(row.language.lowercased()) ? \StoreListing.en : \StoreListing.zh
            switch row.kind {
            case "隐私政策": listing[keyPath: language].privacyURL = row.url
            case "用户协议": listing[keyPath: language].termsURL = row.url
            case "技术支持": listing[keyPath: language].supportURL = row.url
            default: break
            }
        }
        var issues: [String] = []
        if !draft.phone && !draft.pad { issues.append("请选择支持的设备。") }
        let zh = Set(draft.chinese.screenshots.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath() })
        if draft.english.screenshots.contains(where: { zh.contains(URL(fileURLWithPath: $0).resolvingSymlinksInPath()) })
            || !Set(draft.chinese.recordings).isDisjoint(with: draft.english.recordings) {
            issues.append("中英文使用了相同的源文件，请分别录制并核对语言。")
        }
        do {
            issues += try await ShippingCreative.prepare(draft: draft, base: base.deletingLastPathComponent(),
                                                         output: folder, iconPath: product.iconPath)
        } catch {
            try Task.checkCancellation()
            issues.append("媒体未完成。" + error.localizedDescription)
        }
        try Task.checkCancellation()
        try await steps?.listing(issues)
        let temp = folder.appending(path: ".listing")
        try listing.export(to: temp, submission: submission, verifiedLinks: pages.verified)
        for file in try fm.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil) {
            try fm.moveItem(at: file, to: folder.appending(path: file.lastPathComponent))
        }
        try fm.removeItem(at: temp)
        let listingIssues = listing.issues() + submission.issues(for: listing)
        let attachments = folder.appending(path: "creative")
        if !fm.fileExists(atPath: attachments.appending(path: "prompts-zh-Hans.md").path) {
            try ShippingCreativePrompts(draft: draft).write(to: attachments)
        }
        let pending = pages.issues + issues + listingIssues
        let devices = (draft.phone ? ["iPhone"] : []) + (draft.pad ? ["iPad"] : [])
        let details = pending.isEmpty ? "本地资料已生成。请在应用架核验公开协议页、发行签名和测试结果。" : pending.map { "- [ ] " + $0 }.joined(separator: "\n")
        let report = """
        # \(product.name) · \(listing.version) (\(listing.build))

        \(details)

        ## 上传前复核

        - [ ] 已逐页核验 Pages 的隐私政策、用户协议、技术支持以及联系渠道。
        - [ ] 已核对商品、定价、区域、隐私问卷、年龄分级和内容权利。
        - [ ] 已复核运行测试、内购沙盒和发行签名，构建与本包一致。

        本次只准备资料，未上传或送审。审核截图在 iap 目录，不用于宣传。
        """
        try Data(report.utf8).write(to: folder.appending(path: "准备检查.md"))
        try ShippingOverview.write(in: folder, pages: pages, pending: pending)
        var files = try ShippingManifest.inventory(folder)
        try await ShippingMediaIndex.append(in: folder, files: Set(files.keys), devices: devices)
        let guide = folder.appending(path: ShippingMediaIndex.filename)
        let shortName = "上架资料.md"
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: guide.path)
        try fm.copyItem(at: guide, to: folder.appending(path: shortName))
        let digest = try ShippingManifest.digest(guide)
        files[ShippingMediaIndex.filename] = digest
        files[shortName] = digest
        let manifest = ShippingManifest(packageID: id, bundleID: listing.bundleID, version: listing.version, build: listing.build,
                                        devices: devices, productIDs: listing.products.map(\.productID), pending: pending,
                                        files: files)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(manifest).write(to: folder.appending(path: "manifest.json"), options: .atomic)
        complete = true
        return Self(folder: folder, pages: pages, manifest: manifest, mediaIssues: issues, listingIssues: listingIssues)
    }
}
