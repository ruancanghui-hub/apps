import AppKit
import Observation

@MainActor @Observable final class SocialStudio {
    let files: SocialFiles
    private(set) var ready = false
    private(set) var busy = false
    private(set) var stage = ""
    private(set) var motionRevision = UUID()
    private(set) var motionProject: MotionProject? {
        didSet { motionRevision = UUID() }
    }
    private(set) var motionIssue = ""
    private(set) var motionOutput: URL?
    private(set) var preparingMotion = false
    @ObservationIgnored private var motionJob: Task<Void, Never>?
    @ObservationIgnored private var product: Product
    private(set) var texts: [SocialPlatform: String] = [:]
    private var pending: (brief: SocialBrief, posts: [SocialPlatform: SocialPost])?
    var pendingTexts: [SocialPlatform: String] { pending?.posts.mapValues(\.text) ?? [:] }
    var canRetryRender: Bool { !busy && pending != nil }
    var displayedTexts: [SocialPlatform: String] { generatingCodex || pending != nil ? pendingTexts : texts }
    func reference(for platform: SocialPlatform) -> CampaignReference? {
        if generatingCodex || pending != nil { return pending?.posts[platform]?.reference }
        return draft.latest?.references?[platform.rawValue]
    }
    private(set) var generatingCodex = false
    private(set) var renderingPlatform: SocialPlatform?
    private(set) var retryCodex = false
    private(set) var started = Date()
    private let codexExecutable: () -> URL?
    private(set) var needsReload = false
    var shareThumbnails = false
    var searchReferences = true
    var media: CampaignMedia {
        get { draft.media ?? CampaignMedia() }
        set { draft.media = newValue }
    }
    var draft: SocialDraft {
        didSet {
            // Publishing a new pack explicitly commits its manifest before exposing it in the UI.
            guard ready, oldValue.latest?.id == draft.latest?.id else { return }
            if draft.brief != oldValue.brief, pending != nil {
                discardPreview()
                message = "资料已修改，请重新生成。"
            }
            if oldValue.brief != draft.brief || oldValue.images != draft.images
                || oldValue.englishImages != draft.englishImages || oldValue.media?.art != draft.media?.art
                || oldValue.media?.englishArt != draft.media?.englishArt
            {
                refreshMotion(debounce: true)
            }
            do { try files.save(draft) } catch { errorMessage = "草稿保存失败。" + error.localizedDescription }
        }
    }
    var english: SocialEnglish {
        get { draft.brief.english ?? SocialEnglish() }
        set { draft.brief.english = newValue }
    }
    var message = ""
    var errorMessage = ""
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var icon: URL?
    @ObservationIgnored private var productIcon = ""

    init(product: Product, base: URL, codexExecutable: @escaping () -> URL? = { SocialCodex.executable }) {
        self.product = product
        files = SocialFiles(base: base, productID: product.id)
        self.codexExecutable = codexExecutable
        draft = SocialDraft(brief: SocialBrief(name: product.name, summary: "", highlights: [], audience: "", link: ""))
    }

    func start(_ product: Product, promotion: PromoWorkspace) {
        guard self.product.id == product.id, !busy else { return }
        if self.product.active?.location != product.active?.location { motionOutput = nil }
        self.product = product
        if ready {
            refreshMotion()
            return
        }
        run("正在查找推广资料") {
            defer {
                // A saved media import does not describe the current source tree.
                if self.ready && !Task.isCancelled { self.refreshMotion() }
            }
            var book = promotion.book
            if !promotion.ready, let data = try? Data(contentsOf: promotion.files.data),
                let saved = try? JSONDecoder().decode(PromoNotebook.self, from: data)
            {
                book = saved
            }
            let resource = book.draft.resources.first { $0.id == product.id && $0.authorized }
            if product.iconPath.hasPrefix("/") { self.productIcon = product.iconPath }
            if let resource, PromoFiles.validName(resource.icon) {
                self.icon = promotion.files.icons.appending(path: resource.icon)
            }
            let saved = try self.files.load()
            if let saved, saved.media?.scanned == true {
                self.draft = saved
                self.ready = true
                try self.readLatest()
                return
            }
            var next = saved ?? self.draft
            if let (brief, result) = await CampaignScan.suggestions(for: product, resource: resource) {
                try Task.checkCancellation()
                if saved == nil { next.brief = brief }
                if next.brief.english == nil { next.brief.english = brief.english }
                if product.active != nil {
                    self.stage = "正在匹配原画、截图和演示素材"
                    if next.brief.summary.trimmed.isEmpty { next.brief.summary = brief.summary }
                    if next.brief.highlights.isEmpty { next.brief.highlights = brief.highlights }
                    if self.icon == nil { self.icon = result.icon }
                    next = try await self.files.suggestedDraft(next, result: result)
                }
            } else {
                self.message = "工程读取超时，可先使用现有资料或稍后点「补齐素材」。"
            }
            try Task.checkCancellation()
            if saved != next { try self.files.save(next) }
            self.draft = next
            self.ready = true
            if saved != nil {
                try self.readLatest()
                return
            }
            // Don't block the main action by rendering a second campaign on first open.
            // With no screenshots the local text draft is immediate.
            if next.images.isEmpty { try await self.produce(codex: false) }
        }
    }

