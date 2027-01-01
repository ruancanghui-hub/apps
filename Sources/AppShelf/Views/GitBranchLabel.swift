import SwiftUI

struct GitBranchLabel: View {
    let git: GitSnapshot

    var body: some View {
        let title = git.isDetached ? "分离 HEAD · \(git.head.prefix(8))" : git.branch
        Label(title, systemImage: "arrow.triangle.branch")
            .font(.system(.headline, design: .monospaced))
            .foregroundStyle(git.isDetached ? Color.orange : .accentColor)
            .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
            .help(title).accessibilityLabel(git.isDetached ? title : "当前分支 " + title)
    }
}
