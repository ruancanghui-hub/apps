import SwiftUI

struct SettingsView: View {
    @Bindable var store: LibraryStore
    @AppStorage("appearance") private var appearance = 0
    @AppStorage("quickMenu") private var quickMenu = true
    @State private var revoking: String?
    @State private var confirmReset = false
    var body: some View {
        TabView {
            Form {
                Section("通用") {
                    Picker("外观", selection: $appearance) {
                        Text("跟随系统").tag(0)
                        Text("浅色").tag(1)
                        Text("深色").tag(2)
                    }.pickerStyle(.segmented)
                    Picker("默认开发工具", selection: $store.defaultTool) {
                        ForEach(DevTool.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Toggle("在菜单栏显示「继续开发」", isOn: $quickMenu)
                }
                ToolSettingsView()
                Section {
                    let version =
                        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
                    Label("应用架 \(version) · 本地资料库", systemImage: "externaldrive")
                    Text("工程状态仅在本机读取。检查网址、打开网页或交接任务需由你发起。").foregroundStyle(.secondary)
                }
            }.formStyle(.grouped)
                .tabItem { Label("通用", systemImage: "gearshape") }
            Form {
                Section {
                    if store.roots.isEmpty { Text("尚未保存扫描目录").foregroundStyle(.secondary) }
                    ForEach(store.roots, id: \.self) { path in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(path).lineLimit(3).truncationMode(.middle).textSelection(.enabled)
                                Text(PathTools.identity(path).isEmpty ? "无法读取或目录已移动" : "可读取")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("移除…") { revoking = path }
                        }
                    }
                } header: {
                    Text("扫描目录")
                } footer: {
                    Text("通过主窗口添加目录。移除扫描范围时也可以一并解除文件引用，保留卡片和交接笔记。")
                }
                Section("忽略列表 · \(store.ignored.count)") {
                    ForEach(store.ignored, id: \.self) { key in
                        HStack {
                            Text(key).lineLimit(2).truncationMode(.middle)
                            Spacer()
                            Button("取消忽略") {
                                store.replaceLibrary(
                                    products: store.products, roots: store.roots,
                                    ignored: store.ignored.filter { $0 != key })
                            }
                        }
                    }
                    Button("清除忽略列表") { confirmReset = true }.disabled(store.ignored.isEmpty)
                }
            }.formStyle(.grouped)
                .tabItem { Label("目录", systemImage: "folder") }
            BackupView(store: store).tabItem { Label("备份与恢复", systemImage: "externaldrive.badge.timemachine") }
        }.frame(width: 610, height: 510).overlay(alignment: .bottom) { ToastOverlay(store: store) }
            .alert("移除扫描目录？", isPresented: Binding(get: { revoking != nil }, set: { if !$0 { revoking = nil } })) {
                if let path = revoking {
                    Button("仅移除扫描范围") { forget(path, detach: false) }
                    Button("同时解除目录内的文件引用", role: .destructive) { forget(path, detach: true) }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("解除引用后将停止读取此范围内的工程、图标和协议源文件，需要重新关联才能恢复。原文件不会被删除。")
            }
            .alert("下次扫描时重新显示所有忽略项？", isPresented: $confirmReset) {
                Button("清除") { store.replaceLibrary(products: store.products, roots: store.roots, ignored: []) }
                Button("取消", role: .cancel) {}
            }
    }

    private func forget(_ path: String, detach: Bool) {
        func within(_ p: String) -> Bool { p == path || p.hasPrefix(path + "/") }
        var apps = store.products
        if detach {
            for i in apps.indices {
                if within(apps[i].iconPath) { apps[i].iconPath = "" }
                for j in apps[i].workspaces.indices where within(apps[i].workspaces[j].path) {
                    var w = apps[i].workspaces[j]
                    w.label = w.title.nonEmpty ?? "待重新关联"
                    w.path = ""
                    w.root = ""
                    w.identity = ""
                    w.openRoot = false
                    apps[i].workspaces[j] = w
                }
                for j in apps[i].agreements.indices where within(apps[i].agreements[j].sourceRoot) {
                    apps[i].agreements[j].sourceRoot = ""
                    apps[i].agreements[j].sourceFile = ""
                    apps[i].agreements[j].revision = UUID()
                    apps[i].agreements[j].confirmedAt = nil
                }
            }
        }
        let roots = store.roots.filter { detach ? !within($0) : $0 != path }
        let ignored = store.ignored.filter { !within(String($0.drop(while: { $0 != "/" }))) }
        store.replaceLibrary(products: apps, roots: roots, ignored: ignored)
    }
}
