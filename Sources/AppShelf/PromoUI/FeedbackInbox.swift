import SwiftUI

private enum InboxFilter: String, CaseIterable {
    case pending = "待评估"
    case assigned = "已关联"
    case closed = "已搁置"
    case sample = "近期样本"
    case all = "全部"

    func includes(_ ticket: GrowthTicket, sample: ReviewSample?) -> Bool {
        switch self {
        case .pending: ticket.stage == .inbox
        case .assigned: ticket.isTask || ticket.stage == .linked
        case .closed: ticket.stage == .closed
        case .sample: sample?.ids.contains(ticket.id) == true
        case .all: true
        }
    }
}

private enum FeedbackSource: String, CaseIterable {
    case all = "全部来源"
    case store = "App Store"
    case web = "网页反馈"
    case manual = "手工录入"

    func includes(_ ticket: GrowthTicket) -> Bool {
        switch self {
        case .all: true
        case .store: ticket.source.hasPrefix("App Store")
        case .web: ticket.source.hasPrefix("H5")
        case .manual: !ticket.id.hasPrefix("apple:") && !ticket.id.hasPrefix("h5:")
        }
    }
}

struct FeedbackInbox: View {
    @Binding var resource: PromoResource
    let studio: PromoStudio
    let bundle: String
    @Binding var focused: String?
    let openTask: (String) -> Void
    @State private var filter = InboxFilter.all
    @State private var source = FeedbackSource.all
    @State private var language = ""
    @State private var stars = 0
    @State private var query = ""
    @State private var user = ""
    @State private var password = ""
    @State private var showWeb = true
    @State private var loading = false
    @State private var job: Task<Void, Never>?
    @State private var status = ""
    @State private var message = ""
    @State private var manualSource = "App Store"
    @State private var manualLanguage = ""
    @State private var manualStars = 0
    @State private var shelve: GrowthTicket?
    @State private var reason = ""

    private var model: PromoWorkspace { studio.main }
    private var visible: [GrowthTicket] {
        if let focused { return resource.tickets.filter { $0.id == focused } }
        let sample = resource.recentReviews
        return resource.tickets.filter {
            filter.includes($0, sample: sample) && source.includes($0)
                && (language.isEmpty || $0.language == language)
                && (stars == 0 || (stars == -1 ? $0.isLowRating : $0.stars == stars))
                && (query.trimmed.isEmpty || $0.message.localizedCaseInsensitiveContains(query.trimmed))
        }.sorted { lhs, rhs in
            if (lhs.stage == .inbox) != (rhs.stage == .inbox) { return lhs.stage == .inbox }
            return lhs.date > rhs.date
        }
    }

    private func resetFilters(_ next: InboxFilter) {
        focused = nil
        filter = next
        source = .all
        stars = 0
        language = ""
        query = ""
    }

    var body: some View {
        Section {
            reviewSync
            DisclosureGroup("双语网页反馈 · \(resource.code)", isExpanded: $showWeb) { webSync }
            DisclosureGroup("手动补录") { manual }
            if loading { ProgressView().controlSize(.small) }
            if !status.isEmpty { Text(status).textSelection(.enabled) }
        }
        let rows = visible
        Section("反馈收件箱 · 显示 \(rows.count) 条 · 共 \(resource.pendingFeedbackCount) 条待评估") {
            if focused != nil {
                Button("返回本应用全部反馈") { resetFilters(.all) }
            } else {
                controls
            }
            if rows.isEmpty {
                Text("当前条件下没有反馈。同步商店或网页反馈，或切换到全部记录。")
                    .foregroundStyle(.secondary)
            }
            ForEach(rows) { ticket in
                VStack(alignment: .leading, spacing: 8) {
                    TicketOriginal(ticket: ticket)
                    feedbackActions(ticket)
                }.padding(.vertical, 4)
            }
        }
        .onDisappear { job?.cancel() }
        .alert(
            "搁置反馈", isPresented: Binding(get: { shelve != nil }, set: { if !$0 { shelve = nil } }),
            presenting: shelve
        ) { ticket in
            TextField("搁置原因", text: $reason)
            Button("取消", role: .cancel) {}
            Button("搁置") {
                guard let row = resource.tickets.firstIndex(where: { $0.id == ticket.id && $0.stage == .inbox }),
                    !reason.trimmed.isEmpty
                else { return }
                resource.tickets[row].shelvedReason = reason.trimmed
                resource.tickets[row].stage = .closed
            }.disabled(reason.trimmed.isEmpty)
        }
    }

