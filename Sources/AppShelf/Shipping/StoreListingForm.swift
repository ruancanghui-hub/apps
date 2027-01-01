import SwiftUI
import UniformTypeIdentifiers

struct ShippingProjectBrief: View {
    @Binding var facts: String
    let issues: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("先生成美式英文，再生成简体中文对照。Codex 只接收应用名、项目依据和商品文案，保留手填内容。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            DisclosureGroup {
                ListingText("本版功能与变化", text: $facts, prompt: "补充实际功能、操作步骤和本版变化。", limit: 4000, rows: 3...9)
                    .textFieldStyle(.roundedBorder).padding(.top, 5)
            } label: {
                HStack {
                    Text("项目依据")
                    Spacer()
                    Text(facts.trimmed.isEmpty ? "生成时重新读取工程" : "\(facts.count) 字")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if !issues.isEmpty {
                DisclosureGroup("导出时有 \(issues.count) 项待核对") {
                    Text(issues.map { "• " + $0 }.joined(separator: "\n"))
                        .font(.callout).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 5)
                }
            }
            Divider()
        }
    }
}

struct StoreListingForm: View {
    @Binding var listing: StoreListing
    let plan: StorePagesPlan?
    @State private var english = true

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            version
            copy
            commerce
        }
        .textFieldStyle(.roundedBorder)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: listing.products) { listing.commerceConfirmed = false }
    }

    private var version: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("应用与版本").font(.headline)
                Text(listing.bundleID.nonEmpty ?? "请在应用信息中确认 Bundle ID")
                    .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).textSelection(.enabled)
                Spacer()
                Picker("发布类型", selection: $listing.isUpdate) {
                    Text("首次上架").tag(false)
                    Text("更新").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 155)
            }
            HStack(alignment: .top) {
                ListingText("版本号", text: $listing.version, prompt: "1.0.0").frame(maxWidth: 112)
                ListingText("构建号", text: $listing.build, prompt: "1").frame(maxWidth: 100)
                ListingText(listing.isUpdate ? "App SKU（已有记录可留空）" : "App SKU", text: $listing.sku)
            }
            HStack(alignment: .top) {
                ListingText("主要类别", text: $listing.category, prompt: "如效率、教育或游戏")
                ListingText("版权", text: $listing.copyright, prompt: "年份与权利人")
            }
            ListingText("营销网址（可选）", text: $listing.marketingURL, prompt: "https://")
            if !listing.diagnostics.isEmpty {
                DisclosureGroup("查看预填来源和核对提示") {
                    Text(listing.diagnostics.joined(separator: "\n")).font(.callout)
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled).padding(.top, 4)
                }
            }
        }
    }

    private var copy: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            HStack {
                Text("商店文案").font(.headline)
                Spacer()
                Picker("商店语言", selection: $english) {
                    Text("English (U.S.)").tag(true)
                    Text("简体中文").tag(false)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 210)
            }
            ListingCopyFields(copy: english ? $listing.en : $listing.zh, isUpdate: listing.isUpdate)
                .id(english)
            agreementLinks
        }
    }

    @ViewBuilder
    private var agreementLinks: some View {
        if let plan {
            let rows = plan.agreements.filter {
                ["英文", "英语", "english", "en", "en-us"].contains($0.language.lowercased()) == english
            }
            if !rows.isEmpty {
                DisclosureGroup(plan.verified ? "已验证的协议与支持链接" : "预计发布地址，待验证") {
                    ForEach(rows) { row in
                        LabeledContent(row.kind) {
                            Text(row.url).lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(row.url)
                        }.font(.callout)
                    }
                }
            }
        } else {
            Label("生成协议后，这里会显示对应语言的隐私政策、用户协议和技术支持网址。", systemImage: "link")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var commerce: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            HStack {
                Text("内购与会员").font(.headline)
                Text("\(listing.products.count) 项").foregroundStyle(.secondary)
                Spacer()
                Menu {
                    ForEach(StoreListing.Kind.allCases, id: \.self) { kind in
                        Button(kind.title) { listing.products.append(.init(kind: kind)) }
                    }
                } label: {
                    Label("添加商品", systemImage: "plus")
                }.fixedSize()
            }
            Text("核对正式商品 ID 和类型。每个待审商品单独附一张实际购买界面的截图。")
                .font(.callout).foregroundStyle(.secondary)
            ForEach($listing.products) { $product in
                let id = product.id
                ListingProductEditor(
                    item: $product,
                    duplicate: listing.products.contains {
                        $0.id != id && !$0.productID.isEmpty
                            && $0.productID.lowercased() == product.productID.lowercased()
                    }
                ) { listing.products.removeAll { $0.id == id } }
            }
            Toggle(
                listing.products.isEmpty ? "本版没有需要提交审核的内购或会员" : "已核对本版所有待审商品、类型和截图", isOn: $listing.commerceConfirmed)
        }
    }
}

