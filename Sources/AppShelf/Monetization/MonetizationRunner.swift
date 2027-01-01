import Foundation

enum MonetizationRunner {
    typealias Progress = @MainActor @Sendable (String) -> Void

    struct Report: Codable, Equatable, Sendable {
        let changedFiles: [String]
        let summary: String
        let tests: [String]
        let pending: [String]
        let testsPassed: Bool
        var patchPath: String? = nil
    }

    enum Failure: String, LocalizedError {
        case project = "无法创建工程副本。请检查项目路径、Git、文件权限及剩余空间。"
        case unverified = "Codex 没有确认 GPT-6.3 Astra、Ultra 或隔离工作区，已停止。请检查 CLI 版本和设置。"
        case sensitive = "任务或结果可能包含凭据，已停止。请仅使用公开标识。"
        case unsafe = "检测到删除文件、修改签名或其他超出范围的操作，已停止写入。"
        case invalid = "Codex 没有返回可核验的接入结果，工程未改动。"
        case noCode = "没有检测到应用实现代码变更，工程未改动。"
        case mismatch = "Codex 申报的文件和副本中的实际改动不一致，工程未改动。"
        case conflict = "运行期间工程有新改动或文件重名，已停止写入。请检查后重试。"
        case partial = "写入期间发生冲突，部分文件未能恢复。请检查工程改动。"
        case write = "无法安全写入项目，请检查工程权限和可用空间。"
        var errorDescription: String? { rawValue }
    }

    static func run(
        project: URL, prompt: String, progress: @escaping Progress = { _ in }
    ) async throws -> Report {
        guard let executable = SocialCodex.executable else { throw SocialCodex.Failure.unavailable }
        return try await execute(project: project, prompt: prompt, executable: executable, progress: progress)
    }

    static func execute(
        project: URL, prompt: String, executable: URL, timeout: Duration = .seconds(2700),
        patchFolder: URL = URL.applicationSupportDirectory.appending(path: "AppShelf/MonetizationPatches"),
        progress: @escaping Progress = { _ in }
    ) async throws -> Report {
        try Task.checkCancellation()
        guard !prompt.trimmed.isEmpty, prompt.utf8.count < 48 * 1024,
            !ToolInstallation.containsSensitiveText(prompt)
        else { throw Failure.sensitive }
        let deadline = ContinuousClock.now + timeout
        let manager = FileManager.default
        let temp = try MonetizationWorkspace.canonical(manager.temporaryDirectory)
            .appending(path: "appshelf-task-\(UUID().uuidString)", directoryHint: .isDirectory)
        do {
            try manager.createDirectory(
                at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch { throw Failure.project }
        defer { try? manager.removeItem(at: temp) }
        await progress("正在隔离工作副本，保留本地编辑")
        let copy: MonetizationWorkspace
        do { copy = try MonetizationWorkspace(project: project, temporary: temp) } catch is CancellationError {
            throw CancellationError()
        } catch { throw Failure.project }

        await progress("核实 Codex 模型、推理强度和工作区")
        let result: Report
        do {
            result = try await MonetizationSession(executable: executable, workspace: copy, deadline: deadline)
                .run(prompt: prompt, progress: progress)
        } catch is CancellationError { throw CancellationError() } catch let failure as SocialCodex.Failure {
            throw failure
        } catch let failure as Failure { throw failure } catch { throw Failure.invalid }
        await progress("核对文件差异、测试记录和原工程")
        try Task.checkCancellation()
        guard ContinuousClock.now < deadline else { throw SocialCodex.Failure.timedOut }
        let outcome: (files: [String], patch: URL?)
        do {
            outcome = try copy.finish(
                reported: result.changedFiles, patchFolder: result.testsPassed ? nil : patchFolder)
        } catch is CancellationError { throw CancellationError() } catch let failure as Failure { throw failure } catch
        { throw Failure.write }
        return Report(
            changedFiles: outcome.files, summary: result.summary, tests: result.tests,
            pending: result.pending, testsPassed: result.testsPassed, patchPath: outcome.patch?.path)
    }
}
