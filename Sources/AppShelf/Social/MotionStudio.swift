import SwiftUI

struct MotionSources: View {
    @Bindable var model: SocialStudio
    let product: Product

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                PromoHeading(title: "项目分析", icon: "viewfinder")
                Spacer()
                Button("重新分析", systemImage: "arrow.clockwise") { model.refreshMotion() }
                    .buttonStyle(.link).disabled(model.preparingMotion)
                    .help("重新读取当前工程源码、素材及推广资料")
            }
            if let space = product.active {
                Label(space.title, systemImage: "folder")
                    .lineLimit(1).truncationMode(.middle).help(space.path)
                    .foregroundStyle(.secondary).font(.callout)
            } else {
                Label("未关联工程", systemImage: "folder.badge.questionmark").foregroundStyle(.secondary)
            }
            if let project = model.motionProject {
                Text(project.summary).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                HStack {
                    Label(
                        project.evidenceCount == 0 ? "概念演示" : "\(project.evidenceCount) 条交互线索",
                        systemImage: project.evidenceCount == 0 ? "film" : "hand.tap")
                    Label("\(project.assetCount) 项素材", systemImage: "photo.stack")
                }.font(.callout).foregroundStyle(.secondary)
                if !project.artwork.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(project.artwork.prefix(6), id: \.self) { url in
                            MotionArtwork(project: project, url: url).frame(maxWidth: .infinity).frame(height: 46)
                                .background(Color.shelfCanvas, in: RoundedRectangle(cornerRadius: 5))
                                .help(url.lastPathComponent).accessibilityLabel(url.lastPathComponent)
                        }
                    }.id(model.motionRevision)
                }
                if !project.details.isEmpty {
                    DisclosureGroup("查看分析依据") {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(project.details.indices, id: \.self) { i in
                                Text(project.details[i]).font(.callout).lineSpacing(2)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }.textSelection(.enabled).padding(.vertical, 6)
                    }
                }
            } else if model.preparingMotion {
                Text("正在识别主要操作和素材…").foregroundStyle(.secondary)
            }
            Divider()
            Toggle("按画面风格配乐", isOn: $model.media.music)
            Text("在本机重现交互。导出时重新读取工程，并打开四片同屏放映页。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct MotionStoryboard: View {
    let model: SocialStudio
    @State private var selection = 0
    @State private var chapter = 0
    @State private var showsCopy = false
    private struct Frame: Hashable {
        let platform: Int
        let chapter: Int
    }
    @State private var previews: [Frame: CGImage] = [:]
    @State private var failures: [Frame: String] = [:]

    var body: some View {
        Group {
            if let project = model.motionProject {
                GeometryReader { proxy in
                    let width = min((proxy.size.width - 92) / 4, max(140, (proxy.size.height - 263) * 9 / 16))
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            HStack {
                                Text("分镜预览").font(.title2.bold())
                                Spacer()
                                Text("每条 18 秒   ·   1080 × 1920   ·   48 fps")
                                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            HStack(alignment: .top, spacing: 14) {
                                ForEach(project.cuts.indices, id: \.self) { i in
                                    let name = project.cuts[i].name
                                    let language = SocialPlatform.allCases.first { $0.title == name }?.language ?? ""
                                    Button {
                                        if selection != i { chapter = 0 }
                                        selection = i
                                    } label: {
                                        VStack(spacing: 10) {
                                            preview(Frame(platform: i, chapter: selection == i ? chapter : 0))
                                                .frame(width: width, height: width * 16 / 9)
                                                .clipShape(.rect(cornerRadius: 7))
                                                .overlay {
                                                    if i == selection {
                                                        RoundedRectangle(cornerRadius: 10)
                                                            .stroke(Color.accentColor, lineWidth: 2.5).padding(-4)
                                                    }
                                                }
                                                .shadow(color: .black.opacity(0.10), radius: 4, y: 3)
                                            HStack(spacing: 6) {
                                                Text(name).font(.headline)
                                                Text(language).foregroundStyle(.secondary).font(.caption)
                                            }
                                            .foregroundStyle(i == selection ? Color.accentColor : .primary)
                                        }.contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("\(name) · \(language) · 查看运镜")
                                    .accessibilityAddTraits(i == selection ? .isSelected : [])
                                }
                            }.frame(maxWidth: .infinity).padding(.top, 3)
                            if project.cuts.indices.contains(selection) {
                                timeline(project.cuts[selection])
                            }
                        }.padding(22)
                    }
                }
                .task(id: Frame(platform: selection, chapter: chapter)) {
                    // Render one full-resolution texture set at a time. The user can select a
                    // different shot while the next platform is still waiting for its preview.
                    let frames =
                        [Frame(platform: selection, chapter: chapter)]
                        + project.cuts.indices.map { Frame(platform: $0, chapter: 0) }
                    for frame in frames where previews[frame] == nil && failures[frame] == nil {
                        if Task.isCancelled { return }
                        do {
                            let image = try await project.still(at: frame.platform, width: 576, chapter: frame.chapter)
                            try Task.checkCancellation()
                            previews[frame] = image
                        } catch {
                            if !Task.isCancelled { failures[frame] = error.localizedDescription }
                        }
                    }
                }
            } else if model.busy || model.preparingMotion {
                VStack(spacing: 14) {
                    ProgressView()
                    Text(model.busy ? model.stage : "正在为四个平台编排镜头").foregroundStyle(.secondary)
                }
            } else {
                ContentUnavailableView {
                    Label("分镜待更新", systemImage: "film")
                } description: {
                    Text(model.motionIssue.isEmpty ? "可重新分析工程与推广资料。" : model.motionIssue)
                        .textSelection(.enabled)
                } actions: {
                    if model.ready { Button("重新分析") { model.refreshMotion() } }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.shelfCanvas)
    }

    private func preview(_ frame: Frame) -> some View {
        ZStack {
            Color.shelfCard
            if let image = previews[frame] {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
            } else if let failure = failures[frame] {
                Label("画面不可用", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary).font(.callout).help(failure)
            } else {
                ProgressView().controlSize(.small)
            }
        }
    }

    private func timeline(_ cut: MotionCut) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(cut.name).font(.headline).foregroundStyle(Color.accentColor)
                Text(cut.title).font(.headline).lineLimit(1).truncationMode(.tail).help(cut.title)
                Spacer()
                Button("发布文案", systemImage: "text.quote") { showsCopy = true }
                    .buttonStyle(.link).fixedSize()
                    .popover(isPresented: $showsCopy) {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text(cut.name + " · 发布文案").font(.headline)
                                Spacer()
                                Button("复制", systemImage: "doc.on.doc") {
                                    do {
                                        try ToolLauncher.copy(cut.text)
                                        model.message = "已复制\(cut.name)文案"
                                        showsCopy = false
                                    } catch {
                                        model.errorMessage = error.localizedDescription
                                    }
                                }
                            }
                            Text(cut.text).lineSpacing(3).textSelection(.enabled)
                            if let example = cut.reference {
                                Divider()
                                Text("内置范例 · 记录时有 \(example.likes.formatted()) \(example.metric)")
                                    .font(.callout.weight(.medium))
                                Text(example.pattern).font(.callout).foregroundStyle(.secondary)
                                if let source = example.sourceURL {
                                    Link(destination: source) {
                                        Label("查看来源", systemImage: "arrow.up.right.square")
                                    }
                                }
                            }
                        }.frame(width: 320, alignment: .leading).padding(16)
                    }
            }
            HStack(alignment: .top, spacing: 6) {
                ForEach(cut.chapters.indices, id: \.self) { i in
                    let shot = cut.chapters[i]
                    let stamp = String(format: "0:%05.2f", shot.time)
                    Button {
                        chapter = i
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Capsule().fill(Color.accentColor.opacity(chapter == i ? 1 : 0.18)).frame(height: 4)
                            Text(stamp).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            Text(shot.title).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.tail)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(shot.title + " · " + shot.camera)
                    .accessibilityLabel("\(cut.name) 第 \(i + 1) 幕 · \(shot.title)")
                    .accessibilityAddTraits(chapter == i ? .isSelected : [])
                }
            }
            if cut.chapters.indices.contains(chapter) {
                let shot = cut.chapters[chapter]
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Label(shot.camera, systemImage: "video")
                        .fixedSize(horizontal: false, vertical: true)
                    if !shot.detail.isEmpty {
                        Text(shot.detail).foregroundStyle(.secondary).lineLimit(2).help(shot.detail)
                    }
                }.textSelection(.enabled)
            }
        }.promoCard(14)
    }
}

private struct MotionArtwork: View {
    let project: MotionProject
    let url: URL
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
            } else {
                Image(systemName: "photo").foregroundStyle(.secondary)
            }
        }
        .task(id: url) {
            let result = await Task.detached { [project, url] in project.image(url, side: 160) }.value
            if !Task.isCancelled { image = result }
        }
    }
}
