import AppKit
import SwiftUI

extension Agreement {
    func sharedURL(for bundleID: String) -> String? {
        guard let site = StorePages.sharedSite(for: bundleID),
            let index = Self.standardKinds.firstIndex(of: kind),
            let locale = StorePages.languages.firstIndex(of: language.trimmed)
        else { return nil }
        return site + StorePages.names[index] + (locale == 0 ? "-zh.html" : "-en.html")
    }

    // A suggested address is a target, not proof that a page exists.
    func fillingSharedURL(for product: Product) -> Self? {
        let repository = "https://github.com/\(StorePages.sharedKey)"
        guard applicable, url.trimmed.isEmpty, !product.archived,
            repoWeb.trimmed.isEmpty || repoWeb == repository,
            let destination = sharedURL(for: product.bundleID),
            product.agreements.allSatisfy({ row in
                row.url.isEmpty || StorePages.isOwnPage(row, bundleID: product.bundleID)
            })
        else { return nil }
        var value = self
        value.url = destination
        value.repoWeb = repository
        value.confirmedAt = nil
        value.check = nil
        value.lastAttempt = nil
        return value
    }

    func mismatchesSharedURL(for bundleID: String) -> Bool {
        guard let link = PublicPage.url(url),
            link.host?.lowercased() == StorePages.sharedOwner + ".github.io",
            link.pathComponents.dropFirst().first?.lowercased() == StorePages.sharedRepository
        else { return false }
        return url != sharedURL(for: bundleID)
    }
}

