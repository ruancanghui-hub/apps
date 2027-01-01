import SwiftUI

struct ShippingCreativeForm: View {
    let session: ShippingSession
    let generate: () -> Void
    private var project: StoreCreativeProject { StoreCreativeProject(base: session.base) }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(session.record?.package?.mediaSummary ?? "可按已有截图和录屏分批生成").font(.headline)
                    Spacer()
                    Button("本机生成素材", systemImage: "photo.stack", action: generate)
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("shipping.media.generate")
                        .help("重新扫描工程，保留手选素材，另存一份本地上架包。不会发布协议或上传。")
                }
                if let package = session.record?.package, !package.mediaIssues.isEmpty {
                    DisclosureGroup("待补素材与生成提示（\(package.mediaIssues.count)）") {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(package.mediaIssues.indices, id: \.self) { index in
                                Text(package.mediaIssues[index]).fixedSize(horizontal: false, vertical: true)
                            }
                        }.font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                Text("每种语言、每台设备各需 4 张竖屏截图，或一段至少 15 秒的录屏。素材不足时先导出可用部分，工程内有图标时可生成宣传横图。")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                DisclosureGroup("高级制作 · 双语创意工程") {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Button("准备工程", systemImage: "folder.badge.plus", action: prepare)
                            Button("打开工程", systemImage: "folder") { open(production: true) }
                            Spacer()
                            Button("查看成品", systemImage: "photo.stack") { open(production: false) }
                            Button("导出图与视频", systemImage: "square.and.arrow.up", action: export)
                        }.padding(.bottom, 5)
                        Text("在 production/brief.json 调整标题、说明与视频文案。原图放在 screens，插画放在 art。")
                        Text("可将录屏直接放入 footage。使用 phone-zh、pad-zh、phone-en、pad-en 命名，支持 mov、mp4、m4v。每组只放一段。")
                        Text("再次准备会保留已有工程和手工修改。要重新读取全部文案或更改设备，请先将 production 改名备份。")
                    }.foregroundStyle(.secondary).textSelection(.enabled).padding(.top, 4)
                }
            }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Label("本地上架包", systemImage: "film.stack").font(.headline)
        }
    }

    private func prepare() {
        let project = project, snapshot = session.draft
        session.perform("正在准备双语创意工程") {
            let status = try await project.prepare(snapshot)
            NSWorkspace.shared.activateFileViewerSelecting([project.brief])
            return status.summary
        }
    }

    private func export() {
        let project = project, snapshot = session.draft
        session.perform("正在本机导出双语宣传素材，视频合成需要一些时间") {
            let result = try await project.export(snapshot)
            NSWorkspace.shared.open(result.folder)
            return result.message
        }
    }

    private func open(production: Bool) {
        let url = production ? project.production : project.exports
        if !FileManager.default.fileExists(atPath: url.path) {
            if production { prepare() }
            else { session.problem = "尚无成品，请先导出图与视频。" }
        } else {
            do {
                try project.createDirectories()
                NSWorkspace.shared.open(url)
            } catch { session.problem = error.localizedDescription }
        }
    }
}
