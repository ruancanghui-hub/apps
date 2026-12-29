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
    @AppStorage("appearance") private var appearance = 0

    init() {
        var directory: URL?
        #if DEBUG
            if let path = ProcessInfo.processInfo.environment["APPSHELF_TEST_DIRECTORY"], path.hasPrefix("/") {
                directory = URL(fileURLWithPath: path, isDirectory: true)
            }
        #endif
        _store = State(initialValue: LibraryStore(folder: directory))
    }

    private var scheme: ColorScheme? {
        appearance == 1 ? .light : appearance == 2 ? .dark : nil
    }

    var body: some Scene {
        WindowGroup("应用架", id: "library") {
            LibraryView(store: store)
                .preferredColorScheme(scheme)
                .frame(minWidth: 950, minHeight: 625)
        }
        .defaultSize(width: 1380, height: 842)
        .commands {
            SidebarCommands()
            ShelfCommands()
        }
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
            Button("使用首选工具打开") { actions?.open() }.keyboardShortcut("o")
                .disabled(actions?.canOpen != true)
            Button("准备交接") { actions?.handoff() }.keyboardShortcut("h", modifiers: [.command, .shift])
                .disabled(actions?.canOpen != true)
            Button("刷新 Git 状态") { actions?.refresh() }.keyboardShortcut("r")
        }
    }
}
