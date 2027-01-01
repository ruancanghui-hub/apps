import SwiftUI

struct PromoEditor: View {
    let studio: PromoStudio
    @Bindable var model: PromoWorkspace
    let product: Product
    @Binding var resource: PromoResource
    @State private var category: PromoCategory?
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var channel: PromoChannel { model.channel }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(product.name).font(.title2.bold()).lineLimit(1)
                        Text("公开码  " + resource.code).textSelection(.enabled).font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    PromoChannelPicker(channel: $model.channel).frame(width: 226)
                }
                if product.archived {
                    Label("原卡片已归档或移除。请先在发布页暂停线上展示，再关闭草稿开关。", systemImage: "exclamationmark.triangle").foregroundStyle(
                        .orange)
                }
                publicDetails
                PromoChannelEditor(
                    studio: studio, model: model, resource: resource, listing: $resource[channel], channel: channel
                )
                .id(channel)
            }.padding(22).frame(maxWidth: 910)
        }
        .confirmationDialog(
            "更换分类将清除此作品在两套方案和各入口中的位置记录。",
            isPresented: Binding(get: { category != nil }, set: { if !$0 { category = nil } }),
            titleVisibility: .visible
        ) {
            Button("更换主类别") { if let category { model.book.draft.changeCategory(resource.id, to: category) } }
            Button("取消", role: .cancel) {}
        }
    }
    private var publicDetails: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                PromoHeading(title: "公开资料", icon: "rectangle.stack")
                Spacer()
                Picker(
                    "主类别",
                    selection: Binding(
                        get: { resource.category },
                        set: { c in
                            if c != resource.category { category = c }
                        })
                ) {
                    ForEach(PromoCategory.allCases, id: \.self) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented).frame(width: 195)
            }
            HStack(spacing: 18) {
                if resource.icon.isEmpty {
                    Image(systemName: "photo.badge.plus").font(.largeTitle).foregroundStyle(.secondary)
                        .frame(width: 76, height: 76).background(.quaternary, in: RoundedRectangle(cornerRadius: 17))
                } else {
                    ShelfIcon(
                        product: Product(
                            name: resource.name, iconPath: model.files.icons.appending(path: resource.icon).path),
                        side: 76
                    )
                    .id(resource.icon).transition(reduce ? .identity : .scale.combined(with: .opacity))
                }
                VStack(alignment: .leading, spacing: 8) {
                    TextField("公开名称", text: $resource.name)
                    TextField("一句话介绍用途或玩法", text: $resource.summary)
                    HStack {
                        Button("选择图片…") {
                            if let path = ShelfPanel.file([.image]) {
                                model.setIcon(URL(fileURLWithPath: path), id: product.id)
                            }
                        }
                        Button("使用卡片图标") { model.setIcon(URL(fileURLWithPath: product.iconPath), id: product.id) }
                            .disabled(product.iconPath.isEmpty)
                        Spacer()
                        Text("\(resource.summary.utf16.count) / 100").font(.caption).foregroundStyle(.secondary)
                    }
                }.textFieldStyle(.roundedBorder)
            }
            Toggle("已确认公开名称、介绍及图标的展示授权", isOn: $resource.authorized)
                .disabled(resource.icon.isEmpty || resource.summary.isEmpty || resource.name.isEmpty)
        }.promoCard().animation(reduce ? nil : .snappy, value: resource.icon)
    }
}

