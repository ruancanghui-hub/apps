import Foundation
import Observation

/// An integration belongs to one app, one selected checkout and one verified target.
struct MonetizationTarget: Hashable, Codable, Sendable {
    let productID: UUID
    let workspaceID: UUID
    let path: String
    let bundleID: String

    init?(product: Product, project: MonetizationProject) {
        guard !product.archived, let space = product.active else { return nil }
        productID = product.id
        workspaceID = space.id
        path = project.root.standardizedFileURL.resolvingSymlinksInPath().path
        bundleID = project.bundleID
    }

    func overlaps(_ other: Self) -> Bool {
        path == other.path || path.hasPrefix(other.path + "/") || other.path.hasPrefix(path + "/")
    }
}

@MainActor @Observable
final class MonetizationStore {
    typealias Run =
        @Sendable (URL, String, @escaping MonetizationRunner.Progress) async throws -> MonetizationRunner.Report
    struct Job: Codable, Equatable {
        enum State: String, Codable {
            case running, stopped, interrupted, failed, applied, unverified
        }
        let id: UUID
        let kind: MonetizationKind
        let date: Date
        var state: State
        var message: String
        var report: MonetizationRunner.Report?
    }

    private struct Record: Codable {
        var config = MonetizationConfig()
        var latest: [MonetizationKind: Job] = [:]
    }

    private let file: URL
    private let run: Run
    private var records: [MonetizationTarget: Record] = [:]
    private var tasks: [MonetizationTarget: Task<Void, Never>] = [:]
    private(set) var storageError: String?
    @ObservationIgnored private var saved: Data?

    init(
        folder: URL? = nil,
        run: @escaping Run = { try await MonetizationRunner.run(project: $0, prompt: $1, progress: $2) }
    ) {
        let base = folder ?? URL.applicationSupportDirectory.appending(path: "AppShelf")
        file = base.appending(path: "Monetization/Projects.json")
        self.run = run
        do {
            let data = try Data(contentsOf: file)
            saved = data
            records = try JSONDecoder().decode([MonetizationTarget: Record].self, from: data)
            for (key, record) in records {
                for (kind, var job) in record.latest where job.state == .running {
                    job.state = .interrupted
                    job.message = "上次任务中断。请检查工程改动后再运行。"
                    records[key]?.latest[kind] = job
                }
            }
        } catch CocoaError.fileReadNoSuchFile {
            // A new library has no monetization settings yet.
        } catch {
            storageError = "无法读取变现记录，已暂停写入。\(error.localizedDescription)"
        }
    }

    func config(_ target: MonetizationTarget) -> MonetizationConfig {
        records[target]?.config ?? MonetizationConfig()
    }

    func job(_ target: MonetizationTarget, _ kind: MonetizationKind) -> Job? {
        records[target]?.latest[kind]
    }

    func isBusy(_ target: MonetizationTarget) -> Bool {
        tasks.keys.contains { $0.overlaps(target) }
    }

    func running(_ productID: UUID) -> Bool {
        tasks.keys.contains { $0.productID == productID }
    }

    func configure(_ config: MonetizationConfig, for target: MonetizationTarget) throws {
        guard !isBusy(target) else { throw PromoFailure("请等待当前工程任务结束。") }
        if let storageError { throw PromoFailure(storageError) }
        let fields = [
            config.adAppID, config.adUnitID, config.subscriptionID, config.purchaseID,
            config.subscriptionBenefit, config.purchaseBenefit,
        ]
        guard fields.allSatisfy({ $0.count <= 200 && !ToolInstallation.containsSensitiveText($0) })
        else { throw PromoFailure("只填写公开 ID 与 200 字以内的权益，不能包含密码或密钥。") }
        for kind in MonetizationKind.allCases {
            if let issue = config.validationError(for: kind) { throw PromoFailure(issue) }
        }
        guard self.config(target) != config else { return }
        records[target, default: Record()].config = config
        try persist()
    }

    @discardableResult
    func start(
        _ kind: MonetizationKind, product: Product, project: MonetizationProject,
        library: LibraryStore? = nil
    ) throws -> Task<Void, Never> {
        guard let target = MonetizationTarget(product: product, project: project),
            let space = product.active, !isBusy(target)
        else { throw PromoFailure("工程正在接入、已归档或已切换。请重新检查。") }
        if let storageError { throw PromoFailure(storageError) }
        if kind == .ads && !project.supportsAds { throw PromoFailure("仅 iOS 工程可接入 AdMob。") }
        let options = config(target)
        if let reason = options.validationError(for: kind) { throw PromoFailure(reason) }
        var job = Job(id: UUID(), kind: kind, date: .now, state: .running, message: "正在重新核对工程")
        records[target, default: Record()].latest[kind] = job
        do { try persist() } catch {
            records[target]?.latest[kind]?.state = .failed
            throw error
        }
        let task = Task {
            defer { tasks[target] = nil }
            do {
                let current = try await Task.detached(priority: .userInitiated) {
                    try MonetizationProject.inspect(product)
                }.value
                try Task.checkCancellation()
                guard current == project,
                    library == nil
                        || library?.products.contains(where: {
                            $0.id == product.id && !$0.archived && $0.active?.location == space.location
                                && $0.bundleID == product.bundleID
                        }) == true
                else { throw PromoFailure("工作区或接入状态已变化，请重新检查后再试。") }
                let prompt = try current.prompt(for: kind, config: options)
                let jobID = job.id
                let report = try await run(current.root, prompt) { [weak self] text in
                    guard self?.job(target, kind)?.id == jobID, self?.job(target, kind)?.state == .running else {
                        return
                    }
                    self?.records[target]?.latest[kind]?.message = text
                }
                job.report = report
                job.state = report.testsPassed ? .applied : .unverified
                job.message = report.summary
            } catch is CancellationError {
                job.state = .stopped
                job.message = "任务已取消。"
            } catch {
                job.state = .failed
                job.message = error.localizedDescription
            }
            records[target]?.latest[kind] = job
            try? persist()
            if job.state == .applied, let library { _ = await library.refresh(space) }
        }
        tasks[target] = task
        return task
    }

    func stop(_ target: MonetizationTarget) {
        tasks[target]?.cancel()
    }

    private func persist() throws {
        do {
            let parent = file.deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: parent, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            let disk: Data?
            do { disk = try Data(contentsOf: file) } catch CocoaError.fileReadNoSuchFile { disk = nil }
            guard disk == saved else { throw PromoFailure("另一个窗口或进程已修改记录。请重启应用架。") }
            let data = try JSONEncoder().encode(records)
            try data.write(to: file, options: .atomic)
            saved = data
        } catch {
            storageError = "变现记录未保存。\(error.localizedDescription)"
            throw error
        }
    }
}
