import SwiftUI
import UniformTypeIdentifiers

struct ToolSettingsView: View {
    var body: some View {
        Section("开发工具") {
            ForEach(DevTool.allCases, id: \.self) { tool in
                ToolLocationRow(tool: tool)
            }
        }
    }
}

private struct ToolLocationRow: View {
    let tool: DevTool
    @AppStorage private var path: String
    @State private var problem: String?

    init(tool: DevTool) {
        self.tool = tool
        _path = AppStorage(wrappedValue: "", tool.locationKey)
    }

    var body: some View {
        let target = ToolInstallation.locate(tool, override: path)
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(tool.rawValue + "  " + (target?.version ?? "未找到可用入口"))
                    .fontWeight(.medium)
                let description = target?.app.path ?? (path.isEmpty ? "请指定已安装的应用" : path)
                Text(description)
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(2).truncationMode(.middle).help(description).textSelection(.enabled)
                if let problem {
                    Text(problem).font(.caption).foregroundStyle(.red)
                }
            }
            Spacer()
            if !path.isEmpty {
                Button("自动检测") {
                    path = ""
                    problem = nil
                }
                .accessibilityLabel("自动检测 \(tool.rawValue)")
            }
            Button("选择…", action: choose)
                .accessibilityLabel("选择 \(tool.rawValue) 应用")
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.title = "选择 \(tool.rawValue)"
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let target = ToolInstallation.inspect(tool, at: url) else {
            problem = "所选应用缺少 \(tool.rawValue) 的标识或入口。已保留原设置。"
            return
        }
        path = target.app.path
        problem = nil
    }
}
