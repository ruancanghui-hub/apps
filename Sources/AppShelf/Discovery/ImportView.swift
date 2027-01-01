import AppKit
import SwiftUI

struct ImportView: View {
    let store: LibraryStore
    @State private var roots: [String]
    @State private var depth = 5
    @State private var filter = Filter.all
    @State private var search = ""
    @State private var plan = ImportPlan()
    @State private var busy = false
    @State private var status = ""
    @State private var warning = ""
    @State private var error = ""
    @State private var job: Task<Void, Never>?
    @State private var generation = UUID()
    @Environment(\.dismiss) private var dismiss

    init(store: LibraryStore, roots: [String]) {
        self.store = store
        _roots = State(initialValue: roots)
    }

    private enum Filter: String, CaseIterable {
        case all = "全部"
        case apps = "应用"
        case legal = "协议来源"
        case other = "仓库与包"
        case selected = "已选择"
        case ignored = "已忽略"

        func includes(_ row: ImportItem) -> Bool {
            switch self {
            case .all: return row.action != .ignore
            case .apps: return row.candidate.kind == .app && row.action != .ignore
            case .legal: return row.isLegal && row.action != .ignore
            case .other: return [.repository, .module].contains(row.candidate.kind) && row.action != .ignore
            case .selected: return row.selected
            case .ignored: return row.action == .ignore
            }
        }
    }

    private var visible: [Int] {
        plan.items.indices.filter { i in
            let row = plan.items[i]
            return filter.includes(row)
                && (search.trimmed.isEmpty || row.name.localizedCaseInsensitiveContains(search.trimmed)
                    || row.candidate.sourcePaths.contains { $0.localizedCaseInsensitiveContains(search.trimmed) })
        }
    }

