import Foundation

enum TicketStage: String, Codable, CaseIterable {
    case inbox = "待评估"
    case linked = "已关联"
    case planned = "待改进"
    case working = "进行中"
    case testing = "待验证"
    case verified = "验证通过"
    case shipped = "已发布"
    case reviewed = "已复查"
    case closed = "搁置"
}

struct ReviewSample: Codable, Equatable, Sendable {
    let market: String
    let appID: String
    let syncedAt: Date
    let ids: [String]
    let positive: Int
    var total: Int { ids.count }
}

struct ImprovementRelease: Codable, Equatable, Sendable {
    let market: String
    let appID: String
    let target: String
    let version: String
    let date: Date?
    var result: String?
    var reviewedAt: Date?
    var nextReview: Date? { date.flatMap { Calendar.current.date(byAdding: .day, value: 7, to: $0) } }
}

// Keep each original source row. The first row owns the improvement and the other
// linked rows refer to it, so existing Studio.json files need no destructive migration.
struct GrowthTicket: Identifiable, Codable, Equatable, Sendable {
    var id: String = UUID().uuidString
    var source: String
    var message: String
    var date: String
    var stage = TicketStage.inbox
    var priority = "普通"
    var action = ""
    var version = ""
    var language: String?
    var stars: Int?
    var appVersion: String?
    var market: String?
    var appID: String?
    var parentID: String?
    var summary: String?
    var acceptance: String?
    var shelvedReason: String?
    var releases: [ImprovementRelease]?

    var isTask: Bool { stage != .inbox && stage != .linked && stage != .closed }
    var isActive: Bool { isTask && stage != .reviewed }
    var isLowRating: Bool { (1...2).contains(stars ?? 0) }
    var title: String { summary?.trimmed.nonEmpty ?? String(message.prefix(42)) }
    var handoff: String {
        // Never automatically include the incoming comment, attachments, or contact.
        [
            summary?.trimmed.nonEmpty.map { "改进 · " + $0 },
            version.trimmed.nonEmpty.map { "目标版本 · " + $0 },
            action.trimmed.nonEmpty.map { "方案 · " + $0 },
            acceptance?.trimmed.nonEmpty.map { "验收标准 · " + $0 },
        ].compactMap { $0 }.joined(separator: "\n")
    }

    func dueForReview(at now: Date) -> Bool {
        stage == .shipped && (releases?.last?.nextReview ?? .distantPast) <= now
    }

    mutating func advance(to next: TicketStage) throws {
        switch (stage, next) {
        case (.inbox, .planned), (.planned, .working), (.testing, .working), (.verified, .working):
            break
        case (.working, .testing), (.testing, .verified):
            guard summary?.trimmed.nonEmpty != nil, acceptance?.trimmed.nonEmpty != nil else {
                throw PromoFailure("请填写问题摘要和验收标准。")
            }
        case (.shipped, .working), (.reviewed, .working):
            version = ""
        default: throw PromoFailure("当前进度已变化，请核对后重试。")
        }
        stage = next
    }

    mutating func confirmRelease(_ listing: PromoListing, version actual: String, now: Date = .now) throws {
        guard stage == .verified, acceptance?.trimmed.nonEmpty != nil,
            listing.publicLink != nil, !listing.needsCheck, let destination = listing.destination(.ios),
            !actual.trimmed.isEmpty, actual.trimmed == listing.releaseVersion?.trimmed
        else { throw PromoFailure("请先完成验收并核对该地区的在售链接与实际发布版本。") }
        let entry = ImprovementRelease(
            market: destination.market, appID: destination.id,
            target: version, version: actual.trimmed, date: now)
        releases = (releases ?? []) + [entry]
        stage = .shipped
    }

    mutating func recordReview(_ result: String, reopen: Bool, now: Date = .now) throws {
        guard stage == .shipped, let text = result.trimmed.nonEmpty else {
            throw PromoFailure("请先填写复查结论。")
        }
        if let index = releases?.indices.last {
            releases?[index].result = text
            releases?[index].reviewedAt = now
        } else {
            // Older shipped records had a version field but no release timestamp.
            var legacy = ImprovementRelease(
                market: market ?? "", appID: appID ?? "",
                target: version, version: version, date: nil)
            legacy.result = text
            legacy.reviewedAt = now
            releases = [legacy]
        }
        if reopen { try advance(to: .working) } else { stage = .reviewed }
    }
}

extension PromoResource {
    func feedbackLink(_ lang: String) -> String {
        "https://h5.aigrowpark.com/#/feedback?app=\(code)&lang=\(lang)"
    }

    var tickets: [GrowthTicket] {
        get { inbox ?? [] }
        set { inbox = newValue }
    }

    var recentReviews: ReviewSample? {
        guard let sample = reviewSample, let dest = self[.ios].destination(.ios),
            dest.id == sample.appID, dest.market == sample.market
        else { return nil }
        return sample
    }

