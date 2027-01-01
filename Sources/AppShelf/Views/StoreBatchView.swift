import SwiftUI
import UniformTypeIdentifiers

struct StoreBatchView: View {
    let store: LibraryStore
    let studio: PromoStudio
    @Environment(\.dismiss) private var dismiss
    @State private var checked: Set<UUID> = []
    @State private var regions = "cn,us"
    @State private var confirm = false
    @State private var message = ""
    @State private var initialized = false
    private var model: PromoWorkspace { studio.main }
    private var matcher: StoreMatcher { model.matching }
    private var products: [Product] { store.products.filter(\.iosCandidate) }
    private var candidates: [Product] { products.filter { checked.contains($0.id) } }
    private var markets: [String] {
        var seen = Set<String>()
        return regions.lowercased().split(whereSeparator: { ",， ".contains($0) })
            .map(String.init).filter { seen.insert($0).inserted }
    }
    private var valid: Bool {
        let allowed = Set(Locale.Region.isoRegions.map { $0.identifier.lowercased() })
        return !markets.isEmpty && markets.count <= 5 && markets.allSatisfy { $0.count == 2 && allowed.contains($0) }
    }
    private var applicable: [Product] {
        candidates.filter { p in
            guard let rows = matcher.rows[p.id] else { return false }
            return rows.contains { $0.bundleID == p.bundleID && $0.error == nil }
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("匹配 App Store · \(products.count) 款 iOS 应用").font(.title2.bold())
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("仅向 Apple 发送已勾选的包标识和地区。精确匹配才登记在售，未查到的新应用进入待核实队列。")
                .foregroundStyle(.secondary)
            HStack {
                Button(checked.isEmpty ? "全选" : "取消全选") {
                    checked = checked.isEmpty ? Set(products.filter { !$0.bundleID.isEmpty }.map(\.id)) : []
                }
                TextField("cn,us", text: $regions).textFieldStyle(.roundedBorder).frame(width: 106)
                    .help("依次查询 1 至 5 个地区。已登记应用优先保留原地区。")
                if !valid { Text("请用逗号分隔两位地区码").foregroundStyle(.orange) }
                Spacer()
                if matcher.running {
                    ProgressView(value: Double(matcher.done), total: Double(max(1, matcher.total))).frame(width: 100)
                    Text("\(matcher.done)/\(matcher.total) · \(matcher.current)").lineLimit(1)
                }
            }.disabled(matcher.running)
            List(products) { p in
                HStack(spacing: 12) {
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { checked.contains(p.id) },
                            set: { value in
                                if value { checked.insert(p.id) } else { checked.remove(p.id) }
                            })
                    ).labelsHidden().accessibilityLabel("选择" + p.name).disabled(matcher.running || p.bundleID.isEmpty)
                    ShelfIcon(product: p, side: 30)
                    VStack(alignment: .leading) {
                        Text(p.name).fontWeight(.medium)
                        Text(p.bundleID.nonEmpty ?? "缺少包标识").foregroundStyle(.secondary).font(.caption)
                    }
                    Spacer()
                    if let rows = matcher.rows[p.id]
                        ?? model.book.entry(p.id)?[.ios].checks?.values.sorted(by: { $0.market < $1.market })
                    {
                        VStack(alignment: .trailing) {
                            ForEach(rows, id: \.market) { r in
                                let result = r.match.map { "\($0.trackName) · \($0.version) · \($0.ratingLabel)" }
                                Text(
                                    r.market.uppercased() + "　"
                                        + (r.bundleID != p.bundleID ? "包标识已变更" : (result ?? r.error ?? "未查到"))
                                )
                                .font(.callout).foregroundStyle(result == nil ? Color.secondary : .primary).lineLimit(1)
                            }
                        }
                    }
                }.padding(.vertical, 3)
            }
            Text(matcher.summary.nonEmpty ?? message.nonEmpty ?? "优先显示本轮结果，关闭后继续查询。查询失败不会判为下架，原有版本和推广资格保持不变。")
                .foregroundStyle(.secondary).font(.callout)
            HStack {
                if matcher.running {
                    Button("停止查询") { matcher.stop() }
                } else {
                    Button("查询所选 \(candidates.count) 款") {
                        message = ""
                        matcher.start(candidates, markets: markets)
                    }
                    .disabled(!valid || candidates.isEmpty)
                    Button("同步在售评论") { matcher.refreshReviews(candidates, in: model) }
                        .disabled(
                            !candidates.contains { model.book.entry($0.id)?[.ios].publicLink(for: $0.bundleID) != nil })
                    Button("导出反馈名册…") { exportNames() }
                        .help("仅导出勾选应用的公开码和名称，作为反馈服务私有目录的 apps.json。")
                        .disabled(!candidates.contains { model.book.entry($0.id) != nil })
                    let failed = candidates.filter { matcher.rows[$0.id]?.contains { $0.error != nil } == true }
                    if !failed.isEmpty {
                        Button("仅重试失败 \(failed.count) 款") { matcher.start(failed, markets: markets, retry: true) }
                            .disabled(!valid)
                    }
                }
                Spacer()
                Button("采用 \(applicable.count) 款查询结果") { confirm = true }
                    .buttonStyle(.borderedProminent).disabled(
                        applicable.isEmpty || matcher.running || model.busy || !model.ready)
            }.controlSize(.small)
        }
        .padding(22).frame(width: 760, height: 565)
        .onAppear {
            if !initialized {
                checked = Set(products.filter { !$0.bundleID.isEmpty }.map(\.id))
                initialized = true
            }
        }
        .alert("将选定结果写入本机应用架？", isPresented: $confirm) {
            Button("取消", role: .cancel) {}
            Button("采用结果") { applyResults() }
        } message: {
            Text("仅会更新本机草稿，不会提审或发布。不同商店身份、已下架和单独变更地区的记录须打开详情确认。")
        }
    }

    private func applyResults() {
        matcher.summary = ""
        var next = model.book
        var live = 0
        var needs = 0
        for product in applicable {
            guard let rows = matcher.rows[product.id] else { continue }
            next.register(rows, product: product)
            let value = next.entry(product.id)?[.ios]
            if let url = value?.publicLink(for: product.bundleID),
                rows.contains(where: {
                    $0.market == value?.market && $0.match.map { url.lastPathComponent == "id\($0.trackId)" } == true
                })
            {
                live += 1
            } else {
                needs += 1
            }
        }
        model.book = next
        message = "已确认 \(live) 款在售 · \(needs) 款待核实。请在上架队列或详情中查看。"
        matcher.rows = [:]
    }

    private func exportNames() {
        let names = Dictionary(
            uniqueKeysWithValues: candidates.compactMap { product -> (String, String)? in
                guard let entry = model.book.entry(product.id) else { return nil }
                return (entry.code, entry.name)
            })
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "apps.json"
        panel.message = "将导出 \(names.count) 款应用的公开码和名称，部署时请放在反馈服务的私有数据目录。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        matcher.summary = ""
        do {
            try JSONSerialization.data(withJSONObject: names, options: [.prettyPrinted, .sortedKeys]).write(
                to: url, options: .atomic)
            message = "已导出 \(names.count) 款应用的反馈名册"
        } catch { message = error.localizedDescription }
    }
}
