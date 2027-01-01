import SwiftUI

extension PromoStudio {
    func showGrowth(_ product: Product, page: Int, window: OpenWindowAction) {
        growthSelection = product.id
        growthPage = page
        main.channel = .ios
        window(id: "growth")
    }
}

extension PromoNotebook {
    fileprivate var shelfResources: [UUID: PromoResource] {
        Dictionary(draft.resources.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }
}

enum ShelfStoreFilter: String, CaseIterable {
    case all = "全部"
    case live = "在售"
    case queue = "上架队列"
    case inbox = "待评估"
    case improvements = "改进中"

    func select(_ products: [Product], in book: PromoNotebook) -> [Product] {
        guard self != .all else { return products }
        let resources = book.shelfResources
        return products.filter { product in
            guard product.iosCandidate, let entry = resources[product.id] else { return false }
            switch self {
            case .all: return true
            case .live: return entry[.ios].publicLink(for: product.bundleID) != nil
            case .queue: return entry[.ios].plan.map { $0.phase != .deferred } ?? false
            case .inbox: return entry.tickets.contains { $0.stage == .inbox }
            case .improvements: return entry.tickets.contains(where: \.isActive)
            }
        }
    }
}

struct StoreDashboard: View {
    let store: LibraryStore
    let studio: PromoStudio
    @Binding var filter: ShelfStoreFilter
    @Environment(\.openWindow) private var openWindow
    @State private var sheet: Panel?
    @State private var showAllTodos = false
    @AppStorage("storeSummaryExpanded") private var expanded = true
    private enum Panel: String, Identifiable {
        case matching, queue
        var id: String { rawValue }
    }
    private var model: PromoWorkspace { studio.main }
    private var book: PromoNotebook { model.book }

    struct Todo: Identifiable {
        let product: Product
        let page: Int
        let priority: Int
        let title: String
        let icon: String
        var id: UUID { product.id }
    }

    private func todo(_ p: Product, entry: PromoResource, live: Bool) -> Todo? {
        func row(_ page: Int, _ priority: Int, _ title: String, _ symbol: String) -> Todo {
            Todo(product: p, page: page, priority: priority, title: title, icon: symbol)
        }
        let listing = entry[.ios]
        if let risk = book.promoRisk(for: entry) { return row(1, 0, risk, "exclamationmark.triangle") }
        if listing.status == .live && (!live || listing.needsCheck) {
            return row(0, 0, "复核商店链接", "exclamationmark.triangle")
        }
        if let plan = listing.plan, plan.phase != .deferred {
            if plan.phase == .rejected { return row(0, 1, "处理被拒版本", "exclamationmark.circle") }
            if let due = plan.due, due < Calendar.current.startOfDay(for: .now).addingTimeInterval(86400) {
                return row(0, 2, plan.action, "clock")
            }
        }
        var low = 0
        var due = 0
        var pending = 0
        var active = 0
        let now = Date.now
        for ticket in entry.tickets {
            if ticket.stage == .inbox {
                pending += 1
                if ticket.isLowRating { low += 1 }
            } else if ticket.isActive {
                active += 1
                if ticket.dueForReview(at: now) { due += 1 }
            }
        }
        if low > 0 { return row(2, 3, "\(low) 条低分评论", "star.bubble") }
        if due > 0 { return row(3, 4, "复查 \(due) 项改进", "checkmark.circle") }
        if pending > 0 { return row(2, 5, "评估 \(pending) 条反馈", "bubble.left") }
        if active > 0 { return row(3, 6, "跟进 \(active) 项改进", "list.bullet") }
        if let opportunity = model.traffic.opportunity(for: entry.code, endpoint: book.endpoint) {
            return row(1, 7, opportunity, "chart.line.uptrend.xyaxis")
        }
        if listing.plan?.phase == .confirming { return row(0, 8, "确认新版本在售", "checkmark.circle") }
        return nil
    }

    func summary(_ products: [Product], showTodos: Bool) -> (live: Int, todos: [Todo]) {
        let resources = book.shelfResources
        var count = 0
        var todos: [Todo] = []
        for product in products where product.iosCandidate {
            guard let entry = resources[product.id] else { continue }
            let live = entry[.ios].publicLink(for: product.bundleID) != nil
            if live { count += 1 }
            if showTodos, let task = todo(product, entry: entry, live: live) {
                todos.append(task)
            }
        }
        return (count, todos.sorted { $0.priority < $1.priority })
    }

