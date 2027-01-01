import SwiftUI

enum ResumeMenuQuery {
    static func results(_ products: [Product], text: String, git: [UUID: GitSnapshot] = [:]) -> [Product] {
        let term = text.trimmed.lowercased()
        // The window opens the active workspace. Never match notes or paths from a sibling.
        let matches = products.compactMap { app -> (app: Product, rank: Int, recent: Date)? in
            guard !app.archived, let space = app.active, !space.path.isEmpty else { return nil }
            let recent = max(app.lastOpened ?? .distantPast, space.savedAt ?? .distantPast)
            guard !term.isEmpty else { return (app, 0, recent) }
            let branch = git[space.id]?.branch ?? ""
            let fields = [
                app.name, app.aliases, app.bundleID, space.title, space.path, space.root, space.nextStep, branch,
            ].map { $0.lowercased() }
            guard fields.contains(where: { $0.contains(term) }) else { return nil }
            let rank = fields.contains(term) ? 0 : fields.contains(where: { $0.hasPrefix(term) }) ? 1 : 2
            return (app, rank, recent)
        }
        return matches.sorted { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            if lhs.recent != rhs.recent { return lhs.recent > rhs.recent }
            if lhs.app.favorite != rhs.app.favorite { return lhs.app.favorite }
            return lhs.app.name.localizedStandardCompare(rhs.app.name) == .orderedAscending
        }.map(\.app)
    }

    // A branch refresh can remove or reorder matches while the menu is open.
    // Never redirect Return to a different project when the selection vanishes.
    static func selectedIndex(in apps: [Product], selection: UUID?) -> Int? {
        guard let selection else { return apps.indices.first }
        return apps.firstIndex { $0.id == selection }
    }
}

struct ResumeMenu: View {
    let store: LibraryStore
    @Environment(\.openWindow) private var openWindow
    @State private var searchRequest = 0
    @State private var text = ""
    @State private var selection: UUID?

    var body: some View {
        let apps = ResumeMenuQuery.results(store.products, text: text, git: text.trimmed.isEmpty ? [:] : store.queryGit)
        let firstPage = apps.prefix(6).compactMap(\.active)
        let index = ResumeMenuQuery.selectedIndex(in: apps, selection: selection)
        let current = index.map { apps[$0] }
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                ShelfSearchField(
                    prompt: "搜索应用、分支、工作区或下一步", text: $text, focusRequest: searchRequest,
                    move: { offset in
                        guard !apps.isEmpty else { return }
                        let next = index.map { min(max($0 + offset, 0), apps.count - 1) } ?? 0
                        selection = apps[next].id
                    },
                    submit: { if let current { resume(current) } })
                if !text.isEmpty {
                    Button {
                        text = ""
                        searchRequest &+= 1
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("清空搜索")
                }
            }.padding(.horizontal, 16).frame(height: 46)
            Divider()
            ScrollViewReader { proxy in
                if !apps.isEmpty {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(apps) { app in
                                row(app, selected: current?.id == app.id)
                            }
                        }
                    }
                    .frame(height: CGFloat(min(6, apps.count)) * 52).padding(6)
                    .onChange(of: text) {
                        if let first = apps.first { proxy.scrollTo(first.id, anchor: .top) }
                    }
                    .onChange(of: index) {
                        if let current { proxy.scrollTo(current.id) }
                    }
                } else {
                    Text(text.trimmed.isEmpty ? "请先在应用架中关联工程目录" : "没有匹配的应用")
                        .foregroundStyle(.secondary).frame(height: 92)
                }
            }
            Divider()
            HStack {
                Button {
                    NSApp.activate()
                    openWindow(id: "library")
                } label: {
                    Label("打开应用架", systemImage: "square.grid.2x2")
                }.buttonStyle(.borderless)
                Spacer()
                if current != nil {
                    Text("↑ ↓ 选择　↩ 继续开发").foregroundStyle(.secondary).accessibilityHidden(true)
                } else if !apps.isEmpty {
                    Text("结果已更新，请重新选择").foregroundStyle(.secondary)
                }
            }.font(.caption).padding(.horizontal, 14).frame(height: 36)
        }
        .frame(width: 360)
        .onChange(of: text) { selection = apps.first?.id }
        .onChange(of: apps.first?.id) { if selection == nil { selection = apps.first?.id } }
        .onAppear {
            selection = text.isEmpty ? apps.first?.id : nil
            text = ""
            searchRequest &+= 1
            store.refreshIfNeeded(priority: current?.active?.id)
        }
        .task(id: firstPage.map(\.location)) {
            // Let the store coalesce reads with the catalog scan. Search only
            // refreshes one page at a time, even for a very large library.
            do { try await Task.sleep(for: .milliseconds(140)) } catch { return }
            for space in firstPage {
                await store.refreshSelectionIfNeeded(space)
            }
        }
    }

    private func resume(_ app: Product) {
        NSApp.activate()
        openWindow(id: "resume", value: app.id)
    }

    private func row(_ app: Product, selected: Bool) -> some View {
        let space = app.active
        let subtitle = space?.nextStep.trimmed.nonEmpty ?? space?.title ?? ""
        let git = space.flatMap { store.cardGit($0.id) }
        let branch = git?.branch.nonEmpty
        let details = [app.name, branch.map { "分支 " + $0 }, subtitle].compactMap { $0 }.joined(separator: "，")
        return Button {
            resume(app)
        } label: {
            HStack(spacing: 11) {
                ShelfIcon(product: app, side: 34)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(app.name).fontWeight(.medium)
                        if app.favorite { Image(systemName: "star.fill").font(.caption2).foregroundStyle(.orange) }
                        if let branch {
                            Spacer(minLength: 0)
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.triangle.branch")
                                Text(verbatim: branch).truncationMode(.middle)
                            }
                            .font(.system(.caption, design: .monospaced).weight(.medium))
                            .foregroundStyle(git?.isDetached == true ? Color.orange : Color.accentColor)
                            .frame(maxWidth: 142, alignment: .trailing)
                        }
                    }
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "return").foregroundStyle(Color.accentColor)
                    .opacity(selected ? 1 : 0).accessibilityHidden(true)
            }
            .padding(.horizontal, 10).frame(height: 52).contentShape(Rectangle())
            .background(Color.accentColor.opacity(selected ? 0.14 : 0), in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain)
            .help(details)
            .accessibilityLabel("继续开发" + details)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
