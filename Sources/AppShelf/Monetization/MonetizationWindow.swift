import SwiftUI

struct MonetizationWindow: View {
    let library: LibraryStore
    let model: MonetizationStore
    let productID: UUID?

    var body: some View {
        Group {
            if let product = library.products.first(where: { $0.id == productID && !$0.archived }) {
                IntegrationPanel(product: product, library: library, model: model)
                    .id(product.active?.location).id(product.bundleID).id(product.id)
                    .navigationTitle(product.name + " · 应用变现")
            } else {
                ContentUnavailableView(
                    "应用已归档或移除", systemImage: "archivebox",
                    description: Text("请从应用架打开一个在用的工程。"))
            }
        }
        .frame(minWidth: 665, minHeight: 525)
    }
}

private struct IntegrationPanel: View {
    let product: Product
    let library: LibraryStore
    let model: MonetizationStore
    @State private var project: MonetizationProject?
    @State private var problem: String?
    @State private var revision = UUID()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                ShelfIcon(product: product, side: 52)
                VStack(alignment: .leading, spacing: 4) {
                    Text(product.name).font(.title2.bold()).lineLimit(1)
                    Text(
                        [project?.framework, project?.bundleID ?? product.bundleID]
                            .compactMap { $0?.nonEmpty }.joined(separator: "  ·  ")
                    )
                    .foregroundStyle(.secondary).lineLimit(1).textSelection(.enabled)
                }
                Spacer()
                if let project {
                    Button("工程目录", systemImage: "folder") { NSWorkspace.shared.open(project.root) }
                        .help(project.root.path)
                }
                Button("重新检查", systemImage: "arrow.clockwise") { revision = UUID() }
                    .disabled(model.running(product.id))
            }.padding(.horizontal, 24).padding(.vertical, 17)
            Divider()
            if let project, let target = MonetizationTarget(product: product, project: project) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text("变现方式").font(.headline)
                            Spacer()
                            Text("Codex  ·  GPT-6.3 Astra  /  Ultra").font(.callout).foregroundStyle(.secondary)
                        }
                        if let error = model.storageError {
                            Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        }
                        if model.isBusy(target) && !model.running(product.id) {
                            Text("该目录已有接入任务，完成后可继续。").foregroundStyle(.secondary)
                        }
                        ForEach(MonetizationKind.allCases, id: \.self) { kind in
                            IntegrationRow(
                                product: product, library: library, model: model, project: project,
                                target: target, kind: kind)
                        }
                        Label {
                            Text("Codex 在工程副本中接入，测试通过后写回。默认使用测试广告或本地商品，不启用正式扣费、不提交上架。")
                                .fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "info.circle")
                        }
                        .foregroundStyle(.secondary).font(.callout)
                    }.padding(.horizontal, 24).padding(.vertical, 19)
                }.background(Color.shelfCanvas)
                    .onChange(of: model.isBusy(target)) { wasBusy, busy in
                        if wasBusy && !busy { revision = UUID() }
                    }
            } else if let problem {
                ContentUnavailableView(
                    "请检查当前工作区", systemImage: "folder.badge.questionmark",
                    description: Text(problem))
            } else {
                ProgressView("正在检查当前应用的代码和依赖…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            HStack(spacing: 8) {
                Image(systemName: "folder")
                Text(project?.root.path ?? product.active?.path ?? "未关联工作区")
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                Spacer()
            }.font(.callout).foregroundStyle(.secondary).padding(.horizontal, 24).padding(.vertical, 11)
        }
        .task(id: revision) {
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try MonetizationProject.inspect(product)
                }.value
                guard !Task.isCancelled else { return }
                problem = nil
                project = result
            } catch {
                guard !Task.isCancelled else { return }
                problem = error.localizedDescription
                project = nil
            }
        }
    }
}

private struct IntegrationRow: View {
    let product: Product
    let library: LibraryStore
    let model: MonetizationStore
    let project: MonetizationProject
    let target: MonetizationTarget
    let kind: MonetizationKind
    @State private var settings = false
    @State private var error: String?
    @State private var expanded = false

