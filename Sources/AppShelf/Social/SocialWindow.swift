import SwiftUI
import UniformTypeIdentifiers

struct SocialWindow: View {
    let store: LibraryStore
    let promotion: PromoWorkspace
    let productID: UUID?

    var body: some View {
        Group {
            if let product = store.products.first(where: { $0.id == productID }) {
                SocialWorkspace(product: product, promotion: promotion).id(product.active?.location).id(product.id)
            } else {
                ContentUnavailableView("未找到应用", systemImage: "square.dashed", description: Text("请从应用卡片重新打开推广工作室。"))
            }
        }
        .frame(minWidth: 1010, minHeight: 650)
    }
}

struct SocialWorkspace: View {
    let product: Product
    let promotion: PromoWorkspace
    @State private var model: SocialStudio
    @State private var platform: SocialPlatform = .rednote
    @State private var targeted = false
    @State private var motion = true
    @Environment(\.controlActiveState) private var active

    init(product: Product, promotion: PromoWorkspace) {
        self.product = product
        self.promotion = promotion
        _model = State(
            initialValue: SocialStudio(product: product, base: promotion.files.folder.deletingLastPathComponent()))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                ScrollView {
                    SocialInputs(
                        model: model, product: product, platform: platform, motion: motion, choose: choose,
                        chooseEnglish: { chooseImages(english: true) }
                    )
                    .padding(18).disabled(model.busy || !model.ready)
                }
                .frame(width: 310).background(Color.shelfCard)
                Divider()
                if motion {
                    MotionStoryboard(model: model).id(model.motionRevision)
                } else {
                    VStack(spacing: 16) {
                        HStack(spacing: 12) {
                            SocialPlatformTabs(selection: $platform)
                            Button("导出全部…", systemImage: "square.and.arrow.up", action: model.export)
                                .fixedSize()
                                .disabled(
                                    model.draft.latest == nil || model.busy || model.canRetryRender || model.needsReload
                                )
                                .help("将当前成品导出到新文件夹，保留已编辑的文案")
                        }
                        SocialOutput(model: model, platform: platform, choose: choose)
                    }.padding(20).background(Color.shelfCanvas)
                }
            }
            Divider()
            status
        }
        .navigationTitle(product.name + " · 推广工作室")
        .onAppear { model.start(product, promotion: promotion) }
        .onChange(of: active) {
            if active == .key, motion, model.ready, !model.busy, !model.preparingMotion, product.active != nil {
                model.refreshMotion()
            }
        }
        .onDisappear { model.cancel() }
        .overlay {
            if targeted { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor, lineWidth: 3) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard model.ready, !model.busy, !urls.isEmpty, !motion || product.active == nil else { return false }
            if motion && urls.contains(where: { ["mov", "mp4", "m4v"].contains($0.pathExtension.lowercased()) }) {
                return false
            }
            if urls.count == 1, let file = urls.first, ["mov", "mp4", "m4v"].contains(file.pathExtension.lowercased()) {
                model.setMovie(file)
            } else {
                model.add(urls)
            }
            return true
        } isTargeted: {
            targeted = $0 && (!motion || product.active == nil)
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            ShelfIcon(product: product, side: 40)
            VStack(alignment: .leading, spacing: 4) {
                Text(product.name).font(.title2.bold()).lineLimit(1)
                if motion {
                    Text("源码和素材仅在本机分析").foregroundStyle(.secondary).font(.callout)
                } else {
                    Text(model.shareThumbnails ? "允许发送所选图片的缩略图" : "仅发送推广资料和画面类别")
                        .foregroundStyle(.secondary).font(.callout)
                }
            }
            Spacer()
            Picker("制作方式", selection: $motion) {
                Text("交互短片").tag(true)
                Text("七平台素材").tag(false)
            }
            .labelsHidden().pickerStyle(.segmented).fixedSize().disabled(model.busy)
            Spacer()
            if motion {
                if let result = model.motionOutput {
                    Button("上次放映页", systemImage: "play.rectangle") {
                        NSWorkspace.shared.open(result.appending(path: "index.html"))
                    }.help(result.path)
                }
                Button("制作 4 条短片…", systemImage: "film.stack") { model.exportMotion(product) }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(!model.ready || model.busy || model.motionProject == nil)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("制作抖音、Facebook、快手及 YouTube 视频、海报、分镜和文案，保存至新文件夹")
            } else {
                Button(model.draft.images.isEmpty ? "本机生成文案" : "本机生成素材") { model.generate() }
                    .controlSize(.large)
                    .disabled(!model.ready || model.busy).keyboardShortcut(.return, modifiers: .command)
                Divider().frame(height: 32)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(SocialCodex.modelTitle + " · Ultra").font(.headline)
                    Text("每平台 18 秒短片、4 张图和文案")
                        .foregroundStyle(.secondary).font(.caption)
                }
                Button {
                    model.generate(codex: true)
                } label: {
                    Label(model.generatingCodex ? "Codex 生成中" : "用 Codex 生成", systemImage: "sparkles")
                }
                .buttonStyle(.borderedProminent).controlSize(.large).disabled(!model.ready || model.busy)
                .help("\(SocialCodex.modelTitle) 为 \(SocialPlatform.allCases.count) 个平台分别选材、写分镜和文案，视频与配图在本机合成")
            }
        }.padding(.horizontal, 20).padding(.vertical, 14).background(Color.shelfCard)
    }

    private var status: some View {
        HStack(spacing: 10) {
            if model.busy {
                ProgressView().controlSize(.small)
                Text(model.stage)
                TimelineView(.periodic(from: model.started, by: 1)) { context in
                    Text("\(max(0, Int(context.date.timeIntervalSince(model.started)))) 秒")
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                Spacer()
                Button("取消", action: model.cancel)
            } else if !model.ready {
                Text(model.errorMessage.isEmpty ? "尚未加载推广资料" : model.errorMessage)
                Spacer()
                Button("重新加载") { model.start(product, promotion: promotion) }
            } else if motion && (model.errorMessage.isEmpty || model.canRetryRender || model.needsReload) {
                if model.preparingMotion {
                    ProgressView().controlSize(.small)
                    Text("正在整理项目线索和分镜")
                } else if !model.motionIssue.isEmpty {
                    Label("分析未完成", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                } else {
                    Label("本机制作", systemImage: "desktopcomputer")
                }
                Spacer()
                Text(model.message.isEmpty ? "每个平台独立导出竖屏视频、4 张海报、分镜和文案" : model.message)
                    .foregroundStyle(.secondary).lineLimit(2)
            } else if model.canRetryRender {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(model.errorMessage.isEmpty ? "新稿已就绪，可以继续制作素材。" : model.errorMessage)
                    .textSelection(.enabled)
                Spacer()
                Button("关闭新稿") { model.discardPreview() }
                Button("重试本机合成") { model.retryRender() }.buttonStyle(.borderedProminent)
            } else if !model.errorMessage.isEmpty || model.needsReload {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(model.errorMessage.isEmpty ? "上次的文案暂时无法读取。" : model.errorMessage).textSelection(.enabled)
                Spacer()
                if model.retryCodex && !motion {
                    Button("用本机生成") { model.generate() }
                    Button("重试 Codex") { model.generate(codex: true) }.buttonStyle(.borderedProminent)
                } else if model.needsReload {
                    Button("重新读取") { model.reload() }
                } else {
                    Button("知道了") { model.errorMessage = "" }
                }
            } else {
                if model.draft.changed, model.draft.latest != nil {
                    Label("资料已修改，预览和导出仍为上次成品", systemImage: "arrow.clockwise.circle")
                        .foregroundStyle(.orange)
                } else if let pack = model.draft.latest {
                    Label(pack.outputSummary, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(pack.created, format: .dateTime.month().day().hour().minute()).foregroundStyle(.secondary)
                }
                Spacer()
                Text(model.message.isEmpty ? "素材保存在本机，发布前请核对画面与文案" : model.message)
                    .foregroundStyle(.secondary).lineLimit(2)
            }
        }.font(.callout).padding(.horizontal, 20).frame(minHeight: 40).background(Color.shelfCard)
    }

    private func choose() {
        chooseImages(english: false)
    }

    private func chooseImages(english: Bool) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.title = english ? "选择 \(model.draft.images.count) 张英文截图，按文件名顺序一一对应" : "按文件名排序导入，最多 6 张，可调整顺序"
        panel.allowsMultipleSelection = true
        panel.prompt = "导入"
        if panel.runModal() == .OK {
            let urls = panel.urls.sorted {
                $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
            }
            if english { model.setEnglishImages(urls) } else { model.add(urls) }
        }
    }
}

private struct SocialPlatformTabs: View {
    @Binding var selection: SocialPlatform
    @State private var hovered: SocialPlatform?
    @Namespace private var highlight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(SocialPlatform.allCases) { item in
                let selected = item == selection
                Button {
                    selection = item
                } label: {
                    VStack(spacing: 2) {
                        Text(item.title).font(.callout.weight(.semibold))
                            .lineLimit(1).minimumScaleFactor(0.84)
                        Text(item.language).font(.caption2)
                            .foregroundStyle(selected ? Color.accentColor : .secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 8)
                                .fill(Color.shelfCard)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor.opacity(0.45))
                                )
                                .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
                                .matchedGeometryEffect(id: "selected", in: highlight)
                        } else if hovered == item {
                            RoundedRectangle(cornerRadius: 8).fill(.primary.opacity(0.05))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { inside in hovered = inside ? item : nil }
                .accessibilityLabel("\(item.title) · \(item.language)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 11))
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("目标平台")
    }
}

private struct SocialInputs: View {
    @Bindable var model: SocialStudio
    let product: Product
    let platform: SocialPlatform
    let motion: Bool
    let choose: () -> Void
    let chooseEnglish: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if motion {
                MotionSources(model: model, product: product)
            } else {
                CampaignInputs(model: model, product: product, platform: platform)
            }
            if !motion || product.active == nil {
                Divider()
                HStack {
                    PromoHeading(title: "应用截图", icon: "photo.on.rectangle")
                    Spacer()
                    Text("\(model.draft.images.count) / 6").foregroundStyle(.secondary).monospacedDigit()
                }
                if model.draft.images.isEmpty {
                    Button(action: choose) {
                        VStack(spacing: 7) {
                            Image(systemName: "photo.badge.plus").font(.title).foregroundStyle(Color.accentColor)
                            Text("点击导入或拖入截图")
                            Text("PNG、JPEG、HEIC 等").font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 102)
                        .background(Color.shelfCanvas, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10).strokeBorder(
                                Color.secondary.opacity(0.4), style: StrokeStyle(dash: [5])))
                    }.buttonStyle(.plain)
                    if let space = product.active {
                        Button("重新查找工程截图", systemImage: "arrow.clockwise") { model.discover(space) }
                            .buttonStyle(.link).help(space.path)
                    }
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                        ForEach(Array(model.draft.images.enumerated()), id: \.element) { index, id in
                            source(id, index: index)
                        }
                    }
                }
                HStack {
                    Button("导入图片", systemImage: "plus", action: choose)
                    Spacer()
                    Button("模拟器截图", systemImage: "iphone") { model.capture(product) }
                        .help("启动一台装有此应用的 iOS 模拟器。可切换页面多次拍摄。")
                }.disabled(model.draft.images.count >= 6)
                if !motion && platform.isEnglish {
                    englishSettings
                }
            }
            Divider()
            PromoHeading(title: "推广资料", icon: "text.alignleft")
            VStack(alignment: .leading, spacing: 10) {
                field("应用名称", "应用名称", text: $model.draft.brief.name)
                field("一句话介绍", "它帮用户解决了什么问题？", text: $model.draft.brief.summary, lines: 2...5)
                field(
                    "功能亮点 · 每行一条", motion ? "填写真实的核心操作" : "按截图顺序填写亮点",
                    text: Binding(
                        get: { model.draft.brief.highlights.joined(separator: "\n") },
                        set: { model.draft.brief.highlights = $0.components(separatedBy: "\n") }
                    ), lines: 3...6)
                if motion {
                    field("英文名称", "App name", text: $model.english.name)
                } else {
                    field("目标人群", "选填，例如备考的学生", text: $model.draft.brief.audience)
                    field("下载链接", "选填，https://", text: $model.draft.brief.link)
                }
            }
            if !motion {
                Text("下载链接只在本机附加。填写真实场景和功能亮点，让 Codex 更准确地安排画面。")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var englishSettings: some View {
        if !model.draft.images.isEmpty {
            HStack {
                Button("替换英文截图…", action: chooseEnglish)
                if model.draft.englishImages != nil {
                    Button("恢复通用", action: { model.setEnglishImages([]) }).buttonStyle(.link)
                }
            }
            let count = model.draft.englishImages?.count ?? 0
            Text(
                count == 0
                    ? "界面文字不会翻译。检测到非拉丁文字时，本机生成会改用英文排版。可按通用截图顺序替换英文界面。" : "X、Facebook 和 YouTube 共用 \(count) 张英文截图。"
            )
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        Group {
            Divider()
            PromoHeading(title: "英文资料 · 三个平台共用", icon: "globe")
            field("英文名称", "App name", text: $model.english.name)
            field("英文介绍", "Short description", text: $model.english.summary, lines: 2...5)
            field(
                "英文亮点 · 每行对应一张图", "One highlight per line",
                text: Binding(
                    get: { model.english.highlights.joined(separator: "\n") },
                    set: { model.english.highlights = $0.components(separatedBy: "\n") }
                ), lines: 3...6)
            Text("X、Facebook 和 YouTube 的标题和配图会在本机添加英文名称。英文介绍、亮点仅供本机生成，Codex 根据通用推广资料撰写英文稿。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func field(_ title: String, _ hint: String, text: Binding<String>, lines: ClosedRange<Int> = 1...1)
        -> some View
    {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.callout).foregroundStyle(.secondary)
            TextField(hint, text: text, axis: .vertical)
                .lineLimit(lines).textFieldStyle(.roundedBorder).accessibilityLabel(title)
        }
    }

    private func source(_ id: UUID, index: Int) -> some View {
        VStack(spacing: 4) {
            let sourceID = platform.isEnglish ? model.draft.englishImages?[id] ?? id : id
            SocialImage(url: model.files.source(sourceID), side: 300)
                .frame(maxWidth: .infinity).frame(height: 92)
                .background(Color.shelfCanvas, in: RoundedRectangle(cornerRadius: 7))
                .accessibilityLabel("第 \(index + 1) 张截图")
            HStack {
                Button {
                    model.draft.images.swapAt(index, index - 1)
                } label: {
                    Image(systemName: "chevron.left")
                }.disabled(index == 0).help("前移").accessibilityLabel("前移第 \(index + 1) 张")
                Button {
                    model.remove(id)
                } label: {
                    Image(systemName: "minus.circle")
                }.help("从草稿移除").accessibilityLabel("移除第 \(index + 1) 张")
                Button {
                    model.draft.images.swapAt(index, index + 1)
                } label: {
                    Image(systemName: "chevron.right")
                }.disabled(index + 1 == model.draft.images.count).help("后移").accessibilityLabel("后移第 \(index + 1) 张")
            }.buttonStyle(.borderless)
        }
    }
}
