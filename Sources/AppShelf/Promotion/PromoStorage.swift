import AppKit
import ImageIO
import Security
import UniformTypeIdentifiers

struct PromoFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct PromoFiles: Sendable {
    let folder: URL
    var data: URL { folder.appending(path: "Studio.json") }
    var preview: URL { folder.appending(path: "Preview") }
    var icons: URL { preview.appending(path: "icons") }
    var local: URL { folder.appending(path: "Website/v1", directoryHint: .isDirectory) }
    static var site: URL {
        if let url = Bundle.main.url(forResource: "PromoSite", withExtension: nil) { return url }
        return Bundle.module.bundleURL.appending(path: "PromoSite")
    }

    func prepare() throws -> (PromoNotebook, Set<String>) {
        let fm = FileManager.default
        try fm.createDirectory(at: icons, withIntermediateDirectories: true)
        for file in ["app.js", "index.html", "style.css"] {
            try Data(contentsOf: Self.site.appending(path: file)).write(
                to: preview.appending(path: file), options: .atomic)
        }
        var notebook =
            fm.fileExists(atPath: data.path)
            ? try JSONDecoder().decode(PromoNotebook.self, from: Data(contentsOf: data)) : PromoNotebook()
        let resources = notebook.draft.resources
        guard [1, 2].contains(notebook.schema), Set(resources.map(\.id)).count == resources.count,
            Set(resources.map(\.code)).count == resources.count,
            resources.allSatisfy({
                $0.code.range(of: "^[a-z0-9-]{1,64}$", options: .regularExpression) != nil
                    && ($0.icon.isEmpty || Self.validName($0.icon))
            })
        else {
            throw PromoFailure("草稿版本或资源标识异常，已停止写入。")
        }
        if notebook.schema == 1 {
            let backup = folder.appending(path: "Studio-before-v2.json")
            if !fm.fileExists(atPath: backup.path) { try fm.copyItem(at: data, to: backup) }
            notebook.schema = 2
        }
        return (notebook, try imageNames())
    }

    static func validName(_ name: String) -> Bool {
        name.range(of: #"^[a-z0-9-]{1,96}\.png$"#, options: .regularExpression) != nil
    }

    func imageNames() throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: icons.path).filter(Self.validName))
    }

    // Decode and re-draw to a fresh bitmap. No EXIF, filenames or project metadata are copied.
    func importIcon(_ url: URL) throws -> String {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 256,
        ]
        guard url.isFileURL, let src = CGImageSourceCreateWithURL(url as CFURL, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary)
        else { throw PromoFailure("图片无法读取，请选择 PNG、JPEG 或其他可用图片。") }
        return try write(image)
    }

    func write(_ image: CGImage) throws -> String {
        let n = 256
        guard
            let ctx = CGContext(
                data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw PromoFailure("无法创建图标画布") }
        let scale = CGFloat(n) / CGFloat(max(image.width, image.height))
        let w = CGFloat(image.width) * scale
        let h = CGFloat(image.height) * scale
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: (256 - w) / 2, y: (256 - h) / 2, width: w, height: h))
        let name = UUID().uuidString.lowercased() + ".png"
        let data = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil),
            let result = ctx.makeImage()
        else { throw PromoFailure("图标转换失败") }
        CGImageDestinationAddImage(output, result, nil)
        guard CGImageDestinationFinalize(output) else { throw PromoFailure("图标编码失败") }
        try (data as Data).write(to: icons.appending(path: name), options: .atomic)
        return name
    }
}

// Only a host-scoped write credential lives in Keychain. GET never receives it.
enum PromoKeychain {
    static func query(_ root: URL) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "local.appshelf.promotion.put",
            kSecAttrAccount as String: root.absoluteString,
        ]
    }
    static func read(_ root: URL) throws -> String {
        var q = query(root)
        q[kSecReturnData as String] = true
        var data: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &data)
        if status == errSecItemNotFound { return "" }
        guard status == errSecSuccess, let value = data as? Data, let token = String(data: value, encoding: .utf8)
        else { throw PromoFailure("无法读取发布钥匙串，错误 \(status)") }
        return token
    }
    static func store(_ token: String, root: URL) throws {
        var q = query(root)
        let status: OSStatus
        if token.isEmpty {
            status = SecItemDelete(q as CFDictionary)
            if status == errSecItemNotFound { return }
        } else {
            let attr = [kSecValueData as String: Data(token.utf8)]
            let result = SecItemUpdate(q as CFDictionary, attr as CFDictionary)
            if result == errSecItemNotFound {
                q[kSecValueData as String] = Data(token.utf8)
                q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
                status = SecItemAdd(q as CFDictionary, nil)
            } else {
                status = result
            }
        }
        guard status == errSecSuccess else { throw PromoFailure("无法更新发布钥匙串，错误 \(status)") }
    }
}
