import Charts
import SwiftUI

struct TrafficSummary: View {
    let resource: PromoResource
    let studio: PromoStudio
    private var model: PromoWorkspace { studio.main }
    private var book: PromoNotebook { model.book }
    private var dashboard: TrafficDashboard { model.traffic }
    private var source: String { resource.key(.ios) }
    @Environment(\.openWindow) private var openWindow
    @State private var check = ""
    @State private var checking = false
    @State private var pauseSource: Bool?

    var body: some View {
        Section("App Store · 推荐管理") {
            let current = book.latest
            let visible = model.build.catalog.applying(current?.pointer)
            let choices = visible.views[source]?.flatMap(\.items) ?? []
            if let risk = book.promoRisk(for: resource) {
                Label(risk, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            if !book.online {
                Text("当前为本地站点。预览和本地发布不计入线上流量，也不能暂停线上内容。").foregroundStyle(.secondary)
            }
            HStack {
                Button(choices.isEmpty ? "核对互推资格" : "单独调整此入口") {
                    if choices.isEmpty {
                        model.selection = resource.id
                        studio.request = UUID()
                        present(.resources)
                    } else {
                        present(.plan)
                    }
                }
                if choices.count > 1 {
                    Menu("置顶至草稿") {
                        ForEach(choices.dropFirst(), id: \.self) { code in
                            Button(visible.items[code]?.name ?? code) {
                                let preview = model.build.catalog.applying(book.latest?.pointer)
                                guard model.book.draft.pin(code, for: source, in: preview) else {
                                    check = "推荐已变化，请重新核对候选。"
                                    return
                                }
                                present(.plan)
                            }
                        }
                    }.fixedSize()
                }
                Spacer()
                Button("预览与发布") { present(.publish) }
            }
            if let first = choices.first, let name = visible.items[first]?.name {
                Text("草稿首位 · \(name)　共 \(choices.count) 款。更改排序须确认发布才生效。")
            }
            HStack {
                Button(checking ? "核验中…" : "只读核验\(book.online ? "线上" : "本地")清单") {
                    Task { await verify() }
                }.disabled(checking)
                if let current {
                    Spacer()
                    if current.catalog.views[source] != nil {
                        pauseButton(
                            origin: true, blocked: current.pointer.blockedSources.contains(source),
                            verified: current.verified)
                    }
                    if current.catalog.items[resource.code]?.destinations[PromoChannel.ios.rawValue] != nil {
                        pauseButton(
                            origin: false, blocked: current.pointer.blockedItems.contains(source),
                            verified: current.verified)
                    }
                }
            }
            if !check.isEmpty { Text(check).font(.callout).textSelection(.enabled) }
            if !model.error.isEmpty {
                Text(model.error).foregroundStyle(.red).textSelection(.enabled)
            }
        }
        .onChange(of: book.endpoint) { check = "" }
        .confirmationDialog(
            "确定暂停\(book.online ? "线上" : "本地")「\(resource.name)」的\(pauseSource == true ? "入口" : "被推荐资格")？",
            isPresented: Binding(get: { pauseSource != nil }, set: { if !$0 { pauseSource = nil } }),
            titleVisibility: .visible
        ) {
            Button("立即暂停", role: .destructive) {
                if let origin = pauseSource {
                    check = ""
                    model.error = ""
                    model.restrict(source, source: origin, pause: true)
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只暂停所选方向，另一方向不变。请等待回读核验，未核验前旧页面仍可能展示。")
        }
        Section("App Store · 互推流量") {
            HStack {
                Button(dashboard.loading ? "正在读取…" : "读取互推流量", systemImage: "chart.bar") {
                    guard book.online, let root = PromoNotebook.site(book.address) else { return }
                    Task { await dashboard.refresh(root: root) }
                }.disabled(dashboard.loading || !book.online || PromoNotebook.site(book.address) == nil)
                Spacer()
                if let entry = dashboard.snapshot, entry.endpoint == book.endpoint {
                    Text("上次成功 · " + entry.date.formatted()).font(.caption).foregroundStyle(.secondary)
                }
            }
            if !dashboard.error.isEmpty { Text(dashboard.error).foregroundStyle(.orange) }
            if let entry = dashboard.snapshot, entry.endpoint == book.endpoint {
                TrafficReport(
                    report: TrafficWindow(rows: entry.rows, code: resource.code, asOf: entry.date),
                    resources: book.draft.resources,
                    hint: dashboard.opportunity(for: resource.code, endpoint: book.endpoint))
            } else {
                Text(
                    book.online
                        ? "尚无可用统计。读取后可查看近 30 天的访问和双向点击。"
                        : "正式站点和读取凭据就绪后，可查看真实访问与点击。"
                )
                .foregroundStyle(.secondary)
            }
            Text("重复点击可能计入，丢报可能漏计。商店到达和首次下载需单独核对 Apple 报表。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func present(_ page: PromoPage) {
        guard !studio.current.busy else { return }
        studio.present(page)
        model.scope = source
        model.source = source
        model.channel = .ios
        model.proof = false
        openWindow(id: "promotion")
    }

    @ViewBuilder
    private func pauseButton(origin: Bool, blocked: Bool, verified: Bool) -> some View {
        let label = origin ? "入口" : "被推荐"
        if !verified {
            Text(label + "待核验").foregroundStyle(.orange)
        } else if blocked {
            Button(label + "已暂停") { present(.publish) }.help("在预览与发布中核对后恢复")
        } else {
            Button("暂停" + label + "…") { pauseSource = origin }.foregroundStyle(.orange)
        }
    }

    private func verify() async {
        let endpoint = book.endpoint
        checking = true
        check = ""
        defer { checking = false }
        do {
            let service = try await model.service(write: false)
            guard let pointer = try await service.current() else { throw PromoFailure("此站点尚无已发布清单。") }
            let catalog = try await service.verify(pointer)
            guard endpoint == book.endpoint else { return }
            let count = catalog.applying(pointer).views[source]?.flatMap(\.items).count ?? 0
            check = "已核验 \(pointer.version) · 此入口可见 \(count) 款。"
            if pointer != book.latest?.pointer || book.latest?.verified != true {
                check += " 请到「预览与发布」读取最新记录。"
            }
        } catch {
            if endpoint == book.endpoint { check = "未通过核验 · " + error.localizedDescription }
        }
    }
}

private struct TrafficReport: View {
    let report: TrafficWindow
    let resources: [PromoResource]
    let hint: String?
    @State private var monthly = false
    private var period: ArraySlice<TrafficWindow.Day> { monthly ? report.days[...] : report.week }

    var body: some View {
        let views = period.reduce(0) { $0 + $1.views }
        let clicks = period.reduce(0) { $0 + $1.outgoing }
        let received = period.reduce(0) { $0 + $1.incoming }
        let ratio = views == 0 ? "—" : String(format: "%.2f", Double(clicks) / Double(views))
        Picker("UTC", selection: $monthly) {
            Text("最近 7 个完整日").tag(false)
            Text("近 30 天（含同步当日）").tag(true)
        }.pickerStyle(.segmented)
        VStack(alignment: .leading, spacing: 8) {
            Text("\(period.first?.id ?? "") 至 \(period.last?.id ?? "") · UTC").font(.caption).foregroundStyle(
                .secondary)
            HStack {
                measure("作品页访问", views)
                measure("带给其他应用", clicks)
                measure("其他应用带来", received)
            }
            Text("每次访问点击 \(ratio)").font(.callout)
            if !monthly {
                if let change = report.change {
                    Text("前 7 日访问 \(report.before) · \(change)").font(.callout)
                } else {
                    Text("需要连续 14 个完整 UTC 日。采集覆盖不足时只列已记录数。").foregroundStyle(.secondary)
                }
                if let hint {
                    Label(hint + "，可检查推荐首位", systemImage: "arrow.up.right.circle.fill")
                        .foregroundStyle(.teal)
                }
            }
        }.monospacedDigit()
        Chart(Array(period)) { day in
            if day.covered || day.views > 0 {
                BarMark(x: .value("日期", String(day.id.suffix(5))), y: .value("访问", day.views))
                    .foregroundStyle(Color.accentColor)
            }
        }
        .chartXScale(domain: period.map { String($0.id.suffix(5)) })
        .chartXAxis {
            AxisMarks(
                values: period.enumerated().compactMap { i, day in
                    i % (monthly ? 6 : 2) == 0 ? String(day.id.suffix(5)) : nil
                }
            ) { AxisValueLabel() }
        }
        .frame(height: 108)
        .accessibilityLabel("作品页访问趋势")
        DisclosureGroup("逐日访问与双向点击") {
            Grid(horizontalSpacing: 15, verticalSpacing: 5) {
                GridRow {
                    Text("UTC 日期")
                    Text("访问")
                    Text("带出")
                    Text("带入")
                    Text("源站覆盖")
                }
                ForEach(period.reversed()) { day in
                    GridRow {
                        Text(day.id)
                        Text(day.covered || day.views > 0 ? "\(day.views)" : "—")
                        Text(day.covered || day.outgoing > 0 ? "\(day.outgoing)" : "—")
                        Text(day.incoming > 0 ? "\(day.incoming)" : "—")
                        Text(day.covered ? "全天" : "未确认")
                    }
                }
            }.font(.callout.monospacedDigit()).padding(.vertical, 8)
            Text("— 表示没有可确认的计数。覆盖按源站每 5 分钟的可用性采样，不能排除网络丢报。")
                .foregroundStyle(.secondary)
        }
        DisclosureGroup("各应用点击排行") {
            ranking("带给其他应用", .sent)
            ranking("其他应用带来", .received)
            ranking("全架导流", .all)
        }
    }

    private func measure(_ title: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.callout).foregroundStyle(.secondary)
            Text("\(value)").font(.title2.weight(.semibold))
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func ranking(_ title: String, _ direction: TrafficWindow.Direction) -> some View {
        let values = report.ranking(direction, monthly: monthly)
        return VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            if values.isEmpty { Text("暂无点击记录").foregroundStyle(.secondary) }
            ForEach(values, id: \.key) { item in
                LabeledContent(resources.first { $0.code == item.key }?.name ?? item.key, value: "\(item.value) 次")
            }
        }.padding(.vertical, 6)
    }
}
