import SwiftUI

struct ImportDestination: Identifiable {
    let id: UUID
    let name: String
    let path: String
    let isNew: Bool
    var label: String { name + (isNew ? "（新卡片）" : "") }
}

struct ImportRow: View {
    @Binding var row: ImportItem
    let options: [ImportDestination]
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    private var target: ImportDestination? { options.first { row.targetID == $0.id } }
    private var suggestion: ImportDestination? {
        guard row.isLegal else { return nil }
        let match = normalize(row.name)
        let found = options.filter { option in
            let name = normalize(option.name)
            return !name.isEmpty
                && (name == match || row.candidate.path == option.path
                    || option.path.hasPrefix(row.candidate.path + "/"))
        }
        return found.count == 1 ? found.first : nil
    }

    private func normalize(_ name: String) -> String {
        name.lowercased().replacingOccurrences(of: #"^\d+[_ -]+|private$"#, with: "", options: .regularExpression)
            .filter { $0.isLetter || $0.isNumber }
    }

    private var actionTitle: String {
        switch row.action {
        case .later: return row.isLegal ? "关联到产品…" : "暂不导入"
        case .ignore: return "已忽略"
        case .create: return "新建产品"
        case .attach: return target.map { "加入 " + $0.name } ?? "请重选目标"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                if row.isLegal {
                    Image(systemName: row.selected ? "checkmark.circle.fill" : "link").foregroundStyle(.tint).frame(
                        width: 16)
                } else {
                    Toggle(
                        row.name,
                        isOn: Binding(
                            get: { row.selected },
                            set: { enabled in
                                if enabled, row.known.count == 1, let id = row.known.first {
                                    row.action = .attach(id)
                                } else {
                                    row.action = enabled ? .create : .later
                                }
                            })
                    )
                    .toggleStyle(.checkbox).labelsHidden().frame(width: 16)
                }
                if row.candidate.kind == .app {
                    ShelfIcon(
                        product: Product(id: row.cardID, name: row.name, iconPath: row.candidate.iconPath), side: 36)
                } else {
                    Image(
                        systemName: row.isLegal
                            ? "doc.text" : row.candidate.kind == .module ? "shippingbox" : "arrow.triangle.branch"
                    )
                    .font(.system(size: 17, weight: .medium)).foregroundStyle(
                        row.isLegal ? Color.orange : Color.secondary
                    )
                    .frame(width: 36, height: 36).background(
                        .quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 9))
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(row.name).fontWeight(.semibold).lineLimit(1)
                        Text(row.candidate.kind.rawValue).foregroundStyle(.secondary).font(.callout)
                        if !row.known.isEmpty { Text("已在库中").foregroundStyle(.secondary).font(.caption) }
                    }
                    Text((row.candidate.path as NSString).abbreviatingWithTildeInPath)
                        .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        .truncationMode(.middle).help(row.candidate.path).textSelection(.enabled)
                    Text(row.candidate.reason).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                actionMenu
                Button {
                    expanded.toggle()
                } label: {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").frame(width: 15, height: 18)
                }
                .accessibilityLabel((expanded ? "收起" : "展开") + row.name)
                .buttonStyle(.borderless)
            }
            if expanded {
                VStack(alignment: .leading, spacing: 10) {
                    if row.action == .create {
                        HStack {
                            Text("产品名称")
                            TextField("显示名称", text: $row.name).frame(maxWidth: 300)
                        }
                    }
                    if row.isLegal {
                        Text("按文件名建议语言，同一语言与类型最多选一项。导入后请核对归属并填写公开网址。")
                            .foregroundStyle(.secondary).font(.callout)
                        ForEach(row.candidate.agreements) { page in
                            Toggle(isOn: included(page.sourceFile)) {
                                Text(page.kind + " · " + page.language + "　" + page.sourceFile)
                                    .textSelection(.enabled)
                            }.toggleStyle(.checkbox)
                        }
                    } else {
                        workspaces
                    }
                }
                .padding(.leading, 26)
                .transition(reduce ? .identity : .opacity.combined(with: .offset(y: -5)))
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(Color.accentColor.opacity(row.selected ? 0.045 : 0))
        .animation(reduce ? nil : .snappy(duration: 0.2), value: expanded)
        .animation(reduce ? nil : .easeOut(duration: 0.15), value: row.selected)
    }

    private func included(_ path: String) -> Binding<Bool> {
        Binding(get: { row.included.contains(path) }, set: { row.include(path, selected: $0) })
    }

    private var workspaces: some View {
        ForEach($row.candidate.workspaces) { $space in
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Toggle(isOn: included(space.path)) {
                        Text(space.path).textSelection(.enabled)
                    }.toggleStyle(.checkbox)
                    Spacer()
                    if row.action == .create && row.candidate.workspaces.count > 1 {
                        if row.primary == space.path {
                            Label("默认", systemImage: "checkmark.circle").foregroundStyle(.tint)
                        } else {
                            Button("设为默认") { row.primary = space.path }.disabled(!row.included.contains(space.path))
                        }
                    }
                }
                if !space.root.isEmpty {
                    Text("Git 根目录　" + space.root).foregroundStyle(.secondary).textSelection(.enabled)
                    if space.path != space.root {
                        Toggle("默认打开仓库根目录", isOn: $space.openRoot).toggleStyle(.checkbox)
                    }
                } else {
                    Text("扫描范围内未发现 Git").foregroundStyle(.secondary)
                }
            }.font(.callout)
        }
    }

    private var actionMenu: some View {
        Menu {
            Button("暂不导入") { row.action = .later }
            Button("忽略此项") { row.action = .ignore }
            Button(row.known.isEmpty ? "新建产品" : "保留现有卡片，另建产品") {
                row.action = .create
                expanded = true
            }
            if let recommended = suggestion, recommended.id != row.cardID {
                Divider()
                Button("建议关联 · " + recommended.name) { row.action = .attach(recommended.id) }
            }
            destinationGroup(new: true)
            destinationGroup(new: false)
        } label: {
            Text(actionTitle).lineLimit(1).foregroundStyle(row.selected ? Color.accentColor : .primary)
        }
        .frame(width: 178)
        .help(target.map { $0.name + "\n" + $0.path } ?? actionTitle)
    }

    @ViewBuilder private func destinationGroup(new: Bool) -> some View {
        let group = options.filter { $0.isNew == new && $0.id != row.cardID }
        if !group.isEmpty {
            Menu(new ? "加入本次新建产品" : "加入现有产品") {
                ForEach(group) { item in
                    let duplicate = options.filter { $0.name == item.name }.count > 1
                    let name = item.name + (duplicate ? " · " + item.path : "")
                    Button(name) { row.action = .attach(item.id) }
                }
            }
        }
    }
}
