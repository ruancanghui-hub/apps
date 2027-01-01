import SwiftUI

struct ImprovementList: View {
    let product: Product
    @Binding var resource: PromoResource
    let studio: PromoStudio
    @Binding var focusedTask: String?
    @State private var all = false
    @State private var version = ""
    @State private var priority = ""

    private var visible: [GrowthTicket] {
        resource.tickets.filter {
            guard $0.isTask else { return false }
            if $0.id == focusedTask { return true }
            return (all || $0.isActive) && (priority.isEmpty || $0.priority == priority)
                && (version.isEmpty || $0.version == version || $0.releases?.contains { $0.version == version } == true)
        }.sorted {
            rank($0) < rank($1)
        }
    }

    private func rank(_ ticket: GrowthTicket) -> Int {
        if ticket.id == focusedTask { return 0 }
        if ticket.dueForReview(at: .now) { return 1 }
        if ticket.stage == .reviewed { return 5 }
        return ticket.priority == "紧急" ? 2 : (ticket.priority == "低" ? 4 : 3)
    }

    private var versions: [String] {
        let values = resource.tickets.flatMap { [$0.version] + ($0.releases?.map(\.version) ?? []) }
        return Set(values.filter { !$0.isEmpty }).sorted { $0.localizedStandardCompare($1) == .orderedDescending }
    }

    var body: some View {
        Section("版本与改进") {
            HStack {
                Text("待跟进 \(resource.activeImprovementCount) · 到期复查 \(resource.dueReviewCount)")
                Spacer()
                Button("核对上架进度") { studio.growthPage = 0 }
            }
            HStack {
                Picker("版本", selection: $version) {
                    Text("全部版本").tag("")
                    ForEach(versions, id: \.self) { Text($0) }
                }.labelsHidden()
                Picker("优先级", selection: $priority) {
                    Text("全部优先级").tag("")
                    ForEach(["紧急", "普通", "低"], id: \.self) { Text($0) }
                }.labelsHidden()
                Toggle("含已复查", isOn: $all)
            }
            .onChange(of: version) { focusedTask = nil }
            .onChange(of: priority) { focusedTask = nil }
            .onChange(of: all) { focusedTask = nil }
            if !version.isEmpty {
                let notes = visible.filter {
                    $0.stage == .verified || $0.releases?.contains { $0.version == version } == true
                }
                .compactMap { $0.summary?.trimmed.nonEmpty }
                if !notes.isEmpty {
                    DisclosureGroup("版本说明草稿 · \(notes.count) 项") {
                        let text = notes.map { "• " + $0 }.joined(separator: "\n")
                        Text(text).textSelection(.enabled)
                        Button("复制草稿") { studio.main.copy(text) }
                            .disabled(ToolInstallation.containsSensitiveText(text))
                    }
                }
            }
            if visible.isEmpty {
                Text("没有匹配的改进。可从反馈中选择「转为改进」。").foregroundStyle(.secondary)
                Button("查看反馈") { studio.growthPage = 2 }
            }
        }
        ForEach(visible) { task in
            ImprovementEditor(
                product: product, resource: $resource,
                ticket: Binding(
                    get: { resource.tickets.first { $0.id == task.id } ?? task },
                    set: { value in
                        if let index = resource.tickets.firstIndex(where: { $0.id == task.id }) {
                            resource.tickets[index] = value
                        }
                    }),
                studio: studio)
        }
    }
}

private struct ImprovementEditor: View {
    let product: Product
    @Binding var resource: PromoResource
    @Binding var ticket: GrowthTicket
    let studio: PromoStudio
    @Environment(\.openWindow) private var openWindow
    @State private var showHandoff = false
    @State private var delivery = ""
    @State private var review = ""
    @State private var status = ""
    private var listing: PromoListing { resource[.ios] }
    private var editable: Bool { [.planned, .working, .testing].contains(ticket.stage) }

    var body: some View {
        Section {
            HStack {
                Text(ticket.stage.rawValue).font(.headline).foregroundStyle(Color.accentColor)
                Spacer()
                Picker("优先级", selection: $ticket.priority) {
                    ForEach(["紧急", "普通", "低"], id: \.self) { Text($0) }
                }.fixedSize().disabled(!editable)
            }
            originals
            TextField(
                "问题摘要",
                text: Binding(
                    get: { ticket.summary ?? "" }, set: { ticket.summary = $0 }), axis: .vertical
            )
            .disabled(!editable)
            TextField("复现步骤与改进方案", text: $ticket.action, axis: .vertical)
                .disabled(!editable)
            TextField(
                "验收标准",
                text: Binding(
                    get: { ticket.acceptance ?? "" }, set: { ticket.acceptance = $0 }), axis: .vertical
            )
            .disabled(!editable)
            HStack {
                TextField("目标版本", text: $ticket.version)
                    .onChange(of: ticket.version) { status = "" }
                if editable, let plan = listing.plan?.version.trimmed.nonEmpty {
                    Button("采用排期 \(plan)") { ticket.version = plan }
                }
            }.disabled(!editable)
            if editable || ticket.stage == .verified { schedule }
            if let releases = ticket.releases {
                ForEach(releases.indices, id: \.self) { index in
                    let row = releases[index]
                    VStack(alignment: .leading, spacing: 4) {
                        Text(
                            "计划 \(row.target.nonEmpty ?? "未填") · 实际 \(row.version.nonEmpty ?? "未记录") · \(row.market.uppercased())"
                        )
                        if let result = row.result {
                            Text("复查结果 · \(result)").textSelection(.enabled)
                        } else if let date = row.nextReview {
                            Text("复查日期 · \(date.formatted(date: .abbreviated, time: .omitted))")
                        }
                    }.foregroundStyle(.secondary)
                }
            }
            actions
            if !status.isEmpty { Text(status).foregroundStyle(.orange) }
        }
        .sheet(isPresented: $showHandoff) { handoff }
    }