    private var unsupported: Bool { kind == .ads && !project.supportsAds }
    private var evidence: MonetizationEvidence { project.evidence(for: kind) }
    private var job: MonetizationStore.Job? { model.job(target, kind) }
    private var icon: (String, Color) {
        switch kind {
        case .ads: ("megaphone.fill", .blue)
        case .subscription: ("crown.fill", .purple)
        case .purchase: ("bag.fill", .teal)
        }
    }
    private var detail: String {
        switch kind {
        case .ads: unsupported ? "AdMob 开屏广告仅适用于 iOS 工程" : "开屏广告 · 冷启动、频控与无广告兜底"
        case .subscription: "自动续期 · 会员权益、到期与恢复购买"
        case .purchase: "非消耗型商品 · 一次购买，永久解锁"
        }
    }
    private var configuration: String {
        let value = model.config(target)
        switch kind {
        case .ads: return value.adAppID.trimmed.isEmpty ? "测试广告" : "已填广告 ID"
        case .subscription: return value.subscriptionID.trimmed.isEmpty ? "本地测试商品" : "已填订阅 ID"
        case .purchase: return value.purchaseID.trimmed.isEmpty ? "本地测试商品" : "已填内购 ID"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Image(systemName: icon.0).font(.title2).foregroundStyle(icon.1)
                    .frame(width: 40, height: 40).background(
                        icon.1.opacity(0.12), in: RoundedRectangle(cornerRadius: 11)
                    )
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Text(kind == .ads ? "Google 广告" : kind.title).font(.system(size: 15, weight: .semibold))
                        if !unsupported {
                            Text(evidence.title).font(.caption.weight(.medium))
                                .foregroundStyle(evidence.needsReview ? Color.orange : .secondary)
                        }
                    }
                    Text(detail).foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if !unsupported {
                    Button("配置", systemImage: "slider.horizontal.3") { settings = true }
                        .help("设置\(kind.title)的公开标识与权益")
                        .disabled(model.isBusy(target) || model.storageError != nil)
                        .popover(isPresented: $settings, arrowEdge: .trailing) {
                            IntegrationSettings(kind: kind, initial: model.config(target)) { value in
                                try model.configure(value, for: target)
                                error = nil
                            }
                        }
                    if job?.state == .running {
                        Button("取消接入") { model.stop(target) }.frame(minWidth: 112)
                    } else {
                        Button(evidence.needsReview ? "Codex 检查并补齐" : "Codex 一键接入") {
                            do {
                                try model.start(kind, product: product, project: project, library: library)
                                error = nil
                                expanded = true
                            } catch { self.error = error.localizedDescription }
                        }.buttonStyle(.borderedProminent)
                            .disabled(model.isBusy(target) || model.storageError != nil)
                            .accessibilityLabel("让 Codex 为\(product.name)接入\(kind.title)")
                    }
                }
            }
            if !unsupported {
                HStack(spacing: 10) {
                    Text(configuration).font(.caption).foregroundStyle(.secondary)
                    if evidence.needsReview || job != nil {
                        Button(expanded ? "收起详情" : "查看详情", systemImage: expanded ? "chevron.up" : "chevron.down") {
                            expanded.toggle()
                        }.buttonStyle(.link).font(.caption)
                    }
                    Spacer()
                    if let job {
                        if job.state == .running { ProgressView().controlSize(.small) }
                        Text(job.statusText).font(.callout.weight(.medium))
                            .foregroundStyle(
                                job.state == .applied ? Color.green : job.state == .running ? .accentColor : .orange)
                    }
                }.padding(.leading, 54)
            }
            if let error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            if expanded {
                Divider()
                if let job {
                    Text(job.date.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                    Text(job.message).textSelection(.enabled)
                    if let report = job.report {
                        if let patch = report.patchPath {
                            Button("在 Finder 查看补丁", systemImage: "doc.text.magnifyingglass") {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: patch)])
                            }
                        }
                        lines(report.testsPassed ? "写入工程的文件" : "副本中改动的文件", report.changedFiles)
                        lines("测试记录", report.tests)
                        lines("上线前待办", report.pending)
                    }
                }
                lines("工程检查", evidence.details)
            }
        }
        .font(.callout).padding(16)
        .background(Color.shelfCard, in: RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Color.primary.opacity(0.09)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(kind.title)
    }

    @ViewBuilder private func lines(_ title: String, _ values: [String]) -> some View {
        if !values.isEmpty {
            Text(title).fontWeight(.semibold)
            Text(values.joined(separator: "\n")).foregroundStyle(.secondary).textSelection(.enabled)
        }
    }
}

extension MonetizationStore.Job {
    fileprivate var statusText: String {
        switch state {
        case .running: "接入中"
        case .failed: "接入失败"
        case .interrupted: "任务中断"
        case .stopped: "已取消"
        case .applied: "已写入，待验收"
        case .unverified: "测试未通过，未写入"
        }
    }
}

private struct IntegrationSettings: View {
    let kind: MonetizationKind
    @State private var value: MonetizationConfig
    let save: (MonetizationConfig) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?

    init(kind: MonetizationKind, initial: MonetizationConfig, save: @escaping (MonetizationConfig) throws -> Void) {
        self.kind = kind
        self.save = save
        _value = State(initialValue: initial)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(kind.title + " 配置").font(.headline)
            Text("可全部留空。只填写公开标识与权益，不要输入密码或密钥。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leading, verticalSpacing: 10) {
                switch kind {
                case .ads:
                    field("应用 ID", "ca-app-pub-…~…", $value.adAppID)
                    field("开屏广告单元 ID", "ca-app-pub-…/…", $value.adUnitID)
                case .subscription:
                    field("订阅 ID", "App Store Connect 商品 ID", $value.subscriptionID)
                    field("会员权益", "例如，解锁高级统计", $value.subscriptionBenefit)
                case .purchase:
                    field("商品 ID", "App Store Connect 商品 ID", $value.purchaseID)
                    field("永久权益", "例如，永久解锁主题包", $value.purchaseBenefit)
                }
            }
            if let issue = value.validationError(for: kind) ?? error {
                Text(issue).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    do {
                        try save(value)
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }.keyboardShortcut(.defaultAction).disabled(value.validationError(for: kind) != nil)
            }
        }.padding(20).frame(width: 407)
    }

    private func field(_ label: String, _ hint: String, _ value: Binding<String>) -> some View {
        GridRow {
            Text(label)
            TextField(hint, text: value).accessibilityLabel(label)
        }
    }
}
