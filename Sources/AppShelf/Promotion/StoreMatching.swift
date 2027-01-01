import Foundation
import Observation

/// A rating belongs to one storefront, never to the whole product.
struct AppleSnapshot: Codable, Equatable, Sendable {
    let bundleId: String
    let trackId: Int
    let trackName: String
    let version: String
    let kind: String
    let userRatingCount: Int?
    let averageUserRating: Double?
    let sellerName: String?
    let trackContentRating: String?
    let currentVersionReleaseDate: String?

    var ratingLabel: String {
        guard let count = userRatingCount, count >= 0 else { return "评分未提供" }
        guard count > 0 else { return "暂无评分" }
        guard let rating = averageUserRating, (1...5).contains(rating) else { return "\(count) 个评分" }
        return String(format: "%.1f", rating) + " · \(count) 个评分"
    }
}

struct StoreCheck: Codable, Equatable, Sendable {
    let market: String
    let bundleID: String
    var checkedAt = Date()
    var match: AppleSnapshot?
    var error: String?

    static func parse(_ data: Data, bundle: String, market: String) throws -> Self {
        struct Envelope: Decodable {
            let resultCount: Int
            let results: [AppleSnapshot]
        }
        let response = try JSONDecoder().decode(Envelope.self, from: data)
        guard response.resultCount == response.results.count else { throw PromoFailure("Apple 数据不完整") }
        if response.results.isEmpty { return Self(market: market, bundleID: bundle) }
        let valid = response.results.filter {
            $0.bundleId == bundle && $0.kind == "software" && !$0.version.isEmpty
                && (100000...999_999_999_999).contains($0.trackId)
        }
        guard valid.count == 1 else { throw PromoFailure("包标识或平台冲突，请核对") }
        return Self(market: market, bundleID: bundle, match: valid[0])
    }
}

enum SubmissionPhase: String, Codable, CaseIterable {
    case verifying = "待核实"
    case preparing = "准备中"
    case ready = "待提交"
    case submitted = "等待审核"
    case review = "审核中"
    case rejected = "被拒"
    case pending = "待发布"
    case confirming = "待核验"
    case deferred = "暂缓"
    var nextAction: String {
        switch self {
        case .verifying: "核对上架地区"
        case .preparing: "补齐上线资料"
        case .ready: "在 Apple 后台提交"
        case .submitted, .review: "查看审核结果"
        case .rejected: "处理被拒原因"
        case .pending: "确认发布时间"
        case .confirming: "核验商店版本"
        case .deferred: "已暂缓"
        }
    }
}

struct ReleasePlan: Codable, Equatable, Sendable {
    var phase = SubmissionPhase.preparing
    var version = ""
    var build = ""
    var note = ""
    var due: Date?
    var completed: Set<String> = []
    var publishedAt: Date?
    var action: String { note.trimmed.nonEmpty ?? phase.nextAction }
    static let checklist = ["构建与版本号", "截图和商店描述", "隐私政策与支持链接", "分级、价格与地区", "审核材料", "中英文反馈", "更多作品入口与空态"]
}

extension Product {
    var iosCandidate: Bool { !archived && platforms.contains { $0.lowercased() == "ios" } }
}

extension PromoListing {
    var plan: ReleasePlan? {
        if let nextRelease { return nextRelease }
        guard stage != nil && status != .live && status != .removed else { return nil }
        return ReleasePlan(
            phase: stage == .review ? .review : (stage == .rejected ? .rejected : .preparing),
            version: releaseVersion ?? "", note: releaseNote ?? "")
    }
    var publicLink: URL? {
        guard status == .live, let dest = destination(.ios), !identityConflict else { return nil }
        return URL(string: "https://apps.apple.com/\(dest.market)/app/id\(dest.id)")
    }
    func publicLink(for bundle: String) -> URL? {
        guard storefront == nil || storefront?.bundleId == bundle else { return nil }
        return publicLink
    }
    var currentCheck: StoreCheck? { checks?[market] }
    var identityConflict: Bool {
        guard storefront != nil || currentCheck?.match != nil else { return false }
        let id = destination(.ios)?.id
        if let storefront, String(storefront.trackId) != id { return true }
        guard let hit = currentCheck?.match else { return false }
        return String(hit.trackId) != id || (storefront != nil && storefront?.bundleId != hit.bundleId)
    }
    var needsCheck: Bool {
        if status == .live && identityConflict { return true }
        guard let currentCheck else { return false }
        return currentCheck.error != nil || currentCheck.match == nil
    }

    mutating func completeRelease(now: Date = .now) {
        guard status == .live, publicLink != nil, var plan = nextRelease,
            !plan.version.trimmed.isEmpty, plan.version.trimmed == releaseVersion?.trimmed
        else { return }
        plan.publishedAt = now
        released = [plan] + (released ?? [])
        nextRelease = nil
    }

    /// New submissions never clear eligibility for an older version still on sale.
    mutating func adopt(_ check: StoreCheck, allowSwitch: Bool = false) -> Bool {
        guard let hit = check.match, check.error == nil, hit.bundleId == check.bundleID, hit.kind == "software",
            !hit.version.isEmpty, (100000...999_999_999_999).contains(hit.trackId),
            check.market.range(of: "^[a-z]{2}$", options: .regularExpression) != nil
        else { return false }
        let old = destination(.ios)
        let identityChange =
            (!storeURL.isEmpty && (old?.id != String(hit.trackId) || market != check.market))
            || (storefront != nil && storefront?.bundleId != hit.bundleId)
        if !allowSwitch && (identityChange || status == .removed) {
            return false
        }
        let oldPlan = plan
        if identityChange {
            source = false
            target = false
            verifiedAt = nil
            publisher = ""
            age = -1
        }
        market = check.market
        if old == nil || identityChange {
            storeURL = "https://apps.apple.com/\(market)/app/id\(hit.trackId)"
        }
        if publisher.isEmpty { publisher = hit.sellerName ?? "" }
        if age < 0, let value = hit.trackContentRating, value.hasSuffix("+"), let num = Int(value.dropLast()) {
            age = num
        }
        storefront = hit
        if checks == nil { checks = [:] }
        checks?[check.market] = check
        stage = .live
        releaseVersion = hit.version
        if oldPlan?.phase == .verifying, oldPlan?.version.isEmpty == true, oldPlan?.note.isEmpty == true,
            oldPlan?.completed.isEmpty == true, oldPlan?.build.isEmpty == true, oldPlan?.due == nil
        {
            nextRelease = nil
        } else {
            nextRelease = oldPlan
        }
        completeRelease(now: check.checkedAt)
        return true
    }

