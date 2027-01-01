import SwiftUI

struct StoreProgress: View {
    let channel: PromoChannel
    @Binding var listing: PromoListing
    let model: PromoWorkspace
    let bundle: String
    @State private var market = ""
    @State private var checking = false
    @State private var status = ""
    @State private var manualURL = ""
    @State private var manualVersion = ""
    @State private var removal = false
    @State private var switchTo: StoreCheck?
    @State private var manual = false
    @State private var proposed: StoreCheck?
    @State private var task: Task<Void, Never>?

    var body: some View {
        Section("App Store · 当前在售") {
            if let url = listing.publicLink(for: bundle) {
                HStack {
                    Text("\(listing.market.uppercased()) · \(listing.releaseVersion ?? "版本未登记")").bold()
                    if let snapshot = listing.storefront {
                        Label(snapshot.ratingLabel, systemImage: "star.fill").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Link("打开商店", destination: url)
                    Button("复制链接") { model.copy(url.absoluteString) }
                }
                Text(url.absoluteString).textSelection(.enabled).foregroundStyle(.secondary)
                if let snapshot = listing.storefront {
                    Text(
                        [snapshot.trackName, snapshot.sellerName, snapshot.trackContentRating].compactMap { $0 }.joined(
                            separator: " · "))
                }
                if listing.needsCheck {
                    Text("最近一次查询未能确认此地区的在售状态，已保留上次资料。").foregroundStyle(.orange)
                }
                Button("登记已下架…", role: .destructive) { removal = true }
            } else {
                Text(listing.status == .removed ? "已下架" : (listing.status == .live ? "包标识或链接已改变，请重新核对。" : "尚未确认在售版本"))
                    .foregroundStyle(.secondary)
            }
            HStack {
                Text("市场").fixedSize()
                TextField("cn", text: $market).labelsHidden().frame(width: 52)
                    .accessibilityLabel("市场代码")
                Button(checking ? "查询中…" : "向 Apple 查询") { lookup() }
                    .disabled(checking || bundle.isEmpty)
                Text(bundle).font(.caption).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("手动登记…") {
                    manualVersion = listing.releaseVersion ?? ""
                    manualURL = listing.storeURL
                    manual = true
                }
            }
            if !status.isEmpty { Text(status).foregroundStyle(.secondary) }
            if let check = proposed, let match = check.match, check.market == market.lowercased() {
                HStack {
                    Text("\(match.trackName) · \(match.version) · \(match.ratingLabel)")
                    Spacer()
                    Button("采用查询结果") { accept(check) }
                }
            }
            ForEach((listing.checks ?? [:]).keys.sorted(), id: \.self) { key in
                if let check = listing.checks?[key], check.bundleID == bundle {
                    HStack {
                        Text(key.uppercased()).bold().frame(width: 30)
                        if let match = check.match {
                            Text("\(match.version) · \(match.ratingLabel)")
                            if listing.market != key || listing.publicLink(for: bundle) == nil || listing.needsCheck {
                                Button("切换…") { switchTo = check }
                            }
                        } else {
                            Text(check.error ?? "公开商店未查到").lineLimit(2)
                        }
                        Spacer()
                        Text(check.checkedAt, format: .dateTime.month().day().hour().minute()).foregroundStyle(
                            .secondary)
                    }.font(.callout)
                }
            }
        }
        .onAppear { market = listing.market }
        .onDisappear {
            task?.cancel()
            checking = false
        }
        .alert("确认已在该市场下架？", isPresented: $removal) {
            Button("登记下架", role: .destructive) {
                listing.stage = .removed
                listing.source = false
                listing.target = false
                listing.verifiedAt = nil
                model.toast("已更新本机记录，请在互推中心核实线上暂停。")
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("请先在互推中心暂停线上入口和推荐。此次修改只更新本地，不影响实际 App Store 状态。")
        }
        .alert(
            "切换商店记录？", isPresented: Binding(get: { switchTo != nil }, set: { if !$0 { switchTo = nil } }),
            presenting: switchTo
        ) { check in
            Button("采用记录") { accept(check, confirmed: true) }
            Button("取消", role: .cancel) {}
        } message: { check in
            Text(
                "切换到 \(check.market.uppercased()) · \(check.match?.trackName ?? "")。变更市场或 ID 会关闭本地互推资格，需要重新核验。请先核实旧入口已暂停。"
            )
        }
        .sheet(isPresented: $manual) { manualForm }
        Section(listing.status == .live ? "下一版 · 不影响在售版本" : "上架队列") {
            if let initial = listing.plan {
                SubmissionEditor(plan: Binding(get: { listing.plan ?? initial }, set: { listing.nextRelease = $0 }))
                if listing.publicLink(for: bundle) != nil, !initial.version.trimmed.isEmpty,
                    initial.version.trimmed == listing.releaseVersion
                {
                    Button("确认此版本已在售，移到发布历史") {
                        listing.nextRelease = initial
                        listing.completeRelease()
                    }
                }
            } else {
                Button(listing.status == .live ? "安排下一版" : "加入上架队列") { listing.nextRelease = ReleasePlan() }
            }
        }
        if let history = listing.released, !history.isEmpty {
            Section("已发布版本") {
                ForEach(history.indices, id: \.self) { index in
                    let plan = history[index]
                    LabeledContent(plan.version, value: plan.publishedAt?.formatted() ?? "")
                }
            }
        }
    }

    private var manualForm: some View {
        var candidate = listing
        candidate.market = market.lowercased().trimmed
        candidate.storeURL = manualURL.trimmed
        let dest = candidate.destination(.ios)
        return VStack(alignment: .leading, spacing: 15) {
            Text("手动登记已核对的在售版本").font(.title2.bold())
            TextField("市场代码，如 cn 或 us", text: $market)
            TextField("https://apps.apple.com/cn/app/id…", text: $manualURL)
            TextField("当前在售版本", text: $manualVersion)
            Text("请在商店核对应用归属。修改地区或 ID 后需重新核验互推资格。").foregroundStyle(.secondary)
            if let dest { Text("App ID · \(dest.id)") } else { Text("需要与市场相符的 Apple 官方详情链接。").foregroundStyle(.orange) }
            HStack {
                Spacer()
                Button("取消") {
                    market = listing.market
                    manual = false
                }.keyboardShortcut(.cancelAction)
                Button("确认在售") {
                    let old = listing
                    var value = candidate
                    value.nextRelease = old.plan
                    if old.destination(.ios)?.id != dest?.id || value.market != old.market
                        || (old.storefront != nil && old.storefront?.bundleId != bundle)
                    {
                        value.source = false
                        value.target = false
                        value.verifiedAt = nil
                        value.storefront = nil
                        value.publisher = ""
                        value.age = -1
                    }
                    value.releaseVersion = manualVersion.trimmed
                    value.stage = .live
                    if value.nextRelease == ReleasePlan(phase: .verifying) { value.nextRelease = nil }
                    value.completeRelease()
                    listing = value
                    manual = false
                }.disabled(dest == nil || manualVersion.trimmed.isEmpty).keyboardShortcut(.defaultAction)
            }
        }.textFieldStyle(.roundedBorder).padding(24).frame(width: 500)
    }

    private func lookup() {
        market = market.trimmed.lowercased()
        let region = market
        checking = true
        status = ""
        proposed = nil
        task = Task {
            defer { checking = false }
            do {
                let result = try await GrowthAPI.storeCheck(bundle, market: region)
                guard !Task.isCancelled, region == market else { return }
                if result.match != nil {
                    proposed = result
                } else {
                    status = "该区未查到此包标识，已保留上次资料。"
                    listing.register([result], for: bundle)
                }
            } catch { if !Task.isCancelled { status = error.localizedDescription } }
        }
    }
    private func accept(_ check: StoreCheck, confirmed: Bool = false) {
        guard listing.adopt(check, allowSwitch: confirmed) else {
            switchTo = check
            return
        }
        market = listing.market
        proposed = nil
        status = "在售记录已更新"
    }
}

private struct SubmissionEditor: View {
    @Binding var plan: ReleasePlan
    var body: some View {
        Picker("进度", selection: $plan.phase) {
            ForEach(SubmissionPhase.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        TextField("计划版本", text: $plan.version)
        TextField("构建号", text: $plan.build)
        TextField("下一步 / 阻塞原因", text: $plan.note, axis: .vertical)
        if let due = plan.due {
            HStack {
                DatePicker(
                    "下次检查", selection: Binding(get: { plan.due ?? due }, set: { plan.due = $0 }),
                    displayedComponents: .date)
                Button("移除日期") { plan.due = nil }
            }
        } else {
            Button("设置检查日期") { plan.due = .now }
        }
        DisclosureGroup("上架检查 · \(plan.completed.count) / \(ReleasePlan.checklist.count)") {
            ForEach(ReleasePlan.checklist, id: \.self) { item in
                Toggle(
                    item,
                    isOn: Binding(
                        get: { plan.completed.contains(item) },
                        set: {
                            if $0 { plan.completed.insert(item) } else { plan.completed.remove(item) }
                        }))
            }
        }
        Link("前往 App Store Connect", destination: URL(string: "https://appstoreconnect.apple.com/apps")!)
    }
}
