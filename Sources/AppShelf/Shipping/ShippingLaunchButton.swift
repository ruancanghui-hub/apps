import SwiftUI

/// Opening a shipping window by itself only reads a draft. This shared button
/// starts the pipeline on an explicit user gesture, including for an open window.
struct ShippingLaunchButton: View {
    let product: Product
    var card = false
    var beforeOpen: () -> Void = {}
    @Environment(LibraryStore.self) private var library
    @Environment(PromoStudio.self) private var studio
    @Environment(ShippingDesk.self) private var desk
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let model = desk.sessions[product.id]
        let busy = model?.busy == true
        let flow = model?.record?.progress
        let title = busy ? "生成中" : "一键上架"
        let help = busy ? model?.running ?? "查看进度" : "自动准备并发布完整的双语协议、制作宣传图与视频、生成填写资料。不会上传或送审。"
        Button {
            let session = desk.session(for: product.id)
            if !session.busy { session.start(product: product, library: library, studio: studio) }
            beforeOpen()
            openWindow(id: "shipping", value: product.id)
        } label: {
            if card {
                HStack(spacing: 4) {
                    Image(systemName: busy ? "hourglass" : flow?.done == true && flow?.count == 0 ? "checkmark.circle.fill" : "shippingbox.fill")
                    Text(title).fontWeight(.semibold)
                }.font(.system(size: 12)).fixedSize().padding(.horizontal, 9).frame(height: 26)
                    .foregroundStyle(Color.accentColor)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(Rectangle())
            } else {
                Label(title, systemImage: busy ? "hourglass" : "shippingbox")
            }
        }
        .buttonStyle(.borderless)
        .disabled(!product.iosCandidate)
        .help(help)
        .accessibilityLabel(product.name + " · " + (busy ? "查看上架进度" : "一键上架"))
        .accessibilityHint(help)
        .accessibilityIdentifier("shipping.launch." + product.id.uuidString)
    }
}