    private var destinations: [ImportDestination] {
        let new = plan.items.filter { $0.action == .create }.map {
            ImportDestination(id: $0.cardID, name: $0.name, path: $0.candidate.path, isNew: true)
        }
        let existing = store.products.map {
            ImportDestination(id: $0.id, name: $0.name, path: $0.active?.path ?? "", isNew: false)
        }
        return new + existing
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("导入预览").font(.title2.bold())
                    Text("仅保存关联，原工程保持不变").foregroundStyle(.secondary)
                    Spacer()
                    Button("添加目录…", systemImage: "folder.badge.plus", action: choose).disabled(busy)
                    Menu {
                        ForEach([3, 5, 8, 12], id: \.self) { value in
                            Button("扫描 \(value) 层") {
                                depth = value
                                scan()
                            }
                        }
                    } label: {
                        Text("深度 \(depth) 层")
                    }
                    .fixedSize().disabled(busy || roots.isEmpty)
                    Button("重新扫描", systemImage: "arrow.clockwise", action: scan)
                        .disabled(busy || roots.isEmpty)
                }
                if !roots.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(roots, id: \.self) { path in
                                HStack(spacing: 6) {
                                    Image(systemName: "folder").foregroundStyle(.secondary)
                                    Text((path as NSString).abbreviatingWithTildeInPath).lineLimit(1)
                                    Button {
                                        roots.removeAll { $0 == path }
                                        scan()
                                    } label: {
                                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain).disabled(busy).accessibilityLabel("移除扫描目录 " + path)
                                }
                                .font(.callout).padding(.horizontal, 9).padding(.vertical, 5)
                                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6)).help(path)
                            }
                        }
                    }
                }
                HStack {
                    Picker("筛选", selection: $filter) {
                        ForEach(Filter.allCases, id: \.self) { f in
                            let count = plan.items.filter { f.includes($0) }.count
                            Text(busy || count == 0 ? f.rawValue : "\(f.rawValue) \(count)").tag(f)
                        }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    Spacer()
                    TextField("筛选名称或路径", text: $search).textFieldStyle(.roundedBorder).frame(maxWidth: 215)
                }
            }
            .padding(18)
            Divider()
            content
            Divider()
            footer
        }
        .frame(width: 810, height: 600)
        .onAppear { scan() }
        .onDisappear { cancel() }
        .alert("无法完成导入", isPresented: Binding(get: { !error.isEmpty }, set: { if !$0 { error = "" } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(error)
        }
    }

    @ViewBuilder private var content: some View {
        if busy {
            VStack(spacing: 14) {
                ScanningFolder()
                Text(status).foregroundStyle(.secondary)
                Button("停止扫描", action: cancel)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if visible.isEmpty {
            ContentUnavailableView {
                Label(plan.items.isEmpty ? "没有可导入的候选" : "没有匹配项", systemImage: "folder.badge.questionmark")
            } description: {
                Text(
                    roots.isEmpty
                        ? "添加一个或多个目录开始扫描。" : (plan.items.isEmpty ? "可添加更具体的目录或增加扫描深度。依赖、缓存和符号链接会跳过。" : "试试其他筛选条件。"))
            }
        } else {
            let options = destinations
            let rows = visible
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows, id: \.self) { index in
                        ImportRow(row: $plan.items[index], options: options)
                            .id(plan.items[index].id)
                        Divider().padding(.leading, 90)
                    }
                }
            }
        }
    }

    private var footer: some View {
        let chosen = plan.items.filter(\.selected)
        let count = chosen.filter { $0.action == .create }.count
        let changes = plan.items.contains { ($0.action == .ignore) != store.ignored.contains($0.id) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(busy ? "扫描期间可随时停止" : status).foregroundStyle(.secondary).lineLimit(1)
                if !warning.isEmpty {
                    Button("查看未读取项") { error = warning }.buttonStyle(.link)
                }
                Spacer()
                Text("同路径和已有协议优先保留原记录").foregroundStyle(.secondary)
            }.font(.caption)
            HStack {
                Button("选择可见的新应用") {
                    for index in visible where plan.items[index].recommended && !plan.items[index].selected {
                        plan.items[index].action = .create
                    }
                }.disabled(busy || !visible.contains { plan.items[$0].recommended && !plan.items[$0].selected })
                Text("新建 \(count) 张 · 关联 \(chosen.count - count) 项").monospacedDigit().foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(chosen.isEmpty ? "保存忽略设置" : "确认导入", action: save)
                    .keyboardShortcut(.defaultAction).disabled(busy || (chosen.isEmpty && !changes))
            }
        }.padding(.horizontal, 18).padding(.vertical, 14)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "添加"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !roots.contains(url.path) { roots.append(url.path) }
        scan()
    }

    private func cancel() {
        generation = UUID()
        job?.cancel()
        if busy { plan = ImportPlan() }
        busy = false
        status = "已停止扫描"
    }

    private func scan() {
        cancel()
        warning = ""
        if roots.isEmpty {
            plan = ImportPlan()
            status = "尚未选择目录"
            return
        }
        let token = generation
        busy = true
        status = "正在查找项目和协议文件…"
        job = Task { @MainActor in
            let result = await ProjectScanner.scan(roots: roots, depth: depth) { folders, projects in
                Task { @MainActor in
                    guard token == generation, busy else { return }
                    status = "已查看 \(folders) 个目录 · 发现 \(projects) 个工程候选"
                }
            }
            guard !Task.isCancelled, token == generation else { return }
            plan.reload(result, products: store.products, ignored: store.ignored)
            warning = result.warnings.prefix(10).joined(separator: "\n")
            status = "扫描 \(result.folders) 个目录 · 跳过 \(result.skipped) 个 · \(plan.items.count) 个候选"
            busy = false
        }
    }

    private func save() {
        do {
            let result = try plan.applying(to: store.products, ignored: store.ignored)
            let savedRoots = Array(Set(store.roots + roots)).sorted()
            if store.replaceLibrary(products: result.products, roots: savedRoots, ignored: result.ignored) {
                var text = "新增 \(result.workspaces) 个工作区，\(result.sources) 项协议来源"
                if result.linkedRoots > 0 { text += "，更新 \(result.linkedRoots) 个 Git 关联" }
                if result.skipped > 0 { text += "，保留 \(result.skipped) 条已有记录" }
                store.toast(text)
                dismiss()
            } else {
                error = store.notification
            }
        } catch { self.error = error.localizedDescription }
    }
}
