import SwiftUI

struct InspectorView: View {
    let store: LibraryStore
    let product: Product
    let edits: DraftScratchpad
    @Binding var page: DetailPage
    let alternatives: [Workspace]
    let pageMatch: UUID?
    let edit: () -> Void
    let clear: () -> Void
    let resume: () -> Void
    let quickCommit: (GitSnapshot) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduce

    @Environment(PromoStudio.self) private var promotion
    @Environment(\.openWindow) private var openWindow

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
                Button {
                    promotion.present(.resources, product: product)
                    openWindow(id: "promotion")
                } label: {
                    Image(systemName: "arrow.triangle.swap")
                }
                .buttonStyle(.borderless).help("加入互推或查看入口").accessibilityLabel("加入互推或查看入口")
                Button(action: edit) { Image(systemName: "square.and.pencil") }
                    .buttonStyle(.borderless).help("编辑卡片与工作区").accessibilityLabel("编辑卡片")
            }.padding(.horizontal, 17).padding(.top, 19)
            HStack(spacing: 8) {
                Button {
                    openWindow(id: "social", value: product.id)
                } label: {
                    Label("我要推广", systemImage: "megaphone.fill").frame(maxWidth: .infinity)
                }
                .help("制作小红书、哔哩哔哩和 X 的视频、配图与文案")
                Button {
                    openWindow(id: "monetization", value: product.id)
                } label: {
                    Label("应用变现", systemImage: "dollarsign.circle").frame(maxWidth: .infinity)
                }
                .help("让 Codex 接入广告、会员或内购").disabled(product.archived)
            }
            .controlSize(.large).padding(.horizontal, 16).padding(.top, 14)
            Picker("详情", selection: $page) {
                ForEach(DetailPage.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
            }.labelsHidden().pickerStyle(.segmented).padding(.horizontal, 16).padding(.vertical, 15)
            Divider()
            Group {
                if !alternatives.isEmpty, page != .agreements {
                    VStack(alignment: .leading, spacing: 13) {
                        Label("筛选匹配了其他工作区", systemImage: "arrow.triangle.branch").font(.headline)
                        ForEach(alternatives) { space in
                            if let git = store.workspaceGit(space.id), git.error == nil {
                                GitBranchLabel(git: git)
                            }
                            Text(space.path).font(.callout).textSelection(.enabled)
                            Button("切换到 " + space.title) { switchTo(space) }.buttonStyle(.borderedProminent)
                        }
                        Button("清除筛选，保留当前工作区", action: clear).buttonStyle(.link)
                        Spacer()
                    }.padding(18)
                } else {
                    switch page {
                    case .workspace:
                        WorkspaceView(
                            store: store, product: product, edit: edit, select: switchTo, resume: resume,
                            quickCommit: quickCommit
                        ) {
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
        }
    }
}

private struct WorkspaceView: View {
    let store: LibraryStore
    let product: Product
    let edit: () -> Void
    let select: (Workspace) -> Void
    let resume: () -> Void
    let quickCommit: (GitSnapshot) -> Void
    let handoff: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Namespace private var indicator

    var body: some View {
        if let w = product.active {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    resumeSection(w)
                    Divider()
                    HStack {
                        Text("开发工作区").font(.headline)
                        Spacer()
                        Button("管理", action: edit).buttonStyle(.link)
                    }
                    if product.workspaces.count > 1 {
                        ForEach(product.workspaces) { space in
                            spaceButton(space, active: space.id == w.id)
                        }
                    } else if !w.label.isEmpty {
                        Text(w.title).fontWeight(.medium).textSelection(.enabled)
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        pathSection("工程目录", w.path)
                        if w.path.isEmpty || store.workspaceGit(w.id)?.directoryUnavailable == true {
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
                        gitSection(w, store.workspaceGit(w.id))
                        Divider()
                        HStack {
                            Text("开发工具").font(.headline)
                            Spacer()
                            Button("编辑进度", action: handoff).buttonStyle(.link)
                        }
                        if let date = w.savedAt {
                            if let git = store.workspaceGit(w.id), git.branch == w.savedBranch,
                                HandoffDraft.isOutdated(w, snapshot: git)
                            {
                                Label("提交已变化，进度待复核", systemImage: "exclamationmark.triangle")
                                    .foregroundStyle(.orange).font(.caption)
                            }
                            if !w.progress.isEmpty { note("上次进度", w.progress) }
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
                    }.id(w.id)
                        .transition(reduce ? .identity : .opacity.combined(with: .offset(y: 6)))
                }.padding(17)
                    .animation(reduce ? nil : .snappy(duration: 0.25), value: w.id)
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

    private func resumeSection(_ space: Workspace) -> some View {
        let git = store.workspaceGit(space.id)
        return VStack(alignment: .leading, spacing: 9) {
            if let git, git.error == nil {
                HStack(alignment: .firstTextBaseline) {
                    GitBranchLabel(git: git)
                    Spacer(minLength: 4)
                    if git.conflicts > 0 {
                        Text("\(git.conflicts) 项冲突").foregroundStyle(.red).fixedSize()
                    } else {
                        Text(git.changes == 0 ? "工作区干净" : "\(git.changes) 项改动")
                            .foregroundStyle(git.changes == 0 ? Color.secondary : .orange).fixedSize()
                    }
                }
                if let warning = git.branchWarning(for: space, previous: store.branchReference(space.id)) {
                    Label(warning, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
                }
            } else if let error = git?.error, error != "未关联 Git" {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            if let task = space.nextStep.trimmed.nonEmpty {
                note("下一步", task)
            } else if let subject = git?.commitSubject.nonEmpty {
                note("最近提交", subject)
            } else if let path = git?.changedPaths.first {
                note("当前改动", path)
            }
            HStack {
                Button(action: resume) {
                    HStack {
                        Label("继续开发", systemImage: "play.fill")
                        Spacer(minLength: 4)
                        Text("⌘↩").font(.callout)
                    }
                }.buttonStyle(.borderedProminent)
                if let git, git.canQuickCommit, !product.archived {
                    Button("快速提交…") { quickCommit(git) }.help("预览要提交到 \(git.branch) 的文件")
                }
            }.controlSize(.large)
        }
    }

    private func spaceButton(_ w: Workspace, active: Bool) -> some View {
        let git = store.workspaceGit(w.id)
        return Button {
            select(w)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.branch")
                VStack(alignment: .leading, spacing: 2) {
                    Text(w.title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    Text(git?.error ?? git?.branch.nonEmpty ?? "正在读取…")
                        .lineLimit(2).truncationMode(.middle).font(.system(.callout, design: .monospaced))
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
        }.buttonStyle(.plain).help([git?.branch.nonEmpty, w.path].compactMap { $0 }.joined(separator: "\n"))
            .accessibilityAddTraits(active ? .isSelected : [])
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
            GitBranchLabel(git: snap)
            if snap.root != w.path { pathSection("工作树根目录", snap.root) }
            VStack(alignment: .leading, spacing: 7) {
                Text("已暂存 \(snap.staged)  ·  未暂存 \(snap.unstaged)  ·  未跟踪 \(snap.untracked)").monospacedDigit()
                if snap.conflicts > 0 { Text("\(snap.conflicts) 项冲突待解决").foregroundStyle(.red) }
                if let date = snap.lastCommit {
                    Text("最近提交 \(snap.head.prefix(7))  ·  \(date.formatted(date:.abbreviated,time:.shortened))")
                } else if snap.head.isEmpty {
                    Text("暂无提交")
                } else {
                    Text("最近提交 \(snap.head.prefix(7))")
                }
                if !snap.upstream.isEmpty { Text("上游分支　" + snap.upstream).textSelection(.enabled) }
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
