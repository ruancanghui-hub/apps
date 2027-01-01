import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension Color {
    static let shelfBlue = Color(red: 0.165, green: 0.385, blue: 0.935)
    static let shelfCanvas = Color(
        nsColor: NSColor(name: nil) { a in
            a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 0.09, green: 0.10, blue: 0.12, alpha: 1)
                : NSColor(srgbRed: 0.958, green: 0.967, blue: 0.983, alpha: 1)
        })
    static let shelfCard = Color(
        nsColor: NSColor(name: nil) { a in
            a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 0.15, green: 0.162, blue: 0.187, alpha: 1)
                : NSColor.white
        })
}

enum ShelfPanel {
    @MainActor static func folders(multiple: Bool = true, title: String = "选择要扫描的目录") -> [String] {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = multiple
        panel.prompt = "选择"
        guard panel.runModal() == .OK else { return [] }
        return panel.urls.map { $0.resolvingSymlinksInPath().standardizedFileURL.path }
    }

    @MainActor static func file(_ types: [UTType]) -> String? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = types
        return panel.runModal() == .OK ? panel.url?.path : nil
    }

    @MainActor static func copy(_ text: String, _ store: LibraryStore, message: String = "已复制") {
        guard !text.isEmpty else { return }
        let board = NSPasteboard.general
        board.clearContents()
        store.toast(board.setString(text, forType: .string) ? message : "无法写入剪贴板")
    }

    @MainActor static func finder(_ workspace: Workspace, _ store: LibraryStore, product: Product) {
        let identity = PathTools.identity(workspace.path)
        guard !identity.isEmpty, workspace.identity.isEmpty || workspace.identity == identity else {
            store.toast("目录已移动或身份已改变，请编辑卡片重新定位")
            return
        }
        if NSWorkspace.shared.open(URL(fileURLWithPath: workspace.path, isDirectory: true)) {
            store.markOpened(product.id)
        } else {
            store.toast("无法打开工程目录")
        }
    }
}

@MainActor
struct ShelfIcon: View {
    private let name: String
    private let iconPath: String
    let side: CGFloat

    init(product: Product, side: CGFloat = 50) {
        name = product.name
        iconPath = product.iconPath
        self.side = side
    }

    var body: some View {
        let slot = IconCache.shared.slot(for: iconPath)
        let shape = RoundedRectangle(cornerRadius: side * 0.235, style: .continuous)
        ZStack {
            if let thumbnail = slot.image {
                Image(decorative: thumbnail, scale: 1).resizable().scaledToFit()
            } else {
                let index = name.utf8.reduce(0) { ($0 + Int($1)) % 7 }
                let tint: Color = [Color.indigo, .teal, .purple, .blue, .pink, .orange, .mint][index]
                shape.fill(tint.gradient)
                Text(name.prefix(1).uppercased()).font(
                    .system(size: side * 0.48, weight: .semibold, design: .rounded)
                ).foregroundStyle(.white)
            }
        }
        .frame(width: side, height: side).clipShape(shape)
        .overlay(shape.stroke(.primary.opacity(0.065), lineWidth: 0.8))
        .accessibilityHidden(true)
        .onChange(of: ObjectIdentifier(slot), initial: true) { IconCache.shared.request(slot) }
    }
}

struct ShelfButtonStyle: ButtonStyle {
    var prominent = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12, weight: .medium))
            .foregroundStyle(prominent ? Color.accentColor : .primary)
            .padding(.vertical, 6).padding(.horizontal, 8)
            .background(
                (prominent ? Color.accentColor : .secondary).opacity(
                    configuration.isPressed ? 0.19 : prominent ? 0.095 : 0.001), in: RoundedRectangle(cornerRadius: 7)
            )
            .scaleEffect(!reduce && configuration.isPressed ? 0.95 : 1)
            .animation(reduce ? nil : .snappy(duration: 0.18), value: configuration.isPressed)
    }
}

struct ToastOverlay: View {
    let store: LibraryStore
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        ZStack {
            if !store.notification.isEmpty {
                Text(store.notification)
                    .font(.callout.weight(.medium)).multilineTextAlignment(.center)
                    .padding(.horizontal, 18).padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
                    .id(store.messageID)
                    .transition(reduce ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }.padding(.bottom, 23).animation(reduce ? nil : .snappy, value: store.messageID)
            .animation(reduce ? nil : .easeOut(duration: 0.2), value: store.notification.isEmpty)
            .allowsHitTesting(false)
    }
}
