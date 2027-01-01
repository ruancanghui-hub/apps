import SwiftUI

struct PromoSetup: View {
    let model: PromoWorkspace
    @State private var address = ""
    @State private var developer = ""
    @State private var market = ""
    @State private var feedback = ""
    @State private var online = false
    @State private var consent = false
    @State private var token = ""
    @State private var remove = false
    @State private var error = ""
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss
    private var validSite: URL? { PromoNotebook.site(address) }

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text("站点设置").font(.title2.bold())
            VStack(alignment: .leading, spacing: 12) {
                PromoHeading(title: "公开资料", icon: "person.crop.circle")
                TextField("商店显示的完整发行主体", text: $developer)
                HStack {
                    TextField("反馈邮箱（选填）", text: $feedback)
                    Text("目标市场")
                    TextField("cn", text: $market).frame(width: 50)
                }
                Text("市场使用两位地区代码，例如 cn、us。仅展示在同一市场、由同一主体发行的作品。")
                    .foregroundStyle(.secondary).font(.callout)
            }.promoCard()
            VStack(alignment: .leading, spacing: 12) {
                Picker("发布到", selection: $online) {
                    Text("本地站点").tag(false)
                    Text("HTTPS 正式站点").tag(true)
                }.pickerStyle(.segmented)
                TextField(
                    "固定地址  https://你的域名/v1/",
                    text: Binding(
                        get: { address },
                        set: {
                            address = $0
                            consent = false
                            token = ""
                            remove = false
                        }))
                if !address.isEmpty && validSite == nil {
                    Text("请输入专用 HTTPS 地址，路径以 /v1/ 结尾，不含查询参数。").foregroundStyle(.orange)
                }
                if online {
                    SecureField("Bearer 发布令牌（留空沿用钥匙串）", text: $token).disabled(remove)
                    Toggle("移除这个站点的钥匙串令牌", isOn: $remove)
                    Text("站点需支持公开读取、强 ETag 和条件 PUT。凭据只用于此地址的写入。更换地址后请重新核验已有入口。")
                        .font(.callout).foregroundStyle(.secondary)
                    Toggle("已确认自有域名、托管许可、访问日志政策与部署范围", isOn: $consent)
                } else {
                    Text("默认在本机生成完整 v1 目录。填写 HTTPS 地址可提前生成接入链接，不会触发上传。").foregroundStyle(.secondary)
                }
            }.promoCard()
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") { save() }.keyboardShortcut(.defaultAction)
                    .disabled((online || !address.isEmpty) && validSite == nil)
            }
        }
        .textFieldStyle(.roundedBorder).padding(23).frame(width: 568).disabled(busy)
        .background(Color.shelfCanvas)
        .onAppear {
            let b = model.book
            developer = b.draft.developer
            feedback = b.draft.feedback
            market = b.draft.market
            address = b.address
            online = b.online
            consent = !b.address.isEmpty && b.consentedSite == b.address
        }

    }

    private func save() {
        busy = true
        Task {
            defer { busy = false }
            do {
                if online, let url = validSite, !token.isEmpty || remove {
                    let value = remove ? "" : token
                    try await Task.detached { try PromoKeychain.store(value, root: url) }.value
                }
                var b = model.book
                if b.address != address {
                    for i in b.draft.resources.indices {
                        for channel in PromoChannel.allCases { b.draft.resources[i][channel].testedAt = nil }
                    }
                }
                b.address = address
                b.online = online
                b.consentedSite = consent ? address : ""
                b.draft.developer = developer.trimmingCharacters(in: .whitespacesAndNewlines)
                b.draft.market = market.lowercased()
                b.draft.feedback = feedback.trimmingCharacters(in: .whitespacesAndNewlines)
                model.book = b
                model.proof = false
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct PromoObservations: View {
    @Bindable var model: PromoWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var source = ""
    @State private var destination = ""
    @State private var event = "进入作品页"
    @State private var count = 1
    @State private var note = ""
    let events = ["进入作品页", "点击意向", "到达商店", "商店首次下载"]
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("试点复盘").font(.title2.bold())
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Text("仅记录受控测试和商店报表的已知数字，不采集设备或用户资料。没有数据时保留未知。")
                .foregroundStyle(.secondary)
            HStack {
                Picker("来源", selection: $source) {
                    Text("选择入口").tag("")
                    ForEach(model.book.draft.origins) { Text($0.label).tag($0.id) }
                }
                Picker("目标", selection: $destination) {
                    Text("全部").tag("")
                    ForEach(model.book.draft.resources) { Text($0.name).tag($0.code) }
                }
            }
            HStack {
                Picker("记录", selection: $event) { ForEach(events, id: \.self) { Text($0).tag($0) } }
                TextField("数量", value: $count, format: .number).frame(width: 75)
                TextField("批次、日期范围或活动名", text: $note)
                Button("记录") {
                    let row = PromoObservation(
                        source: source, destination: destination, event: event, count: count, note: note)
                    model.book.observations.insert(row, at: 0)
                    note = ""
                }.disabled(source.isEmpty || count < 0)
            }
            let rows = model.book.observations.filter {
                (source.isEmpty || $0.source == source) && (destination.isEmpty || $0.destination == destination)
            }
            HStack {
                ForEach(events, id: \.self) { title in
                    let matching = rows.filter { $0.event == title }
                    VStack(alignment: .leading) {
                        Text(title).font(.callout).foregroundStyle(.secondary)
                        Text(matching.isEmpty ? "未知" : matching.reduce(0.0) { $0 + Double($1.count) }.formatted())
                            .font(.title2.monospacedDigit())
                    }.promoCard(10)
                }
            }
            List(rows) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        let name =
                            model.book.draft.resources.first(where: { $0.code == item.destination })?.name ?? "全部"
                        Text(model.book.draft.label(item.source) + " → " + name)
                        Text(item.date.formatted() + "  " + item.note).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("\(item.event) · \(item.count)")
                    Button("删除", systemImage: "trash") { model.book.observations.removeAll { $0.id == item.id } }
                        .labelStyle(.iconOnly)
                }
            }.overlay { if rows.isEmpty { Text("暂无复盘记录").foregroundStyle(.secondary) } }
        }.padding(22).frame(width: 730, height: 510).textFieldStyle(.roundedBorder).background(Color.shelfCanvas)
    }
}