struct PromoChannelEditor: View {
    let studio: PromoStudio
    @Bindable var model: PromoWorkspace
    let resource: PromoResource
    @Binding var listing: PromoListing
    let channel: PromoChannel
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var destination: PromoDestination? { listing.destination(channel) }
    private var key: String { resource.key(channel) }
    private var valid: Bool {
        !listing.publisher.isEmpty && listing.publisher == model.book.draft.developer
            && listing.market == model.book.draft.market
            && listing.age >= 0 && (listing.target || !listing.storeURL.isEmpty ? destination != nil : true)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                PromoHeading(title: channel.title, icon: "storefront")
                Spacer()
                Toggle("提供入口", isOn: $listing.source)
                Toggle("允许被推荐", isOn: $listing.target)
            }.toggleStyle(.switch).controlSize(.small)
            Text("两个开关仅影响当前商店。修改先保存为草稿，线上紧急下架请使用发布页的暂停功能。")
                .font(.callout).foregroundStyle(.secondary)
            Divider()
            if model.book.draft.developer.isEmpty {
                Button("先设置统一发行主体和目标市场…") { studio.setup = true }.buttonStyle(.link)
            }
            HStack {
                TextField("商店显示的发行主体", text: $listing.publisher)
                TextField("市场", text: $listing.market).frame(width: 55)
                    .disabled(channel == .ios && listing.storefront != nil)
                Button("使用站点资料") {
                    listing.publisher = model.book.draft.developer
                    if channel != .ios || listing.storefront == nil { listing.market = model.book.draft.market }
                }.disabled(model.book.draft.developer.isEmpty)
                Picker("最低适龄", selection: $listing.age) {
                    Text("待核验").tag(-1)
                    ForEach(0...18, id: \.self) { Text("\($0)+").tag($0) }
                }.frame(width: 160)
            }
            if channel == .ios && listing.storefront != nil && listing.market != model.book.draft.market {
                Text("当前评分和在售版本属于 \(listing.market.uppercased()) 区，请先在「上架」中核验并切换市场。")
                    .font(.callout).foregroundStyle(.orange)
            }
            HStack {
                TextField("官方商店详情链接", text: $listing.storeURL)
                Button("查看商店", systemImage: "arrow.up.right.square") {
                    if destination != nil, let url = URL(string: listing.storeURL) { NSWorkspace.shared.open(url) }
                }.disabled(destination == nil || model.demo)
            }
            if let destination {
                Label(
                    "已识别 \(destination.id)" + (destination.campaign == nil ? "" : " · 携带活动参数"),
                    systemImage: "checkmark.seal"
                )
                .foregroundStyle(.teal).font(.callout).textSelection(.enabled)
            } else if !listing.storeURL.isEmpty {
                Text("请使用本市场的官方商店详情页，去除无关跟踪参数或跳转链接。").foregroundStyle(.orange)
            }
            HStack {
                Toggle("已核实同一主体、在售市场、分级及非儿童定向", isOn: stamp($listing.verifiedAt)).disabled(!valid)
                Spacer()
                if let date = listing.verifiedAt { Text(date, style: .date).font(.caption).foregroundStyle(.secondary) }
            }
            if listing.source {
                Divider()
                entry
            } else if model.book.link(resource, channel) != nil {
                DisclosureGroup("预留客户端入口 · 尚未开启") {
                    entry.padding(.top, 10)
                }
            }
        }.textFieldStyle(.roundedBorder).promoCard()
            .animation(reduce ? nil : .snappy(duration: 0.24), value: listing.source)
    }

    private var entry: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                PromoHeading(title: "更多作品 · 固定入口", icon: "link")
                PromoBadge(text: listing.testedAt == nil ? "待接入验证" : "已真机验证")
                Spacer()
                Picker("位置", selection: $listing.position) {
                    Text("主菜单").tag("menu")
                    Text("首页").tag("home")
                    Text("我的").tag("profile")
                }.frame(width: 153)
            }
            if let link = model.book.link(resource, channel) {
                Text(link).textSelection(.enabled).font(.callout.monospaced()).foregroundStyle(.secondary)
                HStack {
                    Button("复制链接") { model.copy(link) }
                    Button("复制接入说明") {
                        model.copy(
                            "在\(resource.name)的「\(["home":"首页","menu":"主菜单","profile":"我的"][listing.position] ?? "")」增加「更多作品」。仅点击时通过系统浏览器组件打开 \(link) ，失败时改用系统浏览器。返回时保留输入和游戏状态，验证停用页后登记客户端版本。"
                        )
                    }
                    Button("复制 Flutter 参数") {
                        let flag = channel == .ios ? "MORE_WORKS_IOS_URL" : "MORE_WORKS_ANDROID_URL"
                        guard !link.contains("'") else {
                            model.error = "地址中不能包含单引号"
                            return
                        }
                        model.copy("--dart-define='APP_SHELF_CODE=\(resource.code)' --dart-define='\(flag)=\(link)'")
                    }
                    Button("查看推荐方案") {
                        model.source = key
                        model.scope = key
                        model.proof = false
                        studio.page = .plan
                    }.disabled(!listing.source)
                }
            } else {
                if !model.demo {
                    HStack {
                        Button("配置 HTTPS 地址后生成固定链接…") { studio.setup = true }.buttonStyle(.link)
                        Button("复制本地调试地址") {
                            model.copy("http://127.0.0.1:8787/v1/" + model.book.fragment(resource, channel))
                        }.help("供本机 8787 端口的预览服务使用，不能填入正式客户端")
                    }
                } else {
                    Text("使用演示入口，不会生成正式客户端链接。").foregroundStyle(.secondary)
                }
            }
            HStack {
                TextField("首次接入的客户端版本", text: $listing.clientVersion)
                Toggle("已真机验证入口和返回", isOn: stamp($listing.testedAt))
                    .disabled(
                        listing.clientVersion.isEmpty || (!model.demo && model.book.link(resource, channel) == nil))
                if let date = listing.testedAt { Text(date, style: .date).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }
    private func stamp(_ date: Binding<Date?>) -> Binding<Bool> {
        Binding(get: { date.wrappedValue != nil }, set: { date.wrappedValue = $0 ? .now : nil })
    }
}
