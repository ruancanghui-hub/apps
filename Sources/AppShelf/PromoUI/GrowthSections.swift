import SwiftUI

struct StoreProgress: View {
    let channel: PromoChannel
    @Binding var listing: PromoListing
    let model: PromoWorkspace
    let bundle: String
    @State private var match: GrowthAPI.Lookup.Match?
    @State private var lookupStatus = ""
    @State private var checking = false

    var body: some View {
        Section(channel.title) {
            Picker(
                "上架状态",
                selection: Binding(
                    get: { listing.status },
                    set: { state in
                        listing.stage = state
                        if state != .live {
                            listing.source = false
                            listing.target = false
                            listing.verifiedAt = nil
                        }
                    })
            ) {
                ForEach(ReleaseStage.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            TextField("版本", text: Binding(get: { listing.releaseVersion ?? "" }, set: { listing.releaseVersion = $0 }))
            TextField("市场代码（如 cn / us）", text: $listing.market)
            if channel == .ios && !bundle.isEmpty {
                Button("向 Apple 查询 \(bundle)") {
                    let market = listing.market
                    checking = true
                    match = nil
                    lookupStatus = ""
                    Task {
                        defer { checking = false }
                        do {
                            let found = try await GrowthAPI.lookup(bundle, market: market)
                            if market == listing.market { match = found }
                        } catch { lookupStatus = error.localizedDescription }
                    }
                }.disabled(checking)
                    .onChange(of: listing.market) {
                        match = nil
                        lookupStatus = ""
                    }
                if checking { ProgressView().controlSize(.small) }
                if !lookupStatus.isEmpty { Text(lookupStatus).foregroundStyle(.secondary) }
                if let found = match {
                    let url = "https://apps.apple.com/\(listing.market)/app/id\(found.trackId)"
                    Text("\(found.trackName) · \(found.version) · \(url)").textSelection(.enabled)
                    Button("采用在售版本、链接并标记已上架") {
                        if listing.destination(.ios)?.id != String(found.trackId) { listing.storeURL = url }
                        listing.releaseVersion = found.version
                        listing.stage = .live
                        match = nil
                    }
                }
            }
            TextField("商店详情链接", text: $listing.storeURL)
            if let destination = listing.destination(channel), let url = URL(string: listing.storeURL) {
                HStack {
                    Text(destination.id).textSelection(.enabled).foregroundStyle(.secondary)
                    Spacer()
                    Button("复制链接") { model.copy(listing.storeURL) }
                    Link("打开商店", destination: url)
                }
            } else if !listing.storeURL.isEmpty || listing.status == .live {
                Text("请填写与市场匹配的官方 HTTPS 详情页。").foregroundStyle(.orange)
            }
            TextField(
                "下一步 / 驳回原因", text: Binding(get: { listing.releaseNote ?? "" }, set: { listing.releaseNote = $0 }),
                axis: .vertical)
        }
    }
}

struct TrafficSummary: View {
    let channel: PromoChannel
    let resource: PromoResource
    let rows: [TrafficRow]
    let resources: [PromoResource]

    private func ranking(_ label: String, _ events: [TrafficRow], by key: KeyPath<TrafficRow, String>) -> some View {
        let groups = Dictionary(grouping: events) { $0[keyPath: key] }.mapValues { $0.reduce(0) { $0 + $1.total } }
        return VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.callout.bold())
            if groups.isEmpty { Text("暂无点击").foregroundStyle(.secondary) }
            ForEach(groups.keys.sorted { groups[$0, default: 0] > groups[$1, default: 0] }, id: \.self) { value in
                let code = String(value.prefix { $0 != "/" })
                LabeledContent(
                    resources.first { $0.code == code }?.name ?? code, value: "\(groups[value, default: 0]) 次")
            }
        }
    }

    var body: some View {
        let sent = rows.filter { $0.source == resource.key(channel) }
        let views = sent.filter { $0.target.isEmpty }.reduce(0) { $0 + $1.total }
        let clicks = sent.filter { !$0.target.isEmpty }
        let total = clicks.reduce(0) { $0 + $1.total }
        let received = rows.filter { $0.target == resource.code && $0.source.hasSuffix("/" + channel.rawValue) }
        VStack(alignment: .leading, spacing: 10) {
            Text(channel.title).font(.headline)
            Text(
                "作品页访问 \(views)   ·   导出点击 \(total)   ·   每次访问点击 \(views == 0 ? "—" : String(format: "%.2f", Double(total) / Double(views)))"
            )
            .monospacedDigit()
            HStack(alignment: .top, spacing: 24) {
                ranking("带给其他应用", clicks, by: \.target).frame(maxWidth: .infinity, alignment: .leading)
                ranking("其他应用带来", received, by: \.source).frame(maxWidth: .infinity, alignment: .leading)
            }
            ranking(
                "全架导流排行", rows.filter { !$0.target.isEmpty && $0.source.hasSuffix("/" + channel.rawValue) },
                by: \.source)
        }.padding(.vertical, 6)
    }
}
