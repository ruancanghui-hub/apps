import AVKit
import QuickLook
import SwiftUI

struct SocialOutput: View {
    let model: SocialStudio
    let platform: SocialPlatform
    let choose: () -> Void
    @State private var slide = 0
    @State private var movie = false
    @State private var storyboard = false
    @State private var hoveredSlide: Int?
    @State private var jump: ChapterJump?
    @State private var showingReference = false
    @State private var fullSize: URL?
    @Namespace private var indicator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var missingTrack: Bool { model.draft.latest?.platforms.contains(platform) == false }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            if model.generatingCodex || model.renderingPlatform != nil {
                VStack(spacing: 14) {
                    ProgressView().controlSize(.large)
                    Text(model.renderingPlatform == nil ? "正在编排分镜" : "正在本机合成")
                        .font(.title3.weight(.semibold))
                    Text(model.stage).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    if let current = model.renderingPlatform,
                        let index = SocialPlatform.allCases.firstIndex(of: current)
                    {
                        HStack(spacing: 4) {
                            ForEach(SocialPlatform.allCases.indices, id: \.self) { i in
                                Capsule().fill(
                                    i < index
                                        ? Color.accentColor
                                        : i == index ? Color.accentColor.opacity(0.45) : Color.secondary.opacity(0.2)
                                )
                                .frame(height: 4)
                            }
                        }
                        .frame(maxWidth: 218)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: index)
                        .accessibilityHidden(true)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity).promoCard()
            } else if model.canRetryRender {
                ContentUnavailableView(
                    "文案已生成，素材尚未完成", systemImage: "doc.on.doc",
                    description: Text("可先复制右侧新稿。检查截图后点「重试本机合成」，无需再次调用 Codex。")
                ).promoCard()
            } else if !missingTrack, let pack = model.draft.latest, pack.slideCount > 0 {
                gallery(pack).id(pack.id)
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "photo.stack").font(.system(size: 40)).foregroundStyle(.secondary)
                    Text(model.busy ? "正在准备素材" : missingTrack ? "旧稿未包含 \(platform.title)" : "制作 18 秒推广短片")
                        .font(.title3.weight(.semibold))
                    Text(
                        missingTrack
                            ? "可以先导出旧稿。重新生成后，\(platform.title) 会有独立的\(platform.language)文案和素材。"
                            : "添加原画、截图或演示录屏，用 Codex 为 \(SocialPlatform.allCases.count) 个平台分别制作四幕短片。"
                    )
                    .multilineTextAlignment(.center).foregroundStyle(.secondary).lineSpacing(4)
                    if !model.busy && model.ready {
                        if model.draft.images.isEmpty && !missingTrack {
                            Button("选择截图…", action: choose)
                        } else {
                            Button("用 Codex 生成", systemImage: "sparkles") { model.generate(codex: true) }
                        }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity).promoCard()
            }
            copyPanel.frame(width: 264)
        }
        .onChange(of: model.draft.latest?.id) {
            slide = 0
            movie = false
            jump = nil
        }
        .onChange(of: platform) {
            showingReference = false
            storyboard = false
            jump = nil
            if movie { slide = 0 }
        }
        .onChange(of: movie) { jump = nil }
    }

    private var copyPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                PromoHeading(title: "发布文案 · " + platform.language, icon: "text.quote")
                Spacer()
                if model.generatingCodex || model.canRetryRender {
                    PromoBadge(text: model.pendingTexts.isEmpty ? "撰写中" : "新稿预览")
                } else if !missingTrack, let pack = model.draft.latest {
                    PromoBadge(text: pack.sourceTitle)
                }
            }
            Divider()
            TextEditor(
                text: Binding(
                    get: { model.displayedTexts[platform] ?? "" },
                    set: { model.edit($0, for: platform) }
                )
            )
            .font(.body).lineSpacing(4).scrollContentBackground(.hidden)
            .disabled(
                missingTrack || model.busy || model.draft.latest == nil || model.canRetryRender || model.needsReload
            )
            .accessibilityLabel(platform.title + "发布文案")
            .id(
                platform.rawValue
                    + (model.generatingCodex || model.canRetryRender
                        ? "preview" : model.draft.latest?.id.uuidString ?? ""))
            if let reference = model.reference(for: platform) {
                Button {
                    showingReference = true
                } label: {
                    HStack {
                        Image(systemName: "text.book.closed")
                        Text(reference.live ? "本次检索" : "内置范例")
                        Spacer()
                        Text("\(reference.likes.formatted()) 赞").monospacedDigit()
                        Image(systemName: "chevron.right").font(.caption2)
                    }
                    .font(.callout)
                    .padding(9)
                    .background(Color.shelfCanvas, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("查看文案参考结构和来源")
                .popover(isPresented: $showingReference) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("\(platform.title) · 文案参考").font(.headline)
                        Text(reference.pattern).lineSpacing(4).textSelection(.enabled)
                        Text(
                            "\(reference.live ? "本次检索" : "内置范例") · 记录时为 \(reference.likes.formatted()) \(reference.metric)，以原帖为准。"
                        )
                        .font(.caption).foregroundStyle(.secondary)
                        if let url = reference.sourceURL {
                            Link(destination: url) {
                                Label("查看来源", systemImage: "arrow.up.right.square")
                            }
                        }
                    }
                    .frame(width: 276, alignment: .leading).padding(16)
                }
            }
            if model.generatingCodex {
                Text("生成完成后即可编辑和导出。").font(.caption).foregroundStyle(.secondary)
            } else if model.canRetryRender {
                Text("新稿暂未保存，请先复制或完成合成。").font(.caption).foregroundStyle(.orange)
            } else if model.needsReload {
                Text("请重新读取文案或生成新稿。").font(.caption).foregroundStyle(.orange)
            } else if missingTrack {
                Text("重新生成后可编辑此平台的文案。").font(.caption).foregroundStyle(.secondary)
            } else if model.retryCodex && model.draft.latest != nil {
                Text("本次生成未完成，已保留上次成品。").font(.caption).foregroundStyle(.orange)
            } else if platform.isEnglish, model.draft.latest?.plans?[platform.rawValue]?.gallery?.isEmpty == true {
                Text("未找到适合英文版的图片，已用品牌和英文排版。可补充英文原画或截图。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if platform.isEnglish, let indexes = model.draft.latest?.englishTextSlides, !indexes.isEmpty {
                let numbers = indexes.map { String($0 + 1) }.joined(separator: "、")
                Text("第 \(numbers) 张截图含非拉丁文字，英文版已改用品牌排版。可替换英文截图后重新生成。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if platform.isEnglish, let text = model.texts[platform], SocialLanguage.containsHan(text) {
                Text("当前 \(platform.title) 稿含中文，可直接修改或重新生成英文版。")
                    .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("可直接修改，自动保存到文案文件。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button {
                model.copy(platform)
            } label: {
                Label("复制文案", systemImage: "doc.on.doc").frame(maxWidth: .infinity)
            }.controlSize(.large).disabled(model.busy || model.displayedTexts[platform]?.isEmpty != false)
        }.promoCard()
    }

    private func gallery(_ pack: SocialPack) -> some View {
        let directory = model.files.directory(pack, platform)
        let video = directory.appending(path: "clip.mp4")
        let active = min(slide, pack.slideCount - 1)
        let plan = pack.plans?[platform.rawValue]
        func image(_ index: Int) -> URL {
            directory.appending(path: String(format: "slide-%02d.png", index + 1))
        }
        return VStack(spacing: 14) {
            HStack {
                Picker("素材类型", selection: $movie) {
                    Text("配图").tag(false)
                    Text("视频").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 133)
                Spacer()
                if let plan {
                    Button("分镜", systemImage: "film.stack") { storyboard = true }
                        .buttonStyle(.borderless)
                        .popover(isPresented: $storyboard) {
                            VStack(alignment: .leading, spacing: 12) {
                                Text(platform.title + " · 18 秒分镜").font(.headline)
                                ForEach(Array(plan.scenes.enumerated()), id: \.offset) { index, scene in
                                    Button {
                                        select(index, video: video)
                                        storyboard = false
                                    } label: {
                                        HStack(spacing: 12) {
                                            SocialImage(url: image(index), side: 174).frame(width: 70, height: 64)
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text("\(index + 1)   " + scene.headline).fontWeight(.semibold)
                                                Text(scene.detail).font(.callout).foregroundStyle(.secondary)
                                            }
                                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                }
                            }.frame(width: 320).padding(18)
                        }
                }
                Button("查看文件", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([movie ? video : image(active)])
                }.buttonStyle(.borderless).help("在 Finder 中显示当前素材")
            }
            ZStack {
                if movie {
                    SocialMovie(
                        url: video, autoplay: !reduceMotion, chapters: plan?.scenes.count ?? 0,
                        jump: jump, slide: $slide
                    ).id(video)
                } else {
                    Button {
                        fullSize = image(active)
                    } label: {
                        SocialImage(url: image(active), side: 2560)
                    }
                    .buttonStyle(.plain)
                    .id(image(active))
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.975)))
                    .help("快速查看原尺寸配图")
                    .accessibilityLabel("查看\(platform.title)第 \(active + 1) 张原图")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .quickLookPreview($fullSize)
            .animation(reduceMotion || movie ? nil : .easeOut(duration: 0.22), value: image(active))
            if !movie || plan != nil {
                HStack(spacing: 9) {
                    ForEach(0..<pack.slideCount, id: \.self) { index in
                        Button {
                            select(index, video: video)
                        } label: {
                            SocialImage(url: image(index), side: 164)
                                .frame(maxWidth: 65).frame(height: 52)
                                .padding(3)
                                .background(Color.shelfCanvas, in: RoundedRectangle(cornerRadius: 6))
                                .overlay {
                                    if active == index {
                                        RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 2)
                                            .matchedGeometryEffect(id: "slide", in: indicator)
                                    }
                                }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .offset(y: !reduceMotion && hoveredSlide == index ? -3 : 0)
                        .onHover { inside in hoveredSlide = inside ? index : nil }
                        .accessibilityLabel(movie ? "跳到第 \(index + 1) 幕" : "预览第 \(index + 1) 张配图")
                        .accessibilityAddTraits(active == index ? .isSelected : [])
                        .help(movie ? "从第 \(index + 1) 幕播放" : "预览第 \(index + 1) 张配图")
                    }
                }
                .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: active)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hoveredSlide)
            }
            HStack {
                Text(movie ? pack.movieInfo : "\(platform.title)  ·  PNG").fontWeight(.medium)
                Spacer()
                Text(pack.dimensions(platform, movie: movie))
                    .foregroundStyle(.secondary).monospacedDigit()
            }.font(.callout)
        }.promoCard()
    }

    private func select(_ index: Int, video: URL) {
        slide = index
        if movie { jump = ChapterJump(video: video, index: index) }
    }
}

