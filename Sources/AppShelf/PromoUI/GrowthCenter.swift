import SwiftUI

struct GrowthCenter: View {
    let store: LibraryStore
    @Bindable var studio: PromoStudio
    @State private var search = ""
    @State private var filter = "全部"
    private var model: PromoWorkspace { studio.main }
    private var products: [Product] { store.products.filter { !$0.archived } }
    private func item(_ id: UUID) -> PromoResource? { model.book.draft.resources.first { $0.id == id } }
    private var visible: [Product] {
        products.filter { product in
            guard search.isEmpty || product.name.localizedCaseInsensitiveContains(search) else { return false }
            let resource = item(product.id)
            if filter == "未登记" { return resource == nil }
            return filter == "全部" || PromoChannel.allCases.contains { resource?[$0].status.rawValue == filter }
        }
    }

    var body: some View {
        NavigationSplitView {
            VStack {
                TextField("搜索应用", text: $search).textFieldStyle(.roundedBorder)
                Picker("任一商店", selection: $filter) {
                    ForEach(["全部", "未登记"] + ReleaseStage.allCases.map(\.rawValue), id: \.self) { Text($0) }
                }
            }.padding(.horizontal)
            List(visible, selection: $studio.growthSelection) { product in
                let entry = item(product.id)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(product.name).lineLimit(1).fontWeight(.medium)
                        Spacer()
                        let count = entry?.tickets.filter { $0.stage == .inbox }.count ?? 0
                        if count > 0 { Text("\(count) 条待评估").font(.caption) }
                    }
                    Text(
                        entry.map { "iOS \($0[.ios].status.rawValue) · Play \($0[.android].status.rawValue)" } ?? "未登记"
                    )
                    .font(.caption).foregroundStyle(.secondary)
                }.padding(.vertical, 4).tag(product.id)
            }
            .navigationSplitViewColumnWidth(min: 205, ideal: 245)
        } detail: {
            VStack(spacing: 0) {
                if !model.storageError.isEmpty { Text(model.storageError).foregroundStyle(.red) }
                if !model.ready && !model.error.isEmpty {
                    Text(model.error).foregroundStyle(.red)
                    Button("重试") { Task { await model.load() } }
                } else if !model.ready {
                    ProgressView()
                } else if let product = products.first(where: { $0.id == studio.growthSelection }) ?? visible.first {
                    if let entry = item(product.id) {
                        GrowthDetail(
                            product: product, studio: studio,
                            resource: Binding(
                                get: { item(product.id) ?? entry },
                                set: { value in
                                    if let i = model.book.draft.resources.firstIndex(where: { $0.id == product.id }) {
                                        model.book.draft.resources[i] = value
                                    }
                                }
                            )
                        ).id(product.id).disabled(model.busy)
                    } else {
                        ContentUnavailableView {
                            Label(product.name, systemImage: "storefront")
                        } description: {
                            Text("登记商店进度并生成专属反馈链接。互推默认关闭，资料仅保存在本机。")
                        } actions: {
                            Button("开始管理") {
                                filter = "全部"
                                studio.growthSelection = product.id
                                model.book.add(product)
                            }.buttonStyle(.borderedProminent).disabled(
                                model.busy)
                        }
                    }
                } else {
                    ContentUnavailableView("没有匹配的应用", systemImage: "magnifyingglass")
                }
            }
        }
        .task {
            await model.load()
            if studio.growthSelection == nil { studio.growthSelection = visible.first?.id }
        }
        .onChange(of: studio.growthSelection) {
            if let id = studio.growthSelection, !visible.contains(where: { $0.id == id }) {
                search = ""
                filter = "全部"
            }
        }
        .onChange(of: visible.map(\.id)) { _, ids in
            if !ids.contains(where: { $0 == studio.growthSelection }) { studio.growthSelection = ids.first }
        }
    }
}

