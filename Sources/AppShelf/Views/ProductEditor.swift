import SwiftUI

struct ProductEditor: View {
    let store: LibraryStore
    let original: Product
    let saved: (UUID) -> Void
    @State private var draft: Product
    @State private var selected: UUID?
    @State private var removing: Workspace?
    @State private var relocating: Workspace?
    @State private var error = ""
    @State private var reading = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduce
    private let editing: Bool

    init(store: LibraryStore, product: Product, saved: @escaping (UUID) -> Void) {
        self.store = store
        self.original = product
        self.saved = saved
        _draft = State(initialValue: product)
        _selected = State(initialValue: product.active?.id)
        editing = store.products.contains { $0.id == product.id }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(editing ? "编辑卡片" : "添加应用").font(.title2.bold())
                Spacer()
                if reading { ProgressView().controlSize(.small) }
            }.padding(20)
            Divider()
            Form {
                Section {
                    HStack(spacing: 14) {
                        ShelfIcon(product: draft, side: 57)
                        VStack(alignment: .leading, spacing: 8) {
                            TextField("应用名称", text: $draft.name, prompt: Text("必填"))
                            HStack {
                                Button("选择图标…") {
                                    if let file = ShelfPanel.file([.image]) { draft.iconPath = file }
                                }
                                if !draft.iconPath.isEmpty {
                                    Button("移除图标") { draft.iconPath = "" }.buttonStyle(.link)
                                }
                            }
                        }
                    }
                    TextField("搜索别名", text: $draft.aliases, prompt: Text("中文名、英文名或简称"))
                    TextField("平台", text: $draft.platform, prompt: Text("iOS / macOS / Android"))
                    TextField("包标识", text: $draft.bundleID, prompt: Text("com.example.app"))
                    Picker("首选工具", selection: $draft.preferredTool) {
                        Text("跟随设置").tag(nil as DevTool?)
                        ForEach(DevTool.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                    }
                    Toggle("收藏", isOn: $draft.favorite)
                }
                Section {
                    ForEach(draft.workspaces) { w in
                        HStack(spacing: 10) {
                            Button {
                                selected = w.id
                            } label: {
                                Image(systemName: selected == w.id ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected == w.id ? Color.accentColor : .secondary)
                            }.buttonStyle(.plain).help("选作当前工作区")
                            VStack(alignment: .leading) {
                                Text(w.title).fontWeight(.medium)
                                Text(w.path.nonEmpty ?? "尚未关联").font(.caption).foregroundStyle(.secondary)
                                    .lineLimit(2).truncationMode(.middle).help(w.path)
                            }
                            Spacer()
                            Button("重新定位…") { choose(w) }
                            Button(role: .destructive) {
                                removing = w
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless).help("移除工作区关联")
                        }
                    }
                    Button {
                        choose(nil)
                    } label: {
                        Label("添加工作区…", systemImage: "folder.badge.plus")
                    }
                } header: {
                    Text("开发工作区")
                } footer: {
                    Text("选择工程目录。可稍后补充，也可以只在卡片上管理协议网址。")
                }
                if let id = selected, let i = draft.workspaces.firstIndex(where: { $0.id == id }) {
                    Section("当前工作区") {
                        TextField("工作区别名", text: $draft.workspaces[i].label, prompt: Text("如 主工程、发行版、后端"))
                        TextField("仓库网页", text: $draft.workspaces[i].remoteWeb, prompt: Text("留空则读取 Git 远端"))
                        let root = draft.workspaces[i].root
                        if !draft.workspaces[i].path.isEmpty {
                            Button(root.isEmpty ? "关联 Git 根目录…" : "更换 Git 根目录…") { chooseRoot(i) }
                        }
                        if !root.isEmpty && draft.workspaces[i].path != root {
                            Toggle("开发工具打开工作树根目录", isOn: $draft.workspaces[i].openRoot)
                            Text(root).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                }
            }.formStyle(.grouped)
                .animation(reduce ? nil : .snappy(duration: 0.2), value: selected)
            Divider()
            HStack {
                Text(error).font(.callout).foregroundStyle(.red).lineLimit(3)
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存", action: save).keyboardShortcut(.defaultAction)
                    .disabled(draft.name.trimmed.isEmpty || reading)
            }.padding(16)
        }.frame(width: 590, height: 650)
            .confirmationDialog(
                "移除工作区？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                titleVisibility: .visible
            ) {
                if let w = removing {
                    Button("移除并清除对应进度", role: .destructive) {
                        draft.workspaces.removeAll { $0.id == w.id }
                        if selected == w.id { selected = draft.workspaces.first?.id }
                    }
                }
            } message: {
                Text("保存卡片后生效，工程文件不会被删除。")
            }
            .alert("确认重新关联工作区？", isPresented: Binding(get: { relocating != nil }, set: { if !$0 { relocating = nil } }))
        {
            if let space = relocating {
                Button("保留进度并重绑") {
                    if let i = draft.workspaces.firstIndex(where: { $0.id == space.id }) {
                        draft.workspaces[i] = space
                        selected = space.id
                    }
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            if let space = relocating, let old = draft.workspaces.first(where: { $0.id == space.id }) {
                Text("原目录\n\(old.path)\n新目录\n\(space.path)\nGit 根目录\n\(space.root.nonEmpty ?? "未关联 Git")\n请核对是否为同一工程。")
            }
        }
    }

    private func choose(_ old: Workspace?) {
        guard !reading, let path = ShelfPanel.folders(multiple: false, title: "选择开发工程目录").first else { return }
        guard !draft.workspaces.contains(where: { $0.id != old?.id && $0.path == path }) else {
            error = "这个目录已经在卡片中"
            return
        }
        let identity = PathTools.identity(path)
        guard !identity.isEmpty, path != "/" else {
            error = "请使用可访问的工程目录"
            return
        }
        error = ""
        reading = true
        Task {
            let git = await GitReader.snapshot(at: path, within: path)
            var space = old ?? Workspace(path: path)
            space.path = path
            space.root = git.root
            space.identity = identity
            space.remoteName = ""
            space.remoteWeb = ""
            if git.root.isEmpty { space.openRoot = false }
            if let old {
                if old.path != path || old.identity != identity { relocating = space } else { error = "已关联这个目录" }
            } else {
                draft.workspaces.append(space)
                selected = space.id
                if draft.name.trimmed.isEmpty { draft.name = space.title }
            }
            reading = false
        }
    }

    private func chooseRoot(_ index: Int) {
        guard let folder = ShelfPanel.folders(multiple: false, title: "选择包含本工程的 Git 工作树根目录").first else { return }
        guard folder != "/", PathTools.contains(folder, draft.workspaces[index].path),
            FileManager.default.fileExists(atPath: folder + "/.git")
        else {
            error = "请选择含 .git 标记且包含当前工程的工作树目录。"
            return
        }
        error = ""
        draft.workspaces[index].root = folder
        draft.workspaces[index].remoteName = ""
        draft.workspaces[index].remoteWeb = ""
    }

    private func save() {
        draft.name = draft.name.trimmed
        guard !draft.name.isEmpty else { return }
        draft.selectedWorkspaceID = selected
        for i in draft.workspaces.indices {
            let web = draft.workspaces[i].remoteWeb.trimmed
            guard web.isEmpty || !PathTools.cleanWeb(web).isEmpty else {
                selected = draft.workspaces[i].id
                error = "仓库网址需为不含凭据或查询参数的 HTTPS 地址"
                return
            }
            draft.workspaces[i].remoteWeb = web
        }
        var list = store.products
        if editing {
            guard let i = list.firstIndex(where: { $0.id == draft.id }), list[i].workspaces == original.workspaces
            else {
                error = "工作区已在其他窗口改变，请重新打开卡片"
                return
            }
            draft.agreements = list[i].agreements
            draft.lastOpened = list[i].lastOpened
            draft.archived = list[i].archived
            list[i] = draft
        } else {
            list.append(draft)
        }
        if store.replaceLibrary(products: list, roots: store.roots, ignored: store.ignored) {
            saved(draft.id)
            dismiss()
        } else {
            error = "保存失败，当前修改仍在编辑页。"
        }
    }
}
