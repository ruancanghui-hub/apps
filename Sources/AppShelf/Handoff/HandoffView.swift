import SwiftUI

// Edits belong to one window and are never reused after a rebind or a different save.
final class DraftScratchpad {
    private struct Entry {
        let path: String
        let identity: String
        let saved: Date?
        let value: HandoffDraft
    }
    private var entries: [UUID: Entry] = [:]

    func remember(_ draft: HandoffDraft, for workspace: Workspace) {
        guard draft != HandoffDraft(workspace) else {
            entries[workspace.id] = nil
            return
        }
        entries[workspace.id] = Entry(
            path: workspace.path, identity: workspace.identity, saved: workspace.savedAt, value: draft)
    }

    func value(for workspace: Workspace?) -> HandoffDraft {
        guard let w = workspace, let entry = entries[w.id], entry.path == w.path,
            entry.identity == w.identity, entry.saved == w.savedAt
        else { return HandoffDraft(workspace) }
        return entry.value
    }
}

struct HandoffView: View {
    let edits: DraftScratchpad
    @State private var baseline: Date?
    let store: LibraryStore
    let product: Product

    @State private var draft: HandoffDraft
    @State private var documents: [String] = []
    @State private var preview: HandoffPreview?
    @State private var busy = false
    @State private var job: Task<Void, Never>?
    @State private var problem: String?

    init(store: LibraryStore, product: Product, edits: DraftScratchpad) {
        self.edits = edits
        _baseline = State(initialValue: product.active?.savedAt)
        self.store = store
        self.product = product
        _draft = State(initialValue: edits.value(for: product.active))
    }

    private var tool: DevTool { product.preferredTool ?? store.defaultTool }
    private var selection: Binding<DevTool> {
        Binding(
            get: { tool },
            set: { value in
                store.update(product.id) { $0.preferredTool = value }
            })
    }

    var body: some View {
        if let space = product.active {
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    Picker("交接工具", selection: selection) {
                        ForEach(DevTool.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .labelsHidden().pickerStyle(.segmented)
                    location(space)
                    Divider()
                    editor(space)
                    if let problem {
                        Label(problem, systemImage: "exclamationmark.circle")
                            .font(.callout).foregroundStyle(.orange)
                    }
                }
                .padding(16)
                .disabled(busy)
            }
            .task(id: space.target) {
                let git = await store.refresh(space)
                guard !Task.isCancelled, let target = try? HandoffTarget(product),
                    target.path == target.projectPath || git.root == target.path
                else {
                    documents = []
                    return
                }
                documents = HandoffDraft.availableDocuments(at: target.path)
                draft.documents.formIntersection(documents)
            }
            .onChange(of: draft) { _, value in
                if baseline == space.savedAt { edits.remember(value, for: space) }
            }
            .onDisappear { job?.cancel() }
            .sheet(item: $preview) { review in
                HandoffReview(store: store, product: product, draft: draft, preview: review)
            }
        } else {
            ContentUnavailableView(
                "尚无工作区", systemImage: "folder",
                description: Text("先为这款应用关联工程目录。"))
        }
    }

