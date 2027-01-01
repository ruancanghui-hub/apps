import SwiftUI

struct QuickCommitView: View {
    let store: LibraryStore
    let request: QuickCommitRequest
    var didCommit: ((String) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var plan: GitQuickCommit.Plan?
    @State private var message = ""
    @State private var suggestion = ""
    @State private var includeUntracked = false
    @State private var loadID = UUID()
    @State private var loading = true
    @State private var committing = false
    @State private var problem = ""

    private var git: GitSnapshot { store.workspaceGit(request.workspace.id) ?? request.git }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("快速提交").font(.title2.bold())
                Spacer()
                Text(request.name).foregroundStyle(.secondary).lineLimit(1)
            }
            VStack(alignment: .leading, spacing: 6) {
                GitBranchLabel(git: request.git)
                Text(request.git.root).font(.system(.callout, design: .monospaced))
                    .foregroundStyle(.secondary).textSelection(.enabled)
                if let warning = request.git.branchWarning(
                    for: request.workspace, previous: store.branchReference(request.workspace.id))
                {
                    Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                if request.git.root != request.workspace.path {
                    Label("提交范围是整个仓库，请同时核对其他工程的文件。", systemImage: "folder")
                        .foregroundStyle(.orange)
                }
            }
            Divider()
            if let plan {
                fileList(plan)
            } else if loading {
                ProgressView("正在核对分支和文件…").controlSize(.small)
                    .frame(maxWidth: .infinity, minHeight: 116)
            }
            if git.error == nil, git.branch != request.git.branch {
                Label("当前分支已变为 \(git.branch)，请关闭窗口并从新分支重新预览。", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            } else if !problem.isEmpty {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if git.staged == 0 && git.unstaged > 0 && git.untracked > 0 {
                Toggle("包含未跟踪文件", isOn: $includeUntracked)
                    .toggleStyle(.checkbox).disabled(loading || committing)
                    .onChange(of: includeUntracked) { reload() }
            }
            VStack(alignment: .leading, spacing: 7) {
                Text("提交说明").font(.headline)
                TextField("简要说明本次改动", text: $message, axis: .vertical)
                    .lineLimit(1...3).textFieldStyle(.roundedBorder).controlSize(.large)
                    .disabled(committing || plan == nil)
            }
            HStack {
                if committing {
                    ProgressView().controlSize(.small)
                    Text("正在提交…")
                } else {
                    Button("重新读取", action: reload).disabled(loading)
                }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).disabled(committing)
                Button("提交到本地", action: commit)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(
                        plan == nil || loading || committing || message.trimmed.isEmpty
                            || git.branch != request.git.branch)
            }
        }
        .padding(22).frame(width: 536)
        .interactiveDismissDisabled(committing)
        .task(id: loadID) { await prepare() }
    }

    private func fileList(_ plan: GitQuickCommit.Plan) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(plan.scope.title).font(.headline)
                Spacer()
                Text("\(plan.paths.count) 个文件").foregroundStyle(.secondary).monospacedDigit()
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 7) {
                    ForEach(plan.paths.indices, id: \.self) { index in
                        Text(verbatim: plan.paths[index]).textSelection(.enabled)
                            .font(.system(.callout, design: .monospaced)).fixedSize(horizontal: false, vertical: true)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(11)
            }
            .frame(height: min(176, 36 + 23 * CGFloat(plan.paths.count)))
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            if plan.scope == .staged && (git.unstaged > 0 || git.untracked > 0) {
                Text("未暂存的改动和未跟踪文件将留在工作区。").font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func reload() {
        plan = nil
        loading = true
        problem = ""
        loadID = UUID()
    }

    private func prepare() async {
        do {
            let preview = try await request.prepare(in: store, includeUntracked: includeUntracked)
            try Task.checkCancellation()
            let single = preview.paths.count == 1 ? (preview.paths[0] as NSString).lastPathComponent : nil
            let suggested = preview.head.isEmpty ? "初始化 \(request.name)" : "更新 \(single ?? request.name)"
            if message == suggestion { message = suggested }
            suggestion = suggested
            plan = preview
        } catch {
            guard !Task.isCancelled else { return }
            problem = error is GitCommand.Failure ? "无法读取文件清单，请检查 Git 状态和仓库权限。" : error.localizedDescription
        }
        loading = false
    }

    private func commit() {
        guard !committing, let plan else { return }
        committing = true
        Task {
            defer { committing = false }
            do {
                let notice = try await request.commit(plan, message: message, in: store)
                if let didCommit { didCommit(notice) } else { store.toast(notice) }
                dismiss()
            } catch {
                self.plan = nil
                problem = error.localizedDescription
            }
        }
    }
}

extension GitQuickCommit.Scope {
    fileprivate var title: String {
        switch self {
        case .staged: "仅提交已暂存的改动"
        case .tracked: "提交已跟踪文件的改动"
        case .untracked: "提交未跟踪文件"
        case .all: "提交已跟踪改动和未跟踪文件"
        }
    }
}