    mutating func register(_ results: [StoreCheck], for bundle: String) {
        let valid = results.filter { $0.bundleID == bundle }
        guard !valid.isEmpty else { return }
        var history = (checks ?? [:]).filter { $0.value.bundleID == bundle }
        for var result in valid {
            if result.error != nil { result.match = nil }
            history[result.market] = result
        }
        checks = history
        // For a first registration use the preferred storefront, then a verified alternative.
        let selected = valid.first { $0.market == market && $0.match != nil } ?? valid.first { $0.match != nil }
        if let selected, adopt(selected) { return }
        if status != .live && status != .removed && plan == nil,
            valid.contains(where: { $0.error == nil && $0.match == nil })
        {
            nextRelease = ReleasePlan(phase: .verifying)
        }
    }
}

extension PromoNotebook {
    func entry(_ id: UUID) -> PromoResource? { draft.resources.first { $0.id == id } }

    mutating func register(_ checks: [StoreCheck], product: Product) {
        guard product.iosCandidate, checks.contains(where: { $0.bundleID == product.bundleID }) else { return }
        add(product)
        guard let index = draft.resources.firstIndex(where: { $0.id == product.id }) else { return }
        var listing = draft.resources[index][.ios]
        listing.register(checks, for: product.bundleID)
        draft.resources[index][.ios] = listing
    }

    func queued(_ products: [Product]) -> [Product] {
        let positions = Dictionary(
            (releaseOrder ?? []).enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
        let drafts = Dictionary(uniqueKeysWithValues: draft.resources.map { ($0.id, $0[.ios]) })
        return products.filter {
            guard $0.iosCandidate, let plan = drafts[$0.id]?.plan else { return false }
            return plan.phase != .deferred
        }.sorted { positions[$0.id, default: Int.max] < positions[$1.id, default: Int.max] }
    }
}

@MainActor @Observable final class StoreMatcher {
    var rows: [UUID: [StoreCheck]] = [:]
    var running = false
    var done = 0
    var total = 0
    var current = ""
    var summary = ""
    @ObservationIgnored private var task: Task<Void, Never>?

    func start(_ products: [Product], markets: [String], retry: Bool = false) {
        guard !running else { return }
        summary = ""
        if !retry { rows = [:] }
        total = products.count * markets.count
        done = 0
        running = true
        task = Task {
            defer {
                running = false
                current = ""
            }
            for product in products {
                for market in markets {
                    if Task.isCancelled { return }
                    current = product.name + " · " + market.uppercased()
                    if done > 0 { try? await Task.sleep(for: .seconds(3.1)) }
                    if Task.isCancelled { return }
                    let value: StoreCheck
                    do { value = try await GrowthAPI.storeCheck(product.bundleID, market: market) } catch {
                        value = StoreCheck(
                            market: market, bundleID: product.bundleID, error: error.localizedDescription)
                    }
                    if Task.isCancelled { return }
                    rows[product.id]?.removeAll { $0.market == market }
                    rows[product.id, default: []].append(value)
                    done += 1
                }
            }
        }
    }

    func stop() { task?.cancel() }

    func refreshReviews(_ products: [Product], in model: PromoWorkspace) {
        guard !running else { return }
        let targets = products.filter { model.book.entry($0.id)?[.ios].publicLink(for: $0.bundleID) != nil }
        guard !targets.isEmpty else { return }
        done = 0
        total = targets.count
        running = true
        summary = ""
        task = Task {
            var added = 0
            var failed: [String] = []
            defer {
                running = false
                current = ""
                summary =
                    "评论已检查 \(done)/\(total) 款，新增 \(added) 条"
                    + (failed.isEmpty ? "" : "。需重试 · " + failed.joined(separator: "、"))
            }
            for product in targets {
                if done > 0 { try? await Task.sleep(for: .seconds(3.1)) }
                guard !Task.isCancelled else { return }
                guard let item = model.book.entry(product.id), let dest = item[.ios].destination(.ios) else { continue }
                current = product.name
                let start = Date()
                do {
                    let page = try await GrowthAPI.reviews(dest)
                    guard !Task.isCancelled else { return }
                    guard
                        let i = model.book.draft.resources.firstIndex(where: {
                            $0.id == product.id && $0.code == item.code
                        }),
                        model.active.contains(product.id),
                        model.book.draft.resources[i][.ios].publicLink(for: product.bundleID) != nil,
                        model.book.draft.resources[i][.ios].destination(.ios) == dest,
                        (model.book.draft.resources[i].recentReviews?.syncedAt ?? .distantPast) <= start
                    else {
                        throw PromoFailure("已切换商店或存在更新记录")
                    }
                    added += model.book.draft.resources[i].mergeReviews(page, for: dest)
                } catch {
                    if Task.isCancelled { return }
                    failed.append(product.name)
                }
                done += 1
            }
        }
    }
}
