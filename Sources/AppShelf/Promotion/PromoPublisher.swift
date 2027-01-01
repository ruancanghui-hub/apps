import Foundation
import ImageIO

struct PromoPointer: Codable, Equatable, Sendable {
    var schema = 1
    var version: String
    var blockedItems: [String] = []
    var blockedSources: [String] = []

    fileprivate func validate() throws {
        try PromoPublisher.checkVersion(version)
        let keys = blockedItems + blockedSources
        guard schema == 1,
            keys.allSatisfy({
                $0.range(of: #"^[a-z0-9-]{1,64}/(ios|android)-main\z"#, options: .regularExpression) != nil
            })
        else { throw PromoPublishError("站点指针格式或暂停列表不兼容。") }
    }
}

struct PromoReceipt: Sendable {
    let pointer: PromoPointer
    let verified: Bool
    let detail: String
}

struct PromoPublisher: Sendable {
    private let store: any PromoTransport
    private let site: PromoFolder
    private let icons: PromoFolder
    private let entry = "current.json"
    private let shell = ["app.js", "style.css", "index.html"]

    init(root: URL, token: String = "", site: URL, icons: URL) throws {
        if root.isFileURL {
            self.init(store: PromoFolder(root: root), site: site, icons: icons)
        } else {
            self.init(store: try PromoHTTPS(root: root, token: token), site: site, icons: icons)
        }
    }

    init(store: any PromoTransport, site: URL, icons: URL) {
        self.store = store
        self.site = PromoFolder(root: site)
        self.icons = PromoFolder(root: icons)
    }

    func current() async throws -> PromoPointer? {
        try await baseline().pointer
    }

    func catalog(version: String) async throws -> PromoCatalog {
        try Self.checkVersion(version)
        let bytes = try await required("releases/\(version)/catalog.json")
        let catalog = try Self.decode(PromoCatalog.self, bytes)
        guard catalog.version == version else { throw PromoPublishError("清单与发布版本不一致。") }
        try checkCatalog(catalog)
        return catalog
    }

    /// Restore only missing public assets. Existing thumbnails are never overwritten.
    func downloadIcons(_ catalog: PromoCatalog) async throws {
        try checkCatalog(catalog)
        for path in Set(catalog.items.values.map(\.icon)) {
            try Task.checkCancellation()
            let name = try Self.iconName(path)
            if let cached = try icons.load(name) {
                _ = try Self.cleanPNG(cached.data)
                continue
            }
            let data = try await required("releases/\(catalog.version)/\(path)")
            try await icons.write(Self.cleanPNG(data), to: name, replacing: nil)
        }
    }

    /// A rollback republishes a reviewed, historical catalog. Neither operation clears emergency stops.
    func publish(_ catalog: PromoCatalog, expected: PromoPointer?) async throws -> PromoReceipt {
        try checkCatalog(catalog)
        try (store as? PromoFolder)?.checkRoot()
        let before = try await baseline()
        guard before.pointer == expected else { throw PromoPublishError.conflict }
        if store is PromoHTTPS, let object = before.object, !PromoHTTPS.strong(object.etag ?? "") {
            throw PromoPublishError.missingTag
        }
        var pointer = expected ?? PromoPointer(version: catalog.version)
        pointer.version = catalog.version
        let prefix = "releases/\(catalog.version)/"
        let assets = try localIcons(catalog)
        let page = try shellFiles()

        // Never replace another site's shell or prior release. An interrupted operation
        // can reuse byte-identical objects without invalidating existing clients.
        var missing: [(path: String, bytes: Data)] = []
        for file in page {
            guard let existing = try await store.read(file.path) else {
                missing.append(file)
                continue
            }
            guard existing.data == file.bytes else {
                throw PromoPublishError("现有站点的 \(file.path) 内容不同，请使用独立站点或复核 H5 版本。")
            }
        }
        for file in missing { try await create(file.path, file.bytes) }
        try await checkIndex(page)
        try await forAssets(Array(assets.keys)) { path in
            if let bytes = assets[path] { try await stage(prefix + path, bytes) }
        }
        try await stage(prefix + "catalog.json", Self.encode(catalog))
        return try await activate(pointer, replacing: before.object)
    }

