import AppKit
import SwiftUI

struct StoreAgreementForm: View {
    @Binding var input: StorePagesInput
    let bundleID: String
    let plan: StorePagesPlan?
    let publish: () -> Void
    let verify: () -> Void
    var standalone = false

    @State private var section = 1
    @State private var confirmation: StorePagesPlan?
    @State private var notice = ""

    var body: some View {
        let prepared = plan.flatMap { $0.inputDigest == input.digest ? $0 : nil }
        let reuse = prepared?.reusesExisting ?? input.usesBoundSite
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("GitHub Pages", systemImage: "globe").font(.headline)
                Spacer()
                if prepared?.verified == true {
                    Label("公开页面已验证", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else if input.unboundPrivacyURL != nil {
                    Label("原站点待核对", systemImage: "link").foregroundStyle(.secondary)
                } else if reuse {
                    Label("复用已绑定的协议页", systemImage: "link").foregroundStyle(.secondary)
                } else {
                    Text(input.isShared ? "每个应用一个目录" : "保留原协议站点").foregroundStyle(.secondary)
                }
            }
            if input.unboundPrivacyURL == nil { destination }
            if let old = input.unboundPrivacyURL {
                Text("工程中已有隐私政策，已保留原网址。请在「上线协议」补齐并核对其他页面。")
                    .foregroundStyle(.secondary)
                Text(verbatim: old).font(.callout).textSelection(.enabled)
            } else if reuse {
                Text("沿用现有的隐私政策、用户协议和技术支持网址。验证只读取网页，不修改原站点。")
                    .foregroundStyle(.secondary)
                if input.isShared && !standalone {
                    Text("如需修改已发布的协议，请在「上线协议」中点「生成双语协议…」。").foregroundStyle(.secondary)
                }
            } else if standalone && !input.isShared {
                Text("该应用沿用原站点。请在「上线协议」核对网址，在原仓库维护页面。")
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 16) {
                    field("服务主体", "开发者或公司全称", $input.developer)
                    field("公开支持邮箱", "用户可以联系到的邮箱", $input.email)
                }
                editor
                if input.reviewedBody != nil {
                    if !input.checksText.isEmpty {
                        DisclosureGroup("发布前核对 · 仅本机可见") {
                            Text(input.checksText).font(.callout).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    Toggle("已核对英中正文、数据接收方、保存与删除方式及服务条款",
                           isOn: Binding(get: { !input.needsReview }, set: { input.confirmBody($0) }))
                        .accessibilityIdentifier("agreement.review")
                }
            }
            Divider()
            if let prepared {
                actions(prepared)
                if !prepared.issues.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(prepared.issues, id: \.self) { issue in
                            Label(issue, systemImage: "exclamationmark.circle")
                        }
                    }.font(.callout).foregroundStyle(.secondary)
                } else {
                    links(prepared)
                }
            } else {
                Label(
                    standalone ? "在本机生成协议页后，可预览和验证网址。" : (plan == nil ? "生成上架包后可以预览和验证协议页。" : "内容有变动，请重新生成上架包。"),
                    systemImage: "doc.text"
                )
                .font(.callout).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .confirmationDialog(
            "公开发布这款应用的双语协议？",
            isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
            titleVisibility: .visible, presenting: confirmation
        ) { approved in
            Button("已核对，公开发布", role: .destructive) {
                guard approved == plan, approved.inputDigest == input.digest, approved.issues.isEmpty,
                    !approved.reusesExisting
                else { return }
                publish()
            }
            Button("取消", role: .cancel) {}
        } message: { approved in
            Text(
                """
                将更新 \(approved.owner)/\(approved.repository) 内的 \(approved.sharedFolder.map { "docs/" + $0 } ?? "docs") 目录。任何人都能查看中英文隐私政策、用户协议、技术支持页和目录页，包括服务主体 \(input.developer.trimmed) 和邮箱 \(input.email.trimmed)。

                \(approved.site)

                只提交生成的站点文件。请确认两种语言的内容与应用实际行为一致。
                """)
        }
        .task(id: notice) {
            guard !notice.isEmpty else { return }
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { notice = "" }
        }
    }

    @ViewBuilder private var destination: some View {
        let owner = input.owner.trimmed
        let name = input.repository.trimmed
        if StorePages.validSite(owner, name), let url = URL(string: "https://github.com/\(owner)/\(name)") {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Link("\(owner)/\(name)", destination: url)
                    if input.isShared, let folder = StorePages.sharedFolder(for: bundleID) {
                        Text("/ docs / \(folder)").fontDesign(.monospaced).textSelection(.enabled)
                    }
                }
                if input.isShared, let site = StorePages.sharedSite(for: bundleID) {
                    Text(verbatim: site).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
        } else {
            Label("请先核对本应用的协议网址和来源。", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        }
    }

    private func field(_ name: String, _ hint: String, _ binding: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.callout)
            TextField(name, text: binding, prompt: Text(hint))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var document: Binding<String> {
        switch section {
        case 0: return $input.privacyZH
        case 1: return $input.privacyEN
        case 2: return $input.termsZH
        default: return $input.termsEN
        }
    }

    private var editor: some View {
        let labels = ["中文隐私政策", "英文隐私政策", "中文用户协议", "英文用户协议"]
        return VStack(alignment: .leading, spacing: 8) {
            Picker("编辑正文", selection: $section) {
                ForEach([1, 0, 3, 2], id: \.self) { i in Text(labels[i]).tag(i) }
            }.pickerStyle(.segmented).labelsHidden()
            TextEditor(text: document)
                .id(section)
                .font(.body)
                .lineSpacing(3)
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(height: 208)
                .background(.background, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))
                .accessibilityLabel(labels[section])
            Text(input.hasOldDraft
                ? "检测到旧版待确认草稿。可在「生成双语协议」中重新补全，原稿会保留备份。"
                : "请核对实际数据处理和服务条款。服务主体和支持邮箱会公开显示在协议和技术支持页。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func actions(_ prepared: StorePagesPlan) -> some View {
        HStack(spacing: 10) {
            Button("预览", systemImage: "eye") {
                if !NSWorkspace.shared.open(prepared.previewURL) { notice = "无法打开预览文件" }
            }
            if !notice.isEmpty { Text(notice).font(.callout).foregroundStyle(.secondary) }
            Spacer()
            Button("验证", systemImage: "checkmark.shield", action: verify)
                .disabled(!prepared.issues.isEmpty)
                .help("逐一检查中英文协议和支持网址。GitHub Pages 构建完成后可再次验证。")
            if !prepared.reusesExisting && prepared.isShared && input.unboundPrivacyURL == nil {
                Button("发布到 GitHub…", systemImage: "icloud.and.arrow.up") { confirmation = prepared }
                    .buttonStyle(.borderedProminent)
                    .disabled(!prepared.issues.isEmpty || prepared.verified)
            }
        }
    }

    private func links(_ prepared: StorePagesPlan) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(prepared.verified ? "上架网址" : "待验证网址").font(.subheadline.bold())
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 7) {
                ForEach(prepared.agreements) { row in
                    if let url = PublicPage.url(row.url) {
                        GridRow {
                            Text(row.language).foregroundStyle(.secondary)
                            Text(row.kind)
                            Link(destination: url) {
                                Text(verbatim: row.url).lineLimit(1).truncationMode(.middle)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }.help(row.url)
                            Button {
                                let board = NSPasteboard.general
                                board.clearContents()
                                notice =
                                    board.setString(row.url, forType: .string)
                                    ? "已复制\(row.language) \(row.kind)网址" : "写入剪贴板失败"
                            } label: {
                                Image(systemName: "doc.on.doc")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("复制\(row.language) \(row.kind)网址")
                            .help("复制网址")
                        }
                    }
                }
            }.font(.callout)
        }
    }
}