    @ViewBuilder private var originals: some View {
        let rows = resource.originals(for: ticket)
        if rows.count == 1 {
            TicketOriginal(ticket: ticket)
        } else {
            DisclosureGroup("关联反馈 · \(rows.count) 条") {
                ForEach(rows) { row in
                    TicketOriginal(ticket: row)
                    if row.parentID != nil {
                        Button("解除关联并重新评估") { resource.unlinkFeedback(row.id) }
                    }
                }
            }
        }
    }

    private func update(_ operation: (inout GrowthTicket) throws -> Void) {
        do {
            var edited = ticket
            try operation(&edited)
            ticket = edited
            status = ""
        } catch { status = error.localizedDescription }
    }

    private func step(_ label: String, to next: TicketStage) -> some View {
        Button(label) { update { try $0.advance(to: next) } }
    }

    @ViewBuilder private var schedule: some View {
        let target = ticket.version.trimmed
        HStack {
            if listing.plan?.phase == .deferred {
                Text("排期已暂缓，请先在上架页恢复。").foregroundStyle(.secondary)
            } else if !target.isEmpty, let plan = listing.plan, plan.version.trimmed == target {
                Text("已排入 \(target) · \(plan.phase.rawValue)").foregroundStyle(.secondary)
            } else if let existing = listing.plan?.version.trimmed.nonEmpty {
                Text("已有排期 \(existing)，可采用此版本或在上架页调整。").foregroundStyle(.secondary)
            } else if !target.isEmpty && (listing.status != .live || target != listing.releaseVersion?.trimmed) {
                Button("将 \(target) 加入上架队列") {
                    do {
                        try resource.queueImprovement(ticket.id)
                        status = ""
                        studio.growthPage = 0
                    } catch { status = error.localizedDescription }
                }.help("仅安排目标版本，不会变更改进进度或发布应用。")
            } else if editable {
                Text("填写高于在售版的目标版本即可排期。").foregroundStyle(.secondary)
            }
            Spacer()
            Button("前往上架") { studio.growthPage = 0 }
        }
    }

    @ViewBuilder private var actions: some View {
        if editable {
            HStack {
                Button("继续开发…", systemImage: "arrow.up.forward.app") { showHandoff = true }
                    .disabled(ticket.summary?.trimmed.nonEmpty == nil)
                    .help("填写摘要后，先预览脱敏交接单，再进入工程。")
                Spacer()
                switch ticket.stage {
                case .planned: step("开始处理", to: .working)
                case .working: step("提交验证", to: .testing)
                case .testing:
                    step("验证未通过", to: .working)
                    step("验证通过", to: .verified)
                default: EmptyView()
                }
            }
        } else if ticket.stage == .verified {
            if !listing.needsCheck, listing.publicLink(for: product.bundleID) != nil,
                let live = listing.releaseVersion?.trimmed.nonEmpty
            {
                Text("核对 \(listing.market.uppercased()) 在售版 \(live) 已包含本次修复，再输入实际版本。")
                HStack {
                    TextField("实际发布版本", text: $delivery)
                    Button("确认随该版本发布") {
                        update { try $0.confirmRelease(listing, version: delivery) }
                    }.disabled(delivery.trimmed != live)
                }
            } else {
                Text("请先在上架页核实在售链接、地区与实际版本。").foregroundStyle(.secondary)
            }
            step("返回处理", to: .working)
        } else if ticket.stage == .shipped {
            TextField("复查结论或复发原因", text: $review, axis: .vertical)
            HStack {
                Button("完成复查") { update { try $0.recordReview(review, reopen: false) } }
                Button("问题复发，重新处理") { update { try $0.recordReview(review, reopen: true) } }
            }.disabled(review.trimmed.isEmpty)
        } else if ticket.stage == .reviewed {
            step("重开改进", to: .working)
        }
    }

    private var handoff: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("开发交接 · \(product.name)").font(.title2.bold())
            Text("只包含手动整理的摘要、目标版本、方案和验收标准。请确认没有私人信息。")
                .foregroundStyle(.secondary)
            ScrollView {
                Text(ticket.handoff).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
            let sensitive = ToolInstallation.containsSensitiveText(ticket.handoff)
            if sensitive { Text("请先移除疑似凭据信息。").foregroundStyle(.red) }
            HStack {
                Button("返回修改") { showHandoff = false }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("复制交接单") { studio.main.copy(ticket.handoff) }.disabled(sensitive)
                if product.active != nil {
                    Button("复制并打开继续开发") {
                        studio.main.copy(ticket.handoff)
                        showHandoff = false
                        openWindow(id: "resume", value: product.id)
                    }.disabled(sensitive)
                }
            }
            Text("在开发窗口的任务框粘贴，原草稿将保留。不会自动发送。")
                .font(.callout).foregroundStyle(.secondary)
        }.padding(22).frame(width: 530, height: 360)
    }
}
