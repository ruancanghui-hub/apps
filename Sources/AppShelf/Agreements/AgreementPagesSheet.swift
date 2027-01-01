import SwiftUI

/// Agreement-only publishing is available even when the app has no App Store
/// listing or iOS workspace. Keep its drafts separate from distribution packages.
@MainActor @Observable
final class AgreementPagesSession: Identifiable {
    let store: LibraryStore
    let shipping: ShippingSession
    let version: String
    private(set) var product: Product
    private(set) var plan: StorePagesPlan?
    private(set) var loaded = false
    private var project: ShippingDraft?
    private var shippingDigest: String?
    var facts = ""
    var hasProject: Bool { project != nil }
    private var sourceDigest = ""
    private var saved = StorePagesInput()
    var input = StorePagesInput() {
        didSet {
            if input != oldValue {
                plan = nil
                notice = ""
                error = ""
            }
        }
    }
    var dirty: Bool { loaded && saved != input }
    var running = ""
    var error = ""
    var notice = ""

    init(store: LibraryStore, product: Product, version: String, shipping: ShippingSession) {
        self.store = store
        self.product = product
        self.version = version
        self.shipping = shipping
    }

    private var folder: URL {
        AgreementDraft.folder(shipping.base, bundle: product.bundleID, version: version)
    }

    private func checkCurrent() throws {
        guard !shipping.busy else { throw PromoFailure("正在制作上架资料，请稍后再试。") }
        guard let current = store.products.first(where: { $0.id == product.id }),
            !current.archived, current.name == product.name, current.bundleID == product.bundleID,
            current.agreements == product.agreements, current.active?.location == product.active?.location
        else { throw PromoFailure("应用或协议资料已变更，请重新打开。") }
    }

    private func destination() async throws -> StorePagesInput {
        var value = await StorePages.suggestedForEditor(product: product, products: store.products, version: version)
        try checkCurrent()
        // One-click launch only verifies existing pages. This explicit editor
        // can revise the current app's own pages without changing their URLs.
        if value.isShared, product.agreements.contains(where: { StorePages.isOwnPage($0, bundleID: product.bundleID) })
        {
            value.existingSiteKey = nil
        }
        return value
    }

    private func sourceDraft() throws -> ShippingDraft? {
        if let current = shipping.record?.draft, current.matches(product) { return current }
        return try ShippingRecord.read(shipping.base, product: product)?.draft
    }

    func load() async throws {
        try checkCurrent()
        guard !loaded else { return }
        var value = try await destination()
        sourceDigest = value.digest
        if value.editableSharedSite {
            let existing = try sourceDraft()
            let current = existing.flatMap { version.isEmpty || $0.listing.version == version ? $0 : nil }
            let target = product
            let cardVersion = version
            shippingDigest = current?.pages.digest
            let pages = value
            let source = await Task.detached(priority: .userInitiated) { () -> ShippingDraft? in
                if let current { return ShippingAuthor.importLocal(current) }
                guard let space = target.active, let listing = try? StoreListing.discover(product: target, resource: nil),
                      cardVersion.isEmpty || listing.version == cardVersion else { return nil }
                return ShippingAuthor.importLocal(ShippingDraft(
                    workspaceID: space.id, path: space.path, identity: space.identity, listing: listing, pages: pages))
            }.value
            try checkCurrent()
            project = source
            facts = source?.facts ?? ""
            let listing = source?.listing ?? StoreListing(bundleID: product.bundleID)
            if let cached = try AgreementDraft.read(shipping.base, product: product, version: version) {
                if cached.sourceDigest == sourceDigest {
                    value = cached.input
                } else {
                    value.developer = cached.input.developer
                    value.email = cached.input.email
                }
            }
            if let source {
                value.supplement(from: source.pages, listing: listing)
                if value != pages && value.bodyDigest == source.pages.bodyDigest {
                    notice = "已读取当前应用的上架协议，生成后可在本机预览。"
                }
            }
        }
        input = value
        saved = input
        loaded = true
    }

