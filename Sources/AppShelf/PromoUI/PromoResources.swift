import SwiftUI

struct PromoResources: View {
    let studio: PromoStudio
    @Bindable var model: PromoWorkspace
    let products: [Product]
    @State private var search = ""
    @State private var filter = "全部"
    @State private var checked: Set<UUID> = []
    @Environment(\.accessibilityReduceMotion) private var reduce

    private var resources: [PromoResource] { model.book.draft.resources }
    private var candidates: [Product] {
        var rows = products.filter { !$0.archived || $0.id == model.selection || item($0.id) != nil }
        let ids = Set(rows.map(\.id))
        for r in resources where !ids.contains(r.id) {
            rows.append(Product(id: r.id, name: r.name, archived: true))
        }
        return rows.filter { p in
            let r = item(p.id)
            guard
                search.isEmpty || p.name.localizedCaseInsensitiveContains(search)
                    || r?.name.localizedCaseInsensitiveContains(search) == true
            else { return false }
            switch filter {
            case "未加入": return r == nil
            case "已加入": return r != nil
            case "游戏", "应用": return r?.category.title == filter
            case "已发布": return r.map { published($0) } == true
            case "缺少渠道": return r?[model.channel].storeURL.isEmpty == true
            case "待复核": return r != nil && (r?[model.channel].verifiedAt == nil || r?.authorized != true)
            case "已暂停": return r.map { paused($0) } == true
            default: return true
            }
        }
    }
    private func item(_ id: UUID) -> PromoResource? { resources.first { $0.id == id } }
    private func published(_ r: PromoResource) -> Bool {
        let snapshot = model.book.latest?.catalog
        return snapshot?.views[r.key(model.channel)] != nil
            || snapshot?.items[r.code]?.destinations[model.channel.rawValue] != nil
    }
    private func paused(_ r: PromoResource) -> Bool {
        guard let pointer = model.book.latest?.pointer else { return false }
        return (pointer.blockedSources + pointer.blockedItems).contains(r.key(model.channel))
    }

