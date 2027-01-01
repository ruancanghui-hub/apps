import SwiftUI

struct ResumeWindow: View {
    let store: LibraryStore
    let productID: UUID?

    var body: some View {
        Group {
            if let current = store.products.first(where: { $0.id == productID }),
                current.active != nil, !current.archived
            {
                ResumeWorkspace(store: store, current: current)
                    .id(current.id).navigationTitle("继续开发 · " + current.name)
            } else {
                ContentUnavailableView(
                    "工作区不可用", systemImage: "folder.badge.questionmark",
                    description: Text("请先在应用架里恢复卡片或关联工程目录。"))
            }
        }
        .frame(minWidth: 744, minHeight: 492)
    }
}

private struct ResumeWorkspace: View {
    let store: LibraryStore
    let current: Product
    @State private var session: ResumeSession
    @State private var job: Task<Void, Never>?
    @State private var expanded = false
    @State private var available = false
    @State private var loadID = UUID()
    @State private var quickCommit: QuickCommitRequest?
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.controlActiveState) private var active

    init(store: LibraryStore, current: Product) {
        self.store = store
        self.current = current
        _session = State(initialValue: ResumeSession(store: store, product: current))
    }

    private var changed: Bool { !session.product.sameResumeSource(as: current) }
    private var animation: Animation? { reduce ? nil : .snappy(duration: 0.21) }

    var body: some View {
        let space = session.product.active
        let follow = active == .key && !changed && quickCommit == nil
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                ResumeEvidence(session: session, previous: space.flatMap { store.branchReference($0.id) }) { git in
                    quickCommit = QuickCommitRequest(product: session.product, git: git)
                }.frame(width: 282)
                    .background(Color.shelfCanvas)
                    .disabled(changed || session.busy)
                Divider()
                editor
            }
            Divider()
            footer
        }
        .sheet(item: $quickCommit) { request in
            QuickCommitView(store: store, request: request) { session.applyGitUpdate(notice: $0) }
        }
        .task(id: loadID) { await session.reload() }
        .task(id: follow ? space?.location : nil) {
            if follow, let space { await store.followSelection(space) }
        }
        .onChange(of: space.flatMap { store.workspaceGit($0.id) }) {
            if !changed { session.applyGitUpdate() }
        }
        .onChange(of: session.tool, initial: true) { available = ToolInstallation.locate(session.tool) != nil }
        .onChange(of: active) { _, state in
            guard state == .key, !session.busy else { return }
            available = ToolInstallation.locate(session.tool) != nil
            if changed && !session.dirty {
                session.reset(current)
                loadID = UUID()
            }
        }
        .onDisappear {
            job?.cancel()
            session.suspend()
        }
        .animation(animation, value: session.product.active?.id)
    }

    private var header: some View {
        HStack(spacing: 13) {
            ShelfIcon(product: current, side: 44)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 9) {
                    Text(current.name).font(.title2.bold()).lineLimit(1)
                    if let stack = session.context?.hints.stack.nonEmpty {
                        Text(stack).foregroundStyle(Color.accentColor).font(.caption.weight(.medium))
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.1), in: Capsule())
                    }
                }
                Text(session.product.active?.target ?? "").font(.callout).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            }
            Spacer(minLength: 12)
            if current.workspaces.count > 1, let space = session.product.active {
                Picker(
                    "工作区",
                    selection: Binding(
                        get: { space.id },
                        set: { id in
                            guard space.id != id else { return }
                            session.select(id)
                            expanded = false
                            loadID = UUID()
                        })
                ) {
                    ForEach(current.workspaces) { item in
                        let branch = store.cardGit(item.id)?.branch.nonEmpty
                        Text([item.title, branch].compactMap { $0 }.joined(separator: " · ")).tag(item.id)
                    }
                }.labelsHidden().frame(maxWidth: 190)
                    .disabled(session.dirty || session.busy || changed)
                    .help(session.dirty ? "切换前请保存或还原任务" : "切换开发工作区")
            }
            Button {
                loadID = UUID()
            } label: {
                Image(systemName: "arrow.clockwise").frame(width: 18)
            }
            .keyboardShortcut("r").help("刷新当前工作区").accessibilityLabel("刷新当前工作区")
            .disabled(session.busy || changed)
        }.padding(.horizontal, 21).padding(.vertical, 14)
    }

    private var editor: some View {
        @Bindable var state = session
        return ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                if changed {
                    Label("其他窗口已更改工作区或记录，请核对后重新载入。", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                    Button(session.dirty ? "放弃本次修改，载入最新记录" : "载入最新记录") {
                        session.reset(current)
                        loadID = UUID()
                    }
                } else if session.stale {
                    Label("\(session.reviewFrom)。请对照左侧核对，确认后再保存。", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Text("本次任务").font(.headline)
                    Spacer()
                    if session.dirty {
                        Text("未保存").font(.caption).foregroundStyle(.secondary)
                        Button("还原", action: { session.draft = HandoffDraft(session.product.active) }).buttonStyle(
                            .link)
                    } else if let date = session.product.active?.savedAt {
                        Text("保存于 " + date.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button(session.stale ? "已核对，保存进度" : "保存进度") { perform(.save) }
                        .keyboardShortcut("s")
                        .disabled(changed || session.context == nil || (!session.dirty && !session.stale))
                }
                TextField(
                    "下一步", text: $state.draft.nextStep,
                    prompt: Text(session.context?.suggestion ?? "写下下一步要做什么"), axis: .vertical
                )
                .lineLimit(2...5).textFieldStyle(.plain).padding(11)
                .background(.background, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.secondary.opacity(0.24)))
                .accessibilityLabel("本次任务，保存后作为下一步")
                if session.draft.nextStep.trimmed.isEmpty {
                    HStack(spacing: 8) {
                        Text("可直接使用上面的建议").foregroundStyle(.secondary)
                        Spacer()
                        Button("补测试") {
                            session.draft.nextStep = "梳理当前功能的测试缺口，补上关键路径和边界测试，运行并报告结果。"
                        }
                        Button("排查卡顿") {
                            session.draft.nextStep = "先找出主要卡顿点并给出证据，再针对瓶颈优化，对比修改前后的表现。"
                        }
                    }.controlSize(.small).font(.callout)
                }
                DisclosureGroup(isExpanded: $expanded) {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("上次进度", text: $state.draft.progress, axis: .vertical).lineLimit(2...5)
                        TextField("验收要求", text: $state.draft.acceptance, axis: .vertical).lineLimit(2...5)
                    }.textFieldStyle(.roundedBorder).padding(.top, 8)
                } label: {
                    HStack {
                        Text("进度与验收").font(.callout.weight(.medium))
                        if !expanded {
                            Text(session.draft.progress.trimmed.nonEmpty ?? session.draft.acceptance.trimmed)
                                .lineLimit(1).foregroundStyle(.secondary)
                        }
                    }
                }
                Divider()
                HStack {
                    Text("交给 " + session.tool.rawValue).font(.headline)
                    Spacer()
                    Text("任务预览").font(.caption).foregroundStyle(.secondary)
                }
                if session.context != nil {
                    Text(verbatim: session.message).lineSpacing(4).font(.callout)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(13)
                        .background(.quaternary.opacity(0.48), in: RoundedRectangle(cornerRadius: 10))
                } else if !session.busy {
                    Text("检查工程目录后可重新载入。").foregroundStyle(.secondary)
                }
            }.padding(20)
        }
        .disabled(session.busy)
        .animation(animation, value: expanded)
    }

    private var footer: some View {
        @Bindable var state = session
        let tool = session.tool
        let ready = !changed && session.context != nil
        let canSend = ready && !session.stale
        let allowed =
            tool == .codex
            ? (try? ToolInstallation.codexURL(path: session.context?.target.path ?? "", prompt: session.message)) != nil
            : !ToolInstallation.containsSensitiveText(session.message)
        return VStack(spacing: 9) {
            HStack {
                if session.busy {
                    ProgressView().controlSize(.small)
                    Text("正在核对工程目录和 Git 状态…")
                } else if !session.problem.isEmpty {
                    Label(session.problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                } else if !session.notice.isEmpty {
                    Label(session.notice, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else if !available {
                    Text(HandoffError.unavailable(tool).localizedDescription)
                } else if !allowed && ready {
                    Text(HandoffError.noPrefill.localizedDescription).foregroundStyle(.orange)
                } else {
                    Text(tool == .codex ? "预填到 Codex 新草稿，由你发送。" : "复制任务并打开新窗口，请核对目录后粘贴发送。")
                    if session.dirty { Text("修改尚未保存，按 ⌘S 留给下次。") }
                }
                Spacer()
            }.font(.callout).foregroundStyle(.secondary).lineLimit(2)
            HStack(spacing: 10) {
                Picker("开发工具", selection: $state.tool) {
                    ForEach(DevTool.allCases, id: \.self) { tool in Text(tool.rawValue).tag(tool) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 170)
                Spacer()
                Button("仅打开工程") { perform(.folder) }.disabled(!available || !ready)
                Button("复制任务") { perform(.copy) }.disabled(!canSend)
                    .help("复制预览全文，系统剪贴板可能同步到其他设备")
                Button {
                    perform(.launch)
                } label: {
                    Label(tool == .codex ? "预填到 Codex" : "复制并打开 Cursor", systemImage: "arrow.up.forward")
                }
                .buttonStyle(.borderedProminent).disabled(!available || !canSend || !allowed)
            }.controlSize(.large)
        }
        .padding(.horizontal, 20).padding(.vertical, 13).disabled(session.busy)
    }

    private func perform(_ action: ResumeSession.Action) {
        job = Task { await session.perform(action) }
    }
}