private struct GrowthDetail: View {
    let product: Product
    let studio: PromoStudio
    @Binding var resource: PromoResource
    @Environment(\.openWindow) private var openWindow
    @State private var page = 0
    @State private var user = ""
    @State private var password = ""
    @State private var source = "Google Play"
    @State private var message = ""
    @State private var status = ""
    @State private var loading = false
    @State private var rows: [TrafficRow]?
    @State private var showDone = false
    private var model: PromoWorkspace { studio.main }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                ShelfIcon(product: product, side: 42)
                VStack(alignment: .leading) {
                    Text(product.name).font(.title2.bold()).lineLimit(1)
                    Text(product.bundleID.isEmpty ? "本机运营档案" : product.bundleID).foregroundStyle(.secondary)
                }
                Spacer()
                Button("推广素材", systemImage: "megaphone") { openWindow(id: "social", value: product.id) }
                Button("互推中心", systemImage: "arrow.left.arrow.right") {
                    studio.present(.resources, product: product)
                    openWindow(id: "promotion")
                }
            }
            Picker("运营环节", selection: $page) {
                Text("上架").tag(0)
                Text("推广与流量").tag(1)
                Text("反馈 · \(resource.tickets.filter { $0.stage == .inbox }.count)").tag(2)
                Text("改进列表").tag(3)
            }.labelsHidden().pickerStyle(.segmented)
            if loading { ProgressView().controlSize(.small) }
            if !status.isEmpty { Text(status).textSelection(.enabled) }
            if !model.message.isEmpty { Text(model.message).foregroundStyle(.secondary) }
            Form {
                switch page {
                case 0:
                    ForEach(PromoChannel.allCases, id: \.self) { channel in
                        StoreProgress(
                            channel: channel, listing: $resource[channel], model: model, bundle: product.bundleID)
                    }
                    Text("状态由你登记。下架时请同时在互推中心暂停线上展示。").foregroundStyle(.secondary)
                case 1: promotion
                case 2: feedback
                default:
                    Toggle("显示已发布和搁置的记录", isOn: $showDone)
                    Button("核对商店版本与上架状态") { page = 0 }
                }
                if page >= 2 { tickets }
            }.formStyle(.grouped).scrollContentBackground(.hidden)
        }.padding().onChange(of: page) { status = "" }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> String) {
        loading = true
        status = ""
        Task { @MainActor in
            defer { loading = false }
            do { status = try await operation() } catch { status = error.localizedDescription }
        }
    }

    @ViewBuilder private var promotion: some View {
        Section("应用内「更多作品」") {
            ForEach(PromoChannel.allCases, id: \.self) { channel in
                let book = model.book
                let published = book.latest.flatMap {
                    $0.verified ? $0.catalog.applying($0.pointer).views[resource.key(channel)] : nil
                }
                HStack {
                    Text(channel.title)
                    Spacer()
                    if book.online, let published, !published.isEmpty, let link = book.link(resource, channel) {
                        Text("上次发布 · \(published.flatMap(\.items).count) 个推荐")
                        Button("复制入口") { model.copy(link) }.help(link)
                    } else {
                        Text("尚无已核验的正式入口").foregroundStyle(.secondary)
                    }
                }
            }
            Text("在互推中心核验资料、开启入口和被推荐资格，发布后将对应链接接入各应用。").foregroundStyle(.secondary)
            Button("复制本应用 Flutter 接入配置（JSON）") {
                var flags = ["APP_SHELF_CODE": resource.code]
                let book = model.book
                if book.online, let record = book.latest, record.verified {
                    let catalog = record.catalog.applying(record.pointer)
                    for channel in PromoChannel.allCases {
                        if resource[channel].source, catalog.views[resource.key(channel)]?.isEmpty == false,
                            let link = book.link(resource, channel)
                        {
                            flags[channel == .ios ? "MORE_WORKS_IOS_URL" : "MORE_WORKS_ANDROID_URL"] = link
                        }
                    }
                }
                if let data = try? JSONSerialization.data(
                    withJSONObject: flags, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
                {
                    model.copy(String(decoding: data, as: UTF8.self))
                }
            }.help("仅含公开应用码和已核验的正式入口。未发布时只启用反馈。")
        }
        Section("近 30 天 · UTC") {
            Button("读取互推流量", systemImage: "chart.bar") {
                run {
                    guard model.book.online, let root = PromoNotebook.site(model.book.address) else {
                        throw PromoFailure("请先配置 HTTPS 正式站点。")
                    }
                    rows = try await GrowthAPI.traffic(root)
                    return "已更新 · 点击统计不代表下载或独立用户数。"
                }
            }.disabled(loading)
            if let rows {
                ForEach(PromoChannel.allCases, id: \.self) { channel in
                    TrafficSummary(
                        channel: channel, resource: resource, rows: rows, resources: model.book.draft.resources)
                }
            }
        }
    }

    @ViewBuilder private var feedback: some View {
        Section("应用内反馈 · h5.aigrowpark.com") {
            Button("复制 Flutter 反馈参数") { model.copy("--dart-define='APP_SHELF_CODE=\(resource.code)'") }
            HStack {
                ForEach(["zh", "en"], id: \.self) { lang in
                    let link = resource.feedbackLink(lang)
                    Button(lang == "zh" ? "复制中文链接" : "复制英文链接") { model.copy(link) }
                    Link(lang == "zh" ? "预览中文" : "English", destination: URL(string: link)!)
                    Spacer()
                }
            }
            TextField("运营账号", text: $user)
            SecureField("运营密码（不保存）", text: $password)
            Button("同步本应用反馈") {
                let secret = password
                password = ""
                run {
                    let response = try await GrowthAPI.feedback(user: user, password: secret, code: resource.code)
                    let n = resource.merge(response.tickets(for: resource.code))
                    return "新增 \(n) 条 · \(response.unassigned ?? 0) 条无来源反馈未导入"
                }
            }.disabled(loading || user.isEmpty || password.isEmpty)
        }
        Section("商店评论") {
            let dest = resource[.ios].destination(.ios)
            Button("同步 App Store 最近一页评论 · \(resource[.ios].market.uppercased())") {
                if let dest {
                    run {
                        let items = try await GrowthAPI.reviews(dest)
                        return "新增 \(resource.merge(items)) 条商店评论"
                    }
                }
            }.disabled(loading || dest == nil)
            Picker("手动录入", selection: $source) {
                ForEach(["Google Play", "App Store", "其他商店", "应用内反馈"], id: \.self) { Text($0) }
            }
            TextField("粘贴评论或建议", text: $message, axis: .vertical).lineLimit(2...6)
            Button("加入待评估") {
                resource.tickets.insert(
                    GrowthTicket(
                        source: source, message: message, date: Date.now.formatted(date: .numeric, time: .omitted)),
                    at: 0)
                message = ""
            }.disabled(message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private func visible(_ ticket: GrowthTicket) -> Bool {
        if page == 2 { return ticket.stage == .inbox }
        return ticket.stage != .inbox && (showDone || ![.shipped, .closed].contains(ticket.stage))
    }

    @ViewBuilder private var tickets: some View {
        Section(page == 2 ? "待评估" : "改进与发布") {
            if !resource.tickets.contains(where: visible) {
                Text(page == 2 ? "暂无待评估反馈" : "在反馈中选择「转为改进」即可跟进。").foregroundStyle(.secondary)
            }
            ForEach($resource.tickets) { $ticket in
                if visible(ticket) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(ticket.source + "  ·  " + ticket.date).font(.caption).foregroundStyle(.secondary)
                        Text(ticket.message).textSelection(.enabled)
                        if page == 2 {
                            HStack {
                                Button("转为改进") { ticket.stage = .planned }
                                Button("搁置") { ticket.stage = .closed }
                            }
                        } else {
                            TextField("改进方案与验收标准", text: $ticket.action, axis: .vertical)
                            TextField("目标 / 发布版本", text: $ticket.version)
                            HStack {
                                Picker("优先级", selection: $ticket.priority) {
                                    ForEach(["紧急", "普通", "低"], id: \.self) { Text($0) }
                                }
                                Picker("状态", selection: $ticket.stage) {
                                    ForEach(TicketStage.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                                }
                            }
                        }
                    }.padding(.vertical, 5)
                }
            }
        }
    }
}
