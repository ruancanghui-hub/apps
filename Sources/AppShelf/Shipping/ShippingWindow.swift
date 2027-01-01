import SwiftUI
import UniformTypeIdentifiers

struct ShippingWindow: View {
    let library: LibraryStore
    let studio: PromoStudio
    let desk: ShippingDesk
    let productID: UUID?
    @State private var model: ShippingSession?

    var body: some View {
        Group {
            if let product = library.products.first(where: { $0.id == productID && $0.iosCandidate }) {
                Group {
                    if let model, model.record?.draft.matches(product) == true {
                        ShippingEditor(product: product, library: library, studio: studio, session: model)
                    } else if let model, !model.problem.isEmpty {
                        ContentUnavailableView {
                            Label("暂时无法准备资料", systemImage: "folder.badge.questionmark")
                        } description: { Text(model.problem) } actions: {
                            Button("重新读取工程") { load(product, rescan: true) }
                        }
                    } else { ProgressView("正在读取 \(product.name) 的上架资料") }
                }
                .navigationTitle(product.name + " · 一键上架")
                .task(id: product.active?.location) {
                    await studio.main.load()
                    load(product)
                }
                .onChange(of: product.bundleID) { load(product) }
            } else {
                ContentUnavailableView("请选择在用的 iOS 应用", systemImage: "shippingbox")
            }
        }.frame(minWidth: 928, minHeight: 640)
    }

    private func load(_ product: Product, rescan: Bool = false) {
        let current = desk.session(for: product.id)
        model = current
        current.load(product: product, library: library, resource: studio.main.book.entry(product.id), rescan: rescan)
    }
}

private enum ShippingStep: String, CaseIterable {
    case pages = "双语协议"
    case media = "宣传图与视频"
    case listing = "商店资料与内购"
    case upload = "核对与导出"

    var stage: ShippingStage? {
        switch self {
        case .pages: .pages
        case .media: .media
        case .listing: .listing
        case .upload: nil
        }
    }

    var symbol: String {
        switch self {
        case .pages: "doc.text"
        case .media: "photo.on.rectangle.angled"
        case .listing: "list.clipboard"
        case .upload: "icloud.and.arrow.up"
        }
    }
}

private struct ShippingEditor: View {
    @Environment(\.openWindow) private var openWindow
    let product: Product
    let library: LibraryStore
    let studio: PromoStudio
    @Bindable var session: ShippingSession
    @State private var step: ShippingStep = .upload
    @State private var reload = false
    private var package: ShippingPackage? { session.record?.package }
    private var current: ShippingRecord { session.record! }
    private var progress: ShippingProgress? { current.progress }
    private func start() {
        session.start(product: product, library: library, studio: studio)
    }

