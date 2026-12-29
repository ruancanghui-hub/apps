import SwiftUI

private enum ShelfSheet: Identifiable {
    case edit(Product)
    case scan([String])
    var id: String {
        switch self {
        case .edit(let p): p.id.uuidString
        case .scan: "scan"
        }
    }
}

struct LibraryView: View {
    let store: LibraryStore
    @State private var query = LibraryQuery()
    @State private var selected: UUID?
    @State private var detail = DetailPage.workspace
    @State private var showDetails = true
    @State private var sheet: ShelfSheet?
    @State private var deleting: Product?
    @State private var dropping = false
    @State private var edits = DraftScratchpad()
    @FocusState private var searchFocus: Bool
    @FocusState private var gridFocus: Bool
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.scenePhase) private var phase

    private var motion: Animation? { reduce ? nil : .snappy(duration: 0.24) }
    private var modal: Binding<Bool> { Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }) }

    var body: some View {
        let git = query.needsSnapshots ? store.snapshots : [:]
        let results = query.select(store.products, git)
        let current = results.first { $0.id == selected } ?? results.first
        NavigationSplitView {
            sidebar.navigationSplitViewColumnWidth(min: 170, ideal: 195, max: 260)
        } detail: {
            content(results, current: current)
                .navigationTitle(query.scope.rawValue)
                .toolbar { toolbar(current: current) }
                .inspector(isPresented: Binding(get: { showDetails && current != nil }, set: { showDetails = $0 })) {
                    if let app = current {
                        InspectorView(
                            store: store, product: app, edits: edits, page: $detail,
                            match: query.matchingWorkspace(app, git),
                            pageMatch: query.matchingPage(app), edit: { sheet = .edit(app) },
                            clear: { query.text = "" }
                        )
                        .id(app.id)
                        .inspectorColumnWidth(min: 322, ideal: 354, max: 510)
                    }
                }
        }
        .overlay(alignment: .bottom) { ToastOverlay(store: store) }
        .overlay { if dropping { dropTarget } }
        .dropDestination(for: URL.self) { urls, _ in
            let paths = urls.filter { $0.isFileURL && !PathTools.identity($0.path).isEmpty }.map(\.path)
            guard !paths.isEmpty else {
                store.toast("请拖入项目文件夹")
                return false
            }
            sheet = .scan(paths)
            return true
        } isTargeted: {
            dropping = $0
        }
        .sheet(item: $sheet) { item in
            switch item {
            case .edit(let product):
                ProductEditor(store: store, product: product, saved: didSave)
            case .scan(let paths): ImportView(store: store, roots: paths)
            }
        }
        .alert("从资料库移除“\(deleting?.name ?? "")”？", isPresented: modal) {
            Button("取消", role: .cancel) {}
            Button("移除", role: .destructive) {
                if let p = deleting, store.remove(p.id) { store.toast("已移除卡片，原工程保持不变") }
            }
        } message: {
            Text("将移除此卡片的本地进度和协议记录。工程目录、Git 仓库和公开页面都会保留。")
        }
        .focusedSceneValue(\.libraryActions, actions(for: current))
        .onAppear { store.refreshIfNeeded(priority: current?.active?.id) }
        .onChange(of: store.products.count) { old, new in
            if new > old { showDetails = true }
        }
        .onChange(of: phase) { _, newValue in
            if newValue == .active { store.refreshIfNeeded(priority: current?.active?.id) }
        }
        .onChange(of: results.map(\.id)) { _, ids in
            if !ids.contains(where: { $0 == selected }) {
                selected = ids.first
                if let app = current {
                    detail =
                        [.pending, .independent, .shared].contains(query.scope) || query.matchingPage(app) != nil
                        ? .agreements : .workspace
                }
            }
        }
        .onChange(of: query.text) { _, _ in
            selected = results.first?.id
            detail =
                [.pending, .independent, .shared].contains(query.scope)
                    || results.first.flatMap { query.matchingPage($0) } != nil ? .agreements : .workspace
        }
    }

    private func actions(for current: Product?) -> LibraryActions {
        LibraryActions(
            search: { searchFocus = true }, add: create, scan: scan,
            open: {
                if let app = current {
                    if app.workspaces.count > 1 && app.selectedWorkspaceID == nil {
                        choose(app, .workspace)
                        store.toast("请先选择工作区")
                    } else {
                        open(app, app.preferredTool ?? store.defaultTool)
                    }
                }
            }, handoff: { if let app = current { choose(app, .handoff) } },
            refresh: { store.refreshAll(priority: current?.active?.id) },
            canOpen: current?.active != nil)
    }

    private var dropTarget: some View {
        RoundedRectangle(cornerRadius: 18).fill(.ultraThinMaterial)
            .overlay {
                RoundedRectangle(cornerRadius: 18).strokeBorder(
                    Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [9, 5]))
            }
            .overlay { Label("松开以预览项目", systemImage: "folder.badge.plus").font(.title2.weight(.semibold)) }
            .padding(15).allowsHitTesting(false)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 36, height: 36)
                Text("应用架").font(.system(size: 18, weight: .semibold))
            }.padding(.horizontal, 15).padding(.top, 7).padding(.bottom, 8)
            List(
                selection: Binding<LibraryScope?>(
                    get: { query.scope },
                    set: { newScope in
                        guard let newScope else { return }
                        query.scope = newScope
                        query.text = ""
                        query.platform = ""
                        selected = nil
                        detail = [.pending, .independent, .shared].contains(newScope) ? .agreements : .workspace
                        showDetails = true
                    })
            ) {
                Section("资料库") { sidebarRows([.all, .recent, .favorite, .modified, .multiple]) }
                Section("上线资料") { sidebarRows([.pending, .independent, .shared]) }
                Section("整理") { sidebarRows([.archive]) }
            }.listStyle(.sidebar)
            Divider()
            HStack {
                SettingsLink { Image(systemName: "gearshape").font(.title3) }.help("设置与备份").accessibilityLabel("设置与备份")
                Spacer()
                Button(action: scan) { Image(systemName: "folder.badge.plus").font(.title3) }.help("扫描目录")
                    .accessibilityLabel("扫描项目目录")
                Button(action: create) { Image(systemName: "plus").font(.title3) }.help("手动添加卡片").accessibilityLabel(
                    "手动添加卡片")
            }.padding(.horizontal, 19).frame(height: 48).buttonStyle(.plain)
        }
    }

    private func sidebarRows(_ keys: [LibraryScope]) -> some View {
        ForEach(keys) { s in
            let git = s.needsSnapshots ? store.snapshots : [:]
            Label(s.rawValue, systemImage: s.symbol)
                .badge(store.products.filter { s.includes($0, git) }.count)
                .tag(s)
        }
    }

    @ToolbarContentBuilder private func toolbar(current: Product?) -> some ToolbarContent {
        ToolbarItem(placement: .principal) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索应用、目录、仓库或网址", text: $query.text)
                    .textFieldStyle(.plain).focused($searchFocus)
                    .onSubmit {
                        if let app = current {
                            choose(app, detail)
                            gridFocus = true
                        }
                    }
                    .onExitCommand {
                        query.text = ""
                        searchFocus = false
                    }
                if query.text.isEmpty {
                    Text("⌘K").foregroundStyle(.secondary).font(.caption)
                } else {
                    Button {
                        query.text = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain).help("清空搜索")
                }
            }.padding(.vertical, 7).padding(.horizontal, 10).frame(minWidth: 200, idealWidth: 325, maxWidth: 390)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 9))
                .overlay(
                    RoundedRectangle(cornerRadius: 9).stroke(searchFocus ? Color.accentColor : .clear, lineWidth: 1.5))
        }
        ToolbarItemGroup {
            Button {
                if store.refreshing { store.stopRefresh() } else { store.refreshAll(priority: current?.active?.id) }
            } label: {
                if store.refreshing { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.clockwise") }
            }.help(store.refreshing ? "停止刷新" : "刷新 Git 状态")
                .accessibilityLabel(store.refreshing ? "停止刷新" : "刷新 Git 状态")
            Menu {
                Button("扫描项目目录…", action: scan)
                if !store.roots.isEmpty { Button("重新扫描已保存目录") { sheet = .scan(store.roots) } }
                Button("手动添加应用…", action: create)
            } label: {
                Image(systemName: "plus")
            }.help("添加应用")
            Button {
                withAnimation(motion) { showDetails.toggle() }
            } label: {
                Image(systemName: "sidebar.right")
            }.disabled(current == nil).help("显示或隐藏详情")
        }
    }

    @ViewBuilder private func content(_ results: [Product], current: Product?) -> some View {
        if !store.fatalMessage.isEmpty {
            ContentUnavailableView(
                "资料库暂时不可用", systemImage: "externaldrive.badge.exclamationmark", description: Text(store.fatalMessage))
        } else if store.products.isEmpty {
            StartShelf(scan: scan, quickScan: { sheet = .scan([$0]) }, create: create)
                .background(Color.shelfCanvas)
        } else {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Text("\(results.count) 款应用").font(.headline).monospacedDigit().contentTransition(.numericText())
                    Spacer()
                    let platforms = Set(store.products.flatMap(\.platforms)).sorted()
                    if !platforms.isEmpty {
                        Menu {
                            Picker("平台", selection: $query.platform) {
                                Text("全部平台").tag("")
                                ForEach(platforms, id: \.self) { Text($0).tag($0) }
                            }
                        } label: {
                            Label(query.platform.nonEmpty ?? "平台", systemImage: "line.3.horizontal.decrease.circle")
                        }
                        .frame(maxWidth: 130).fixedSize(horizontal: true, vertical: false)
                    }
                    Menu {
                        Picker("排序", selection: $query.order) {
                            ForEach(ShelfOrder.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                    } label: {
                        Label(query.order.rawValue, systemImage: "arrow.up.arrow.down")
                    }
                    .disabled(query.scope == .recent)
                }.menuStyle(.borderlessButton).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 21).padding(.top, 16).padding(.bottom, 3)
                if results.isEmpty {
                    ContentUnavailableView {
                        Label("暂无匹配应用", systemImage: "magnifyingglass")
                    } description: {
                        Text("更换关键词或切换分类。")
                    } actions: {
                        Button("查看全部") { query = LibraryQuery() }
                    }
                } else {
                    grid(results, current: current)
                }
            }.background(Color.shelfCanvas)
        }
    }

    private func grid(_ apps: [Product], current: Product?) -> some View {
        GeometryReader { geo in
            let columns = max(1, Int((geo.size.width - 24) / 252))
            let id = current?.id
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(minimum: 200), spacing: 16), count: columns),
                        spacing: 16
                    ) {
                        ForEach(apps) { app in
                            ShelfCard(
                                product: app, git: app.active.flatMap { store.snapshots[$0.id] },
                                selected: id == app.id,
                                select: { choose(app, $0) }, favorite: { toggleFavorite(app) }, locate: { locate(app) }
                            )
                            .id(app.id)
                            .contextMenu { menu(for: app) }
                            .transition(reduce ? .identity : .scale(scale: 0.96).combined(with: .opacity))
                        }
                    }.padding(.horizontal, 20).padding(.vertical, 15)
                        .animation(motion, value: apps.map(\.id))
                }
                .focusable().focused($gridFocus).focusEffectDisabled()
                .onMoveCommand { direction in
                    let offset: Int
                    switch direction {
                    case .left: offset = -1
                    case .right: offset = 1
                    case .up: offset = -columns
                    case .down: offset = columns
                    default: return
                    }
                    guard !apps.isEmpty else { return }
                    let index = min(apps.count - 1, max(0, (apps.firstIndex { $0.id == id } ?? 0) + offset))
                    selected = apps[index].id
                    detail = .workspace
                    withAnimation(motion) { proxy.scrollTo(apps[index].id) }
                }
                .onKeyPress(.return) {
                    if let current { choose(current, detail) }
                    return .handled
                }
                .onChange(of: query.text) { _, _ in if let first = apps.first { proxy.scrollTo(first.id, anchor: .top) }
                }
            }
        }
    }

    @ViewBuilder private func menu(for app: Product) -> some View {
        Button("在 Finder 中打开") { locate(app) }.disabled(app.active == nil)
        if let space = app.active {
            Button("复制工程路径") { ShelfPanel.copy(space.path, store) }
            let remote = space.web(store.snapshots[space.id])
            if !remote.isEmpty, let url = URL(string: remote) {
                Button("打开仓库网页") { NSWorkspace.shared.open(url) }
                Button("复制仓库网页") { ShelfPanel.copy(remote, store) }
            }
            ForEach(DevTool.allCases, id: \.self) { tool in
                Button("用 \(tool.rawValue) 打开") { open(app, tool) }
            }
            Button("准备交接") { choose(app, .handoff) }
        }
        Button("上线协议") { choose(app, .agreements) }
        Divider()
        Button("编辑卡片…") { sheet = .edit(app) }
        Button(app.favorite ? "取消收藏" : "收藏") { toggleFavorite(app) }
        Button(app.archived ? "恢复到资料库" : "归档") { store.update(app.id) { $0.archived.toggle() } }
        Button("移除卡片…", role: .destructive) { deleting = app }
    }

    private func didSave(_ id: UUID) {
        let archived = store.products.first(where: { $0.id == id })?.archived == true
        query = LibraryQuery(scope: archived ? .archive : .all)
        selected = id
        detail = .workspace
        showDetails = true
    }
    private func create() { sheet = .edit(Product(name: "")) }
    private func scan() {
        let paths = ShelfPanel.folders()
        if !paths.isEmpty { sheet = .scan(paths) }
    }
    private func locate(_ app: Product) {
        guard let space = app.active else {
            sheet = .edit(app)
            return
        }
        if query.matchingWorkspace(app, store.snapshots) != nil {
            choose(app, .workspace)
            return
        }
        ShelfPanel.finder(space, store, product: app)
    }
    private func open(_ app: Product, _ tool: DevTool) {
        guard query.matchingWorkspace(app, store.snapshots) == nil else {
            choose(app, .workspace)
            return
        }
        Task { await ToolLauncher.open(store: store, product: app, tool: tool) }
    }
    private func choose(_ product: Product, _ page: DetailPage) {
        selected = product.id
        detail = page
        showDetails = true
        searchFocus = false
        gridFocus = true
    }
    private func toggleFavorite(_ app: Product) { store.update(app.id) { $0.favorite.toggle() } }
}
