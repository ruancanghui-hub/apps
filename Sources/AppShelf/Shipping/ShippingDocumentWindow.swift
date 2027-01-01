import SwiftUI
import QuickLook

struct ShippingDocumentWindow: View {
    let library: LibraryStore
    let desk: ShippingDesk
    let productID: UUID?
    @Environment(\.openWindow) private var openWindow
    @State private var document: ShippingDocument?
    @State private var problem = ""
    @State private var loading = true
    @State private var revision = UUID()

    private struct Source: Equatable {
        let product: UUID
        let workspace: Workspace.Location?
        let bundle: String
        let package: UUID?
        let busy: Bool
        let revision: UUID
    }

    var body: some View {
        Group {
            if let product = library.products.first(where: { $0.id == productID && $0.iosCandidate }) {
                let job = desk.sessions[product.id]
                let source = Source(product: product.id, workspace: product.active?.location, bundle: product.bundleID,
                                    package: job?.record?.package?.manifest.packageID, busy: job?.busy == true, revision: revision)
                Group {
                    if let document, document.package.manifest.bundleID == product.bundleID {
                        ShippingDocumentReader(product: product, document: document, refresh: { revision = UUID() })
                            .id(document.package.manifest.packageID)
                    } else if loading || source.busy {
                        ProgressView(job?.running.nonEmpty ?? "正在读取填写资料")
                    } else {
                        ContentUnavailableView {
                            Label(problem.isEmpty ? "暂未生成填写资料" : "无法读取填写资料", systemImage: "doc.text.magnifyingglass")
                        } description: {
                            Text(problem.nonEmpty ?? "请先在上架窗口生成当前工作区的资料。生成后会在这里展示正文、宣传素材路径和审核截图。")
                        } actions: {
                            Button("打开上架窗口") { openWindow(id: "shipping", value: product.id) }
                            Button("重新读取") { revision = UUID() }
                        }
                    }
                }
                .navigationTitle("\(product.name) · 上架填写资料")
                .task(id: source) {
                    let base = desk.root.appending(path: product.id.uuidString)
                    loading = true
                    let result = await Task.detached(priority: .userInitiated) {
                        Result { try ShippingDocument.read(base: base, product: product) }
                    }.value
                    guard !Task.isCancelled else { return }
                    loading = false
                    switch result {
                    case .success(let value): document = value; problem = ""
                    case .failure(let error): document = nil; problem = error.localizedDescription
                    }
                }
            } else {
                ContentUnavailableView("请选择在用的 iOS 应用", systemImage: "doc.text")
            }
        }.frame(minWidth: 915, minHeight: 610)
    }
}

private struct ShippingDocumentReader: View {
    let product: Product
    let document: ShippingDocument
    let refresh: () -> Void
    @Environment(\.openWindow) private var openWindow
    @State private var selection: Int?
    @State private var sourceMode = false
    @State private var filter = ""
    @State private var mediaGroup: Int?
    @State private var bannerVideosOnly = false
    @State private var toast = ""
    @State private var preview: URL?
    @State private var toastTask: Task<Void, Never>?

    private var sections: [ShippingDocument.Section] {
        ShippingDocument.readingOrder(document.sections)
    }

