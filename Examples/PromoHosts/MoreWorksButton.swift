import SafariServices
import SwiftUI

/// Pass the fixed iOS link copied from the Mac. Place in the host's menu,
/// outside controls that play, submit a form, or reward a user.
struct MoreWorksButton: View {
    let entry: String
    @Environment(\.openURL) private var openURL
    @State private var showing = false
    @State private var failed = false

    private var destination: URL? {
        guard let parts = URLComponents(string: entry),
            parts.scheme == "https", parts.host?.isEmpty == false,
            parts.user == nil, parts.password == nil, parts.query == nil,
            parts.path.hasSuffix("/v1/"),
            parts.percentEncodedFragment?.range(
                of: #"\As=[a-z0-9-]{1,64}&c=ios-main&p=(menu|home|profile)\z"#, options: .regularExpression
            ) != nil
        else { return nil }
        return parts.url
    }

    var body: some View {
        if let url = destination {
            Button {
                showing = true
            } label: {
                Label("更多作品", systemImage: "square.grid.2x2")
                    .frame(minHeight: 44)
            }
            .accessibilityHint("浏览开发者的其他游戏和应用")
            .sheet(isPresented: $showing) {
                WorksBrowser(url: url) { success in
                    if !success { failed = true }
                    showing = false
                }
            }
            .alert("未能加载作品页", isPresented: $failed) {
                Button("用浏览器打开") { openURL(url) }
                Button("返回", role: .cancel) {}
            }
        }
    }
}

private struct WorksBrowser: UIViewControllerRepresentable {
    let url: URL
    let finish: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let browser = SFSafariViewController(url: url)
        browser.delegate = context.coordinator
        browser.dismissButtonStyle = .close
        return browser
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}

    final class Coordinator: NSObject, SFSafariViewControllerDelegate {
        let finish: (Bool) -> Void
        init(finish: @escaping (Bool) -> Void) { self.finish = finish }
        func safariViewControllerDidFinish(_ controller: SFSafariViewController) { finish(true) }
        func safariViewController(_ controller: SFSafariViewController, didCompleteInitialLoad success: Bool) {
            if !success { finish(false) }
        }
    }
}
