import SwiftUI

struct PromoReleaseView: View {
    let studio: PromoStudio
    @Bindable var model: PromoWorkspace
    @State private var rollback: PromoRecord?
    @State private var confirm = false
    @State private var manage = false
    @State private var openReasons = false
    @State private var openHistory = true
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var draft: PromoDraft { model.book.draft }
    private var current: PromoRecord? { model.book.latest }
    private var online: Bool { model.book.online }
    private var base: PromoCatalog? { current?.catalog.applying(current?.pointer) }
    private var site: String { online ? model.book.address : "本地站点" }
    private var origins: [PromoOrigin] {
        var rows = draft.origins
        for key in (current?.catalog.views.keys.map { $0 } ?? []).sorted() where !rows.contains(where: { $0.id == key })
        {
            guard let channel = PromoChannel(rawValue: String(key.split(separator: "/").last ?? "")) else { continue }
            let name = draft.resources.first { $0.key(channel) == key }?.name ?? String(key.prefix(8))
            rows.append(PromoOrigin(id: key, name: name, category: .app, channel: channel))
        }
        return rows
    }

    var body: some View {
        let result = model.build
        let candidate = rollback.map { result.catalog.restoringOrder(of: $0.catalog) } ?? result.catalog
        let applied = candidate.applying(current?.pointer)
        let diff = applied.changes(from: base)
        let problems = issues(result, candidate)
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        header
                        if let rollback {
                            HStack {
                                Label(
                                    "回滚到 \(rollback.catalog.version) 的顺序，仅保留当前合格作品和最新限制。",
                                    systemImage: "clock.arrow.circlepath")
                                Spacer()
                                Button("取消回滚") { self.rollback = nil }
                            }.promoCard()
                        }
                        review(problems, result.warnings)
                        changes(diff)
                        reasons(result)
                        history
                    }.padding(20).frame(maxWidth: 900)
                }
                Divider()
                HStack {
                    Button("试点复盘", systemImage: "chart.bar") { studio.review = true }
                    Spacer()
                    Text("\(diff.count) 个入口受影响").foregroundStyle(.secondary).monospacedDigit().contentTransition(
                        .numericText())
                    Button(rollback == nil ? (online ? "发布至线上…" : "发布到本地…") : "确认回滚…", systemImage: "paperplane.fill") {
                        confirm = true
                    }.buttonStyle(.borderedProminent).controlSize(.large)
                        .disabled(!problems.isEmpty || !model.storageError.isEmpty)
                }.padding(15)
            }.frame(minWidth: 580, maxWidth: .infinity)
            Divider()
            PromoPreview(model: model, catalog: candidate, origins: origins, allowCurrent: rollback == nil)
        }
        .sheet(isPresented: $manage) { PromoStops(model: model) }
        .confirmationDialog(
            rollback == nil ? "发布到\(site)？" : "确认回滚\(site)？", isPresented: $confirm, titleVisibility: .visible
        ) {
            Button(rollback == nil ? "确认发布" : "按历史顺序重新发布") { model.publish(candidate, restore: rollback != nil) }
            Button("取消", role: .cancel) {}
        } message: {
            Text(
                "\(diff.count) 个入口有变化，将发布 \(candidate.items.count) 款作品的公开资料。\(online ? "发布后可被公开访问。" : "仅在本机生成站点文件。")已暂停的条目继续停用。"
            )
        }
        .onChange(of: model.revision) { rollback = nil }
        .onChange(of: model.book.endpoint) { rollback = nil }
    }

    private func issues(_ result: PromoBuild, _ candidate: PromoCatalog) -> [String] {
        var list = result.issues
        if online && (PromoNotebook.site(model.book.address) == nil || model.book.consentedSite != model.book.address) {
            list.append("请核对站点地址及托管政策")
        }
        if rollback != nil { list += candidate.validate() }
        if let current, !current.verified { list.append("上次切换尚未确认，请先重新核验站点。") }
        return list
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Label(site, systemImage: online ? "globe" : "desktopcomputer").font(.title3.bold()).lineLimit(1)
                Spacer()
                if let current {
                    PromoBadge(text: current.verified ? "已回读核验" : "等待核验", color: current.verified ? .teal : .orange)
                } else {
                    PromoBadge(text: "尚未发布", color: .secondary)
                }
            }
            if let current {
                Text(current.catalog.version + "   ·   " + current.date.formatted() + "   ·   " + current.detail)
                    .foregroundStyle(.secondary).font(.callout).textSelection(.enabled)
            } else {
                Text(online ? "首次发布前，请检查站点是否已有版本。" : "首次发布会在本机生成完整 H5、图标和版本清单。")
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button("读取并核验", systemImage: "arrow.clockwise") { model.sync() }
                if !online && !model.demo {
                    Button("打开目录", systemImage: "folder") { NSWorkspace.shared.open(model.files.local) }.disabled(
                        current == nil)
                }
                Spacer()
                Button("暂停与恢复", systemImage: "pause.circle.fill") { manage = true }
                    .foregroundStyle(.orange).disabled(current == nil)
            }
            if let pointer = current?.pointer, !pointer.blockedSources.isEmpty || !pointer.blockedItems.isEmpty {
                Text("已暂停 \(pointer.blockedSources.count) 个入口、\(pointer.blockedItems.count) 个推荐目标。发布和回滚都保留这些限制。")
                    .foregroundStyle(.orange).font(.callout)
            }
        }.promoCard()
    }

    private func review(_ issues: [String], _ warnings: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                PromoHeading(
                    title: issues.isEmpty ? "发布检查通过" : "有 \(issues.count) 项需要处理",
                    icon: issues.isEmpty ? "checkmark.seal.fill" : "exclamationmark.triangle.fill"
                )
                .foregroundStyle(issues.isEmpty ? Color.teal : .orange)
                Spacer()
                if !issues.isEmpty {
                    Button("查看资源") { studio.page = .resources }.buttonStyle(.link)
                }
            }
            ForEach(Array(issues.enumerated()), id: \.offset) { _, text in Text("• " + text).textSelection(.enabled) }
            if !warnings.isEmpty {
                DisclosureGroup("\(warnings.count) 条提示") {
                    ForEach(Array(warnings.enumerated()), id: \.offset) { _, text in
                        Text(text).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 3)
                    }
                }.foregroundStyle(.secondary)
            }
        }.promoCard()
    }

    private func changes(_ changes: [PromoChange]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            PromoHeading(title: "与已发布版本比较", icon: "arrow.left.arrow.right")
            if changes.isEmpty { Text("可见内容没有变化").foregroundStyle(.secondary) }
            ForEach(changes) { item in
                HStack(alignment: .top) {
                    Button(draft.label(item.id)) {
                        model.source = item.id
                        model.proof = false
                    }.buttonStyle(.link)
                    Spacer()
                    Text(item.summary).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                }
            }
        }.promoCard()
    }

    private func reasons(_ result: PromoBuild) -> some View {
        let key = origins.first { $0.id == model.source }?.id ?? origins.first?.id ?? ""
        let entries = result.reasons[key] ?? [:]
        return DisclosureGroup("当前来源 · 草稿未展示原因", isExpanded: $openReasons) {
            if entries.isEmpty { Text("没有可列出的排除项").foregroundStyle(.secondary) }
            ForEach(draft.resources) { r in
                let route = r.code + "/" + String(key.split(separator: "/").last ?? "")
                if let text = entries[r.code] ?? (current?.pointer.blockedItems.contains(route) == true ? "紧急暂停" : nil)
                {
                    HStack {
                        Text(r.name)
                        Spacer()
                        Text(text).foregroundStyle(.secondary)
                    }.padding(.top, 5)
                }
            }
        }.promoCard()
    }

    private var history: some View {
        let records = model.book.releases.filter { $0.endpoint == model.book.endpoint }
        return DisclosureGroup("发布记录 · \(records.count)", isExpanded: $openHistory) {
            ForEach(records) { record in
                VStack(alignment: .leading, spacing: 7) {
                    Divider()
                    HStack {
                        Text(record.action).fontWeight(.medium)
                        Text(record.catalog.version).font(.caption.monospaced()).foregroundStyle(.secondary)
                        Spacer()
                        if record.id == current?.id {
                            if record.spotCheck != nil {
                                PromoBadge(text: "已人工抽查", color: .teal)
                            } else {
                                Button("登记已人工抽查") {
                                    if let i = model.book.releases.firstIndex(where: { $0.id == record.id }) {
                                        model.book.releases[i].spotCheck = .now
                                    }
                                }.disabled(!record.verified)
                            }
                        } else if record.verified && record.catalog.version != current?.catalog.version {
                            Button("预览回滚") {
                                model.proof = false
                                rollback = record
                            }
                        }
                    }
                    Text(
                        record.date.formatted() + " · "
                            + (record.verified ? "已核验" : record.didNotActivate == true ? "未生效" : "待核验")
                    )
                    .font(.caption).foregroundStyle(.secondary)
                    if !record.differences.isEmpty {
                        DisclosureGroup("查看 \(record.differences.count) 项变化") {
                            ForEach(Array(record.differences.enumerated()), id: \.offset) { _, change in
                                Text(change).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }.padding(.top, 6)
            }
        }.promoCard()
    }
}

private struct PromoStops: View {
    let model: PromoWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var source = false
    @State private var pending: String?
    @State private var pause = false
    private var pointer: PromoPointer? { model.book.latest?.pointer }
    private var blocked: [String] { source ? pointer?.blockedSources ?? [] : pointer?.blockedItems ?? [] }
    private var keys: [String] {
        guard let catalog = model.book.latest?.catalog else { return [] }
        let base =
            source
            ? Array(catalog.views.keys)
            : catalog.items.flatMap { code, item in item.destinations.keys.map { code + "/" + $0 } }
        return Set(base + blocked).sorted { model.book.draft.label($0) < model.book.draft.label($1) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("暂停与恢复").font(.title2.bold())
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("直接更新\(model.book.online ? "线上" : "本地")限制，不必先发布草稿。暂停入口和暂停被推荐互不影响。")
                .foregroundStyle(.secondary)
            Picker("范围", selection: $source) {
                Text("被推荐的作品").tag(false)
                Text("提供入口").tag(true)
            }.pickerStyle(.segmented)
            List(keys, id: \.self) { key in
                HStack {
                    Text(model.book.draft.label(key))
                    Spacer()
                    if blocked.contains(key) { PromoBadge(text: "已暂停", color: .orange) }
                    Button(blocked.contains(key) ? "恢复…" : "暂停…") {
                        pause = !blocked.contains(key)
                        pending = key
                    }
                }.padding(.vertical, 6)
            }
        }.padding(20).frame(width: 542, height: 460)
            .confirmationDialog(
                "确认\(pause ? "暂停" : "恢复") \(model.book.draft.label(pending ?? "")) 的\(source ? "入口" : "被推荐资格")？",
                isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                titleVisibility: .visible
            ) {
                Button(pause ? "立即暂停" : "确认恢复") {
                    if let key = pending {
                        dismiss()
                        model.restrict(key, source: source, pause: pause)
                    }
                }
                Button("取消", role: .cancel) {}
            }
    }
}
