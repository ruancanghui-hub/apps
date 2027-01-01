import SwiftUI

struct HandoffReview: View {
    let store: LibraryStore
    let product: Product
    let draft: HandoffDraft
    let preview: HandoffPreview

    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var invalidated = false
    @State private var notice: String?
    @State private var job: Task<Void, Never>?

    private var canPrefill: Bool {
        preview.tool == .codex
            && (try? ToolInstallation.codexURL(path: preview.target.path, prompt: preview.text)) != nil
    }

    var body: some View {
        let tool = preview.tool
        let available = ToolInstallation.locate(tool) != nil
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("交给 \(tool.rawValue)").font(.title2.bold())
                Spacer()
                if busy {
                    ProgressView().controlSize(.small)
                    Text("正在复核并处理请求…").font(.caption).foregroundStyle(.secondary)
                }
            }
            ScrollView {
                Text(preview.text).textSelection(.enabled)
                    .lineSpacing(5).frame(maxWidth: .infinity, alignment: .leading).padding(14)
            }
            .frame(height: 210).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            if preview.snapshot.changes > 0 {
                Label("有未提交的改动。请核对分支和冲突，保留现有工作。", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            if !available {
                Text(HandoffError.unavailable(tool).localizedDescription).foregroundStyle(.orange)
            } else if canPrefill {
                Text("将通过链接把以上文字预填到 Codex 新草稿。敏感信息请先删去，确认工作区后再发送。")
            } else if tool == .cursor {
                Text("将复制以上文字，并请求 Cursor 在新窗口打开目录。核对路径后，请在目标窗口粘贴并发送。")
            } else {
                Text(HandoffError.noPrefill.localizedDescription).foregroundStyle(.orange)
            }
            Text("手动复制的内容可能通过通用剪贴板同步至其他设备。")
                .font(.caption).foregroundStyle(.secondary)
            if let notice {
                Text(notice).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Divider()
            HStack {
                Button("返回编辑") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if !invalidated {
                    Button("复制交接单") { perform(.copy) }
                    if available {
                        Button("仅打开目录") { perform(.open) }
                        if canPrefill {
                            Button("预填到 Codex") { perform(.prefill) }.buttonStyle(.borderedProminent)
                        } else if tool == .cursor {
                            Button("复制并打开 Cursor") { perform(.copyAndOpen) }.buttonStyle(.borderedProminent)
                        }
                    }
                }
            }
        }
        .disabled(busy)
        .padding(22).frame(width: 540)
        .interactiveDismissDisabled(busy)
        .onDisappear { job?.cancel() }
    }

    private enum Action { case copy, open, prefill, copyAndOpen }

    private func perform(_ action: Action) {
        busy = true
        notice = nil
        job = Task {
            defer { busy = false }
            var copied = false
            do {
                guard let saved = store.products.first(where: { $0.id == product.id }),
                    saved.active?.savedAt == preview.savedAt,
                    try HandoffTarget(saved) == preview.target
                else { throw HandoffError.changed }
                let git = try await ToolLauncher.refreshed(store: store, product: saved)
                guard let current = store.products.first(where: { $0.id == product.id }),
                    let fresh = try? HandoffPreview(product: current, tool: preview.tool, draft: draft, git: git),
                    preview.matches(fresh)
                else { throw HandoffError.changed }
                if action != .copy {
                    guard
                        try await ToolLauncher.confirmBranch(
                            store: store, product: current, tool: preview.tool, current: git, target: preview.target)
                    else { return }
                }
                if action == .copy || action == .copyAndOpen {
                    try ToolLauncher.copy(preview.text)
                    copied = true
                }
                if action == .copy {
                    notice = "交接单已复制。"
                    return
                }
                let prompt = action == .prefill ? preview.text : nil
                try await ToolLauncher.launch(store: store, target: preview.target, tool: preview.tool, prompt: prompt)
                dismiss()
            } catch is CancellationError {
                return
            } catch {
                if let reason = error as? HandoffError {
                    switch reason {
                    case .changed, .directory, .outdated, .git: invalidated = true
                    default: break
                    }
                }
                notice = (copied ? "交接单已复制。" : "") + error.localizedDescription
            }
        }
    }
}
