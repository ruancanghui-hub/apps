import SwiftUI

final class ShelfDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
}

@main @MainActor
struct AppShelfApp: App {
    @NSApplicationDelegateAdaptor(ShelfDelegate.self) private var delegate
    @State private var store: LibraryStore
    @State private var promotion: PromoStudio
    @State private var shipping: ShippingDesk
    @State private var monetization: MonetizationStore
    @AppStorage("appearance") private var appearance = 0
    @AppStorage("quickMenu") private var quickMenu = true

    init() {
        var directory: URL?
        #if DEBUG
            if let path = ProcessInfo.processInfo.environment["APPSHELF_TEST_DIRECTORY"], path.hasPrefix("/") {
                directory = URL(fileURLWithPath: path, isDirectory: true)
            }
        #endif
        _promotion = State(initialValue: PromoStudio(directory: directory))
        _shipping = State(initialValue: ShippingDesk(folder: directory))
        _monetization = State(initialValue: MonetizationStore(folder: directory))
        _store = State(initialValue: LibraryStore(folder: directory))
    }

    private var scheme: ColorScheme? {
        appearance == 1 ? .light : appearance == 2 ? .dark : nil
    }

    var body: some Scene {
        WindowGroup("应用架", id: "library") {
            LibraryView(store: store)
                .task { await promotion.main.load() }
                .environment(promotion)
                .environment(monetization)
                .environment(store)
                .environment(shipping)
                .preferredColorScheme(scheme)
                .frame(minWidth: 950, minHeight: 625)
        }
        .defaultSize(width: 1380, height: 842)
        .commands {
            SidebarCommands()
            ShelfCommands()
        }
        Window("应用运营", id: "growth") {
            GrowthCenter(store: store, studio: promotion)
                .environment(promotion)
                .environment(store)
                .environment(shipping)
                .preferredColorScheme(scheme)
                .frame(minWidth: 885, minHeight: 590)
        }
        .defaultSize(width: 1040, height: 735)
        .windowResizability(.contentMinSize)
        Window("互推中心", id: "promotion") {
            PromoCenter(library: store, studio: promotion)
                .preferredColorScheme(scheme)
                .frame(minWidth: 1000, minHeight: 660)
        }
        .defaultSize(width: 1210, height: 800)
        .windowResizability(.contentMinSize)
        .keyboardShortcut("p", modifiers: [.command, .shift])
        WindowGroup("一键上架", id: "shipping", for: UUID.self) { $id in
            ShippingWindow(library: store, studio: promotion, desk: shipping, productID: id)
                .preferredColorScheme(scheme)
        }
        .defaultSize(width: 1080, height: 770)
        .windowResizability(.contentMinSize)
        .commandsRemoved()
        WindowGroup("上架填写资料", id: "shipping-document", for: UUID.self) { $id in
            ShippingDocumentWindow(library: store, desk: shipping, productID: id)
                .preferredColorScheme(scheme)
        }
        .defaultSize(width: 1120, height: 800)
        .windowResizability(.contentMinSize)
        .commandsRemoved()
        WindowGroup("应用变现", id: "monetization", for: UUID.self) { $id in
            MonetizationWindow(library: store, model: monetization, productID: id)
                .preferredColorScheme(scheme)
        }
        .defaultSize(width: 790, height: 664)
        .windowResizability(.contentMinSize)
        .commandsRemoved()
        WindowGroup("推广工作室", id: "social", for: UUID.self) { $id in
            SocialWindow(store: store, promotion: promotion.main, productID: id)
                .preferredColorScheme(scheme)
        }
        .defaultSize(width: 1110, height: 750)
        .windowResizability(.contentMinSize)
        .commandsRemoved()
        WindowGroup("继续开发", id: "resume", for: UUID.self) { $id in
            ResumeWindow(store: store, productID: id)
                .preferredColorScheme(scheme)
        }
        .defaultSize(width: 820, height: 654)
        .windowResizability(.contentMinSize)
        .commandsRemoved()
        MenuBarExtra("应用架 · 继续开发", systemImage: "square.stack.3d.up.fill", isInserted: $quickMenu) {
            ResumeMenu(store: store).preferredColorScheme(scheme)
        }.menuBarExtraStyle(.window)
        Settings {
            SettingsView(store: store)
                .preferredColorScheme(scheme)
        }
    }
}

struct LibraryActions {
    let search: () -> Void
    let add: () -> Void
    let scan: () -> Void
    let open: () -> Void
    let resume: () -> Void
    let handoff: () -> Void
    let refresh: () -> Void
    let canOpen: Bool
}

private struct ActionsKey: FocusedValueKey {
    typealias Value = LibraryActions
}
extension FocusedValues {
    var libraryActions: LibraryActions? {
        get { self[ActionsKey.self] }
        set { self[ActionsKey.self] = newValue }
    }
}

struct ShelfCommands: Commands {
    @FocusedValue(\.libraryActions) private var actions
    var body: some Commands {
        CommandMenu("资料库") {
            Button("搜索应用") { actions?.search() }.keyboardShortcut("k")
            Button("手动添加应用…") { actions?.add() }.keyboardShortcut("n", modifiers: [.command, .shift])
            Button("扫描目录…") { actions?.scan() }.keyboardShortcut("i", modifiers: [.command, .shift])
            Divider()
            Button("继续开发…") { actions?.resume() }.keyboardShortcut(.return, modifiers: .command)
                .disabled(actions?.canOpen != true)
            Button("使用首选工具打开") { actions?.open() }.keyboardShortcut("o")
                .disabled(actions?.canOpen != true)
            Button("准备交接") { actions?.handoff() }.keyboardShortcut("h", modifiers: [.command, .shift])
                .disabled(actions?.canOpen != true)
            Button("刷新 Git 状态") { actions?.refresh() }.keyboardShortcut("r")
        }
    }
}
