import SwiftUI

struct ResumeEvidence: View {
    let session: ResumeSession
    let previous: GitSnapshot?
    let quickCommit: (GitSnapshot) -> Void
    @State private var showMore = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let context = session.context {
                    if context.git.error == nil {
                        history(context.git)
                        Divider()
                        files(context.git)
                    } else {
                        Label("未关联 Git", systemImage: "folder")
                            .font(.headline)
                        Text("可以用目录和保存的任务继续开发。").foregroundStyle(.secondary)
                    }
                    let hints = context.hints
                    if !hints.documents.isEmpty {
                        Divider()
                        section("工程说明", systemImage: "doc.text", rows: hints.documents)
                    }
                    if !hints.checks.isEmpty {
                        Divider()
                        section("建议检查", systemImage: "terminal", rows: hints.checks)
                        Text("在工程目录运行，点击命令可复制。").font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Label(session.busy ? "正在读取工作区…" : "暂时无法读取", systemImage: "folder")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(20)
            .id(session.product.active?.id)
        }
        .onChange(of: session.product.active?.id) { showMore = false }
    }

    private func history(_ git: GitSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            GitBranchLabel(git: git)
            if !session.stale || git.isDetached, let space = session.product.active,
                let warning = git.branchWarning(for: space, previous: previous)
            {
                Label(warning, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
            }
            if !git.head.isEmpty {
                HStack {
                    Text(session.context?.nested == true ? "仓库最近提交" : "最近提交")
                    Spacer()
                    if let date = git.lastCommit {
                        Text(date.formatted(.relative(presentation: .named))).help(
                            date.formatted(date: .abbreviated, time: .shortened))
                    }
                }.font(.caption).foregroundStyle(.secondary)
                Text(git.commitSubject.nonEmpty ?? String(git.head.prefix(8)))
                    .font(.body.weight(.medium)).lineLimit(3).textSelection(.enabled)
                    .help(git.commitSubject + " · " + git.head)
            } else {
                Text("还没有提交").foregroundStyle(.secondary)
            }
            if let behind = git.behind, behind > 0 {
                Label("比本地跟踪记录落后 \(behind) 次提交", systemImage: "arrow.down")
                    .foregroundStyle(.orange).font(.callout)
            }
        }
    }

    private func files(_ git: GitSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(session.context?.nested == true ? "全仓改动" : "当前改动").font(.headline)
                Spacer()
                Text(git.changes == 0 ? "工作区干净" : "\(git.changes) 项")
                    .foregroundStyle(git.changes == 0 ? Color.green : Color.orange).monospacedDigit()
            }
            if git.conflicts > 0 {
                Label("\(git.conflicts) 项冲突待处理", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
            }
            if git.changes > 0 {
                Text("已暂存 \(git.staged)  ·  未暂存 \(git.unstaged)  ·  未跟踪 \(git.untracked)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if git.canQuickCommit {
                Button {
                    quickCommit(git)
                } label: {
                    Label("快速提交…", systemImage: "checkmark.circle").frame(maxWidth: .infinity)
                }.controlSize(.large).help("预览要提交到 \(git.branch) 的文件")
            }
            if !git.changedPaths.isEmpty {
                ForEach(Array(git.changedPaths.prefix(showMore ? 8 : 3)), id: \.self) { name in
                    copyRow(name, symbol: name.hasSuffix("/") ? "folder" : "doc")
                }
                HStack {
                    Text(session.context?.nested == true ? "当前工程 · 仓库相对路径" : "仓库相对路径 · 摘选")
                        .foregroundStyle(.secondary)
                    Spacer()
                    if git.changedPaths.count > 3 {
                        Button(showMore ? "收起" : "展开 \(git.changedPaths.count) 项") {
                            withAnimation(reduce ? nil : .easeOut(duration: 0.16)) { showMore.toggle() }
                        }.buttonStyle(.link)
                    }
                }.font(.caption)
            }
        }
    }

    private func section(_ name: String, systemImage: String, rows: [String]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(name).font(.headline)
            ForEach(rows, id: \.self) { row in copyRow(row, symbol: systemImage) }
        }
    }

    private func copyRow(_ value: String, symbol: String) -> some View {
        Button {
            session.copy(value)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 15)
                Text(verbatim: value).lineLimit(1).truncationMode(.middle).font(.system(.callout, design: .monospaced))
                Spacer(minLength: 3)
                Image(systemName: "doc.on.doc").foregroundStyle(.secondary).font(.caption)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("复制 " + value).help("复制 " + value)
    }
}
