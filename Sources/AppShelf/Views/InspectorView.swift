import SwiftUI

struct InspectorView: View {
    let store: LibraryStore
    let product: Product
    let edits: DraftScratchpad
    @Binding var page: DetailPage
    let match: Workspace?
    let pageMatch: UUID?
    let edit: () -> Void
    let clear: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ShelfIcon(product: product, side: 47)
                VStack(alignment: .leading, spacing: 3) {
                    Text(product.name).font(.title3.weight(.semibold)).lineLimit(2).textSelection(.enabled)
                    Text(product.bundleID.nonEmpty ?? product.platform.nonEmpty ?? "未指定平台")
                        .font(.caption).lineLimit(2).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Spacer()
                Button(action: edit) { Image(systemName: "square.and.pencil") }
                    .buttonStyle(.borderless).help("编辑卡片与工作区").accessibilityLabel("编辑卡片")
            }.padding(.horizontal, 17).padding(.top, 19)
            Picker("详情", selection: $page) {
                ForEach(DetailPage.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
            }.labelsHidden().pickerStyle(.segmented).padding(.horizontal, 16).padding(.vertical, 15)
            Divider()
            Group {
                if let match, page != .agreements {
                    VStack(alignment: .leading, spacing: 13) {
                        Label("匹配到另一个工作区", systemImage: "arrow.triangle.branch").font(.headline)
                        Text(match.path).font(.callout).textSelection(.enabled)
                        Button("切换到匹配的工作区") { switchTo(match) }.buttonStyle(.borderedProminent)
                        Button("清除搜索，保留当前工作区", action: clear).buttonStyle(.link)
                        Spacer()
                    }.padding(18)
                } else {
                    switch page {
                    case .workspace:
                        WorkspaceView(store: store, product: product, edit: edit, select: switchTo) {
                            page = .handoff
                        }
                    case .handoff:
                        HandoffView(store: store, product: product, edits: edits)
                            .id(product.active.map { $0.id.uuidString + $0.path + $0.identity })
                    case .agreements:
                        AgreementView(store: store, product: product, focusID: pageMatch)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .id(page).transition(reduce ? .identity : .opacity.combined(with: .offset(x: 8)))
            .animation(reduce ? nil : .easeOut(duration: 0.2), value: page)
        }
    }

    private func switchTo(_ space: Workspace) {
        if store.update(product.id, { $0.selectedWorkspaceID = space.id }) {
            store.toast("当前工作区 · \(space.title)")
            Task { await store.refresh(space) }
        }
    }
}

private struct WorkspaceView: View {
    let store: LibraryStore
    let product: Product
    let edit: () -> Void
    let select: (Workspace) -> Void
    let handoff: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Namespace private var indicator

    var body: some View {
        if let w = product.active {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("开发工作区").font(.headline)
                        Spacer()
                        Button("管理", action: edit).buttonStyle(.link)
                    }
                    ForEach(product.workspaces) { space in
                        spaceButton(space, active: space.id == w.id)
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        pathSection("工程目录", w.path)
                        if w.path.isEmpty || store.snapshots[w.id]?.directoryUnavailable == true {
                            Button("目录不可用，重新定位…", action: edit).foregroundStyle(.orange)
                        } else {
                            HStack {
                                Button {
                                    ShelfPanel.finder(w, store, product: product)
                                } label: {
                                    Label("Finder", systemImage: "folder").frame(maxWidth: .infinity)
                                }
                                Button {
                                    Task { await store.refresh(w) }
                                } label: {
                                    Label("刷新状态", systemImage: "arrow.clockwise").frame(maxWidth: .infinity)
                                }
                            }.controlSize(.large)
                        }
                        Divider()
                        gitSection(w, store.snapshots[w.id])
                        Divider()
                        HStack {
                            Text("继续开发").font(.headline)
                            Spacer()
                            Button("编辑进度", action: handoff).buttonStyle(.link)
                        }
                        if let date = w.savedAt {
                            if let git = store.snapshots[w.id], HandoffDraft.isOutdated(w, snapshot: git) {
                                Label("分支或提交已变化，进度待复核", systemImage: "exclamationmark.triangle")
                                    .foregroundStyle(.orange).font(.caption)
                            }
                            if !w.progress.isEmpty { note("上次进度", w.progress) }
                            if !w.nextStep.isEmpty { note("下一步", w.nextStep) }
                            Text(date.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary).font(
                                .caption)
                        } else {
                            Text("记录下一步，换工具时也能带上当前进度。").font(.callout).foregroundStyle(.secondary)
                        }
                        if w.target != w.path { Text("开发工具将打开工作树根目录").foregroundStyle(.secondary).font(.caption) }
                        HStack {
                            ForEach(DevTool.allCases, id: \.self) { tool in
                                Button {
                                    Task { await ToolLauncher.open(store: store, product: product, tool: tool) }
                                } label: {
                                    Label(tool.rawValue, systemImage: "arrow.up.forward").frame(maxWidth: .infinity)
                                }
                                .help("直接使用 \(tool.rawValue) 打开目录")
                            }
                        }.controlSize(.large)
                        Button(action: handoff) {
                            Label("带任务交接", systemImage: "arrow.right.circle").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                    }.id(w.id)
                        .transition(reduce ? .identity : .opacity.combined(with: .offset(y: 6)))
                }.padding(17)
                    .animation(reduce ? nil : .snappy(duration: 0.25), value: w.id)
            }
            .task(id: w.location) {
                await store.refreshSelectionIfNeeded(w)
            }
        } else {
            ContentUnavailableView {
                Label("还没有工作区", systemImage: "folder.badge.plus")
            } description: {
                Text("关联开发目录后即可查看 Git 和交接任务。")
            } actions: {
                Button("关联目录…", action: edit)
            }
        }
    }

