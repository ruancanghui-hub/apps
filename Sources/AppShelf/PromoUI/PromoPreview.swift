import SwiftUI
import WebKit

struct PromoPreview: View {
    @Bindable var model: PromoWorkspace
    let catalog: PromoCatalog
    let origins: [PromoOrigin]
    var allowCurrent = true
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        let latest = model.book.latest
        let current = allowCurrent && model.proof && latest != nil
        let data = current ? (latest?.catalog ?? catalog) : catalog
        let selected = origins.first(where: { $0.id == model.source }) ?? origins.first
        var pointer = latest?.pointer ?? PromoPointer(version: data.version)
        pointer.version = data.version
        return VStack(spacing: 11) {
            HStack {
                Label("手机预览", systemImage: "iphone").font(.headline)
                Spacer()
                if allowCurrent && latest != nil {
                    Picker("版本", selection: $model.proof) {
                        Text("草稿").tag(false)
                        Text(model.book.online ? "线上记录" : "已发布").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 152)
                } else {
                    PromoBadge(text: allowCurrent ? "草稿" : "回滚预览")
                }
            }
            if let selected {
                Picker("预览来源", selection: Binding(get: { selected.id }, set: { model.source = $0 })) {
                    ForEach(origins) { origin in Text(origin.label).tag(origin.id) }
                }.labelsHidden().frame(maxWidth: .infinity)
                ZStack {
                    RoundedRectangle(cornerRadius: 36, style: .continuous).fill(Color.primary.opacity(0.13))
                    PromoWebPage(
                        root: model.files.preview,
                        value: .init(
                            pointer: pointer, catalog: data, source: selected.code, channel: selected.channel.rawValue)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous)).padding(6)
                }.shadow(color: Color.indigo.opacity(0.14), radius: 16, y: 8)
                    .animation(reduce ? nil : .snappy, value: selected.id)
                Text(
                    "\(selected.channel.title) · \(data.items.values.first?.destinations.values.first?.market.uppercased() ?? model.book.draft.market.uppercased()) · 预览中不会跳转"
                )
                .font(.caption).foregroundStyle(.secondary)
            } else {
                ContentUnavailableView("暂无入口", systemImage: "iphone.gen3", description: Text("在资源库中选择一款产品，打开「提供入口」。"))
            }
        }.padding(.vertical, 18).padding(.horizontal, 20).frame(
            minWidth: 327, idealWidth: 380, maxWidth: 405, maxHeight: .infinity
        )
        .background(
            LinearGradient(
                colors: [Color.blue.opacity(0.055), Color.indigo.opacity(0.11)], startPoint: .topLeading,
                endPoint: .bottomTrailing))
    }
}

struct PromoPreviewPayload: Codable, Equatable {
    var pointer: PromoPointer
    var catalog: PromoCatalog
    var source: String
    var channel: String

    var json: String {
        let data = (try? JSONEncoder().encode(self)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}

/// Never hand WebKit a URL from the network or read access to the private notebook.
/// Keep one document alive while editing; reconcile changes even during initial navigation.
struct PromoWebPage: NSViewRepresentable {
    let root: URL
    let value: PromoPreviewPayload

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate {
        var latest: PromoPreviewPayload?
        var visible: PromoPreviewPayload?
        var ready = false
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            refresh(webView)
        }
        func refresh(_ webView: WKWebView) {
            guard ready, let latest, visible != latest else { return }
            visible = latest
            webView.evaluateJavaScript("window.appShelfRefresh(\(latest.json))")
        }
        func webView(
            _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            decisionHandler(action.request.url?.isFileURL == true ? .allow : .cancel)
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.addUserScript(
            WKUserScript(
                source: "window.__APP_SHELF_PREVIEW__=\(value.json);", injectionTime: .atDocumentStart,
                forMainFrameOnly: true))
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        context.coordinator.visible = value
        view.loadFileURL(root.appending(path: "index.html"), allowingReadAccessTo: root)
        return view
    }
    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.latest = value
        context.coordinator.refresh(view)
    }
    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        view.stopLoading()
        view.navigationDelegate = nil
        view.configuration.userContentController.removeAllUserScripts()
    }
}
