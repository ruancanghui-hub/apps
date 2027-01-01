import SwiftUI
import UniformTypeIdentifiers

struct CampaignInputs: View {
    @Bindable var model: SocialStudio
    let product: Product
    let platform: SocialPlatform

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                PromoHeading(title: "Codex 选材", icon: "wand.and.stars")
                Spacer()
                if let space = product.active {
                    Button("补齐素材", systemImage: "arrow.clockwise") { model.scan(space) }
                        .buttonStyle(.link).help("查找当前工程中的素材，只补充空白项")
                }
            }
            originals(english: false)
            if platform.isEnglish { originals(english: true) }
            HStack {
                let recording = model.media.recording
                Button(recording == nil ? "添加录屏…" : "更换录屏…", systemImage: "video") { selectMovie() }
                Spacer()
                if let recording {
                    Button("预览") { NSWorkspace.shared.open(model.files.recording(recording)) }.buttonStyle(.link)
                    Button {
                        model.setMovie(nil)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless).help("移除录屏").accessibilityLabel("移除录屏")
                }
            }
            Text(model.media.recording == nil ? "可用录屏展示 B 站操作步骤，未添加时使用配图。" : "B 站第 2 至 4 幕使用这段录屏，去除原声。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Toggle("按画面风格配乐", isOn: $model.media.music)
            Toggle("用 Codex 搜索高赞案例", isOn: $model.searchReferences)
            Text(model.searchReferences ? "仅用通用类别搜索 Facebook、抖音、快手和 YouTube。搜不到可核对的点赞数时沿用内置案例。" : "使用内置案例的写作结构，不联网搜索。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Toggle("让 Codex 看图选镜", isOn: $model.shareThumbnails)
            Text(model.shareThumbnails ? "写稿时会发送所选原画和截图的缩略图。请先移除含隐私的图片。" : "写稿时只发送推广资料和画面类别。开启后还会发送所选图片的缩略图。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func originals(english: Bool) -> some View {
        let ids = english ? model.media.englishArt : model.media.art
        let title = english ? "英文平台原画" : "通用原画"
        HStack {
            Text(title).fontWeight(.medium)
            Text("\(ids.count) / 6").foregroundStyle(.secondary).monospacedDigit()
            Spacer()
            Button("导入…", systemImage: "plus") {
                let panel = NSOpenPanel()
                panel.title = "选择\(title)，可用插画、产品图或宣传图"
                panel.allowedContentTypes = [.image]
                panel.allowsMultipleSelection = true
                if panel.runModal() == .OK {
                    let urls = panel.urls.sorted {
                        $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
                    }
                    model.addArt(urls, english: english)
                }
            }.disabled(ids.count >= 6).accessibilityLabel("导入\(title)")
        }
        if !ids.isEmpty {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(Array(ids.enumerated()), id: \.element) { index, id in
                    let url = model.files.source(id)
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        SocialImage(url: url, side: 220).frame(maxWidth: .infinity).frame(height: 69)
                            .background(Color.shelfCanvas, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain).accessibilityLabel("预览\(title)第 \(index + 1) 张")
                    .overlay(alignment: .topTrailing) {
                        Button {
                            model.removeArt(id)
                        } label: {
                            Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .black.opacity(0.72)).font(.system(size: 16)).padding(2)
                        }.buttonStyle(.plain).help("移除原画").accessibilityLabel("移除\(title)第 \(index + 1) 张")
                    }
                }
            }
        }
        if english {
            Text(ids.isEmpty ? "X、Facebook 和 YouTube 共用英文素材，选镜时跳过识别到非拉丁文字的图片。" : "三个英文平台仅选用英文原画和已替换的英文截图。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func selectMovie() {
        let panel = NSOpenPanel()
        panel.title = "选择哔哩哔哩演示录屏，最多 500 MB"
        panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie, UTType(filenameExtension: "m4v") ?? .movie]
        if panel.runModal() == .OK, let url = panel.url { model.setMovie(url) }
    }
}
