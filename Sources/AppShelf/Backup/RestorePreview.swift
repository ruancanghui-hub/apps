import SwiftUI

struct RestorePreview: View {
    let store: LibraryStore
    let archive: BackupArchive
    let completed: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var plan: RestorePlan
    @State private var selected: Set<UUID>
    @State private var mapping: [String: String] = [:]
    @State private var message: String?
    @State private var confirmReplacement = false

    init(store: LibraryStore, archive: BackupArchive, plan: RestorePlan, completed: @escaping (String) -> Void) {
        self.store = store
        self.archive = archive
        self.completed = completed
        _plan = State(initialValue: plan)
        _selected = State(initialValue: Set(plan.entries.map(\.id)).subtracting(plan.conflicts))
    }

    private var replacements: Int {
        plan.entries.filter { selected.contains($0.id) && $0.replaces }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("预览恢复").font(.title2.bold())
            Text(
                "选中新增 \(selected.count - replacements) 张  ·  替换 \(replacements) 张  ·  共 \(plan.conflicts.count) 处冲突，\(plan.orphanCount) 项待关联"
            )
            Text(
                "备份于 \(archive.createdAt.formatted(date: .abbreviated, time: .shortened)) · \(archive.includesNotes ? "包含笔记" : "未备份笔记") · \(archive.includesPaths ? "包含相对路径" : "匿名目录编号")"
            )
            .font(.callout).foregroundStyle(.secondary)
            Form {
                if !archive.roots.isEmpty {
                    Section("重新关联目录") {
                        Text("只选择本机可信目录。未绑定的工程需要之后重新定位。")
                            .font(.callout).foregroundStyle(.secondary)
                        ForEach(archive.roots) { root in rootRow(root) }
                    }
                }
                Section("选择卡片") {
                    ForEach(plan.entries) { entry in cardRow(entry) }
                }
            }.formStyle(.grouped)
            if !plan.scanRoots.isEmpty || !plan.ignored.isEmpty {
                Text("同时合并 \(plan.scanRoots.count) 个扫描目录、\(plan.ignored.count) 条忽略记录。")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let message { Text(message).foregroundStyle(.red) }
            HStack {
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("恢复所选 \(selected.count) 张卡片") {
                    if replacements > 0 { confirmReplacement = true } else { restore() }
                }
                .disabled(selected.isEmpty)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20).frame(width: 580, height: 510)
        .alert("确认替换 \(replacements) 张本机卡片？", isPresented: $confirmReplacement) {
            Button("取消", role: .cancel) {}
            Button("替换并恢复", role: .destructive) { restore() }
        } message: {
            Text("将覆盖这些卡片当前的工作区、笔记和协议。备份未包含的内容也会丢失。工程文件保持原样。")
        }
    }

    private func rootRow(_ root: BackupArchive.Root) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text("\(root.id) · \(root.title)" + (root.scan ? "（扫描目录）" : ""))
                if let path = mapping[root.id] {
                    Text(path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            Spacer()
            if mapping[root.id] != nil { Button("清除") { bind(root.id, nil) } }
            Button("选择…") {
                let panel = NSOpenPanel()
                panel.canChooseFiles = false
                panel.canChooseDirectories = true
                panel.title = "为「\(root.title)」选择本机目录"
                guard panel.runModal() == .OK, let url = panel.url else { return }
                bind(root.id, url.path)
            }.accessibilityLabel("选择 \(root.title) 的替代目录")
        }
    }

    private func cardRow(_ entry: RestorePlan.Entry) -> some View {
        Toggle(
            isOn: Binding(
                get: { selected.contains(entry.id) },
                set: { include in
                    if include { selected.insert(entry.id) } else { selected.remove(entry.id) }
                })
        ) {
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.product.name).fontWeight(.medium)
                if let warning = entry.warning { Text(warning).foregroundStyle(.orange) }
                if let original = archive.products.first(where: { $0.id == entry.id }) {
                    ForEach(original.workspaces) { space in
                        let path = entry.product.workspaces.first(where: { $0.id == space.id })?.path ?? ""
                        Text(path.isEmpty ? "目录编号 · \(space.path)" : path)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if !entry.unresolved.isEmpty {
                    Text("待关联 · " + entry.unresolved.joined(separator: "、"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }.toggleStyle(.checkbox)
    }

    private func bind(_ id: String, _ path: String?) {
        var candidate = mapping
        candidate[id] = path
        do {
            let next = try RestorePlan(archive: archive, current: plan.original, mapping: candidate)
            selected.subtract(next.conflicts.subtracting(plan.conflicts))
            plan = next
            mapping = candidate
            message = nil
        } catch { message = "本次目录选择未生效。" + error.localizedDescription }
    }

    private func restore() {
        do {
            try plan.commit(to: store, archive: archive, mapping: mapping, selected: selected)
            completed("已恢复 \(selected.count) 张卡片，请核对工程和协议来源。")
            dismiss()
        } catch { message = error.localizedDescription }
    }
}