    func save() throws {
        try checkCurrent()
        guard loaded else { throw PromoFailure("请先读取协议资料。") }
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let draft = AgreementDraft(sourceDigest: sourceDigest, input: input, workspace: product.active?.id,
                                   identity: product.active?.identity, shippingDigest: shippingDigest)
        let file = folder.appending(path: "draft.json")
        try JSONEncoder().encode(draft).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        saved = input
    }

    var needsAuthor: Bool {
        guard let project, input.editableSharedSite else { return false }
        return ShippingAuthor.policies.contains { policy in
            let text = input[keyPath: policy.field]
            return policy.isTemplate(text, listing: project.listing) || policy.legacyDraft(text)
        }
    }

    private func render() async throws -> StorePagesPlan {
        let target = product
        let products = store.products
        let version = version
        let draft = input
        let englishName = project?.listing.en.name
        let folder = folder
        let prepared = try await Task.detached(priority: .userInitiated) {
            try StorePages.prepare(
                product: target, products: products, version: version, input: draft, directory: folder, englishName: englishName)
        }.value
        try Task.checkCancellation()
        try checkCurrent()
        guard draft == input else { throw PromoFailure("内容已变动，请重新生成。") }
        return prepared
    }

    func prepare(author: (ShippingDraft) async throws -> ShippingDraft = {
        try await ShippingAuthor.writePrepared($0, includePolicies: true, policiesOnly: true)
    }) async throws {
        try checkCurrent()
        guard loaded else { throw PromoFailure("请先读取协议资料。") }
        var warning: String?
        if needsAuthor, var source = project {
            guard !facts.trimmed.isEmpty else {
                throw PromoFailure("请在项目依据中补充应用功能、数据使用和联网方式，或直接填写协议正文。")
            }
            let previous = input
            source.pages = previous
            source.facts = facts
            if let space = product.active { try ListingProject(space).checkCurrent() }
            do {
                let written = try await author(source)
                try Task.checkCancellation()
                try checkCurrent()
                guard previous == input, let space = product.active else { throw PromoFailure("项目资料已改变，请重新读取。") }
                try ListingProject(space).checkCurrent()
                if previous.hasOldDraft && previous.bodyDigest != written.pages.bodyDigest {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    try JSONEncoder().encode(previous).write(to: folder.appending(path: "previous-\(UUID()).json"), options: .withoutOverwriting)
                }
                input = written.pages
                if needsAuthor { warning = "部分正文未能生成，请核对项目依据并重试。" }
            } catch {
                try Task.checkCancellation()
                try checkCurrent()
                guard previous == input else { throw error }
                if let space = product.active { try ListingProject(space).checkCurrent() }
                warning = "Codex 未能补全，已保留本机草稿。\(error.localizedDescription)"
            }
        }
        if input.editableSharedSite { try save() }
        plan = try await render()
        notice = warning ?? (plan?.issues.isEmpty == true
            ? "本机协议页已就绪，可预览或发布。" : "已生成本机草稿，请完成下方核对。")
    }

    func resolve(
        publish: Bool,
        request: (StorePagesPlan, Bool) async throws -> StorePagesPlan = { plan, publish in
            if publish { return try await StorePages.publish(plan, confirmed: true) }
            return try await StorePages.verify(plan)
        }
    ) async throws {
        try checkCurrent()
        guard let approved = plan, approved.inputDigest == input.digest, approved.issues.isEmpty,
            input.unboundPrivacyURL == nil,
            !publish || (approved.isShared && !approved.reusesExisting)
        else { throw PromoFailure("请核对协议站点，再生成本机协议页。") }
        if publish {
            let current = try await destination()
            guard current.isShared, !current.usesBoundSite, current.unboundPrivacyURL == nil else {
                throw PromoFailure("已发现原协议站点，保留原链接。请重新打开并核对。")
            }
        }
        let latest = try await render()
        guard latest.issues.isEmpty, latest.directory == approved.directory, latest.digests == approved.digests,
            latest.reusesExisting == approved.reusesExisting, latest.site == approved.site,
            latest.agreements.map(\.url) == approved.agreements.map(\.url)
        else { throw PromoFailure("站点或本机文件已更改，请重新生成。") }
        let verified = try await request(approved, publish)
        try Task.checkCancellation()
        try checkCurrent()
        var expected = approved
        expected.verified = true
        guard verified == expected, plan == approved else { throw PromoFailure("协议内容或网址已更改，请重新核对。") }
        var updated = product
        try ShippingRecord.mergeVerified(verified, into: &updated)
        if updated.agreements != product.agreements {
            guard store.update(product.id, { $0.agreements = updated.agreements }) else {
                throw PromoFailure("已核验网址，资料库写入失败。请重新验证。")
            }
            product = updated
        }
        plan = verified
        notice = "已验证中英文协议和支持网址，请在浏览器核对内容。"
    }
}