    /// Stop switches must also work when a previous catalog or the local draft is broken.
    func updateBlocks(items: [String], sources: [String], expected: PromoPointer) async throws -> PromoReceipt {
        let before = try await baseline()
        guard before.pointer == expected else { throw PromoPublishError.conflict }
        var pointer = expected
        pointer.blockedItems = Set(items).sorted()
        pointer.blockedSources = Set(sources).sorted()
        return try await activate(pointer, replacing: before.object)
    }

    func verify(_ pointer: PromoPointer) async throws -> PromoCatalog {
        let initial = try await baseline()
        guard initial.pointer == pointer else { throw PromoPublishError.conflict }
        if store is PromoHTTPS, !PromoHTTPS.strong(initial.object?.etag ?? "") {
            throw PromoPublishError.missingTag
        }
        let page = try shellFiles()
        for file in page {
            guard try await required(file.path) == file.bytes else {
                throw PromoPublishError("线上页面文件 \(file.path) 与应用架版本不同。")
            }
        }
        try await checkIndex(page)
        let catalog = try await catalog(version: pointer.version)
        try await forAssets(Array(Set(catalog.items.values.map(\.icon)))) { path in
            let data = try await required("releases/\(pointer.version)/\(path)")
            guard try Self.cleanPNG(data) == data else { throw PromoPublishError("图标含有非展示数据。") }
            if let cached = try icons.load(Self.iconName(path)), try Self.cleanPNG(cached.data) != data {
                throw PromoPublishError("图标与本地副本不符。请重新核对素材。")
            }
        }
        guard try await current() == pointer else { throw PromoPublishError.conflict }
        return catalog
    }

    private func baseline() async throws -> (pointer: PromoPointer?, object: PromoObject?) {
        guard let object = try await store.read(entry) else { return (nil, nil) }
        let pointer = try Self.decode(PromoPointer.self, object.data)
        try pointer.validate()
        return (pointer, object)
    }

    private func activate(_ pointer: PromoPointer, replacing old: PromoObject?) async throws -> PromoReceipt {
        try pointer.validate()
        let bytes = try Self.encode(pointer)
        try Task.checkCancellation()
        do {
            try await store.write(bytes, to: entry, replacing: old)
        } catch is URLError {
            // A timeout during PUT can occur after the server has accepted the new object.
            return PromoReceipt(pointer: pointer, verified: false, detail: "未收到切换结果，请重新获取站点并核验。")
        }
        do {
            let result = try await baseline()
            guard result.pointer == pointer else { throw PromoPublishError.conflict }
            if store is PromoHTTPS, !PromoHTTPS.strong(result.object?.etag ?? "") {
                throw PromoPublishError.missingTag
            }
            return PromoReceipt(pointer: pointer, verified: true, detail: "已回读核验站点指针。")
        } catch {
            return PromoReceipt(pointer: pointer, verified: false, detail: "等待复核。\(error.localizedDescription)")
        }
    }

    private func required(_ path: String) async throws -> Data {
        try Task.checkCancellation()
        guard let bytes = try await store.read(path)?.data else {
            throw PromoPublishError("站点缺少 \(path)，请检查托管路径与缓存。")
        }
        return bytes
    }

    private func stage(_ path: String, _ bytes: Data) async throws {
        try Task.checkCancellation()
        if let existing = try await store.read(path) {
            guard existing.data == bytes else {
                throw PromoPublishError("\(path) 内容不同，已停止以保护原站点。请检查站点目录或换用新版本号。")
            }
            return
        }
        try await create(path, bytes)
    }

    private func create(_ path: String, _ bytes: Data) async throws {
        try Task.checkCancellation()
        try await store.write(bytes, to: path, replacing: nil)
        guard try await required(path) == bytes else { throw PromoPublishError("上传回读不一致。请复查 \(path)。") }
    }

    private func shellFiles() throws -> [(path: String, bytes: Data)] {
        try shell.map { path in
            guard let bytes = try site.load(path)?.data, !bytes.isEmpty else {
                throw PromoPublishError("应用架缺少互推页面文件 \(path)。")
            }
            return (path, bytes)
        }
    }

