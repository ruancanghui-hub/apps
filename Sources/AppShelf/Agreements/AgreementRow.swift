import AppKit
import SwiftUI

@MainActor
struct AgreementRow: View {
    let store: LibraryStore
    let product: Product
    let slot: AgreementSlot
    let highlighted: Bool
    let edit: (Agreement) -> Void

    @State private var prompt: Decision?
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let checks = AgreementChecks.shared

    private enum Decision {
        case confirm(Agreement)
        case copy(Agreement)

        var title: String {
            switch self {
            case .confirm(let item): return "已核对\(item.kind)？"
            case .copy: return "此网址尚未核对或检查异常"
            }
        }
        var record: Agreement {
            switch self {
            case .confirm(let item), .copy(let item): return item
            }
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(slot.kind).font(.headline)
                if slot.inherited {
                    Text("通用").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let item = slot.record {
                    if item.isReady {
                        Label("已核对", systemImage: "checkmark.seal.fill")
                            .font(.caption).foregroundStyle(.green)
                            .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.9)))
                    } else if !item.applicable {
                        Text("不适用").font(.caption).foregroundStyle(.secondary)
                    } else if let reason = item.reason {
                        Text(reason).font(.caption).foregroundStyle(.orange)
                    }
                    Button {
                        edit(item)
                    } label: {
                        Image(systemName: "pencil")
                            .frame(width: 18, height: 18)
                            .accessibilityLabel("编辑\(item.kind)\(slot.inherited ? "通用资料" : "")")
                    }.buttonStyle(.borderless).help("编辑资料")
                } else {
                    Button {
                        add()
                    } label: {
                        Label("添加", systemImage: "plus")
                    }.buttonStyle(.borderless).accessibilityLabel("添加\(slot.kind)")
                }
            }
            if let item = slot.record {
                if item.applicable {
                    details(item)
                    if !item.sourceRoot.isEmpty || !item.repoWeb.isEmpty || !item.sourceNote.isEmpty {
                        source(item)
                    }
                }
                if slot.inherited {
                    Button("为 \(slot.group.version) 单独设置") { add() }
                        .buttonStyle(.borderless).font(.callout)
                }
            } else {
                Text("尚未填写\(slot.group.language)资料").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.shelfCard, in: shape)
        .overlay(
            shape.strokeBorder(
                highlighted ? Color.accentColor : Color.primary.opacity(0.09),
                lineWidth: highlighted ? 1.5 : 0.8)
        )
        .shadow(color: .black.opacity(0.025), radius: 3, y: 1)
        .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: expanded)
        .animation(reduceMotion ? nil : .smooth(duration: 0.21), value: highlighted)
        .alert(
            prompt?.title ?? "",
            isPresented: Binding(
                get: { prompt != nil },
                set: { if !$0 { prompt = nil } }), presenting: prompt
        ) { choice in
            switch choice {
            case .confirm(let record):
                Button("确认应用、语言和内容") { setConfirmation(record, to: .now) }
            case .copy(let record):
                Button("仅复制原值") { copy(record) }
            }
            Button("取消", role: .cancel) {}
        } message: { choice in
            let record = choice.record
            Text("\(product.name) · \(record.group.title) · \(record.kind)\n\n\(record.url)")
        }
    }

    @ViewBuilder
    private func details(_ item: Agreement) -> some View {
        let busy = checks.running(product: product.id, id: item.id)
        if let url = PublicPage.url(item.url) {
            HStack(alignment: .top, spacing: 4) {
                Button {
                    if !NSWorkspace.shared.open(url) { store.toast("无法打开浏览器") }
                } label: {
                    Text(item.url).font(.callout)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(.tint)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("打开\(item.kind)公开网址，\(item.url)").help(item.url)
                Button {
                    if item.isReady && !busy { copy(item) } else { prompt = .copy(item) }
                } label: {
                    Image(systemName: "doc.on.doc")
                        .frame(width: 20, height: 18).accessibilityLabel("复制\(item.kind)网址")
                }.buttonStyle(.borderless).help("复制原始网址")
            }
            if let check = item.check { checkLabel(check, for: item) }
            if let attempt = item.lastAttempt {
                Text("最近尝试 · \(stamp(attempt.date)) · \(attempt.detail)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button {
                    if busy {
                        checks.cancel(product: product.id, id: item.id)
                    } else {
                        checks.start(item, product: product.id, store: store)
                    }
                } label: {
                    if busy {
                        HStack(spacing: 6) {
                            if !reduceMotion { ProgressView().controlSize(.mini) }
                            Text("取消检查")
                        }
                    } else {
                        Label(item.check == nil ? "检查" : "重新检查", systemImage: "network")
                    }
                }.accessibilityLabel("\(busy ? "取消检查" : "检查")\(item.kind)")
                Spacer()
                if item.isReady {
                    Button("撤销核对") { setConfirmation(item, to: nil) }
                        .help("核对时间 " + (item.confirmedAt.map(stamp) ?? ""))
                } else {
                    Button("我已核对") { prompt = .confirm(item) }
                        .disabled(busy || item.check?.status == PageResult.failed)
                        .help("请先在浏览器核对产品、类型和语言。检查失败时需重新检查。")
                }
            }.controlSize(.small)
        } else {
            Button("填写公开网址") { edit(item) }.buttonStyle(.borderless).font(.callout)
        }
    }

    @ViewBuilder
    private func checkLabel(_ check: LinkCheck, for item: Agreement) -> some View {
        let code = check.code.map { " · \($0)" } ?? ""
        Text("\(check.status)\(code) · \(stamp(check.date))")
            .font(.caption).foregroundStyle(check.status == PageResult.failed ? Color.red : .secondary)
        if !check.detail.isEmpty {
            Text(check.detail).font(.caption).foregroundStyle(.secondary)
        }
        if !check.finalURL.isEmpty, check.finalURL != item.url {
            Text("最终地址　" + check.finalURL).font(.caption).foregroundStyle(.secondary)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func source(_ item: Agreement) -> some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 6) {
                if !item.sourceRoot.isEmpty {
                    Text(item.sourceRoot).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                if !item.sourceFile.isEmpty {
                    Text(item.sourceFile).font(.caption.monospaced()).textSelection(.enabled)
                }
                if !item.sourceNote.isEmpty {
                    Text(item.sourceNote).font(.caption).textSelection(.enabled)
                }
                HStack {
                    if !item.sourceRoot.isEmpty {
                        Button("目录") { reveal(item, file: false) }
                    }
                    if !item.sourceFile.isEmpty {
                        Button("源文件") { reveal(item, file: true) }
                    }
                    if let remote = PublicPage.url(item.repoWeb) {
                        Link("仓库网页", destination: remote).help(item.repoWeb)
                    }
                }.controlSize(.small)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 5)
        } label: {
            let same = product.workspaces.contains { workspace in
                let cached = store.workspaceGit(workspace.id)?.root ?? ""
                let base = workspace.root.isEmpty ? workspace.path : workspace.root
                let root = cached.isEmpty ? base : cached
                return !root.isEmpty && (item.sourceRoot == root || item.sourceRoot.hasPrefix(root + "/"))
            }
            Text(item.sourceRoot.isEmpty ? "协议来源" : same ? "与代码同仓" : "独立协议来源")
                .foregroundStyle(.secondary).font(.caption)
        }
    }

    private func reveal(_ item: Agreement, file: Bool) {
        guard item.sourceRoot.hasPrefix("/"), !PathTools.identity(item.sourceRoot).isEmpty else {
            store.toast("协议目录不可用，请重新关联")
            return
        }
        if file {
            guard let url = item.sourceURL, FileManager.default.isReadableFile(atPath: url.path) else {
                store.toast("源文件不可用，请重新关联")
                return
            }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            let directory = URL(fileURLWithPath: item.sourceRoot, isDirectory: true)
            if !NSWorkspace.shared.open(directory) { store.toast("无法打开协议目录") }
        }
    }

    private func add() {
        edit(Agreement(kind: slot.kind, language: slot.group.language, version: slot.group.version))
    }

    private func stamp(_ date: Date) -> String {
        date.formatted(.dateTime.month().day().hour().minute())
    }

    private func copy(_ item: Agreement) {
        guard let current = store.products.first(where: { $0.id == product.id }),
            current.agreements.contains(item)
        else {
            store.toast("资料有变化，请重新查看")
            return
        }
        ShelfPanel.copy(item.url, store, message: "已复制\(item.language)\(item.kind)网址")
    }

    private func setConfirmation(_ item: Agreement, to date: Date?) {
        guard let current = store.products.first(where: { $0.id == product.id }),
            let index = current.agreements.firstIndex(of: item),
            date == nil || !checks.running(product: product.id, id: item.id)
        else {
            store.toast("资料有变化，请重新核对")
            return
        }
        if store.update(product.id, { $0.agreements[index].confirmedAt = date }) {
            store.toast(date == nil ? "已撤销核对" : "已核对\(item.language)\(item.kind)")
        }
    }
}
