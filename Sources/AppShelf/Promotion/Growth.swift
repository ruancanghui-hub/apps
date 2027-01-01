import Foundation

enum ReleaseStage: String, Codable, CaseIterable {
    case preparing = "准备中"
    case review = "审核中"
    case rejected = "被拒"
    case live = "已上架"
    case removed = "已下架"
}

enum TicketStage: String, Codable, CaseIterable {
    case inbox = "待评估"
    case planned = "待改进"
    case working = "进行中"
    case testing = "待验证"
    case shipped = "已发布"
    case closed = "搁置"
}

struct GrowthTicket: Identifiable, Codable, Equatable, Sendable {
    var id: String = UUID().uuidString
    var source: String
    var message: String
    var date: String
    var stage = TicketStage.inbox
    var priority = "普通"
    var action = ""
    var version = ""
}

extension PromoResource {
    func feedbackLink(_ lang: String) -> String {
        "https://h5.aigrowpark.com/#/feedback?app=\(code)&lang=\(lang)"
    }

    var tickets: [GrowthTicket] {
        get { inbox ?? [] }
        set { inbox = newValue }
    }

    mutating func merge(_ rows: [GrowthTicket]) -> Int {
        var known = Set(tickets.map(\.id))
        let additions = rows.filter { known.insert($0.id).inserted }
        if !additions.isEmpty { tickets.insert(contentsOf: additions, at: 0) }
        return additions.count
    }
}

struct TrafficRow: Decodable, Sendable {
    let day: String
    let source: String
    let target: String
    let total: Int
}

enum GrowthAPI {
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

    struct Lookup: Decodable {
        struct Match: Decodable {
            let bundleId: String
            let trackId: Int
            let trackName: String
            let version: String
        }
        let results: [Match]
    }

    static func lookup(_ bundle: String, market: String) async throws -> Lookup.Match {
        guard bundle.range(of: #"^[a-zA-Z0-9.-]+$"#, options: .regularExpression) != nil,
            market.range(of: #"^[a-z]{2}$"#, options: .regularExpression) != nil,
            let url = URL(string: "https://itunes.apple.com/lookup?bundleId=\(bundle)&country=\(market)")
        else { throw PromoFailure("请检查 Bundle ID 和两位小写市场代码。") }
        let result = try JSONDecoder().decode(Lookup.self, from: await get(url))
        guard let match = result.results.first(where: { $0.bundleId == bundle }) else {
            throw PromoFailure("该地区未查到相同 Bundle ID，原记录已保留。")
        }
        return match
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
        }
        let list: [Entry]
        let unassigned: Int?

        func tickets(for code: String) -> [GrowthTicket] {
            list.filter { $0.appCode == code }.map {
                let kind = ["abnormal": "异常", "suggestion": "建议"][$0.problemType] ?? "其他"
                return GrowthTicket(
                    id: "h5:" + $0.id, source: "H5 · \(kind) · \($0.language ?? "—")",
                    message: $0.content, date: String($0.createdAt.prefix(10)))
            }
        }
    }

    static func feedback(user: String, password: String, code: String) async throws -> Feedback {
        let auth = Data("\(user):\(password)".utf8).base64EncodedString()
        let url = URL(string: "https://h5.aigrowpark.com/api/ops/feedbacks")!.appending(queryItems: [
            .init(name: "app", value: code)
        ])
        let response = try JSONDecoder().decode(Feedback.self, from: await get(url, auth: "Basic " + auth))
        guard response.unassigned != nil else { throw PromoFailure("请先升级 H5 反馈服务以支持按应用同步。") }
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
            enum CodingKeys: String, CodingKey {
                case id, title, content, updated, rating = "im:rating"
            }
        }
        struct Feed: Decodable { let entry: [Entry]? }
        let feed: Feed

        var tickets: [GrowthTicket] {
            (feed.entry ?? []).compactMap {
                guard let stars = $0.rating?.label, let body = $0.content?.label else { return nil }
                return GrowthTicket(
                    id: "apple:" + $0.id.label, source: "App Store · \(stars) 星",
                    message: [$0.title?.label, body].compactMap { $0 }.joined(separator: "\n"),
                    date: String(($0.updated?.label ?? "").prefix(10)))
            }
        }
    }

    static func reviews(_ destination: PromoDestination) async throws -> [GrowthTicket] {
        let path =
            "https://itunes.apple.com/\(destination.market)/rss/customerreviews/id=\(destination.id)/sortBy=mostRecent/json"
        guard destination.store == PromoChannel.ios.store, let url = URL(string: path) else {
            throw PromoFailure("请先填写 App Store 链接。")
        }
        return try JSONDecoder().decode(Reviews.self, from: await get(url)).tickets
    }
}
