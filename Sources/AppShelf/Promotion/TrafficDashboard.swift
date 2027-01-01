import Foundation
import Observation

/// The server uses UTC date buckets. A missing bucket can mean an outage.
/// Only the server's full-day coverage flag allows a comparison or a real zero.
struct TrafficWindow {
    struct Day: Identifiable {
        let id: String
        var views = 0
        var outgoing = 0
        var incoming = 0
        var covered = false
    }

    let days: [Day]
    let recent: [TrafficRow]
    let month: [TrafficRow]
    let code: String
    var week: ArraySlice<Day> { days[22..<29] }
    var previous: ArraySlice<Day> { days[15..<22] }
    var complete: Bool { days[15..<29].allSatisfy(\.covered) }
    var before: Int { previous.reduce(0) { $0 + $1.views } }
    var now: Int { week.reduce(0) { $0 + $1.views } }
    var change: String? {
        guard complete else { return nil }
        guard before > 0 else { return now > 0 ? "新增访问" : "暂无访问" }
        return String(format: "%+.1f%%", Double(now - before) * 100 / Double(before))
    }
    var opportunity: String? {
        guard let change, before >= 20, now - before >= 10, Double(now - before) / Double(before) >= 0.3
        else { return nil }
        return "作品页访问 \(before) → \(now) · \(change)"
    }

    init(rows: [TrafficRow], code: String, asOf date: Date) {
        self.code = code
        let source = code + "/ios-main"
        let buckets = (-29...0).map { offset in
            Day(id: Self.utcDay(date.addingTimeInterval(86400 * Double(offset))))
        }
        var grouped = Dictionary(uniqueKeysWithValues: buckets.map { ($0.id, $0) })
        let filtered = rows.filter { $0.source.hasSuffix("/ios-main") && grouped[$0.day] != nil }
        for row in filtered {
            if row.source == source {
                if row.target.isEmpty {
                    grouped[row.day]?.views += row.total
                    grouped[row.day]?.covered = row.covered == true
                } else {
                    grouped[row.day]?.outgoing += row.total
                }
            } else if row.target == code {
                grouped[row.day]?.incoming += row.total
            }
        }
        days = buckets.map { grouped[$0.id] ?? $0 }
        recent = filtered.filter { $0.day >= buckets[22].id && $0.day < buckets[29].id }
        month = filtered
    }

    static func utcDay(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle().year().month().day())
    }

    enum Direction { case sent, received, all }
    func ranking(_ direction: Direction, monthly: Bool) -> [(key: String, value: Int)] {
        var counts: [String: Int] = [:]
        for row in monthly ? month : recent where !row.target.isEmpty && row.total > 0 {
            let origin = String(row.source.prefix { $0 != "/" })
            switch direction {
            case .received where row.target == code: counts[origin, default: 0] += row.total
            case .sent where origin == code: counts[row.target, default: 0] += row.total
            case .all: counts[origin, default: 0] += row.total
            default: continue
            }
        }
        return counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
    }
}

@MainActor @Observable final class TrafficDashboard {
    struct Snapshot: Codable {
        let endpoint: String
        let date: Date
        let rows: [TrafficRow]