    var body: some View {
        let rows = candidates
        let selected = rows.first(where: { $0.id == model.selection }) ?? rows.first
        HStack(spacing: 0) {
            VStack(spacing: 10) {
                HStack {
                    Text("产品").font(.title3.bold())
                    Text("\(resources.count) 已加入").foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    Menu(filter) {
                        ForEach(["全部", "未加入", "已加入", "游戏", "应用", "待复核", "缺少渠道", "已发布", "已暂停"], id: \.self) { entry in
                            Button(entry) { filter = entry }
                        }
                    }.fixedSize()
                }.padding(.top, 17)
                TextField("搜索本地或公开名称", text: $search).textFieldStyle(.roundedBorder)
                PromoChannelPicker(channel: $model.channel)
                HStack {
                    Text("名称").padding(.leading, 28)
                    Spacer()
                    Text("入口").frame(width: 35)
                    Text("被推荐").frame(width: 47)
                }.font(.caption).foregroundStyle(.secondary)
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(rows) { p in row(p, selected: p.id == selected?.id).id(p.id) }
                        }
                    }.onAppear { if let id = selected?.id { proxy.scrollTo(id, anchor: .center) } }
                }
                HStack {
                    Button(checked.isEmpty ? "全选候选" : "取消选择") {
                        checked =
                            checked.isEmpty ? Set(rows.filter { !$0.archived && item($0.id) == nil }.map(\.id)) : []
                    }.buttonStyle(.link)
                    Spacer()
                    Button("加入草稿 · \(checked.count)") {
                        let chosen = products.filter { checked.contains($0.id) && !$0.archived }
                        for product in chosen { model.book.add(product) }
                        model.selection = chosen.first?.id
                        checked = []
                        filter = "全部"
                        search = ""
                        model.toast("已加入 \(chosen.count) 款，默认不公开")
                    }.buttonStyle(.borderedProminent).disabled(checked.isEmpty)
                }.padding(.bottom, 14)
            }.padding(.horizontal, 13).frame(width: 318).background(.background)
            Divider()
            Group {
                if let p = selected {
                    if let index = resources.firstIndex(where: { $0.id == p.id }) {
                        PromoEditor(
                            studio: studio, model: model, product: p, resource: $model.book.draft.resources[index])
                    } else {
                        VStack(spacing: 20) {
                            ShelfIcon(product: p, side: 96).shadow(color: .black.opacity(0.10), radius: 15, y: 6)
                            Text(p.name).font(.largeTitle.bold())
                            Text("加入后可单独配置展示资料、商店链接和入口。\n草稿保存在本机，发布前不会对外展示。")
                                .multilineTextAlignment(.center).foregroundStyle(.secondary).lineSpacing(5)
                            if !p.archived {
                                Button("加入互推草稿", systemImage: "plus") {
                                    withAnimation(reduce ? nil : .snappy) {
                                        checked.remove(p.id)
                                        model.selection = p.id
                                        model.book.add(p)
                                        filter = "全部"
                                    }
                                }.controlSize(.large).buttonStyle(.borderedProminent)
                            } else {
                                Text("请先在资料库中恢复此卡片")
                            }
                        }
                    }
                } else {
                    ContentUnavailableView(
                        "没有匹配的产品", systemImage: "square.grid.2x2", description: Text("调整筛选条件，或回到资料库添加应用。"))
                }
            }.id(selected?.id).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func row(_ p: Product, selected: Bool) -> some View {
        let r = item(p.id)
        let listing = r?[model.channel]
        return HStack(spacing: 6) {
            if r == nil && !p.archived {
                Toggle(
                    "选择 \(p.name)",
                    isOn: Binding(
                        get: { checked.contains(p.id) },
                        set: { on in
                            if on { checked.insert(p.id) } else { checked.remove(p.id) }
                        })
                ).labelsHidden().toggleStyle(.checkbox).frame(width: 17)
            } else {
                Image(systemName: p.archived ? "archivebox" : "checkmark.circle.fill")
                    .foregroundStyle(p.archived ? Color.orange : Color.accentColor).frame(width: 17)
            }
            Button {
                model.selection = p.id
            } label: {
                HStack(spacing: 5) {
                    ShelfIcon(product: p, side: 34)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(r?.name.nonEmpty ?? p.name).fontWeight(.medium).lineLimit(1)
                        Text(status(p, r)).font(.caption).lineLimit(1).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 1)
                    ForEach([0, 1], id: \.self) { i in
                        let enabled = (i == 0 ? listing?.source : listing?.target) == true
                        Image(systemName: enabled ? "checkmark.circle.fill" : "minus")
                            .foregroundStyle(enabled ? Color.teal : Color.secondary.opacity(0.5))
                            .accessibilityLabel((i == 0 ? "入口" : "被推荐") + (enabled ? "已开" : "已关"))
                            .frame(width: i == 0 ? 35 : 42)
                    }
                }.frame(height: 50).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }.padding(.leading, 6).background(
            selected ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 10))
    }
    private func status(_ product: Product, _ r: PromoResource?) -> String {
        if product.archived { return "已归档或解除关联" }
        guard let r else { return "未加入" }
        if paused(r) { return "已暂停" }
        if published(r) {
            if model.book.latest?.verified != true { return "等待核验" }
            return model.book.online ? "线上" : "本地已发布"
        }
        let listing = r[model.channel]
        let status =
            !listing.target && !listing.source
            ? "草稿" : listing.verifiedAt == nil || (listing.target && !r.authorized) ? "待复核" : "已复核"
        return r.category.title + " · " + status
    }
}

struct PromoChannelPicker: View {
    @Binding var channel: PromoChannel
    var body: some View {
        Picker("商店", selection: $channel) {
            ForEach(PromoChannel.allCases, id: \.self) { Text($0.title).tag($0) }
        }.labelsHidden().pickerStyle(.segmented)
    }
}