    var body: some View {
        let queue = book.queued(store.products)
        let (live, todos) = summary(store.products, showTodos: expanded)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button {
                    expanded.toggle()
                } label: {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.caption.bold())
                    Text("今日待办").font(.headline)
                }.buttonStyle(.plain).accessibilityLabel(expanded ? "收起今日待办" : "展开今日待办")
                Button("\(live) 款在售") { filter = filter == .live ? .all : .live }
                    .buttonStyle(.link).help("仅显示已核对的在售应用")
                Spacer(minLength: 0)
                Button("上架队列 \(queue.count)") { sheet = .queue }
                Button {
                    sheet = .matching
                } label: {
                    MatchingLabel(matcher: model.matching)
                }.buttonStyle(.borderedProminent)
            }.controlSize(.small)
            if expanded {
                if todos.isEmpty {
                    if let first = queue.first(where: {
                        ![.review, .submitted].contains(book.entry($0.id)?[.ios].plan?.phase ?? .preparing)
                    }) {
                        Button {
                            studio.showGrowth(first, page: 0, window: openWindow)
                        } label: {
                            Label(
                                "下一款 · " + first.name + "　" + (book.entry(first.id)?[.ios].plan?.action ?? ""),
                                systemImage: "arrow.right.circle.fill"
                            )
                            .lineLimit(1)
                        }.buttonStyle(.plain)
                    } else {
                        Text(queue.isEmpty ? "暂无紧急待办。可在「商店匹配」核对 iOS 应用。" : "队列中的版本均在等待审核。").foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(todos.prefix(showAllTodos ? todos.count : 2)) { task in
                        Button {
                            studio.showGrowth(task.product, page: task.page, window: openWindow)
                        } label: {
                            HStack {
                                Image(systemName: task.icon).foregroundStyle(
                                    task.priority < 4 ? Color.orange : Color.accentColor)
                                Text(task.product.name).fontWeight(.medium)
                                Text(task.title).foregroundStyle(.secondary)
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                            }.lineLimit(1).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    if todos.count > 2 {
                        Button(showAllTodos ? "收起待办" : "查看全部 \(todos.count) 款待办") {
                            showAllTodos.toggle()
                        }.buttonStyle(.link).controlSize(.small)
                    }
                }
                if !queue.isEmpty {
                    Divider()
                    ForEach(Array(queue.prefix(2).enumerated()), id: \.element.id) { index, product in
                        ReleaseQueueRow(product: product, position: index, queue: queue, studio: studio, compact: true)
                        {
                            studio.showGrowth(product, page: 0, window: openWindow)
                        }
                    }
                }
            }
            if !model.storageError.isEmpty { Text(model.storageError).foregroundStyle(.red) }
        }
        .padding(14).background(Color.shelfCard, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.separator.opacity(0.45)))
        .sheet(item: $sheet) { panel in
            switch panel {
            case .queue: ReleaseQueue(store: store, studio: studio)
            case .matching: StoreBatchView(store: store, studio: studio)
            }
        }
    }
}

private struct MatchingLabel: View {
    let matcher: StoreMatcher

    var body: some View {
        Label(matcher.running ? "\(matcher.done)/\(matcher.total)" : "商店匹配", systemImage: "storefront")
    }
}

private struct ReleaseQueueRow: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    let product: Product
    let position: Int
    let queue: [Product]
    let studio: PromoStudio
    let compact: Bool
    let open: () -> Void
    private var model: PromoWorkspace { studio.main }
    private func move(_ to: Int) {
        guard queue.indices.contains(to), !model.busy else { return }
        var ids = queue.map(\.id)
        ids.insert(ids.remove(at: position), at: to)
        model.book.releaseOrder = ids
    }

    var body: some View {
        let listing = model.book.entry(product.id)?[.ios]
        let plan = listing?.plan ?? ReleasePlan()
        HStack(spacing: 10) {
            Button(action: open) {
                HStack(spacing: 9) {
                    Text(String(format: "%02d", position + 1)).monospacedDigit().foregroundStyle(.secondary)
                    ShelfIcon(product: product, side: compact ? 23 : 32)
                    Text(product.name).fontWeight(.medium).frame(minWidth: 56, alignment: .leading)
                    if !plan.version.isEmpty { Text(plan.version).foregroundStyle(.secondary) }
                    Text(plan.phase.rawValue).font(.callout).foregroundStyle(
                        plan.phase == .rejected ? Color.orange : Color.accentColor)
                    Text(plan.action).font(.callout).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    if !compact, let due = plan.due { Text(due, style: .date).font(.caption) }
                }.lineLimit(1).contentShape(Rectangle())
            }.buttonStyle(.plain)
            ShippingLaunchButton(product: product) { if !compact { dismiss() } }
            Button {
                move(position - 1)
            } label: {
                Image(systemName: "chevron.up")
            }
            .accessibilityLabel("上移" + product.name).disabled(position == 0)
            Button {
                move(position + 1)
            } label: {
                Image(systemName: "chevron.down")
            }
            .accessibilityLabel("下移" + product.name).disabled(position + 1 == queue.count)
        }.buttonStyle(.borderless).disabled(model.busy)
    }
}

private struct ReleaseQueue: View {
    let store: LibraryStore
    let studio: PromoStudio
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        let model = studio.main
        let queue = model.book.queued(store.products)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("上架队列 · \(queue.count)").font(.title2.bold())
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Text("可拖动排序或用上下按钮调整。待核实表示所查地区未找到匹配，点开可补登记或暂缓。").foregroundStyle(.secondary)
            List {
                ForEach(Array(queue.enumerated()), id: \.element.id) { index, product in
                    ReleaseQueueRow(product: product, position: index, queue: queue, studio: studio, compact: false) {
                        dismiss()
                        studio.showGrowth(product, page: 0, window: openWindow)
                    }.padding(.vertical, 4)
                }.onMove { from, to in
                    guard !model.busy else { return }
                    var ids = queue.map(\.id)
                    ids.move(fromOffsets: from, toOffset: to)
                    model.book.releaseOrder = ids
                }
            }.overlay {
                if queue.isEmpty {
                    ContentUnavailableView(
                        "队列为空", systemImage: "checkmark.circle", description: Text("从应用卡片的上架页添加首发或更新。"))
                }
            }
        }.padding(22).frame(width: 700, height: 530)
    }
}