@MainActor
struct AgreementEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let store: LibraryStore
    let product: Product
    let original: Agreement?
    @State private var draft: Agreement
    @State private var error = ""
    @State private var deleting = false
    @State private var canSuggestSharedURL = false
    let didSave: (AgreementGroup) -> Void

    init(store: LibraryStore, product: Product, draft: Agreement, didSave: @escaping (AgreementGroup) -> Void) {
        self.store = store
        self.product = product
        self.original = product.agreements.first { $0.id == draft.id }
        _draft = State(initialValue: draft)
        self.didSave = didSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "doc.text.fill")
                    .font(.title2)
                    .foregroundStyle(.tint)
                    .padding(10)
                    .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 2) {
                    Text(original == nil ? "新增上线资料" : "编辑上线资料").font(.title3.bold())
                    Text(product.name).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if !product.agreements.isEmpty {
                    Menu("复用已有资料") {
                        ForEach(product.agreements) { other in
                            Button("\(other.kind) · \(other.group.title)") {
                                draft.url = other.url
                                draft.sourceRoot = other.sourceRoot
                                draft.sourceFile = other.sourceFile
                                draft.sourceNote = other.sourceNote
                                draft.repoWeb = other.repoWeb
                            }
                        }
                    }
                    .fixedSize()
                    .help("复用网址和协议来源，保留当前类型、语言和版本")
                }
            }.padding(20)
            Divider()
            Form {
                Section("适用范围") {
                    Picker("类型", selection: $draft.kind) {
                        ForEach(Agreement.standardKinds, id: \.self) { Text($0) }
                    }
                    HStack {
                        TextField("语言", text: $draft.language, prompt: Text("如 简体中文"))
                        Menu("常用语言") {
                            ForEach(languages, id: \.self) { language in
                                Button(language) { draft.language = language }
                            }
                        }.fixedSize()
                    }
                    TextField("适用版本", text: $draft.version, prompt: Text("留空表示通用"))
                    Toggle("本组需要这项资料", isOn: $draft.applicable)
                }
                if draft.applicable {
                    Section {
                        TextField("公开网址", text: $draft.url, prompt: Text("https://…"), axis: .vertical)
                            .lineLimit(1...4)
                        if canSuggestSharedURL, let suggestion = draft.fillingSharedURL(for: product) {
                            Button("填入本应用网址", systemImage: "link") { draft = suggestion }
                                .help(suggestion.url)
                                .accessibilityIdentifier("agreement.fillSharedURL")
                        }
                    } footer: {
                        if draft.mismatchesSharedURL(for: product.bundleID) {
                            Text("该网址与当前应用、语言或协议类型不匹配。").foregroundStyle(.orange)
                        } else if draft.url == draft.sharedURL(for: product.bundleID) {
                            Text("仅填写网址。请在「上线协议」中生成并发布双语页面，再核对网址。")
                        } else {
                            Text("请填写完整的 Pages 或自定义域名网址。可以先留空，之后再核对。")
                        }
                    }
                }
                Section {
                    HStack {
                        Text("本地目录")
                        Spacer()
                        if !draft.sourceRoot.isEmpty {
                            Text(draft.sourceRoot).lineLimit(1).truncationMode(.middle)
                                .help(draft.sourceRoot).textSelection(.enabled)
                            Button {
                                setRoot("")
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                            }
                            .buttonStyle(.borderless).accessibilityLabel("解除本地目录关联")
                        }
                        Menu(draft.sourceRoot.isEmpty ? "关联目录" : "更换") {
                            Button("选择独立协议仓库…", action: chooseRoot)
                            ForEach(product.workspaces) { workspace in
                                let path = workspace.root.isEmpty ? workspace.path : workspace.root
                                Button(path) { setRoot(path) }
                            }
                        }.fixedSize()
                    }
                    HStack {
                        TextField("相对源文件", text: $draft.sourceFile, prompt: Text("privacy/index.html"))
                        Button("选择…", action: chooseFile)
                    }
                    TextField("仓库网页", text: $draft.repoWeb, prompt: Text("https://github.com/…"), axis: .vertical)
                        .lineLimit(1...3)
                    TextField("发布备注", text: $draft.sourceNote, prompt: Text("分支、目录或工作流"), axis: .vertical)
                        .lineLimit(1...3)
                } header: {
                    Text("协议来源（可选）")
                } footer: {
                    Text("只关联文件，不会提交或发布。修改网址或归属后需要重新核对。")
                }
            }
            .formStyle(.grouped)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: draft.applicable)
            .onChange(of: draft) { error = "" }
            Divider()
            if !error.isEmpty {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.red).padding(.horizontal, 20).padding(.top, 12)
            }
            HStack {
                if original != nil {
                    Button("移除资料…", role: .destructive) { deleting = true }
                        .confirmationDialog("从卡片移除这条资料？", isPresented: $deleting) {
                            Button("移除", role: .destructive, action: remove)
                        } message: {
                            Text("本地源文件、仓库和公开网页保持不变。")
                        }
                }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存", action: save).keyboardShortcut(.defaultAction)
            }.padding(.horizontal, 20).padding(.vertical, 16)
        }
        .frame(width: 570, height: 630)
        .task(id: product.id) {
            guard original?.url.isEmpty != false, StorePages.sharedFolder(for: product.bundleID) != nil else { return }
            let target = await StorePages.suggestedForEditor(
                product: product, products: store.products, version: draft.version)
            canSuggestSharedURL = target.isShared && target.unboundPrivacyURL == nil
        }
    }

    private var languages: [String] {
        var list = ["简体中文", "English", "繁體中文", "日本語", "한국어", "默认"]
        for record in product.agreements where !list.contains(record.language) {
            list.append(record.language)
        }
        return list
    }

    private func setRoot(_ path: String) {
        if path != draft.sourceRoot { draft.sourceFile = "" }
        draft.sourceRoot = path
    }

    private func chooseRoot() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "关联协议目录"
        if panel.runModal() == .OK, let url = panel.url { setRoot(url.path) }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.prompt = "关联源文件"
        if !draft.sourceRoot.isEmpty { panel.directoryURL = URL(fileURLWithPath: draft.sourceRoot) }
        guard panel.runModal() == .OK, let file = panel.url else { return }
        if draft.sourceRoot.isEmpty { draft.sourceRoot = file.deletingLastPathComponent().path }
        let root = URL(fileURLWithPath: draft.sourceRoot).standardizedFileURL.resolvingSymlinksInPath()
        let selected = file.standardizedFileURL.resolvingSymlinksInPath()
        guard selected.pathComponents.starts(with: root.pathComponents) else {
            error = "该文件不在当前目录中，请先更换协议目录。"
            return
        }
        draft.sourceFile = selected.pathComponents.dropFirst(root.pathComponents.count).joined(separator: "/")
    }

    private func save() {
        guard let current = store.products.first(where: { $0.id == product.id }) else {
            error = "当前产品已移除，请关闭编辑窗口。"
            return
        }
        let previous = current.agreements.first { $0.id == draft.id }
        guard previous?.revision == original?.revision else {
            error = "资料在编辑期间已变更，请重新打开。"
            return
        }
        var item = draft
        let whitespace = CharacterSet.whitespacesAndNewlines
        item.language = item.language.trimmingCharacters(in: whitespace)
        item.version = item.version.trimmingCharacters(in: whitespace)
        item.url = item.url.trimmingCharacters(in: whitespace)
        item.repoWeb = item.repoWeb.trimmingCharacters(in: whitespace)
        if item.mismatchesSharedURL(for: current.bundleID),
            original?.url != item.url || original?.kind != item.kind || original?.language != item.language
        {
            error = "请使用当前应用、语言和协议类型对应的 app-private 网址。"
            return
        }
        if let issue = item.validationError(in: current.agreements) {
            error = issue
            return
        }
        item.prepareForSave(previous: previous)
        AgreementChecks.shared.cancel(product: product.id, id: item.id)
        guard
            store.update(
                product.id,
                { p in
                    if let index = p.agreements.firstIndex(where: { $0.id == item.id }) {
                        p.agreements[index] = item
                    } else {
                        p.agreements.append(item)
                    }
                })
        else {
            error = "本地保存失败，编辑内容仍在此处。"
            return
        }
        didSave(item.group)
        dismiss()
    }

    private func remove() {
        guard let original, let current = store.products.first(where: { $0.id == product.id }),
            current.agreements.contains(where: { $0.id == original.id && $0.revision == original.revision })
        else {
            error = "该资料已变更，请重新打开。"
            return
        }
        AgreementChecks.shared.cancel(product: product.id, id: original.id)
        if store.update(product.id, { p in p.agreements.removeAll { $0.id == original.id } }) {
            dismiss()
        } else {
            error = "本地保存失败，未移除资料。"
        }
    }
}