    private var active: ShippingDocument.Section? {
        sections.first { $0.id == selection } ?? sections.first(where: \.isEnglishEntry) ?? sections.first
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                navigation.frame(width: 230).background(.quaternary.opacity(0.3))
                Divider()
                VStack(spacing: 0) {
                    actions
                    Divider()
                    if sourceMode {
                        ScrollView {
                            Text(verbatim: document.source)
                                .font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(22)
                        }
                    } else if let active {
                        entries(active)
                    } else {
                        ContentUnavailableView("没有可读章节", systemImage: "doc", description: Text("请查看 Markdown 原文。"))
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .bottom) {
            if !toast.isEmpty {
                Text(toast).padding(.horizontal, 18).padding(.vertical, 9)
                    .background(.regularMaterial, in: Capsule()).shadow(radius: 4).padding(.bottom, 16)
                    .allowsHitTesting(false)
            }
        }
        .onDisappear { toastTask?.cancel() }
        .quickLookPreview($preview)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ShelfIcon(product: product, side: 42)
                VStack(alignment: .leading, spacing: 3) {
                    Text(document.file.lastPathComponent).font(.title2.weight(.semibold))
                    let info = document.package.manifest
                    Text("\(product.name)  ·  \(info.version) (\(info.build))  ·  \(document.package.created.formatted(date: .abbreviated, time: .shortened))")
                        .lineLimit(1).foregroundStyle(.secondary)
                }
                Spacer()
                Button("打开原文件", systemImage: "arrow.up.forward.square") {
                    if let url = document.localURL(document.file.lastPathComponent) { NSWorkspace.shared.open(url) }
                    else { notify("文件已移动，请刷新") }
                }
                Button("编辑上架资料", systemImage: "pencil") { openWindow(id: "shipping", value: product.id) }
                Button("刷新", systemImage: "arrow.clockwise", action: refresh)
                    .labelStyle(.iconOnly).help("重新读取磁盘上的填写资料")
            }
            HStack(spacing: 10) {
                Image(systemName: "folder").foregroundStyle(Color.accentColor)
                Text(verbatim: document.file.path).font(.system(size: 11.5, design: .monospaced))
                    .lineLimit(nil).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel("填写资料路径 \(document.file.path)")
                Button("复制路径", systemImage: "doc.on.doc") { copy(document.file.path, message: "已复制填写资料路径") }
                    .accessibilityIdentifier("shipping.document.copyPath")
                Button("定位", systemImage: "folder.badge.gearshape") { reveal(document.file) }
                    .help("在 Finder 中选中上架AppStore填写资料.md")
            }.padding(11).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 9))
            if document.modified {
                Label("文件在导出后有修改。这里展示的是磁盘上的正文，请核对后重新生成上架包。", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
        }.padding(.horizontal, 20).padding(.vertical, 15)
    }

    private func icon(_ section: ShippingDocument.Section) -> String {
        switch section.navigationTitle {
        case "应用与版本": "app"
        case "一、英文填写", "二、中文对照": "globe"
        case "三、提审前核对", "年龄分级问卷": "checklist"
        case "App 隐私标签": "hand.raised"
        case "协议发布与支持": "link"
        case "应用定价与发布", "商品定价与销售范围": "tag"
        case "宣传图与视频路径": "photo.stack"
        case "上架包文件": "folder"
        case "简体中文 · zh-Hans", "English · en-US": "globe"
        case "内购与会员": "cart"
        case "待补资料": "exclamationmark.circle"
        default: section.title.hasPrefix("商品 ") ? "bag" : "doc.text"
        }
    }

    private var navigation: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 3) {
                Text("填写资料").font(.caption.bold()).foregroundStyle(.secondary).padding(9)
                ForEach(sections) { section in
                    let selected = !sourceMode && active?.id == section.id
                    Button {
                        selection = section.id
                        mediaGroup = nil
                        bannerVideosOnly = false
                        filter = ""
                        sourceMode = false
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: icon(section)).frame(width: 18)
                            Text(section.navigationTitle).lineLimit(2).multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }.padding(.horizontal, 10).padding(.vertical, 9)
                            .foregroundStyle(selected ? Color.accentColor : Color.primary)
                            .background(selected ? Color.accentColor.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }.padding(10)
        }
    }

    private var actions: some View {
        HStack(spacing: 12) {
            Text(sourceMode ? "Markdown 原文" : active?.navigationTitle ?? "填写资料")
                .font(.title3.bold()).lineLimit(1)
            Spacer(minLength: 8)
            if !sourceMode {
                TextField("筛选本节内容", text: $filter).textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 184).accessibilityLabel("筛选本节内容")
            }
            Button(sourceMode ? "分节查看" : "查看原文", systemImage: sourceMode ? "list.bullet" : "text.alignleft") {
                sourceMode.toggle()
            }
            Button("复制全文", systemImage: "doc.on.doc") { copy(document.source, message: "已复制 Markdown 全文") }
        }.padding(.horizontal, 20).frame(height: 54)
    }

    private func entries(_ section: ShippingDocument.Section) -> some View {
        let groups = section.rows.filter { $0.kind == .heading }
        let rows = section.filtered(by: filter, group: section.isMedia ? mediaGroup : nil, bannerVideosOnly: bannerVideosOnly)
        return VStack(spacing: 0) {
            if section.isMedia {
                HStack {
                    Picker("素材分组", selection: $mediaGroup) {
                        Text("全部语言与设备").tag(nil as Int?)
                        ForEach(groups) { group in Text(group.value).tag(Optional(group.id)) }
                    }.labelsHidden().frame(maxWidth: 280).help("按语言、设备或用途选择素材")
                        .disabled(groups.isEmpty || bannerVideosOnly)
                    Toggle("标题与搜索视频", systemImage: "film", isOn: $bannerVideosOnly)
                        .toggleStyle(.button)
                        .help("仅查看中英文标题宣传栏和搜索结果主视频，再点一次查看全部素材")
                        .accessibilityIdentifier("shipping.document.bannerVideos")
                        .onChange(of: bannerVideosOnly) {
                            mediaGroup = nil
                            filter = ""
                        }
                    Spacer()
                    let candidates = rows.filter { $0.kind == .link && document.available.contains($0.value) }
                    Button("复制 \(candidates.count) 个路径", systemImage: "list.clipboard") {
                        let paths = candidates.compactMap { document.localURL($0.value)?.path }
                        guard paths.count == candidates.count else { notify("有文件已移动，请刷新后重试"); return }
                        copy(paths.joined(separator: "\n"), message: "已复制 \(paths.count) 个素材路径")
                    }.disabled(candidates.isEmpty)
                }.padding(.horizontal, 20).padding(.vertical, 11)
                Divider()
            }
            if rows.isEmpty, section.isMedia && bannerVideosOnly && filter.trimmed.isEmpty {
                ContentUnavailableView("暂未收录标题或搜索视频", systemImage: "film",
                                       description: Text("请在上架窗口生成视频并重新导出本地资料。"))
            } else if rows.isEmpty {
                ContentUnavailableView.search(text: filter)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(rows) { row in
                            entry(row).padding(.vertical, 13)
                            Divider()
                        }
                    }.padding(.horizontal, 22).padding(.bottom, 20)
                }.id("\(section.id)-\(mediaGroup ?? -1)-\(bannerVideosOnly)-\(filter)")
            }
        }.background(Color(nsColor: .textBackgroundColor))
    }

    @ViewBuilder private func entry(_ row: ShippingDocument.Row) -> some View {
        switch row.kind {
        case .heading:
            Text(row.value).font(.headline).foregroundStyle(Color.accentColor).textSelection(.enabled)
        case .text:
            Text(verbatim: row.value).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .field:
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(row.label).font(.callout.weight(.medium)).foregroundStyle(.secondary)
                    Text(verbatim: row.value.isEmpty ? "—" : row.value)
                        .font(.system(size: 14)).lineSpacing(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if !row.value.isEmpty {
                    Button("复制", systemImage: "doc.on.doc") { copy(row.value, message: "已复制" + row.label) }
                        .controlSize(.small).help("复制" + row.label).accessibilityLabel("复制" + row.label)
                }
            }
        case .link:
            attachment(row)
        }
    }

    private func attachment(_ row: ShippingDocument.Row) -> some View {
        let url = document.localURL(row.value)
        let image = ["png", "jpg", "jpeg"].contains(url?.pathExtension.lowercased() ?? "")
        let video = ["mp4", "mov"].contains(url?.pathExtension.lowercased() ?? "")
        return HStack(spacing: 14) {
            if let url {
                Button {
                    guard let file = document.localURL(row.value) else { notify("文件已移动，请刷新"); return }
                    if image || video { preview = file } else { NSWorkspace.shared.open(file) }
                } label: {
                    Group {
                        if image { MediaThumb(path: url.path) }
                        else { Image(systemName: video ? "play.rectangle" : "doc.text").font(.title2) }
                    }.frame(width: 53, height: image ? 82 : 48).contentShape(Rectangle())
                }.buttonStyle(.plain).help("查看 " + row.label).accessibilityLabel("查看 " + row.label)
            } else {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).frame(width: 53)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(row.label).fontWeight(.medium).textSelection(.enabled)
                Text(verbatim: row.value).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if let url {
                    DisclosureGroup("完整路径") {
                        Text(verbatim: url.path).font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }.font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("文件不可用或不属于本包").font(.caption).foregroundStyle(.orange)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if let url {
                VStack(spacing: 7) {
                    Button("复制路径", systemImage: "doc.on.doc") { copy(url.path, message: "已复制文件路径") }
                        .help(url.path).accessibilityLabel("复制路径 " + row.value)
                    Button("定位", systemImage: "folder") { reveal(url) }
                        .help("在 Finder 中选中 " + row.value).accessibilityLabel("定位 " + row.value)
                }.controlSize(.small)
            }
        }
    }

    private func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func copy(_ text: String, message: String) {
        NSPasteboard.general.clearContents()
        notify(NSPasteboard.general.setString(text, forType: .string) ? message : "无法写入剪贴板")
    }

    private func notify(_ message: String) {
        toastTask?.cancel()
        toast = message
        toastTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.7))
            if !Task.isCancelled { toast = "" }
        }
    }
}