    @ViewBuilder private var controls: some View {
        Picker("状态", selection: $filter) {
            ForEach(InboxFilter.allCases, id: \.self) { Text($0.rawValue) }
        }.pickerStyle(.segmented).labelsHidden()
        HStack {
            Picker("来源", selection: $source) {
                ForEach(FeedbackSource.allCases, id: \.self) { Text($0.rawValue) }
            }
            languagePicker($language, label: "全部语言")
            Picker("星级", selection: $stars) {
                Text("全部星级").tag(0)
                Text("低分 1–2 星").tag(-1)
                ForEach(1...5, id: \.self) { Text("\($0) 星").tag($0) }
            }
            Button("重置") { resetFilters(.all) }
        }.labelsHidden()
        TextField("搜索反馈原文", text: $query).textFieldStyle(.roundedBorder)
    }

    private func languagePicker(_ selection: Binding<String>, label: String) -> some View {
        Picker("语言", selection: selection) {
            Text(label).tag("")
            Text("中文").tag("zh")
            Text("English").tag("en")
        }
    }

    @ViewBuilder private var reviewSync: some View {
        let dest = resource[.ios].publicLink(for: bundle) == nil ? nil : resource[.ios].destination(.ios)
        HStack {
            Button("同步 App Store 评论", systemImage: "arrow.clockwise") {
                if let dest {
                    let app = resource.id
                    let started = Date()
                    run {
                        let reviews = try await GrowthAPI.reviews(dest)
                        try Task.checkCancellation()
                        guard resource.id == app, studio.growthSelection == app,
                            (resource.recentReviews?.syncedAt ?? .distantPast) <= started
                        else { throw PromoFailure("已切换应用或有更新的评论。") }
                        guard resource[.ios].destination(.ios) == dest else {
                            throw PromoFailure("商店信息已变化，请重新读取。")
                        }
                        let n = resource.mergeReviews(reviews, for: dest)
                        resetFilters(.sample)
                        return reviews.isEmpty ? "本页暂无文字评论，已保留历史。" : "已更新最近一页，新增 \(n) 条。"
                    }
                }
            }.disabled(loading || dest == nil)
            Spacer()
            if let dest {
                Text("\(dest.market.uppercased()) · 最近一页").foregroundStyle(.secondary)
                Link(
                    "商店后台",
                    destination: URL(
                        string: "https://appstoreconnect.apple.com/apps/\(dest.id)/distribution/ratingsResponses")!)
            } else {
                Button("先填写商店链接") { studio.growthPage = 0 }
            }
        }
        if let sample = resource.recentReviews {
            HStack {
                if sample.total > 0 {
                    let ratio = Double(sample.positive) / Double(sample.total)
                    Button(
                        "近期四五星评论 \(sample.positive)/\(sample.total) · \(ratio.formatted(.percent.precision(.fractionLength(1))))"
                    ) {
                        resetFilters(.sample)
                    }
                } else {
                    Text("最近一页暂无文字评论")
                }
                Spacer()
                Text(sample.syncedAt, format: .dateTime.month().day().hour().minute()).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var webSync: some View {
        HStack {
            ForEach(["zh", "en"], id: \.self) { lang in
                let link = resource.feedbackLink(lang)
                Button(lang == "zh" ? "复制中文链接" : "复制英文链接") { model.copy(link) }
                if let url = URL(string: link) {
                    Link(lang == "zh" ? "预览中文" : "English", destination: url)
                }
                Spacer()
            }
        }
        HStack {
            Button("复制 Flutter 反馈参数") { model.copy("--dart-define='APP_SHELF_CODE=\(resource.code)'") }
            Spacer()
            Link("新版反馈后台", destination: GrowthAPI.feedbackDashboard)
                .help("按应用、语言、时间筛选反馈和处理未归类记录")
        }
        HStack(spacing: 12) {
            Text("运营账号")
            TextField("运营账号", text: $user, prompt: Text("输入运营账号"))
                .labelsHidden().accessibilityLabel("运营账号")
            Text("运营密码")
            SecureField("运营密码", text: $password, prompt: Text("同步后清空，不保存"))
                .labelsHidden().accessibilityLabel("运营密码，不保存")
        }
        .textFieldStyle(.roundedBorder)
        HStack {
            Button("同步本应用网页反馈") {
                let secret = password
                let username = user.trimmed
                let code = resource.code
                let app = resource.id
                let started = Date()
                password = ""
                run {
                    let response = try await GrowthAPI.feedback(user: username, password: secret, code: code)
                    try Task.checkCancellation()
                    guard resource.id == app, studio.growthSelection == app,
                        (resource.feedbackSyncedAt ?? .distantPast) <= started,
                        resource.code == code
                    else { throw PromoFailure("当前应用已变化，请重试。") }
                    let n = try resource.syncWebFeedback(response)
                    resetFilters(.all)
                    source = .web
                    return "新增 \(n) 条 · \(response.unassigned ?? 0) 条待归类，请在后台核对。"
                }
            }.disabled(loading || user.trimmed.isEmpty || password.isEmpty)
            Spacer()
            if let synced = resource.feedbackSyncedAt {
                Text(synced, format: .dateTime.month().day().hour().minute()).foregroundStyle(.secondary)
            }
        }
        Text("仅导入该应用的必要字段。请在受保护的运营后台查看联系方式和截图。")
            .font(.callout).foregroundStyle(.secondary)
    }

    private func run(_ operation: @escaping @MainActor () async throws -> String) {
        loading = true
        status = ""
        job = Task { @MainActor in
            defer { loading = false }
            do { status = try await operation() } catch { status = "同步失败，已保留历史。\(error.localizedDescription)" }
        }
    }

    @ViewBuilder private var manual: some View {
        HStack {
            Picker("来源", selection: $manualSource) {
                Text("App Store").tag("App Store")
                Text("网页反馈").tag("H5")
                Text("其他").tag("其他")
            }
            languagePicker($manualLanguage, label: "未注明")
            if manualSource == "App Store" {
                Picker("评分", selection: $manualStars) {
                    Text("未注明").tag(0)
                    ForEach(1...5, id: \.self) { Text("\($0) 星").tag($0) }
                }
            }
        }
        TextField("粘贴评论或建议", text: $message, axis: .vertical).lineLimit(2...6)
        Button("加入待评估") {
            let rating = manualSource == "App Store" && manualStars > 0 ? manualStars : nil
            let text = manualSource + " · 补录" + (rating.map { " · \($0) 星" } ?? "")
            let ticket = GrowthTicket(
                source: text, message: message.trimmed,
                date: Date.now.formatted(.iso8601.year().month().day()),
                language: manualLanguage.nonEmpty, stars: rating)
            resource.tickets.insert(ticket, at: 0)
            resetFilters(.pending)
            message = ""
        }.disabled(message.trimmed.isEmpty)
    }

    @ViewBuilder private func feedbackActions(_ ticket: GrowthTicket) -> some View {
        switch ticket.stage {
        case .inbox:
            HStack {
                Button("转为改进") {
                    guard let i = resource.tickets.firstIndex(where: { $0.id == ticket.id }) else { return }
                    do {
                        try resource.tickets[i].advance(to: .planned)
                        openTask(ticket.id)
                    } catch { status = error.localizedDescription }
                }
                let tasks = resource.tickets.filter(\.isActive)
                if !tasks.isEmpty {
                    Menu("关联已有改进") {
                        ForEach(tasks) { target in
                            Button(target.title) {
                                do {
                                    try resource.linkFeedback(ticket.id, to: target.id)
                                    openTask(target.id)
                                } catch { status = error.localizedDescription }
                            }
                        }
                    }.fixedSize()
                }
                Button("搁置") {
                    reason = ""
                    shelve = ticket
                }
            }
        case .closed:
            HStack {
                Text(ticket.shelvedReason ?? "已搁置").foregroundStyle(.secondary)
                Button("重新评估") {
                    if let row = resource.tickets.firstIndex(where: { $0.id == ticket.id }) {
                        resource.tickets[row].stage = .inbox
                    }
                }
            }
        default:
            let parent = ticket.parentID ?? ticket.id
            HStack {
                Button("查看关联改进") { openTask(parent) }
                if ticket.parentID != nil {
                    Button("解除关联") { resource.unlinkFeedback(ticket.id) }
                }
            }
        }
    }
}

struct TicketOriginal: View {
    let ticket: GrowthTicket
    var body: some View {
        let labels = [ticket.source, ticket.market?.uppercased(), ticket.appVersion, ticket.date].compactMap {
            $0?.nonEmpty
        }
        VStack(alignment: .leading, spacing: 4) {
            Text(labels.joined(separator: " · ")).font(.callout.weight(.medium))
                .foregroundStyle(ticket.isLowRating ? Color.red : Color.secondary)
            Text(ticket.message).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }
}
