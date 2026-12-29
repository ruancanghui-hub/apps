import Foundation

/// Each hop gets a fresh ephemeral session. The system never follows redirects
/// without validating the destination, nor authenticates against the remote host.
private final class ProbeDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let serverTrust = challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
        completionHandler(serverTrust ? .performDefaultHandling : .rejectProtectionSpace, nil)
    }
}

struct AgreementChecker: Sendable {
    struct Response: Sendable {
        var code: Int
        var location: String?
    }

    var resolve: @Sendable (URL) async throws -> Void = { try await PublicPage.resolve($0) }
    var request: @Sendable (URL, String) async throws -> Response = { try await send($0, $1) }

    private static func send(_ url: URL, _ method: String) async throws -> Response {
        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config, delegate: ProbeDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: url)
        request.httpMethod = method
        if method == "GET" { request.setValue("bytes=0-1023", forHTTPHeaderField: "Range") }
        // Stop at the headers even if the server ignores the requested range.
        let (body, response) = try await session.bytes(for: request)
        body.task.cancel()
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return Response(code: http.statusCode, location: http.value(forHTTPHeaderField: "Location"))
    }

    func check(_ text: String) async throws -> LinkCheck {
        guard var url = PublicPage.url(text) else {
            return LinkCheck(status: PageResult.failed, detail: "仅检查无登录凭据的 HTTPS 公网网址")
        }

        var seen = Set<URL>()
        var code: Int?
        do {
            for hop in 0...5 {
                try Task.checkCancellation()
                guard seen.insert(url).inserted else {
                    return LinkCheck(
                        status: PageResult.failed, code: code, finalURL: url.absoluteString, detail: "循环跳转")
                }
                try await resolve(url)
                try Task.checkCancellation()
                var reply = try await request(url, "HEAD")
                if [405, 501].contains(reply.code) {
                    try await resolve(url)
                    try Task.checkCancellation()
                    reply = try await request(url, "GET")
                }
                try Task.checkCancellation()
                code = reply.code
                switch reply.code {
                case 200...299:
                    return LinkCheck(
                        status: hop == 0 ? PageResult.success : PageResult.redirected,
                        code: code, finalURL: url.absoluteString)
                case 301, 302, 303, 307, 308:
                    guard let location = reply.location, !location.isEmpty,
                        let target = URL(string: location, relativeTo: url)?.absoluteURL,
                        let next = PublicPage.url(target.absoluteString)
                    else {
                        return LinkCheck(
                            status: PageResult.failed, code: code, finalURL: url.absoluteString,
                            detail: "已阻止无效或非公开跳转")
                    }
                    url = next
                case 401, 403, 407, 408, 429:
                    let detail = reply.code == 429 ? "请求受限，请稍后重试" : "需授权或站点限制访问"
                    return LinkCheck(
                        status: PageResult.unknown, code: code, finalURL: url.absoluteString, detail: detail)
                default:
                    return LinkCheck(
                        status: PageResult.failed, code: code, finalURL: url.absoluteString,
                        detail: reply.code == 404 ? "页面不存在" : "站点返回异常状态")
                }
            }
            return LinkCheck(status: PageResult.failed, code: code, detail: "跳转超过 5 次")
        } catch is CancellationError {
            throw CancellationError()
        } catch is PublicPage.Blocked {
            return LinkCheck(status: PageResult.failed, detail: "已阻止访问非公网地址")
        } catch {
            try Task.checkCancellation()
            let detail: String
            switch (error as? URLError)?.code {
            case .timedOut: detail = "访问超时"
            case .cannotFindHost: detail = "域名解析失败"
            case .notConnectedToInternet, .networkConnectionLost: detail = "网络已断开"
            case .cancelled: throw CancellationError()
            default: detail = "访问受阻，请在浏览器核对"
            }
            return LinkCheck(status: PageResult.unknown, finalURL: url.absoluteString, detail: detail)
        }
    }
}