struct SocialImage: View {
    let url: URL
    let side: Int
    @State private var bitmap: CGImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let bitmap {
                Image(decorative: bitmap, scale: 1).resizable().scaledToFit()
            } else if failed {
                Image(systemName: "exclamationmark.triangle").help("找不到图片，请重新生成")
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task(id: url) {
            bitmap = nil
            failed = false
            let image = await Task.detached { [url, side] in SocialFiles.thumbnail(url, side: side) }.value
            guard !Task.isCancelled else { return }
            bitmap = image
            failed = image == nil
        }
    }
}

private struct ChapterJump {
    let id = UUID()
    let video: URL
    let index: Int
}

private struct SocialMovie: NSViewRepresentable {
    let url: URL
    let autoplay: Bool
    let chapters: Int
    let jump: ChapterJump?
    @Binding var slide: Int

    final class Coordinator {
        var timeObserver: Any?
        var lastJump: UUID?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .floating
        view.videoGravity = .resizeAspect
        let player = AVPlayer(url: url)
        view.player = player
        if chapters > 0 {
            let interval = CMTime(value: 1, timescale: 6)
            context.coordinator.timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) {
                time in
                guard time.seconds.isFinite else { return }
                let index = min(chapters - 1, max(0, Int(time.seconds / 4.5)))
                if slide != index { slide = index }
            }
        }
        if autoplay { player.play() }
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        guard let jump, jump.video == url, jump.id != context.coordinator.lastJump else { return }
        context.coordinator.lastJump = jump.id
        // Skip the ten-frame dissolve when jumping between chapters. Replay keeps the original opening.
        let lead = jump.index == 0 ? 0.0 : 0.625
        let time = CMTime(seconds: Double(jump.index) * 4.5 + lead, preferredTimescale: 600)
        view.player?.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
        view.player?.play()
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: Coordinator) {
        if let observer = coordinator.timeObserver { view.player?.removeTimeObserver(observer) }
        view.player?.pause()
        view.player = nil
    }
}
