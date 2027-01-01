import Darwin
import Foundation

/// The original bytes are the local compare-and-swap token. HTTP uses the strong
/// validator from the same GET that supplied those bytes.
struct PromoObject: Equatable, Sendable {
    let data: Data
    var etag: String?
}

struct PromoPublishError: LocalizedError, Sendable {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }

    static let conflict = Self("发布基线已改变。请先获取最新版本，复核差异后再发布。")
    static let invalidPath = Self("站点文件路径无效，请选择专用目录并移除符号链接。")
}

protocol PromoTransport: Sendable {
    func read(_ path: String) async throws -> PromoObject?
    func write(_ bytes: Data, to path: String, replacing existing: PromoObject?) async throws
}

struct PromoFolder: PromoTransport {
    let root: URL

    func read(_ path: String) async throws -> PromoObject? {
        try load(path)
    }

    func write(_ bytes: Data, to path: String, replacing existing: PromoObject?) async throws {
        let directory = try folder(create: true)
        // Lock the folder itself, so an export contains no private lock files.
        let descriptor = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard descriptor >= 0 else { throw PromoPublishError.invalidPath }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { throw PromoPublishError.conflict }
        guard try load(path) == existing else { throw PromoPublishError.conflict }
        let target = try location(path, create: true)
        try bytes.write(to: target, options: .atomic)
    }

    func checkRoot() throws {
        let directory = try folder(create: false)
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        let allowed = Set(["index.html", "style.css", "app.js", "current.json", "releases", ".DS_Store"])
        let entries = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        guard allowed.isSuperset(of: entries) else {
            throw PromoPublishError("目录中已有其他文件。请为互推站点单独选择一个空文件夹。")
        }
    }

    private func folder(create: Bool) throws -> URL {
        guard root.isFileURL, root.standardizedFileURL.path != "/" else { throw PromoPublishError.invalidPath }
        if create { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
        if let type = try kind(root), type != .typeDirectory { throw PromoPublishError.invalidPath }
        return root
    }

    private func location(_ path: String, create: Bool) throws -> URL {
        let parts = path.components(separatedBy: "/")
        var target = try folder(create: create)
        for (i, part) in parts.enumerated() {
            guard !part.isEmpty, part != ".", part != ".." else { throw PromoPublishError.invalidPath }
            target.appendPathComponent(part)
            let isFile = i == parts.count - 1
            if let type = try kind(target) {
                guard type == (isFile ? .typeRegular : .typeDirectory) else { throw PromoPublishError.invalidPath }
            } else if create && !isFile {
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
            }
        }
        return target
    }

    private func kind(_ url: URL) throws -> FileAttributeType? {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            return attributes[.type] as? FileAttributeType
        } catch CocoaError.fileReadNoSuchFile { return nil }
    }

    func load(_ path: String) throws -> PromoObject? {
        let url = try location(path, create: false)
        guard try kind(url) != nil else { return nil }
        return PromoObject(data: try Data(contentsOf: url))
    }
}

final class PromoDirectRequests: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

struct PromoHTTPS: PromoTransport {
    private let root: URL
    private let token: String
    private let session: URLSession
    private static let directRequests = PromoDirectRequests()

    init(root: URL, token: String, configuration: URLSessionConfiguration = .ephemeral) throws {
        guard root.scheme?.lowercased() == "https", root.host?.isEmpty == false,
            root.user == nil, root.password == nil, root.query == nil, root.fragment == nil,
            root.pathComponents.allSatisfy({ $0 != "." && $0 != ".." }),
            token.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil
        else { throw PromoPublishError("使用无账号、参数或片段的 HTTPS 站点地址。令牌不能含空白。") }
        self.root = root.appendingPathComponent("", isDirectory: true)
        self.token = token
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 45
        self.session = URLSession(configuration: configuration)
    }

    private func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        let (data, response) = try await session.data(for: request, delegate: Self.directRequests)
        guard let http = response as? HTTPURLResponse else { throw PromoPublishError("未收到站点 HTTP 响应。") }
        switch http.statusCode {
        case 300...399: throw PromoPublishError("已拒绝站点重定向，请直接填写最终 HTTPS 地址。")
        case 401, 403: throw PromoPublishError("站点拒绝访问。请检查公开读取权限与写入令牌。")
        case 409, 412: throw PromoPublishError.conflict
        default: return (data, http)
        }
    }

    func read(_ path: String) async throws -> PromoObject? {
        let url = path.isEmpty ? root : root.appendingPathComponent(path)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        // Always verify the anonymous, publicly visible object. No token on GET.
        let (data, response) = try await fetch(request)
        if response.statusCode == 404 { return nil }
        guard response.statusCode == 200 else {
            throw PromoPublishError("读取 \(path) 失败（HTTP \(response.statusCode)）。")
        }
        let mime = response.mimeType?.lowercased() ?? ""
        switch path {
        case "", "index.html":
            guard mime == "text/html" else { throw PromoPublishError("首页应使用 text/html 类型。") }
        case "app.js":
            guard ["application/javascript", "text/javascript"].contains(mime) else {
                throw PromoPublishError("请检查 app.js 的 JavaScript 媒体类型。")
            }
        case "style.css":
            guard mime == "text/css" else { throw PromoPublishError("样式表应使用 text/css 类型。") }
        case _ where path == "current.json" || path.hasSuffix("/catalog.json"):
            guard mime == "application/json" else {
                throw PromoPublishError(
                    "\(path) 返回 \(mime.isEmpty ? "未知类型" : mime)，应为 application/json。请检查 /v1/ 路由和网页回退。")
            }
        default: break
        }
        let tag = response.value(forHTTPHeaderField: "ETag")
        // Before the first pointer exists, test the origin's strong validator support on the catalog.
        if path.hasSuffix("/catalog.json"), !Self.strong(tag ?? "") { throw PromoPublishError.missingTag }
        return PromoObject(data: data, etag: tag)
    }

    func write(_ bytes: Data, to path: String, replacing existing: PromoObject?) async throws {
        guard !token.isEmpty else { throw PromoPublishError("请先在钥匙串中保存站点的写入令牌。") }
        var request = URLRequest(url: root.appendingPathComponent(path))
        request.httpMethod = "PUT"
        request.httpBody = bytes
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let existing {
            guard let tag = existing.etag, Self.strong(tag) else { throw PromoPublishError.missingTag }
            request.setValue(tag, forHTTPHeaderField: "If-Match")
        } else {
            request.setValue("*", forHTTPHeaderField: "If-None-Match")
        }
        let mime = [
            "html": "text/html; charset=utf-8", "css": "text/css; charset=utf-8",
            "js": "text/javascript; charset=utf-8", "json": "application/json", "png": "image/png",
        ]
        request.setValue(mime[(path as NSString).pathExtension], forHTTPHeaderField: "Content-Type")
        let cache = path.hasPrefix("releases/") ? "public, max-age=31536000, immutable" : "no-store"
        request.setValue(cache, forHTTPHeaderField: "Cache-Control")
        let (_, response) = try await fetch(request)
        guard [200, 201, 204].contains(response.statusCode) else {
            throw PromoPublishError("写入 \(path) 失败（HTTP \(response.statusCode)）。")
        }
    }

    static func strong(_ tag: String) -> Bool {
        tag.range(of: #"^"[^"\s,]+"\z"#, options: .regularExpression) != nil
    }
}

extension PromoPublishError {
    static let missingTag = Self("站点缺少强 ETag，无法安全切换版本。请检查对象存储与缓存配置。")
}