    var pendingFeedbackCount: Int { tickets.filter { $0.stage == .inbox }.count }
    var lowRatingCount: Int { tickets.filter { $0.stage == .inbox && $0.isLowRating }.count }
    var activeImprovementCount: Int { tickets.filter(\.isActive).count }
    var dueReviewCount: Int { tickets.filter { $0.dueForReview(at: .now) }.count }

    mutating func syncWebFeedback(_ response: GrowthAPI.Feedback, at date: Date = .now) throws -> Int {
        try response.validate(for: code)
        let added = merge(response.tickets(for: code))
        feedbackSyncedAt = date
        return added
    }

    @discardableResult
    mutating func merge(_ rows: [GrowthTicket]) -> Int {
        var merged = tickets
        var byID = [String: Int]()
        for (index, ticket) in merged.enumerated() { byID[ticket.id] = index }
        var added = [GrowthTicket]()
        var seen = Set<String>()
        for source in rows where seen.insert(source.id).inserted {
            guard let index = byID[source.id] else {
                added.append(source)
                continue
            }
            // Source updates must not reset the task, its links, or the release history.
            merged[index].source = source.source
            merged[index].message = source.message
            merged[index].date = source.date
            merged[index].stars = source.stars
            merged[index].language = source.language
            merged[index].appVersion = source.appVersion
            merged[index].market = source.market
            merged[index].appID = source.appID
        }
        tickets = added + merged
        return added.count
    }

    @discardableResult
    mutating func mergeReviews(_ rows: [GrowthTicket], for destination: PromoDestination, now: Date = .now) -> Int {
        if let previous = recentReviews, previous.syncedAt > now { return 0 }
        guard let current = self[.ios].destination(.ios), current.id == destination.id,
            current.market == destination.market, current.store == destination.store
        else { return 0 }
        var ids = Set<String>()
        let page = rows.compactMap { incoming -> GrowthTicket? in
            guard incoming.id.hasPrefix("apple:"), (1...5).contains(incoming.stars ?? 0),
                !incoming.message.trimmed.isEmpty, ids.insert(incoming.id).inserted
            else { return nil }
            var item = incoming
            if let existing = tickets.first(where: { $0.id == incoming.id }),
                existing.market != nil && existing.market != current.market
                    || existing.appID != nil && existing.appID != current.id
            {
                item.id = "\(incoming.id):\(current.market):\(current.id)"
            }
            item.market = current.market
            item.appID = current.id
            return item
        }
        reviewSample = ReviewSample(
            market: current.market, appID: current.id, syncedAt: now,
            ids: page.map(\.id), positive: page.filter { ($0.stars ?? 0) >= 4 }.count)
        return merge(page)
    }

    mutating func linkFeedback(_ id: String, to taskID: String) throws {
        guard id != taskID, tickets.contains(where: { $0.id == taskID && $0.isActive }),
            let row = tickets.firstIndex(where: { $0.id == id && $0.stage == .inbox })
        else { throw PromoFailure("请从本应用中选择一项未结案的改进。") }
        tickets[row].stage = .linked
        tickets[row].parentID = taskID
    }

    mutating func unlinkFeedback(_ id: String) {
        guard let index = tickets.firstIndex(where: { $0.id == id && $0.stage == .linked }) else { return }
        tickets[index].parentID = nil
        tickets[index].stage = .inbox
    }

    func originals(for task: GrowthTicket) -> [GrowthTicket] {
        tickets.filter { $0.id == task.id || $0.parentID == task.id }
    }

    /// Scheduling an improvement never implies verification or publication.
    mutating func queueImprovement(_ id: String) throws {
        guard let i = tickets.firstIndex(where: { $0.id == id }),
            [.planned, .working, .testing, .verified].contains(tickets[i].stage)
        else { throw PromoFailure("请先将反馈转为待改进事项。") }
        let target = tickets[i].version.trimmed
        let listing = self[.ios]
        guard let next = Self.versionParts(target) else {
            throw PromoFailure("请填写有效的目标版本，例如 1.2.1。")
        }
        if listing.status == .live, let live = listing.releaseVersion?.trimmed,
            let current = Self.versionParts(live), !current.lexicographicallyPrecedes(next)
        {
            throw PromoFailure("目标版本应高于在售版本 \(live)。")
        }
        var plan = listing.plan ?? ReleasePlan()
        guard plan.phase != .deferred else { throw PromoFailure("排期已暂缓，请先在上架页恢复。") }
        let existing = plan.version.trimmed
        guard existing.isEmpty || existing == target else {
            throw PromoFailure("已有排期 \(existing)，请采用该版本或先在上架页调整排期。")
        }
        if existing.isEmpty {
            plan.version = target
            self[.ios].nextRelease = plan
        }
        tickets[i].version = target
    }

    private static func versionParts(_ version: String) -> [Int]? {
        guard version.range(of: #"^[0-9]+(\.[0-9]+){0,2}$"#, options: .regularExpression) != nil else {
            return nil
        }
        var parts = [0, 0, 0]
        for (i, part) in version.split(separator: ".").enumerated() {
            guard let n = Int(part) else { return nil }
            parts[i] = n
        }
        return parts
    }
}
