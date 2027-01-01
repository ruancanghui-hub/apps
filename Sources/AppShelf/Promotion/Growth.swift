import Foundation

enum ReleaseStage: String, Codable, CaseIterable {
    case preparing = "准备中"
    case review = "审核中"
    case rejected = "被拒"
    case live = "已上架"
    case removed = "已下架"
}

struct TrafficRow: Codable, Sendable {
    let day: String
    let source: String
    let target: String
    let total: Int
    var covered: Bool? = nil
}

enum GrowthAPI {
    static let feedbackDashboard = URL(string: "https://h5.aigrowpark.com/admin/appshelf")!

    private static func get(_ url: URL, auth: String? = nil) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue(auth, forHTTPHeaderField: "Authorization")
        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request, delegate: PromoDirectRequests())
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
            http.mimeType == "application/json"
                || (url.host == "itunes.apple.com" && http.mimeType == "text/javascript")
        else { throw PromoFailure("无法读取数据，请检查站点部署、权限及账号。") }
        return data
    }

    static func storeCheck(_ bundle: String, market: String) async throws -> StoreCheck {
        guard bundle.range(of: #"^[a-zA-Z0-9.-]+$"#, options: .regularExpression) != nil,
            market.range(of: #"^[a-z]{2}$"#, options: .regularExpression) != nil,
            let url = URL(string: "https://itunes.apple.com/lookup?bundleId=\(bundle)&country=\(market)")
        else { throw PromoFailure("请检查 Bundle ID 和两位小写市场代码。") }
        return try StoreCheck.parse(await get(url), bundle: bundle, market: market)
    }

    static func traffic(_ root: URL) async throws -> [TrafficRow] {
        let token = try PromoKeychain.read(root)
        guard !token.isEmpty else { throw PromoFailure("请在互推中心配置正式站点令牌。") }
        let data = try await get(root.appending(path: "metrics"), auth: "Bearer " + token)
        return try JSONDecoder().decode([TrafficRow].self, from: data)
    }

    struct Feedback: Decodable {
        struct Entry: Decodable {
            let id: String
            let appCode: String?
            let content: String
            let createdAt: String
            let problemType: String
            let language: String?
            var version: String? = nil
        }
        let list: [Entry]
        let unassigned: Int?

        func validate(for code: String) throws {
            guard unassigned != nil, list.allSatisfy({ $0.appCode == code && !$0.id.trimmed.isEmpty }) else {
                throw PromoFailure("反馈服务未按应用隔离，已取消导入。请核对服务版本和应用码。")
            }
        }

        func tickets(for code: String) -> [GrowthTicket] {
            list.filter { $0.appCode == code }.map {
                let kind = ["abnormal": "异常", "suggestion": "建议"][$0.problemType] ?? "其他"
                return GrowthTicket(
                    id: "h5:" + $0.id, source: "H5 · \(kind) · \($0.language ?? "—")",
                    message: $0.content, date: String($0.createdAt.prefix(10)), language: $0.language,
                    appVersion: $0.version)
            }
        }
    }

    static func feedback(user: String, password: String, code: String) async throws -> Feedback {
        let auth = Data("\(user):\(password)".utf8).base64EncodedString()
        let url = URL(string: "https://h5.aigrowpark.com/api/ops/feedbacks")!.appending(queryItems: [
            .init(name: "app", value: code)
        ])
        let response = try JSONDecoder().decode(Feedback.self, from: await get(url, auth: "Basic " + auth))
        try response.validate(for: code)
        return response
    }

    struct Reviews: Decodable {
        struct Field: Decodable { let label: String }
        struct Entry: Decodable {
            let id: Field
            let title: Field?
            let content: Field?
            let updated: Field?
            let rating: Field?
            let version: Field?
            enum CodingKeys: String, CodingKey {
                case id, title, content, updated, rating = "im:rating", version = "im:version"
            }
        }
        struct Feed: Decodable {
            let id: Field?
            let updated: Field?
            let entry: [Entry]?

            enum CodingKeys: String, CodingKey { case id, updated, entry }
            init(from decoder: Decoder) throws {
                let values = try decoder.container(keyedBy: CodingKeys.self)
                id = try values.decodeIfPresent(Field.self, forKey: .id)
                updated = try values.decodeIfPresent(Field.self, forKey: .updated)
                if !values.contains(.entry) {
                    entry = nil
                } else if let single = try? values.decode(Entry.self, forKey: .entry) {
                    entry = [single]
                } else {
                    entry = try values.decode([Entry].self, forKey: .entry)
                }
            }
        }
        let feed: Feed

        /// An empty feed can omit entry, but a malformed response must not replace the last good sample.
        func checkedPage(for destination: PromoDestination) throws -> [GrowthTicket] {
            guard feed.entry != nil || feed.id?.label.nonEmpty != nil || feed.updated?.label.nonEmpty != nil else {
                throw PromoFailure("未识别的商店评论格式。")
            }
            if let link = feed.id?.label, let components = URL(string: link)?.pathComponents,
                let rss = components.firstIndex(of: "rss") {
                let region = rss > 0 ? components[rss - 1].lowercased() : ""
                let app = components.first(where: { $0.hasPrefix("id=") }).map { String($0.dropFirst(3)) }
                guard (region.count != 2 || region == destination.market), app == nil || app == destination.id else {
                    throw PromoFailure("商店评论所属应用或地区不符。")
                }
            }
            let rows = tickets
            let candidates = (feed.entry ?? []).filter { $0.rating != nil || $0.content != nil }
            guard rows.count == candidates.count else { throw PromoFailure("商店评论数据不完整。") }
            return rows
        }

        var tickets: [GrowthTicket] {
            (feed.entry ?? []).compactMap {
                guard let label = $0.rating?.label, let stars = Int(label), (1...5).contains(stars),
                    let body = $0.content?.label.trimmed.nonEmpty, !$0.id.label.trimmed.isEmpty
                else { return nil }
                return GrowthTicket(
                    id: "apple:" + $0.id.label, source: "App Store · \(stars) 星",
                    message: [$0.title?.label, body].compactMap { $0 }.joined(separator: "\n"),
                    date: String(($0.updated?.label ?? "").prefix(10)), stars: stars, appVersion: $0.version?.label)
            }
        }
    }

    static func reviews(_ destination: PromoDestination) async throws -> [GrowthTicket] {
        let path =
            "https://itunes.apple.com/\(destination.market)/rss/customerreviews/id=\(destination.id)/sortBy=mostRecent/json"
        guard destination.store == PromoChannel.ios.store, let url = URL(string: path) else {
            throw PromoFailure("请先填写 App Store 链接。")
        }
        return try JSONDecoder().decode(Reviews.self, from: await get(url)).checkedPage(for: destination)
    }
}
