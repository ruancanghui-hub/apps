import AppKit
import SwiftUI

@MainActor
struct AgreementView: View {
    let store: LibraryStore
    let product: Product
    let focusID: UUID?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(ShippingDesk.self) private var desk
    @State private var selected: AgreementGroup?
    @State private var editing: Agreement?
    @State private var preview: ReleaseBundle?
    @State private var pages: AgreementPagesSession?
    private let checks = AgreementChecks.shared

    private var groups: [AgreementGroup] { AgreementGroup.choices(in: product.agreements) }
    private var group: AgreementGroup {
        if let selected, groups.contains(selected) { return selected }
        return groups.first ?? .initial
    }
    private var bundle: ReleaseBundle { ReleaseBundle(product: product, group: group) }
    private var canCheck: [Agreement] { bundle.applicable.filter { PublicPage.url($0.url) != nil } }
    private var checking: Bool { canCheck.contains { checks.running(product: product.id, id: $0.id) } }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Picker("语言及版本", selection: Binding(get: { group }, set: { selected = $0 })) {
                            ForEach(groups) { item in Text(item.title).tag(item) }
                        }.labelsHidden()
                        Button {
                            add()
                        } label: {
                            Image(systemName: "plus").accessibilityLabel("新增语言、版本或资料")
                        }.help("新增语言、版本或资料")
                    }.id("top")
                    if !product.archived {
                        if StorePages.sharedFolder(for: product.bundleID) != nil {
                            Button {
                                pages = AgreementPagesSession(
                                    store: store, product: product, version: group.version,
                                    shipping: desk.session(for: product.id))
                            } label: {
                                Label("生成双语协议…", systemImage: "doc.text")
                                    .frame(maxWidth: .infinity)
                            }
                            .controlSize(.large)
                            .accessibilityIdentifier("agreement.pages")
                            .help("准备、预览或发布隐私政策、用户协议和技术支持页。已有协议沿用原网址。")
                        } else {
                            Text("在卡片中填写有效的 Bundle ID 后，即可为应用生成双语协议。")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    HStack {
                        let count = bundle.applicable.filter(\.isReady).count
                        let total = bundle.slots.filter { $0.record?.applicable != false }.count
                        Text("已核对 \(count) / \(total)")
                            .contentTransition(.numericText()).monospacedDigit().foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            let checkingGroup = checking
                            for item in canCheck {
                                if checkingGroup {
                                    checks.cancel(product: product.id, id: item.id)
                                } else {
                                    checks.start(item, product: product.id, store: store)
                                }
                            }
                        } label: {
                            Label(
                                checking ? "取消检查" : "检查本组",
                                systemImage: checking ? "stop.circle" : "arrow.triangle.2.circlepath")
                        }.buttonStyle(.borderless).disabled(canCheck.isEmpty)
                    }
                    .font(.callout)
                    VStack(spacing: 10) {
                        ForEach(bundle.slots) { slot in
                            AgreementRow(
                                store: store, product: product, slot: slot,
                                highlighted: focusID != nil && slot.record?.id == focusID,
                                edit: { editing = $0 }
                            )
                            .id(slot.kind)
                        }
                    }
                    .id(group)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: 5)))
                    if bundle.slots.contains(where: { $0.record?.applicable != false }) {
                        Button {
                            preview = bundle
                        } label: {
                            Label("预览上线资料", systemImage: "doc.on.clipboard")
                                .frame(maxWidth: .infinity)
                        }
                        .controlSize(.large)
                        .buttonStyle(.borderedProminent)
                        .disabled(checking || bundle.text == nil)
                        if !bundle.problems.isEmpty {
                            Text(bundle.problems.joined(separator: "、"))
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Text("检查仅验证网址的响应。请在浏览器确认应用、语言和页面内容。")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
                .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: group)
                .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: bundle.problems)
            }
            .onChange(of: product.id, initial: true) {
                selected = nil
                preview = nil
                editing = nil
                applyFocus(reader)
            }
            .onChange(of: focusID) { applyFocus(reader) }
        }
        .sheet(item: $editing) { draft in
            AgreementEditor(store: store, product: product, draft: draft) { selected = $0 }
        }
        .sheet(item: $pages) { model in
            AgreementPagesSheet(model: model)
        }
        .sheet(item: $preview) { initial in
            AgreementPreview(store: store, productID: product.id, initial: initial)
        }
    }

    private func applyFocus(_ reader: ScrollViewProxy) {
        guard let record = product.agreements.first(where: { $0.id == focusID }) else {
            reader.scrollTo("top", anchor: .top)
            return
        }
        selected = record.group
        DispatchQueue.main.async {
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.22)) {
                reader.scrollTo(record.kind, anchor: .center)
            }
        }
    }

    private func add() {
        let missing = bundle.slots.first { $0.record == nil || $0.inherited }
        editing = Agreement(
            kind: missing?.kind ?? Agreement.standardKinds[0],
            language: missing == nil ? "" : group.language, version: group.version)
    }
}

@MainActor
private struct AgreementPreview: View {
    @Environment(\.dismiss) private var dismiss
    let store: LibraryStore
    let productID: UUID
    let initial: ReleaseBundle
    private var stillValid: Bool {
        guard let current = store.products.first(where: { $0.id == productID }) else { return false }
        let live = ReleaseBundle(product: current, group: initial.group)
        return live.text != nil && live.text == initial.text
            && live.applicable.allSatisfy { !AgreementChecks.shared.running(product: productID, id: $0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("复制上线资料", systemImage: "doc.on.clipboard").font(.title3.bold())
            ScrollView {
                Text(initial.text ?? "")
                    .lineSpacing(6).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 110, maxHeight: 180)
            .padding(14).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
            if !stillValid {
                Label("资料有更新，请重新预览。", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            } else if initial.slots.contains(where: { $0.inherited && $0.record?.applicable == true }) {
                Label("本版本包含标注为「通用」的网址，请核对后复制。", systemImage: "info.circle")
                    .font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("复制整组资料") {
                    guard stillValid, let text = initial.text else { return }
                    ShelfPanel.copy(text, store, message: "已复制\(initial.group.language)上线资料")
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(!stillValid)
            }
        }
        .padding(22).frame(width: 490)
    }
}