    private func generateLocal() {
        session.perform("正在读取最新素材并生成本机资料") {
            try await session.generate(product: product, products: library.products)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ShelfIcon(product: product, side: 44)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(product.name).font(.title2.bold())
                        Text(session.draft.listing.version + " (" + session.draft.listing.build + ")")
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                    Text(product.bundleID).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                }.lineLimit(1)
                Spacer()
                if session.busy {
                    ProgressView().controlSize(.small)
                    if session.operation != nil {
                        Button("停止", systemImage: "stop.circle") { session.operation?.cancel() }
                            .help("停止后续处理，已公开的页面与之前的资料保留")
                    }
                } else {
                    Menu("更多") {
                        Button("仅生成本地资料", systemImage: "folder", action: generateLocal)
                        Button("重新读取工程…", systemImage: "arrow.clockwise") { reload = true }
                    }.fixedSize()
                    Button("一键上架", systemImage: "shippingbox.fill", action: start)
                        .buttonStyle(.borderedProminent).controlSize(.large)
                        .help("生成三步资料。完整的新协议会公开至 app-private 的本应用目录，旧站保留。不会上传 IPA 或送审。")
                }
            }.padding(18)
            Divider()
            HStack(spacing: 0) {
                sidebar.frame(width: 217).background(.bar)
                Divider()
                VStack(alignment: .leading, spacing: 0) {
                    if session.busy || !session.problem.isEmpty || !session.notice.isEmpty {
                        Label(session.busy ? session.running : session.problem.nonEmpty ?? session.notice,
                              systemImage: session.busy ? "clock" : session.problem.isEmpty ? "info.circle" : "exclamationmark.triangle")
                            .foregroundStyle(session.problem.isEmpty ? Color.primary : .orange)
                            .textSelection(.enabled).padding(.horizontal, 22).padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading).background(Color.accentColor.opacity(0.05))
                    }
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            HStack {
                                Text(step.rawValue).font(.title2.bold())
                                Spacer()
                                if step == .listing {
                                    Button("用 Codex 补全并导出", systemImage: "sparkles") {
                                        session.fill(product: product, library: library, resource: studio.main.book.entry(product.id))
                                    }
                                    .help("按工程补全双语文案和审核资料，生成本地填写稿。保留手填内容，不发布协议或提交审核。")
                                }
                                if step == .media, let folder = package?.folder.appending(path: "creative"),
                                   package?.manifest.files["creative/prompts-zh-Hans.md"] != nil {
                                    Menu("提示词与分镜") {
                                        Button("中文提示词") { NSWorkspace.shared.open(folder.appending(path: "prompts-zh-Hans.md")) }
                                        Button("English prompts") { NSWorkspace.shared.open(folder.appending(path: "prompts-en.md")) }
                                        Button("视频分镜") { NSWorkspace.shared.open(folder.appending(path: "storyboards.md")) }
                                        if package?.manifest.files["creative/specs-check.md"] != nil {
                                            Button("规格报告") { NSWorkspace.shared.open(folder.appending(path: "specs-check.md")) }
                                        }
                                        Button("打开宣传素材") { NSWorkspace.shared.open(folder) }
                                    }.fixedSize()
                                }
                            }
                            if let warning = progress?.warning, !session.busy {
                                Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            }
                            if step == .pages, !session.busy, package?.pages.issues.isEmpty == true,
                               let error = progress?.results["pages"]?.issues.first {
                                Text(error).foregroundStyle(.orange).textSelection(.enabled)
                            }
                            switch step {
                            case .pages:
                                StoreAgreementForm(input: $session.draft.pages, bundleID: product.bundleID, plan: package?.pages, publish: {
                                    session.pages(publish: true, library: library, id: product.id)
                                }, verify: { session.pages(publish: false, library: library, id: product.id) })
                            case .media:
                                ShippingCreativeForm(session: session, generate: generateLocal)
                                ShippingMediaForm(draft: $session.draft, package: package, capture: session.capture)
                            case .listing:
                                ShippingProjectBrief(facts: $session.draft.facts, issues: package?.listingIssues ?? [])
                                ShippingSubmissionForm(submission: $session.draft.submission, englishNotes: $session.draft.listing.reviewNotes,
                                                       prepared: session.draft.preparedSubmission)
                                StoreListingForm(listing: $session.draft.listing, plan: package?.pages)
                            case .upload: checks
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(24).disabled(session.busy)
                    }.id(step)
                }
            }
            Divider()
            HStack {
                if let package {
                    Text("本机生成于 " + package.created.formatted(date: .abbreviated, time: .shortened))
                    Spacer()
                    if package.manifest.files["index.html"] != nil {
                        Button("预览成品", systemImage: "eye") { NSWorkspace.shared.open(package.overview) }
                            .buttonStyle(.borderedProminent)
                    }
                    Button("填写资料.md", systemImage: "doc.text") { openWindow(id: "shipping-document", value: product.id) }
                        .help("在应用架内查看完整资料、文件位置和宣传素材路径")
                    Button("打开上架包", systemImage: "folder") { NSWorkspace.shared.open(package.folder) }
                } else {
                    Text("修改保存在本机。一键生成双语协议、宣传素材和商店资料。")
                    Spacer()
                }
                Button("历史资料") { NSWorkspace.shared.open(session.base.appending(path: "Packages")) }
            }.foregroundStyle(.secondary).padding(.horizontal, 18).padding(.vertical, 12)
        }
        .onChange(of: progress?.focus, initial: true) { _, focus in
            if let focus, let page = ShippingStep.allCases.first(where: { $0.stage == focus }) { step = page }
            else if progress?.done == true { step = .upload }
        }
        .confirmationDialog("重新读取工程并替换草稿？", isPresented: $reload) {
            Button("备份草稿并重新读取") {
                session.load(product: product, library: library, resource: studio.main.book.entry(product.id), rescan: true)
            }
            Button("取消", role: .cancel) {}
        } message: { Text("当前草稿会备份。已导出的上架包和公开页面会保留。") }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("APP STORE  ·  三步准备").font(.caption.bold()).foregroundStyle(.secondary).padding(.leading, 12).padding(.bottom, 8)
            ForEach(ShippingStep.allCases, id: \.self) { page in
                Button {
                    step = page
                } label: {
                    HStack(spacing: 11) {
                        if let stage = page.stage, let result = progress?.results[stage.rawValue] {
                            Image(systemName: result.issues.isEmpty ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                                .font(.title3).frame(width: 22).foregroundStyle(result.issues.isEmpty ? Color.green : .orange)
                        } else if let stage = page.stage, let index = ShippingStage.allCases.firstIndex(of: stage) {
                            Image(systemName: "\(index + 1).circle.fill").font(.title3).frame(width: 22)
                                .foregroundStyle(progress?.active == stage ? Color.accentColor : Color.secondary)
                        } else {
                            Image(systemName: page.symbol).font(.title3).frame(width: 22).foregroundStyle(Color.accentColor)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(page.rawValue).fontWeight(.medium)
                            Text(status(page)).foregroundStyle(.secondary).font(.caption)
                        }
                        Spacer()
                    }.padding(12).contentShape(Rectangle())
                        .background(step == page ? Color.accentColor.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 9))
                }.buttonStyle(.plain).accessibilityAddTraits(step == page ? .isSelected : [])
            }
            Spacer()
            VStack(alignment: .leading, spacing: 7) {
                Label("仅准备当前应用", systemImage: "lock")
                Text("完整协议可公开到 GitHub Pages。素材和商店资料留在本机，不会上传或送审。")
            }.font(.callout).foregroundStyle(.secondary).padding(12)
        }.padding(.horizontal, 10).padding(.vertical, 22)
    }

    private func status(_ page: ShippingStep) -> String {
        if let stage = page.stage, let flow = progress {
            if flow.active == stage { return "处理中…" }
            if let result = flow.results[stage.rawValue] {
                if stage == .media, flow.done, let package {
                    return package.mediaSummary
                }
                return result.issues.isEmpty ? result.detail : "\(result.issues.count) 项待核对"
            }
            if flow.stopped { return "已停止" }
            if flow.active != nil { return "等待中" }
        }
        guard let package else { return session.busy ? "处理中" : "待生成" }
        switch page {
        case .pages:
            if package.pages.verified { return "6 个网址已验证" }
            return package.pages.issues.isEmpty ? "待发布或验证" : "\(package.pages.issues.count) 项待补"
        case .media:
            return package.mediaSummary
        case .listing: return "\(session.draft.listing.products.count) 个商品 · \(package.listingIssues.count) 项待核对"
        case .upload: return "本机资料 · 未上传"
        }
    }

    @ViewBuilder private var checks: some View {
        Text("下方三项为本次上架资料。发行包校验和上传工具可稍后处理。")
            .foregroundStyle(.secondary)
        checkRow(.pages, progress?.results["pages"]?.issues ?? package?.pages.issues ?? [], ready: package?.pages.verified == true)
        checkRow(.media, package?.mediaIssues ?? [], ready: package?.mediaIssues.isEmpty == true)
        checkRow(.listing, package?.listingIssues ?? [], ready: package?.listingIssues.isEmpty == true)
        Divider()
        HStack {
            Label("发行构建", systemImage: "shippingbox").font(.headline)
            Spacer()
            if let file = current.ipa {
                Button(file.lastPathComponent) { NSWorkspace.shared.activateFileViewerSelecting([file]) }.buttonStyle(.link)
            }
            Button("选择 IPA…") {
                let picker = NSOpenPanel()
                picker.allowedContentTypes = [UTType(filenameExtension: "ipa") ?? .data]
                if picker.runModal() == .OK, let url = picker.url { session.selectBinary(url) }
            }
        }
        Text(current.binaryDigest == nil ? "待校验 Bundle ID、版本、构建号和分发签名。" : "发行 IPA 已通过本机预检。Apple 后台的构建状态仍需核对。")
            .foregroundStyle(.secondary).font(.callout)
        Toggle("测试已通过，已核对内购交易、价格、地区、隐私和内容权利", isOn: Binding(
            get: { current.qaConfirmed },
            set: { value in session.record?.qaConfirmed = value; session.save() }
        )).disabled(package == nil || current.binaryDigest == nil)
        Divider()
        ShippingHandoff(session: session)
    }

    private func checkRow(_ tab: ShippingStep, _ issues: [String], ready: Bool) -> some View {
        Button { step = tab } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: ready ? "checkmark.circle.fill" : "circle.dashed")
                    .font(.title3).foregroundStyle(ready ? Color.green : .orange)
                VStack(alignment: .leading, spacing: 5) {
                    Text(tab.rawValue).font(.headline)
                    Text(status(tab)).foregroundStyle(.secondary)
                    ForEach(issues.indices, id: \.self) { index in
                        Text(issues[index]).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }.padding(13).background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

/// Until the selected tool has a documented upload contract, open it without passing files.
/// Never infer an upload or review status from a successful launch.
private struct ShippingHandoff: View {
    let session: ShippingSession
    @AppStorage("shipping.skyDriveApplication") private var appPath = ""
    @State private var error = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("SkyDrive").font(.headline)
                Text("未上传").foregroundStyle(.secondary)
                Spacer()
                Button("复核上架包") { session.check() }
                    .disabled(session.record?.binaryDigest == nil || session.record?.package?.pages.verified != true)
                Button("选择工具…") {
                    let panel = NSOpenPanel()
                    panel.directoryURL = URL(fileURLWithPath: "/Applications")
                    panel.allowedContentTypes = [.applicationBundle]
                    if panel.runModal() == .OK, let url = panel.url { appPath = url.path; error = "" }
                }
                if !appPath.isEmpty {
                    Button("打开 SkyDrive") {
                        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: appPath), configuration: .init()) { _, failure in
                            if let failure { error = failure.localizedDescription }
                        }
                    }.help(appPath)
                }
            }
            Text(error.nonEmpty ?? "上传接口待接入。选择工具只会保存本机路径，打开时不会发送文件或提交审核。")
                .foregroundStyle(.secondary).font(.callout)
        }
    }
}
