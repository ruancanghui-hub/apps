import SwiftUI

private struct GrowthTarget: Equatable {
    let app: UUID
    let page: Int
    let row: String
}

struct GrowthCenter: View {
    let store: LibraryStore
    @Bindable var studio: PromoStudio
    @State private var search = ""
    @State private var filter = "全部"
    @State private var overview = false
    @State private var target: GrowthTarget?
    private var model: PromoWorkspace { studio.main }
    private var products: [Product] { store.products.filter(\.iosCandidate) }
    private func item(_ id: UUID) -> PromoResource? { model.book.draft.resources.first { $0.id == id } }
    private var visible: [Product] {
        products.filter { product in
            guard search.isEmpty || product.name.localizedCaseInsensitiveContains(search) else { return false }
            let resource = item(product.id)
            let listing = resource?[.ios]
            if filter == "未登记" { return listing?.stage == nil && listing?.plan == nil && listing?.status != .live }
            if filter == "已上架" { return listing?.status == .live }
            if filter == "已下架" { return listing?.status == .removed }
            if filter == "待评估反馈" { return (resource?.pendingFeedbackCount ?? 0) > 0 }
            if filter == "改进待跟进" { return (resource?.activeImprovementCount ?? 0) > 0 }
            return filter == "全部" || listing?.plan?.phase.rawValue == filter
        }
    }

    private func listingLabel(_ listing: PromoListing?) -> String {
        guard let listing else { return "未登记" }
        var labels = [String]()
        if listing.status == .live || listing.status == .removed {
            labels.append(listing.status.rawValue + " " + (listing.releaseVersion ?? ""))
        }
        if let plan = listing.plan {
            labels.append([plan.version.nonEmpty, plan.phase.rawValue].compactMap { $0 }.joined(separator: " "))
        }
        return labels.joined(separator: " · ").nonEmpty ?? (listing.needsCheck ? "待核实" : "未登记")
    }

    var body: some View {
        NavigationSplitView {
            VStack {
                TextField("搜索应用", text: $search).textFieldStyle(.roundedBorder)
                Picker("App Store", selection: $filter) {
                    ForEach(
                        ["全部", "未登记", "已上架", "已下架", "待评估反馈", "改进待跟进"] + SubmissionPhase.allCases.map(\.rawValue),
                        id: \.self
                    ) { Text($0) }
                }
                Button("全架反馈与改进", systemImage: "tray.full") { overview = true }
                    .disabled(!model.ready)
            }.padding(.horizontal)
            List(visible, selection: $studio.growthSelection) { product in
                let entry = item(product.id)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(product.name).lineLimit(1).fontWeight(.medium)
                        Spacer()
                        let count = entry?.pendingFeedbackCount ?? 0
                        if count > 0 { Text("\(count) 条待评估").font(.caption) }
                    }
                    Text(
                        listingLabel(entry?[.ios])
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
                            product: product, studio: studio, target: $target,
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
        .sheet(isPresented: $overview) {
            GrowthOverview(products: products, studio: studio) { app, page, row in
                search = ""
                filter = "全部"
                target = GrowthTarget(app: app, page: page, row: row)
                studio.growthSelection = app
                studio.growthPage = page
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
            if let id = studio.growthSelection, !ids.contains(id),
                filter == "待评估反馈", studio.growthPage == 3,
                let entry = item(id), entry.activeImprovementCount > 0
            {
                // Moving the last untriaged row to a task must not switch products.
                filter = "全部"
            } else if !ids.contains(where: { $0 == studio.growthSelection }) {
                studio.growthSelection = ids.first
            }
        }
    }
}

private struct GrowthDetail: View {
    let product: Product
    @Bindable var studio: PromoStudio
    @Binding var target: GrowthTarget?
    @Binding var resource: PromoResource
    @Environment(\.openWindow) private var openWindow
    @State private var focusedTask: String?
    @State private var focusedFeedback: String?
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
                if product.iosCandidate {
                    ShippingLaunchButton(product: product)
                }
                Button("推广素材", systemImage: "megaphone") { openWindow(id: "social", value: product.id) }
                Button("互推中心", systemImage: "arrow.left.arrow.right") {
                    studio.present(.resources, product: product)
                    openWindow(id: "promotion")
                }
            }
            Picker("运营环节", selection: $studio.growthPage) {
                Text("上架").tag(0)
                Text("推广与流量").tag(1)
                Text("反馈 · \(resource.tickets.count)").tag(2)
                Text("改进列表 · \(resource.activeImprovementCount)").tag(3)
            }.labelsHidden().pickerStyle(.segmented)
            if !model.message.isEmpty { Text(model.message).foregroundStyle(.secondary) }
            Form {
                switch studio.growthPage {
                case 0:
                    StoreProgress(channel: .ios, listing: $resource[.ios], model: model, bundle: product.bundleID)
                case 1: promotion
                case 2:
                    FeedbackInbox(
                        resource: $resource, studio: studio, bundle: product.bundleID, focused: $focusedFeedback
                    ) { id in
                        focusedTask = id
                        studio.growthPage = 3
                    }
                default:
                    ImprovementList(product: product, resource: $resource, studio: studio, focusedTask: $focusedTask)
                }
            }.formStyle(.grouped).scrollContentBackground(.hidden)
        }.padding()
            .onChange(of: target, initial: true) { _, requested in
                guard let requested, requested.app == product.id else { return }
                focusedFeedback = requested.page == 2 ? requested.row : nil
                focusedTask = requested.page == 3 ? requested.row : nil
                target = nil
            }
            .onChange(of: studio.growthPage) { _, next in
                if next != 3 { focusedTask = nil }
                if next != 2 { focusedFeedback = nil }
            }
    }

    @ViewBuilder private var promotion: some View {
        Section("应用内「更多作品」") {
            let book = model.book
            let published = book.latest.flatMap {
                $0.verified ? $0.catalog.applying($0.pointer).views[resource.key(.ios)] : nil
            }
            HStack {
                Text("App Store")
                Spacer()
                if book.online, let published, !published.isEmpty, let link = book.link(resource, .ios) {
                    Text("上次发布 · \(published.flatMap(\.items).count) 个推荐")
                    Button("复制入口") { model.copy(link) }.help(link)
                } else {
                    Text("尚无已核验的正式入口").foregroundStyle(.secondary)
                }
            }
            Text("先将本应用的公开码接入客户端。已支持预留入口的版本会在发布合格作品后显示推荐。")
                .foregroundStyle(.secondary)
            Button("复制本应用 Flutter 接入配置（JSON）") {
                var flags = ["APP_SHELF_CODE": resource.code]
                if book.online, resource[.ios].source, published?.isEmpty == false,
                    let link = book.link(resource, .ios)
                {
                    flags["MORE_WORKS_IOS_URL"] = link
                }
                if let data = try? JSONSerialization.data(
                    withJSONObject: flags, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
                {
                    model.copy(String(decoding: data, as: UTF8.self))
                }
            }.help("仅含公开码和已核验的 iOS 入口。旧客户端需要更新才支持预留入口。")
        }
        TrafficSummary(resource: resource, studio: studio)
    }
}