    private func location(_ space: Workspace) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Label(space.title, systemImage: "folder").font(.headline).lineLimit(1)
                Spacer()
                Button {
                    do {
                        try ToolLauncher.copy(space.target)
                        store.toast("已复制工作目录")
                    } catch { store.toast(error.localizedDescription) }
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.borderless).help("复制工作目录").accessibilityLabel("复制工作目录")
            }
            Text(space.target).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            if let git = store.workspaceGit(space.id) {
                Text(HandoffPreview.summary(git))
                    .font(.caption).foregroundStyle(git.changes > 0 ? Color.orange : Color.secondary)
            }
        }
    }

    @ViewBuilder
    private func editor(_ space: Workspace) -> some View {
        let git = store.workspaceGit(space.id)
        let stale = git.map { HandoffDraft.isOutdated(space, snapshot: $0) } ?? false
        let dirty = HandoffDraft(space).notes != draft.notes
        HStack {
            Text("交接记录").font(.headline)
            Spacer()
            if busy {
                ProgressView().controlSize(.small)
            } else if stale {
                Text("待复核").font(.caption).foregroundStyle(.orange)
            } else if dirty {
                Text("切换前请保存").font(.caption).foregroundStyle(.secondary)
            } else if let date = space.savedAt {
                Text(date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        if baseline != space.savedAt {
            Label("进度已在其他窗口更改，当前草稿尚未保存。", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            Button("放弃草稿，读取已保存进度") {
                baseline = space.savedAt
                draft = HandoffDraft(space)
                problem = nil
            }
        }
        if stale {
            let origin = space.savedBranch.isEmpty ? "原工作区" : space.savedBranch
            Text("进度可能过期。上次保存于 \(origin) \(space.savedHead.prefix(8))，请对照当前分支和提交确认。")
                .font(.callout).foregroundStyle(.orange).textSelection(.enabled)
        }
        Group {
            field("上次进度", prompt: "已经完成了什么", text: $draft.progress)
            field("下一步", prompt: "希望接下来做什么", text: $draft.nextStep)
            field("验收要求", prompt: "如何确认改动符合预期", text: $draft.acceptance)
        }
        .disabled(stale)
        if !documents.isEmpty {
            DisclosureGroup("附上说明文件路径（\(draft.documents.count)）") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(documents, id: \.self) { name in
                        Toggle(
                            name,
                            isOn: Binding(
                                get: { draft.documents.contains(name) },
                                set: { include in
                                    if include { draft.documents.insert(name) } else { draft.documents.remove(name) }
                                }
                            )
                        ).toggleStyle(.checkbox)
                    }
                    Text("只列相对路径，不读取文件内容。").font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
            }.font(.callout)
        }
        if stale {
            Button("已核对，沿用这份进度") { prepare(.adopt) }
        } else {
            HStack {
                Button("保存进度") { prepare(.save) }.disabled(!dirty)
                Spacer()
                Button(dirty ? "保存并预览" : "预览交接单") { prepare(.preview) }
                    .buttonStyle(.borderedProminent)
                    .disabled(draft.notes.isEmpty)
            }
        }
        Button("只打开 \(tool.rawValue) 工程") {
            job = Task { await ToolLauncher.open(store: store, product: product, tool: tool) }
        }.buttonStyle(.link)
        Text("记录保存在当前工作区。预览后再选择是否将内容交给 \(tool.rawValue)，由你手动发送。")
            .font(.caption).foregroundStyle(.secondary)
    }

    private func field(_ title: String, prompt: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.callout.weight(.medium))
            TextField(title, text: text, prompt: Text(prompt), axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(2...6)
        }
    }

    private enum Operation { case save, preview, adopt }

    private func prepare(_ action: Operation) {
        guard baseline == product.active?.savedAt else {
            problem = "请先核对其他窗口保存的进度。"
            return
        }
        let previous = product.active.flatMap { store.workspaceGit($0.id) }
        problem = nil
        busy = true
        job = Task {
            defer { busy = false }
            do {
                let git = try await ToolLauncher.refreshed(store: store, product: product)
                guard var current = store.products.first(where: { $0.id == product.id }),
                    let space = current.active,
                    let index = current.workspaces.firstIndex(where: { $0.id == space.id })
                else { throw HandoffError.changed }
                if let error = git.error, error != "未关联 Git" { throw HandoffError.git(error) }
                if let previous, previous.branch != git.branch || previous.head != git.head {
                    throw HandoffError.changed
                }
                if action != .adopt, HandoffDraft.isOutdated(space, snapshot: git) {
                    throw HandoffError.outdated
                }
                if action == .adopt || HandoffDraft(space).notes != draft.notes {
                    draft.save(in: &current.workspaces[index], snapshot: git)
                    guard store.update(product.id, { $0.workspaces[index] = current.workspaces[index] })
                    else { return }
                    baseline = current.workspaces[index].savedAt
                    edits.remember(draft, for: current.workspaces[index])
                }
                if action == .preview {
                    preview = try HandoffPreview(product: current, tool: tool, draft: draft, git: git)
                } else {
                    store.toast("已保存本工作区的进度")
                }
            } catch is CancellationError {
                return
            } catch {
                problem = error.localizedDescription
                if let target = try? HandoffTarget(product) {
                    documents = HandoffDraft.availableDocuments(at: target.path)
                    draft.documents.formIntersection(documents)
                }
            }
        }
    }
}
