import SwiftUI
import UniformTypeIdentifiers

struct BackupView: View {
    let store: LibraryStore
    @State private var includeNotes = false
    @State private var includePaths = false
    @State private var busy = false
    @State private var notice: String?
    @State private var dialog: Dialog?

    private enum Dialog: Identifiable {
        case export(BackupArchive, Data)
        case restore(BackupArchive, RestorePlan)
        var id: String {
            switch self {
            case .export: "export"
            case .restore: "restore"
            }
        }
    }

    var body: some View {
        Form {
            Section("本地备份") {
                Text("导出 \(store.products.count) 张卡片的基本资料、工作区关系、工具偏好与公开协议网址。")
                Toggle("包含工作区进度、验收要求与协议备注", isOn: $includeNotes)
                Toggle("包含相对路径与忽略记录，方便整批迁移", isOn: $includePaths)
                Text("不导出本机绝对路径、目录权限和检查缓存。备份是明文 JSON，请检查敏感信息。")
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    if busy { ProgressView().controlSize(.small) }
                    Spacer()
                    Button("预览导出…", action: prepare).disabled(store.products.isEmpty)
                }
            }
            Section("从备份恢复") {
                Text("先验证文件，再选择本机目录和需要恢复的卡片。默认跳过冲突，保留库中的其他记录。")
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("选择备份文件…", action: read)
                }
            }
            if let notice { Text(notice).textSelection(.enabled) }
        }
        .formStyle(.grouped)
        .disabled(busy)
        .sheet(item: $dialog) { value in
            switch value {
            case .export(let archive, let data):
                ExportPreview(archive: archive, data: data) { notice = $0 }
            case .restore(let archive, let plan):
                RestorePreview(store: store, archive: archive, plan: plan) { notice = $0 }
            }
        }
    }

    private func prepare() {
        let library = store.library
        let notes = includeNotes
        let paths = includePaths
        busy = true
        notice = nil
        Task {
            defer { busy = false }
            do {
                let (archive, data) = try await Task.detached(priority: .userInitiated) {
                    let archive = try BackupArchive.make(from: library, notes: notes, paths: paths)
                    return try (archive, archive.encoded())
                }.value
                dialog = .export(archive, data)
            } catch { notice = error.localizedDescription }
        }
    }

    private func read() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.prompt = "预览恢复"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        busy = true
        notice = nil
        Task {
            defer { busy = false }
            do {
                let current = store.library
                let (archive, plan) = try await Task.detached(priority: .userInitiated) {
                    let archive = try BackupArchive.read(url)
                    return try (archive, RestorePlan(archive: archive, current: current, mapping: [:]))
                }.value
                dialog = .restore(archive, plan)
            } catch { notice = error.localizedDescription }
        }
    }
}

private struct ExportPreview: View {
    let archive: BackupArchive
    let data: Data
    let completed: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("确认导出内容").font(.title2.bold())
            Text(
                "\(archive.products.count) 张卡片  ·  \(archive.products.flatMap(\.workspaces).count) 个工作区  ·  \(archive.products.flatMap(\.agreements).count) 条协议"
            )
            Text(archive.includesPaths ? "将保留目录名称和相对位置。迁移时可以批量重新关联。" : "仅保留匿名目录编号。恢复后需逐项选择目录，重新定位协议文件。")
            Text(archive.includesNotes ? "包含进度和备注，请检查明文内容。" : "不包含进度和备注。")
            if archive.redactions > 0 {
                Label("已隐藏 \(archive.redactions) 个疑似敏感字段。", systemImage: "eye.slash")
                    .foregroundStyle(.orange)
            }
            ScrollView {
                Text(String(decoding: data, as: UTF8.self))
                    .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }.background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            if let errorMessage { Text(errorMessage).foregroundStyle(.red) }
            HStack {
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("保存 JSON…", action: save).buttonStyle(.borderedProminent)
            }
        }
        .padding(22).frame(width: 570, height: 480)
    }

    private func save() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "应用架备份.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url, options: .atomic)
            completed("已导出 \(archive.products.count) 张卡片至 \(url.lastPathComponent)")
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }
}
