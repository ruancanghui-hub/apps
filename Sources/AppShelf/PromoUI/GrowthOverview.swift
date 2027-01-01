import SwiftUI

struct GrowthOverview: View {
    let products: [Product]
    let studio: PromoStudio
    let open: (UUID, Int, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var tasks = false
    @State private var pending = true

    private struct Match: Identifiable {
        let product: Product
        let ticket: GrowthTicket
        var id: String { product.id.uuidString + "/" + ticket.id }
    }

    private var matches: [Match] {
        let draft = studio.main.book.draft
        return products.flatMap { product -> [Match] in
            guard let resource = draft.resources.first(where: { $0.id == product.id }) else { return [] }
            return resource.tickets.compactMap { row -> Match? in
                if tasks && (!row.isTask || (pending && !row.isActive)) { return nil }
                if !tasks && pending && row.stage != .inbox { return nil }
                if !search.trimmed.isEmpty
                    && ![product.name, row.source, row.message, row.title, row.version]
                        .contains(where: { $0.localizedCaseInsensitiveContains(search.trimmed) })
                {
                    return nil
                }
                return Match(product: product, ticket: row)
            }
        }.sorted { $0.ticket.date > $1.ticket.date }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("全架反馈与改进").font(.title2.bold())
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack {
                Picker("范围", selection: $tasks) {
                    Text("反馈").tag(false)
                    Text("改进").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 145)
                TextField("搜索应用、原文或版本", text: $search).textFieldStyle(.roundedBorder)
                Toggle(tasks ? "仅待跟进" : "仅待评估", isOn: $pending)
            }
            let rows = matches
            if rows.isEmpty {
                ContentUnavailableView("没有匹配的记录", systemImage: "tray")
            } else {
                List(rows) { match in
                    let row = match.ticket
                    HStack {
                        ShelfIcon(product: match.product, side: 32)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(match.product.name) · \(row.source) · \(row.date)").foregroundStyle(.secondary)
                            Text(tasks ? row.title : row.message).lineLimit(2)
                        }
                        Spacer()
                        Button("打开\(match.product.name)") {
                            open(match.product.id, tasks ? 3 : 2, row.id)
                            dismiss()
                        }
                    }.padding(.vertical, 5)
                }
            }
            Text("共 \(rows.count) 条 · 选择应用后在对应收件箱或改进列表中处理。").foregroundStyle(.secondary)
        }.padding(20).frame(width: 700, height: 510)
    }
}