    private func readLatest() throws {
        guard let pack = draft.latest else { return }
        do {
            texts = try files.texts(pack)
            needsReload = false
        } catch {
            needsReload = true
            throw PromoFailure("上次的文案暂时无法读取。请重试，或重新生成素材。")
        }
    }

    func reload() {
        guard ready, needsReload else { return }
        run("正在重新读取文案") { try self.readLatest() }
    }

    private func run(_ label: String, work: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        started = Date()
        retryCodex = false
        stage = label
        message = ""
        errorMessage = ""
        busy = true
        job = Task {
            defer {
                job = nil
                busy = false
                stage = ""
                generatingCodex = false
                renderingPlatform = nil
            }
            do {
                try await work()
            } catch {
                if Task.isCancelled || error is CancellationError {
                    if self.generatingCodex { self.pending = nil }
                    message = "已取消，原有素材已保留。"
                } else {
                    retryCodex = generatingCodex && pending == nil
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    func cancel() {
        job?.cancel()
        motionJob?.cancel()
        preparingMotion = false
    }

    // The preview stays separate from the editable, persisted seven-channel pack. Only
    // the current request may install a preview, even if a cancelled file read returns late.
    func refreshMotion(debounce: Bool = false) {
        guard ready else { return }
        motionJob?.cancel()
        // Keep the inspector in place while someone edits the brief beneath it.
        if !debounce { motionProject = nil }
        motionIssue = ""
        preparingMotion = true
        motionJob = Task { [weak self, product, draft, files] in
            do {
                if debounce { try await Task.sleep(for: .milliseconds(400)) }
                let preview = try await Self.analyze(product, draft: draft, files: files)
                try Task.checkCancellation()
                self?.motionProject = preview
            } catch {
                guard !Task.isCancelled else { return }
                self?.motionProject = nil
                self?.motionIssue = error.localizedDescription
            }
            self?.preparingMotion = false
        }
    }

    private static func analyze(_ product: Product, draft: SocialDraft, files: SocialFiles) async throws
        -> MotionProject
    {
        var selected = product
        if let space = product.active {
            guard let index = selected.workspaces.firstIndex(where: { $0.id == space.id }),
                let identity = await CampaignScan.read({ PathTools.identity(space.path) }), !identity.isEmpty,
                space.identity.isEmpty || space.identity == identity
            else { throw PromoFailure("工程目录已移动、无法读取或已被替换，请从应用卡片重新定位。") }
            selected.workspaces[index].identity = identity
        }
        try Task.checkCancellation()
        return try await MotionProject.prepare(product: selected, draft: draft, files: files)
    }

    typealias MotionRenderer =
        @MainActor (
            MotionProject, URL, Bool, @escaping @MainActor @Sendable (String) -> Void
        ) async throws -> URL

    func exportMotion(
        _ product: Product,
        choose: @escaping @MainActor () -> URL? = {
            ShelfPanel.folders(multiple: false, title: "选择四条交互短片的导出位置").first.map {
                URL(fileURLWithPath: $0, isDirectory: true)
            }
        },
        render: @escaping MotionRenderer = { project, parent, music, progress in
            try await MotionExport.make(project: project, parent: parent, music: music, progress: progress)
        },
        open: @escaping @MainActor (URL) -> Void = { page in
            if !NSWorkspace.shared.open(page) { NSWorkspace.shared.activateFileViewerSelecting([page]) }
        }
    ) {
        guard ready, !busy else { return }
        guard self.product.id == product.id, self.product.active?.location == product.active?.location else {
            errorMessage = "当前工程已切换，请重新打开推广工作室。"
            return
        }
        guard let parent = choose() else { return }
        motionJob?.cancel()
        preparingMotion = false
        motionIssue = ""
        let snapshot = draft
        run("正在按最新工程和推广资料编排镜头") {
            let project: MotionProject
            do {
                project = try await Self.analyze(product, draft: snapshot, files: self.files)
            } catch {
                if !Task.isCancelled {
                    self.motionProject = nil
                    self.motionIssue = error.localizedDescription
                }
                throw error
            }
            try Task.checkCancellation()
            guard snapshot == self.draft else { throw PromoFailure("推广资料已修改，请重新制作短片。") }
            self.motionProject = project
            self.stage = "正在本机渲染交互短片"
            let result = try await render(project, parent, snapshot.media?.music ?? true) { self.stage = $0 }
            try Task.checkCancellation()
            self.motionOutput = result
            open(result.appending(path: "index.html"))
            self.message = "4 条短片已导出至「\(result.lastPathComponent)」"
        }
    }

    func scan(_ space: Workspace) {
        guard ready, !busy, product.active?.location == space.location else { return }
        run("正在补充缺少的推广素材") {
            var product = self.product
            product.name = self.draft.brief.name
            guard let (brief, result) = await CampaignScan.suggestions(for: product, resource: nil) else {
                throw PromoFailure("工程读取超时，请检查目录是否可以访问，或手动导入素材。")
            }
            try Task.checkCancellation()
            var draft = self.draft
            if draft.brief.summary.trimmed.isEmpty { draft.brief.summary = brief.summary }
            if draft.brief.highlights.isEmpty { draft.brief.highlights = brief.highlights }
            if draft.brief.english == nil { draft.brief.english = brief.english }
            let next = try await self.files.suggestedDraft(draft, result: result)
            try Task.checkCancellation()
            self.draft = next
            self.refreshMotion()
            if self.icon == nil { self.icon = result.icon }
            self.message = "已查找当前工程。保留已选素材，只补充空白项。"
        }
    }

    func addArt(_ urls: [URL], english: Bool) {
        guard ready, !urls.isEmpty else { return }
        run("正在导入推广原画") {
            let count = 6 - (english ? self.media.englishArt.count : self.media.art.count)
            guard count > 0 else { throw PromoFailure("最多选择六张原画。") }
            let ids = try await self.files.add(Array(urls.prefix(count)))
            try Task.checkCancellation()
            if english { self.media.englishArt += ids } else { self.media.art += ids }
        }
    }

    func removeArt(_ id: UUID) {
        var media = self.media
        media.art.removeAll { $0 == id }
        media.englishArt.removeAll { $0 == id }
        self.media = media
        if errorMessage.isEmpty { try? FileManager.default.removeItem(at: files.source(id)) }
    }

    func setMovie(_ url: URL?) {
        guard ready else { return }
        run("正在检查录屏") {
            let previous = self.media.recording
            let next = if let url { try await self.files.importRecording(url) } else { nil as UUID? }
            try Task.checkCancellation()
            self.media.recording = next
            if let previous, self.errorMessage.isEmpty {
                try? FileManager.default.removeItem(at: self.files.recording(previous))
            }
        }
    }

    func discover(_ space: Workspace) {
        guard ready, draft.images.isEmpty else { return }
        run("正在查找工程截图") {
            let urls = await CampaignScan.read { await SocialScreenshots.discover(in: space) } ?? []
            try Task.checkCancellation()
            guard !urls.isEmpty else {
                throw PromoFailure("未在当前工作区的截图目录中找到可用图片。可拖入截图，或从 iOS 模拟器拍摄。")
            }
            self.draft.images = try await self.files.add(Array(urls.prefix(4)))
            if self.draft.latest == nil && self.pending == nil { try await self.produce(codex: false) }
        }
    }

    func add(_ urls: [URL]) {
        guard ready, !urls.isEmpty else { return }
        run("正在导入截图") {
            let count = 6 - self.draft.images.count
            guard count > 0 else { throw PromoFailure("最多使用 6 张截图，请先移除一张。") }
            let ids = try await self.files.add(Array(urls.prefix(count)))
            let first = self.draft.images.isEmpty
            self.draft.images += ids
            if urls.count > count { self.message = "已按顺序导入前 \(count) 张。" }
            if first && self.draft.latest == nil && self.pending == nil { try await self.produce(codex: false) }
        }
    }

    func setEnglishImages(_ urls: [URL]) {
        guard ready, !busy else { return }
        run("正在更新 X、Facebook 和 YouTube 的英文截图") {
            guard urls.isEmpty || urls.count == self.draft.images.count else {
                throw PromoFailure("请按顺序选择 \(self.draft.images.count) 张英文截图，与通用截图一一对应。")
            }
            let old = self.draft.englishImages ?? [:]
            let ids = try await self.files.add(urls)
            self.draft.englishImages = ids.isEmpty ? nil : Dictionary(uniqueKeysWithValues: zip(self.draft.images, ids))
            if self.errorMessage.isEmpty {
                for id in old.values { try? FileManager.default.removeItem(at: self.files.source(id)) }
            }
        }
    }

    func capture(_ product: Product) {
        guard ready, draft.images.count < 6 else { return }
        run("正在拍摄模拟器中的 \(product.name)") {
            let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".png")
            defer { try? FileManager.default.removeItem(at: file) }
            try await SocialScreenshots.capture(bundleID: product.bundleID, into: file)
            let ids = try await self.files.add([file])
            self.draft.images += ids
            self.message = "已添加截图。可以切换模拟器页面继续拍摄。"
        }
    }

    func remove(_ id: UUID) {
        var next = draft
        next.images.removeAll { $0 == id }
        let english = next.englishImages?.removeValue(forKey: id)
        if next.englishImages?.isEmpty == true { next.englishImages = nil }
        draft = next
        if errorMessage.isEmpty {
            try? FileManager.default.removeItem(at: files.source(id))
            if let english { try? FileManager.default.removeItem(at: files.source(english)) }
        }
    }

    func generate(codex: Bool = false) {
        guard ready, !busy else { return }
        pending = nil
        generatingCodex = codex
        run("正在撰写文案") { try await self.produce(codex: codex) }
    }

    func discardPreview() {
        pending = nil
        errorMessage = ""
    }

    func retryRender() {
        guard canRetryRender, let pending, pending.brief == draft.brief else { return }
        generatingCodex = true
        run("正在重新制作素材") { try await self.render(pending.posts, codex: true) }
    }

    private func produce(codex: Bool) async throws {
        let brief = draft.brief
        guard !brief.name.trimmed.isEmpty else { throw PromoFailure("请填写应用名称。") }
        let link = brief.link.trimmed
        if !link.isEmpty {
            guard let url = URLComponents(string: link), url.scheme?.lowercased() == "https",
                url.host?.isEmpty == false, url.user == nil, url.password == nil,
                !link.contains(where: \.isWhitespace), !ToolInstallation.containsSensitiveText(link)
            else { throw PromoFailure("请填写公开的 HTTPS 下载链接，或留空。") }
        }
        let posts: [SocialPlatform: SocialPost]
        if codex {
            stage = "正在本机分析应用画面"
            let context = try await CampaignContext.prepare(
                draft: draft, files: files, shareThumbnails: shareThumbnails)
            try Task.checkCancellation()
            stage = "\(SocialCodex.modelTitle) 正在为 \(SocialPlatform.allCases.count) 个平台选镜和撰稿"
            posts = try await SocialCodex.campaign(
                brief, context: context, executable: codexExecutable(), search: searchReferences,
                progress: { self.stage = $0 },
                retry: { self.stage = "首稿未通过语言或分镜检查，正在自动重试一次" })
            try Task.checkCancellation()
            pending = (brief, posts)
        } else {
            posts = SocialCopy.local(brief, imageCount: draft.images.count)
        }
        try await render(posts, codex: codex)
    }

    private func localIcon() async -> URL? {
        let cached = files.folder.appending(path: "brand.png")
        // Read the full-size source first. Promo badges and the shelf's icon cache are small previews.
        let original = productIcon.isEmpty ? nil : URL(fileURLWithPath: productIcon)
        let candidates = [original, icon].compactMap { $0 }
        let data =
            await CampaignScan.read(within: .seconds(1)) {
                candidates.lazy.compactMap { SocialFiles.thumbnail($0, side: 1024) }.first.flatMap(
                    CampaignScan.imageData)
            } ?? nil
        if let data {
            try? data.write(to: cached, options: .atomic)
        } else if !FileManager.default.fileExists(atPath: cached.path), !productIcon.isEmpty,
            let thumbnail = IconCache.shared.slot(for: productIcon).image
        {
            try? CampaignScan.imageData(thumbnail)?.write(to: cached, options: .atomic)
        }
        return FileManager.default.fileExists(atPath: cached.path) ? cached : nil
    }

    private func render(_ posts: [SocialPlatform: SocialPost], codex: Bool) async throws {
        var pack = SocialPack(
            brief: draft.brief, images: draft.images, codex: codex, englishImages: draft.englishImages,
            codexModel: codex ? SocialCodex.model : nil)
        let references = Dictionary(
            uniqueKeysWithValues: posts.compactMap { platform, post in
                post.reference.map { (platform.rawValue, $0) }
            })
        if !references.isEmpty { pack.references = references }
        if codex {
            pack.plans = Dictionary(
                uniqueKeysWithValues: posts.compactMap { platform, post in
                    post.plan.map { (platform.rawValue, $0) }
                })
            pack.media = draft.media
        }
        let badge = pack.slideCount > 0 ? await localIcon() : nil
        let platforms = pack.platforms
        if !codex, !draft.images.isEmpty { stage = "正在本机检查英文版截图" }
        let textSlides = try await files.render(pack, posts: posts, icon: badge) { platform in
            let index = platforms.firstIndex(of: platform) ?? 0
            self.renderingPlatform = platform
            self.stage = "正在制作\(platform.title)素材  \(index + 1) / \(platforms.count)"
        }
        if !textSlides.isEmpty { pack.englishTextSlides = textSlides }
        try Task.checkCancellation()
        pack.created = Date()
        var next = draft
        next.latest = pack
        try files.save(next)
        if codex {
            message = texts == pendingTexts ? "已重新生成，文案与上一版相同" : "已使用 \(SocialCodex.modelTitle) 生成"
        } else if !textSlides.isEmpty {
            message = "检测到非拉丁文字，英文版有 \(textSlides.count) 张图改用品牌排版。"
        }
        texts = posts.mapValues(\.text)
        draft = next
        pending = nil
        needsReload = false
    }

    func edit(_ value: String, for platform: SocialPlatform) {
        guard let pack = draft.latest, pack.platforms.contains(platform),
            !busy, pending == nil, !needsReload, texts[platform] != value
        else { return }
        do {
            let file = files.directory(pack, platform).appending(path: "文案.txt")
            try value.write(to: file, atomically: true, encoding: .utf8)
            texts[platform] = value
            message = "文案已保存"
        } catch { errorMessage = error.localizedDescription }
    }

    func copy(_ platform: SocialPlatform) {
        guard let value = displayedTexts[platform], !value.isEmpty else { return }
        do {
            try ToolLauncher.copy(value)
            message = "已复制\(platform.title)文案"
        } catch { errorMessage = error.localizedDescription }
    }

    func export() {
        guard let pack = draft.latest,
            let path = ShelfPanel.folders(multiple: false, title: "选择 \(pack.platforms.count) 套素材的导出位置").first
        else { return }
        run("正在导出 \(pack.platforms.count) 套素材") {
            let result = try await self.files.export(pack, to: URL(fileURLWithPath: path, isDirectory: true))
            NSWorkspace.shared.activateFileViewerSelecting([result])
            self.message = "已导出到「\(result.lastPathComponent)」"
        }
    }
}