        func validate() throws {
            var keys = Set<String>()
            guard rows.count <= 200_000,
                rows.allSatisfy({ row in
                    row.day.range(of: #"^\d{4}-\d{2}-\d{2}\z"#, options: .regularExpression) != nil
                        && row.source.range(of: #"^[a-z0-9-]{1,64}/(ios|android)-main\z"#, options: .regularExpression)
                            != nil
                        && row.target.range(of: #"^[a-z0-9-]{0,64}\z"#, options: .regularExpression) != nil
                        && row.target != row.source.prefix(while: { $0 != "/" })
                        && (0...1_000_000_000).contains(row.total)
                        && keys.insert(row.day + "/" + row.source + "/" + row.target).inserted
                })
            else { throw PromoFailure("统计格式或计数异常。保留上次有效结果。") }
        }
    }

    private let file: URL
    private(set) var snapshot: Snapshot?
    private(set) var loading = false
    private(set) var error = ""
    private var opportunities: [String: String] = [:]

    init(folder: URL) {
        file = folder.appending(path: "Traffic.json")
    }

    func loadCache() async {
        guard snapshot == nil else { return }
        let url = file
        let result = await Task.detached(priority: .utility) { () -> Snapshot? in
            guard let data = try? Data(contentsOf: url),
                let entry = try? JSONDecoder().decode(Snapshot.self, from: data),
                entry.date <= .now, entry.date.timeIntervalSinceNow > -30 * 86400,
                (try? entry.validate()) != nil
            else { return nil }
            return entry
        }.value
        if let result, snapshot == nil { set(result) }
    }

    private func set(_ entry: Snapshot) {
        snapshot = entry
        let data = Dictionary(grouping: entry.rows.filter { $0.source.hasSuffix("/ios-main") }, by: \.source)
        opportunities.removeAll()
        for (source, rows) in data {
            let code = String(source.prefix { $0 != "/" })
            opportunities[code] = TrafficWindow(rows: rows, code: code, asOf: entry.date).opportunity
        }
    }

    func opportunity(for code: String, endpoint: String) -> String? {
        guard let snapshot, snapshot.endpoint == endpoint, error.isEmpty, !opportunities.isEmpty,
            TrafficWindow.utcDay(snapshot.date) == TrafficWindow.utcDay(.now)
        else { return nil }
        return opportunities[code]
    }

    func refresh(root: URL, read: (URL) async throws -> [TrafficRow] = GrowthAPI.traffic) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let rows = try await read(root)
            let url = file
            let entry = Snapshot(endpoint: root.absoluteString, date: .now, rows: rows)
            try await Task.detached {
                try entry.validate()
                try JSONEncoder().encode(entry).write(to: url, options: .atomic)
            }.value
            set(entry)
            error = ""
        } catch { self.error = error.localizedDescription }
    }
}

extension PromoNotebook {
    /// Changing the local listing never retracts an already published link.
    func promoRisk(for resource: PromoResource) -> String? {
        let route = resource.key(.ios)
        let listing = resource[.ios]
        let record = online ? latest : releases.first { $0.endpoint != "local" && $0.didNotActivate != true }
        guard let record else { return nil }
        let destination = record.catalog.items[resource.code]?.destinations[PromoChannel.ios.rawValue]
        let origin = record.catalog.views[route] != nil
        guard destination != nil || origin else { return nil }
        if !record.verified { return "线上变更未核验，旧页面仍可能展示" }
        let targetVisible = destination != nil && !record.pointer.blockedItems.contains(route)
        let sourceVisible = origin && !record.pointer.blockedSources.contains(route)
        guard targetVisible || sourceVisible else { return nil }
        if listing.status != .live || listing.verifiedAt == nil {
            return "在售资格需重新核对，线上仍可能展示"
        }
        if targetVisible && (!listing.target || listing.destination(.ios) != destination) {
            return "线上推荐与草稿不同，请核对或暂停"
        }
        if sourceVisible && !listing.source { return "草稿已关闭入口，线上仍可能展示" }
        return nil
    }
}

extension PromoDraft {
    /// The caller supplies the current eligible preview with emergency stops applied.
    /// Only the selected source is modified. A separate publish is always required.
    @discardableResult
    mutating func pin(_ target: String, for source: String, in preview: PromoCatalog) -> Bool {
        guard let sections = preview.views[source],
            let category = sections.first(where: { $0.items.contains(target) }),
            let first = category.items.first, sections.first?.items.first != target,
            source != target + "/ios-main", source.hasSuffix("/ios-main")
        else { return false }
        var override = self[source: source]
        override.first = category.category
        if first != target { override.move(target, relativeTo: first, after: false) }
        self[source: source] = override
        return true
    }
}
