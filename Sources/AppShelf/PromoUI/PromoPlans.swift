import SwiftUI

struct PromoPlans: View {
    let studio: PromoStudio
    @Bindable var model: PromoWorkspace
    private var scope: String { model.scope }
    @State private var hover = ""
    @FocusState private var focus: String?
    @Environment(\.accessibilityReduceMotion) private var reduce

    private var draft: PromoDraft { model.book.draft }
    private var origins: [PromoOrigin] { draft.origins }
    private var local: PromoOrigin? { origins.first { $0.id == scope } }
    private var category: PromoCategory { local?.category ?? PromoCategory(rawValue: scope) ?? .game }
    private var plan: PromoPlan { draft.plan(for: category, source: local?.id) }
    private var motion: Animation? { reduce ? nil : .snappy(duration: 0.26) }
    private var sampleOrigins: [PromoOrigin] {
        if let local { return [local] }
        return origins.filter { $0.category == category }
    }

    var body: some View {
        let result = model.build
        HStack(spacing: 0) {
            scopes
            Divider()
            VStack(spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(local.map { "仅 " + $0.label } ?? "所有\(category.title)入口").font(.title3.bold()).lineLimit(1)
                        Text(local == nil ? "新品自动加入 · 每栏默认展示前三款" : "单独调整这里的顺序与隐藏项，其余继续继承")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let local, draft.overrides[local.id] != nil {
                        Button("恢复继承") { edit { $0 = PromoPlan() } }
                    }
                }.padding(18)
                ScrollView {
                    VStack(spacing: 14) {
                        ForEach(plan.categories, id: \.self) { kind in
                            group(kind, result: result)
                        }
                        Text("拖动作品调序，或选中作品后用 ↑ ↓ 移动。每个来源会自动排除自身和不合格的作品。")
                            .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    }.padding(.horizontal, 17).padding(.bottom, 16)
                }
                Divider()
                HStack {
                    Button("编辑资源") { studio.page = .resources }
                    Spacer()
                    Button("预览与发布", systemImage: "arrow.right.circle.fill") {
                        model.proof = false
                        studio.page = .publish
                    }.buttonStyle(.borderedProminent)
                }.padding(15)
            }.frame(minWidth: 442, maxWidth: .infinity)
            Divider()
            PromoPreview(model: model, catalog: result.catalog, origins: sampleOrigins)
        }.onAppear {
            if let first = origins.first, sampleOrigins.isEmpty {
                model.scope = first.category.rawValue
                model.source = first.id
            }
        }
    }

    private var scopes: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 5) {
                Text("默认方案").font(.headline).padding(.bottom, 6)
                ForEach(PromoCategory.allCases, id: \.self) { cat in
                    scopeButton(
                        cat.rawValue, cat.title + "入口", cat == .game ? "gamecontroller" : "square.grid.2x2",
                        "默认 · \(origins.filter { $0.category == cat }.count) 个入口")
                }
                Divider().padding(.vertical, 9)
                Text("单独设置").font(.headline).padding(.bottom, 6)
                if origins.isEmpty {
                    Text("启用来源后可分别调整").foregroundStyle(.secondary)
                }
                ForEach(origins) { origin in
                    scopeButton(
                        origin.id, origin.name, origin.channel == .ios ? "apple.logo" : "play.fill",
                        origin.channel.title + (draft.overrides[origin.id] == nil ? "" : " · 自定义"))
                }
            }.padding(13)
        }.frame(width: 206).background(.background)
    }

    private func scopeButton(_ key: String, _ text: String, _ icon: String, _ subtitle: String) -> some View {
        Button {
            withAnimation(motion) {
                model.scope = key
                model.source = sampleOrigins.first?.id ?? ""
                model.proof = false
            }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: icon).frame(width: 22).foregroundStyle(scope == key ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 4) {
                    Text(text).fontWeight(.medium).lineLimit(1)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }.padding(9).background(
                scope == key ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 9)
            )
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func group(_ kind: PromoCategory, result: PromoBuild) -> some View {
        let values = draft.resources.filter { item in
            guard item.category == kind else { return false }
            if let local { return item.code != local.code && item[local.channel].target }
            return PromoChannel.allCases.contains(where: { item[$0].target })
        }
        let ids = draft.ordered(values.map(\.code), category: kind, template: category, source: local?.id)
        let enabled = plan.isEnabled(kind)
        let isFirst = plan.categories.first == kind
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
                Label(kind.title, systemImage: kind == .game ? "gamecontroller.fill" : "square.grid.2x2.fill").font(
                    .headline
                )
                .foregroundStyle(kind == .game ? Color.indigo : Color.blue)
                PromoBadge(text: "\(values.count) 款", color: .secondary)
                Spacer()
                Button(isFirst ? "下移栏目" : "上移栏目", systemImage: isFirst ? "arrow.down" : "arrow.up") { swap() }
                    .labelStyle(.iconOnly).help("调换栏目顺序")
                Toggle(
                    "展示\(kind.title)", isOn: Binding(get: { enabled }, set: { on in edit { $0.enabled[kind] = on } })
                )
                .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }.contentShape(Rectangle()).draggable("category-" + kind.rawValue)
                .dropDestination(for: String.self) { items, _ in
                    guard let item = items.first, item == "category-" + (kind == .game ? "app" : "game") else {
                        return false
                    }
                    swap()
                    return true
                }
            if enabled {
                if values.isEmpty {
                    Text("尚无允许被推荐的\(kind.title)").font(.callout).foregroundStyle(.secondary).padding(.vertical, 7)
                }
                ForEach(ids, id: \.self) { code in
                    if let r = values.first(where: { $0.code == code }), let index = ids.firstIndex(of: code) {
                        line(r, index: index, ids: ids, result: result)
                    }
                }
            }
        }.promoCard(14)
    }

    private func line(_ r: PromoResource, index: Int, ids: [String], result: PromoBuild) -> some View {
        let code = r.code
        let hidden = plan.hidden.contains(code)
        let reason = local.flatMap { result.reasons[$0.id]?[code] }
        let icon = r.icon.isEmpty ? "" : model.files.icons.appending(path: r.icon).path
        return HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
            Text("\(index+1)").monospacedDigit().foregroundStyle(.secondary).frame(width: 18).contentTransition(
                .numericText())
            ShelfIcon(product: Product(name: r.name, iconPath: icon), side: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(r.name).fontWeight(.medium).lineLimit(1)
                if let reason { Text(reason).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 4)
            if local != nil {
                Button(hidden ? "取消隐藏" : "仅此入口隐藏", systemImage: hidden ? "eye.slash" : "eye") {
                    edit { p in if hidden { p.hidden.remove(code) } else { p.hidden.insert(code) } }
                }.help(hidden ? "取消隐藏" : "仅此入口隐藏")
            }
            Button("上移", systemImage: "chevron.up") { move(code, to: index - 1, in: ids) }.disabled(index == 0)
            Button("下移", systemImage: "chevron.down") { move(code, to: index + 1, in: ids) }.disabled(
                index + 1 == ids.count)
        }.labelStyle(.iconOnly).buttonStyle(.borderless).padding(.horizontal, 8).frame(height: 47)
            .opacity(hidden ? 0.58 : 1)
            .background(
                Color.accentColor.opacity(hover == code ? 0.17 : focus == code ? 0.11 : 0.028),
                in: RoundedRectangle(cornerRadius: 9)
            )
            .contentShape(Rectangle()).onTapGesture { focus = code }
            .focusable().focused($focus, equals: code).focusEffectDisabled()
            .onMoveCommand { direction in
                if direction == .up || direction == .down {
                    move(code, to: index + (direction == .up ? -1 : 1), in: ids)
                }
            }
            .draggable(code)
            .dropDestination(for: String.self) { items, _ in
                guard let start = items.first, ids.contains(start) else { return false }
                move(start, to: index, in: ids)
                return true
            } isTargeted: { active in
                if active { hover = code } else if hover == code { hover = "" }
            }
    }
    private func swap() {
        let next = plan.categories[1]
        edit { $0.first = next }
    }
    private func move(_ code: String, to index: Int, in ids: [String]) {
        guard ids.indices.contains(index), let start = ids.firstIndex(of: code), start != index else { return }
        edit { $0.move(code, relativeTo: ids[index], after: start < index) }
        focus = code
    }
    private func edit(_ change: (inout PromoPlan) -> Void) {
        withAnimation(motion) {
            model.proof = false
            if let local {
                change(&model.book.draft[source: local.id])
            } else {
                change(&model.book.draft[template: category])
            }
        }
    }
}