    private func spaceButton(_ w: Workspace, active: Bool) -> some View {
        let git = store.snapshots[w.id]
        return Button {
            select(w)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.branch")
                VStack(alignment: .leading, spacing: 2) {
                    Text(w.title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    Text(git?.branch.nonEmpty ?? git?.error ?? "正在读取…").lineLimit(2).font(.caption)
                }
                Spacer()
                if let git, git.error == nil {
                    Text(git.changes == 0 ? "无改动" : "\(git.changes) 项改动").font(.caption)
                }
                if active { Image(systemName: "checkmark") }
            }.padding(10).contentShape(Rectangle())
                .foregroundStyle(active ? Color.accentColor : .secondary)
                .background {
                    if active {
                        RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.1))
                            .matchedGeometryEffect(id: "worktree", in: indicator)
                    } else {
                        RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.45))
                    }
                }
        }.buttonStyle(.plain).help(w.path).accessibilityAddTraits(active ? .isSelected : [])
    }

    private func note(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(text).lineLimit(4).textSelection(.enabled)
        }
    }

    private func pathSection(_ title: String, _ path: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title).font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button {
                    ShelfPanel.copy(path, store, message: "路径已复制")
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.borderless).accessibilityLabel("复制" + title).disabled(path.isEmpty)
            }
            Text(path.nonEmpty ?? "待关联").font(.system(size: 11.5, design: .monospaced))
                .lineLimit(4).textSelection(.enabled).help(path)
        }
    }

    @ViewBuilder private func gitSection(_ w: Workspace, _ git: GitSnapshot?) -> some View {
        HStack {
            Text("Git 仓库").font(.headline)
            Spacer()
            if let git {
                Text("更新于 " + git.checkedAt.formatted(date: .omitted, time: .shortened))
                    .foregroundStyle(.secondary).font(.caption)
            }
        }
        if let snap = git, snap.error == nil {
            if snap.root != w.path { pathSection("工作树根目录", snap.root) }
            VStack(alignment: .leading, spacing: 7) {
                Text("已暂存 \(snap.staged)  ·  未暂存 \(snap.unstaged)  ·  未跟踪 \(snap.untracked)").monospacedDigit()
                if snap.conflicts > 0 { Text("\(snap.conflicts) 项冲突待解决").foregroundStyle(.red) }
                if let date = snap.lastCommit {
                    Text("最近提交 \(snap.head.prefix(7))  ·  \(date.formatted(date:.abbreviated,time:.shortened))")
                } else {
                    Text("暂无提交")
                }
                if let a = snap.ahead, let b = snap.behind {
                    Text("本地跟踪记录  ↑ \(a) 领先   ↓ \(b) 落后")
                } else {
                    Text("未配置上游或暂无跟踪记录")
                }
            }.font(.callout).foregroundStyle(.secondary)
            if snap.remotes.count > 1 {
                Picker(
                    "远端",
                    selection: Binding(
                        get: { w.remoteName },
                        set: { name in
                            store.update(product.id) { app in
                                if let i = app.workspaces.firstIndex(where: { $0.id == w.id }) {
                                    app.workspaces[i].remoteName = name
                                    app.workspaces[i].remoteWeb = ""
                                }
                            }
                        })
                ) {
                    Text("选择远端").tag("")
                    ForEach(snap.remotes.keys.sorted(), id: \.self) { Text($0).tag($0) }
                }
            }
        } else {
            Text(git?.error ?? "正在读取本地状态…").font(.callout).foregroundStyle(.secondary)
            if git?.error == "未关联 Git" {
                Button("在卡片编辑器关联上级仓库…", action: edit).buttonStyle(.link)
            }
        }
        let web = w.web(git)
        if !web.isEmpty, let url = URL(string: web) {
            HStack {
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Label(web.replacingOccurrences(of: "https://", with: ""), systemImage: "arrow.up.right.square")
                        .lineLimit(1).truncationMode(.middle)
                }.buttonStyle(.link).help(web)
                Spacer()
                Button {
                    ShelfPanel.copy(web, store, message: "仓库网址已复制")
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.borderless).help("复制仓库网页")
            }
        } else if git?.remotes.isEmpty != false {
            Button("指定仓库网址…", action: edit).buttonStyle(.link)
        }
    }
}