private struct ListingCopyFields: View {
    @Binding var copy: StoreListing.Copy
    let isUpdate: Bool

    var body: some View {
        HStack(alignment: .top) {
            ListingText("应用名称", text: $copy.name, limit: 30)
            ListingText("副标题（可选）", text: $copy.subtitle, limit: 30)
        }
        ListingText("推广文本（可选）", text: $copy.promotionalText, limit: 170, rows: 2...4)
        ListingText("描述", text: $copy.description, limit: 4000, rows: 4...10)
        ListingText("关键词", text: $copy.keywords, prompt: "用英文逗号分隔", limit: 100, bytes: true, rows: 1...3)
        if isUpdate {
            ListingText("此版本的新增内容", text: $copy.whatsNew, limit: 4000, rows: 2...6)
        }
    }
}

private struct ListingProductEditor: View {
    @Binding var item: StoreListing.Item
    let duplicate: Bool
    let remove: () -> Void
    @State private var importing = false
    @State private var removing = false
    @State private var error = ""

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Picker("类型", selection: $item.kind) {
                        ForEach(StoreListing.Kind.allCases, id: \.self) { Text($0.title) }
                    }.fixedSize()
                    Spacer()
                    Button("移出清单", role: .destructive) { removing = true }
                        .confirmationDialog("将此商品从本次上架清单移除？", isPresented: $removing) {
                            Button("移出清单", role: .destructive, action: remove)
                        } message: {
                            Text("不会修改工程、截图原件或 Apple 的商品记录。")
                        }
                }
                HStack(alignment: .top) {
                    ListingText("商品 ID", text: $item.productID, limit: 100)
                        .onChange(of: item.productID) { item.screenshotPath = "" }
                    ListingText("参考名称", text: $item.referenceName, limit: 64)
                }
                if duplicate || (!item.productID.isEmpty && !item.validID) {
                    Text(duplicate ? "商品 ID 重复" : "请使用英文字母、数字、点、连字符或下划线。").foregroundStyle(.red)
                }
                HStack(alignment: .top) {
                    ListingText("中文名称", text: $item.zhName, limit: 30)
                    ListingText("英文名称", text: $item.enName, limit: 30)
                }
                HStack(alignment: .top) {
                    ListingText("中文描述", text: $item.zhDescription, limit: 45, rows: 1...3)
                    ListingText("英文描述", text: $item.enDescription, limit: 45, rows: 1...3)
                }
                ListingText("商品审核备注（可选）", text: $item.reviewNotes, limit: 4000, rows: 1...5)
                screenshot
            }.padding(6)
        }
    }

    private var screenshot: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Button(item.screenshotPath.isEmpty ? "选择审核截图…" : "更换审核截图…") { importing = true }
                    .disabled(!item.validID || duplicate)
                    .fileImporter(isPresented: $importing, allowedContentTypes: [.png, .jpeg]) { result in
                        do {
                            let url = try result.get()
                            try StoreMedia.validateReviewScreenshot(url)
                            item.screenshotPath = url.path
                            error = ""
                        } catch { self.error = error.localizedDescription }
                    }
                if !item.screenshotPath.isEmpty {
                    let file = URL(fileURLWithPath: item.screenshotPath)
                    Text(file.lastPathComponent).lineLimit(1).truncationMode(.middle).help(file.path)
                    Button("显示原图") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                        .buttonStyle(.link)
                    Button {
                        item.screenshotPath = ""
                        error = ""
                    } label: {
                        Image(systemName: "xmark.circle")
                    }
                    .buttonStyle(.borderless).accessibilityLabel("解除审核截图关联")
                } else {
                    Text(item.validID ? "PNG 或 JPEG，无透明通道" : "请先填写商品 ID")
                        .foregroundStyle(.secondary).font(.callout)
                }
            }
            if !error.isEmpty {
                Text(error).foregroundStyle(.red).font(.callout)
            }
        }
    }
}

private struct ListingText: View {
    let title: String
    @Binding var text: String
    let prompt: String?
    let limit: Int?
    let bytes: Bool
    let rows: ClosedRange<Int>

    init(
        _ title: String, text: Binding<String>, prompt: String? = nil, limit: Int? = nil, bytes: Bool = false,
        rows: ClosedRange<Int> = 1...1
    ) {
        self.title = title
        self._text = text
        self.prompt = prompt
        self.limit = limit
        self.bytes = bytes
        self.rows = rows
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.callout.weight(.medium))
                Spacer(minLength: 3)
                if let limit {
                    let count = bytes ? text.utf8.count : text.count
                    Text("\(count)/\(limit)" + (bytes ? " 字节" : ""))
                        .font(.caption.monospacedDigit()).foregroundStyle(count > limit ? Color.red : Color.secondary)
                }
            }
            TextField(
                title, text: $text, prompt: prompt.map { Text($0) },
                axis: rows.upperBound == 1 ? .horizontal : .vertical
            )
            .labelsHidden().accessibilityLabel(title).lineLimit(rows)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