struct AgreementPagesSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: AgreementPagesSession
    @State private var closing = false

    var body: some View {
        let busy = !model.running.isEmpty
        VStack(spacing: 0) {
            HStack {
                Text(model.product.name + " · 双语协议").font(.title2.bold()).lineLimit(1)
                Spacer()
                Text(model.version.isEmpty ? "通用版本" : "版本 " + model.version).foregroundStyle(.secondary)
            }.padding(18)
            Divider()
            ScrollViewReader { scroll in
                ScrollView {
                    if model.loaded {
                        if model.hasProject && model.needsAuthor {
                            DisclosureGroup("项目依据 · 仅将应用名和以下功能说明交给 Codex") {
                                TextField("应用功能、联网方式、数据使用和删除办法", text: $model.facts, axis: .vertical)
                                    .lineLimit(3...8).textFieldStyle(.roundedBorder)
                                    .accessibilityLabel("协议生成依据")
                                Text("仅供本次生成。请勿填写账号、联系方式或凭据。").font(.caption).foregroundStyle(.secondary)
                            }.padding([.horizontal, .top], 18).disabled(busy)
                        }
                        StoreAgreementForm(
                            input: $model.input, bundleID: model.product.bundleID, plan: model.plan,
                            publish: { run("正在公开发布协议") { try await model.resolve(publish: true) } },
                            verify: { run("正在验证网址") { try await model.resolve(publish: false) } },
                            standalone: true
                        )
                        .padding(18).disabled(busy).id("pages")
                    } else if model.error.isEmpty {
                        ProgressView("正在读取协议资料").padding(40)
                    }
                }
                .onChange(of: model.plan?.directory) { _, folder in
                    if folder != nil { scroll.scrollTo("pages", anchor: .bottom) }
                }
            }
            Divider()
            HStack {
                if busy {
                    ProgressView().controlSize(.small)
                    Text(model.running)
                } else if !model.error.isEmpty {
                    Text(model.error).foregroundStyle(.red).textSelection(.enabled)
                } else {
                    Text(model.notice.isEmpty ? "只准备协议页。公开发布前会再次确认。" : model.notice)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("关闭") {
                    if model.dirty { closing = true } else { dismiss() }
                }.keyboardShortcut(.cancelAction)
                Button(model.needsAuthor ? "用 Codex 补全并生成" : "生成本机协议页",
                       systemImage: model.needsAuthor ? "sparkles" : "doc.on.doc") {
                    run(model.needsAuthor ? "正在根据项目生成中英文协议" : "正在生成协议页") { try await model.prepare() }
                }.buttonStyle(.borderedProminent).disabled(!model.loaded)
                    .accessibilityIdentifier("agreement.generate")
                    .help("补齐模板或旧版待确认草稿，保留已填正文。此操作不会公开发布。")
            }
            .disabled(busy).padding(16)
        }
        .frame(width: 745, height: 672)
        .interactiveDismissDisabled(busy || model.dirty)
        .task {
            do { try await model.load() } catch { model.error = error.localizedDescription }
        }
        .confirmationDialog("保存修改的协议草稿？", isPresented: $closing) {
            Button("保存到本机并关闭") {
                do {
                    try model.save()
                    dismiss()
                } catch { model.error = error.localizedDescription }
            }
            Button("放弃修改", role: .destructive) { dismiss() }
            Button("取消", role: .cancel) {}
        }
    }

    private func run(_ name: String, _ action: @escaping @MainActor () async throws -> Void) {
        guard model.running.isEmpty else { return }
        model.running = name
        model.error = ""
        model.notice = ""
        Task { @MainActor in
            defer { model.running = "" }
            do { try await action() } catch { model.error = error.localizedDescription }
        }
    }
}