    private func checkIndex(_ page: [(path: String, bytes: Data)]) async throws {
        guard store is PromoHTTPS else { return }
        guard try await required("") == page.first(where: { $0.path == "index.html" })?.bytes else {
            throw PromoPublishError("请将站点目录首页设为 index.html，关闭重定向及自动改写。")
        }
    }

    // Bound remote parallelism and keep file-system writes serial under the directory lock.
    private func forAssets(_ paths: [String], perform: @Sendable @escaping (String) async throws -> Void) async throws {
        guard store is PromoHTTPS else {
            for path in paths { try await perform(path) }
            return
        }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (offset, path) in paths.enumerated() {
                if offset >= 4 { try await group.next() }
                group.addTask { try await perform(path) }
            }
            try await group.waitForAll()
        }
    }

    private func checkCatalog(_ catalog: PromoCatalog) throws {
        try Self.checkVersion(catalog.version)
        if let issue = catalog.validate().first { throw PromoPublishError(issue) }
        for item in catalog.items.values { _ = try Self.iconName(item.icon) }
    }

    private func localIcons(_ catalog: PromoCatalog) throws -> [String: Data] {
        var result: [String: Data] = [:]
        for item in catalog.items.values where result[item.icon] == nil {
            try Task.checkCancellation()
            let name = try Self.iconName(item.icon)
            guard let file = try icons.load(name) else { throw PromoPublishError("缺少「\(item.name)」的展示图标。") }
            result[item.icon] = try Self.cleanPNG(file.data)
        }
        return result
    }

    fileprivate static func checkVersion(_ version: String) throws {
        guard version.range(of: #"^[a-z0-9-]{1,64}\z"#, options: .regularExpression) != nil else {
            throw PromoPublishError("发布版本号无效。")
        }
    }

    private static func iconName(_ path: String) throws -> String {
        guard path.range(of: #"^icons/[a-z0-9-]{1,96}\.png\z"#, options: .regularExpression) != nil else {
            throw PromoPublishError("图标路径不符合站点格式。")
        }
        return String(path.dropFirst("icons/".count))
    }

    /// ImageIO can emit EXIF even for a newly rendered CGImage. Keep only standard
    /// pixel, palette and colour chunks, excluding profiles, text and trailing data.
    private static func cleanPNG(_ data: Data) throws -> Data {
        let signature: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10]
        let invalid = PromoPublishError("展示图标不是有效的小尺寸 PNG 图片，请重新导入。")
        guard data.count <= 1_048_576, data.starts(with: signature) else { throw invalid }
        let allowed: Set<String> = ["IHDR", "PLTE", "tRNS", "IDAT", "IEND", "sRGB", "gAMA", "cHRM"]
        var clean = Data(signature)
        var offset = signature.count
        while offset + 12 <= data.count {
            let length = data[offset..<(offset + 4)].reduce(0) { 256 * $0 + Int($1) }
            let end = offset + length + 12
            guard end <= data.count else { throw invalid }
            let type = String(decoding: data[(offset + 4)..<(offset + 8)], as: UTF8.self)
            if allowed.contains(type) { clean.append(data[offset..<end]) }
            offset = end
            if type == "IEND" { break }
        }
        guard clean.suffix(8) == Data([73, 69, 78, 68, 174, 66, 96, 130]),
            let source = CGImageSourceCreateWithData(clean as CFData, nil),
            let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = info[kCGImagePropertyPixelWidth] as? Int, (1...512).contains(width),
            let height = info[kCGImagePropertyPixelHeight] as? Int, (1...512).contains(height),
            CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
                != nil,
            CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
        else { throw invalid }
        return clean
    }

    private static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    /// Refuse newer or unrecognised fields before overwriting a baseline with this version's schema.
    private static func decode<T: Codable>(_ type: T.Type, _ data: Data) throws -> T {
        guard let decoded = try? JSONDecoder().decode(type, from: data),
            let object = try? JSONSerialization.jsonObject(with: data) as? NSDictionary,
            let encoded = try? encode(decoded),
            let known = try? JSONSerialization.jsonObject(with: encoded) as? NSDictionary,
            object == known
        else { throw PromoPublishError("站点清单格式有误或包含无法识别的字段。请先核对发布版本。") }
        return decoded
    }
}
