import Foundation

/// A preview belongs to one verified project directory and one Git state.
/// Commit messages and Git filenames are for local orientation only.
struct ResumeContext: Sendable {
    let target: HandoffTarget
    let git: GitSnapshot
    let hints: ProjectHints

    init(product: Product, git: GitSnapshot, hints: ProjectHints) throws {
        let target = try HandoffTarget(product)
        try target.verifyRoot(git)
        if let error = git.error, error != "未关联 Git" { throw HandoffError.git(error) }
        self.target = target
        self.git = git
        self.hints = hints
    }

    // Filesystem work stays off the main actor, including folder identity checks.
    static func inspect(_ product: Product, git: GitSnapshot) async throws -> Self {
        let target = try HandoffTarget(product)
        try target.verifyRoot(git)
        let hints = await ProjectHints.inspect(projectPath: target.projectPath, targetPath: target.path)
        try Task.checkCancellation()
        let context = try Self(product: product, git: git, hints: hints)
        guard context.target == target else { throw HandoffError.changed }
        return context
    }

    func matches(_ fresh: Self) -> Bool {
        target == fresh.target && hints == fresh.hints && git.root == fresh.git.root
            && git.head == fresh.git.head && git.branch == fresh.git.branch && git.error == fresh.git.error
            && git.fingerprint == fresh.git.fingerprint && git.cardStatus == fresh.git.cardStatus
    }

    var suggestion: String {
        if git.conflicts > 0 { return "先定位冲突，说明双方改动和解决方案，等我确认后再修改。" }
        if git.changes > 0 { return "先只读检查未提交的改动，概括进度、未完成项和风险，建议下一步，等我确认。" }
        if !git.head.isEmpty { return "先只读回顾最近一次提交和相关代码，说明当前进度与建议的下一步，等我确认。" }
        return "先只读梳理工程入口、主要功能和验证方式，建议一个具体的下一步，等我确认。"
    }

    var nested: Bool { !git.root.isEmpty && git.root != target.projectPath }

    func message(product: Product, draft: HandoffDraft) -> String {
        var lines = ["\(product.name) · \(product.active?.title ?? "")", "工作目录　\(target.path)"]
        if target.path != target.projectPath { lines.append("工程目录　\(target.projectPath)") }
        lines.append([hints.stack, HandoffPreview.summary(git)].filter { !$0.isEmpty }.joined(separator: " · "))
        if nested { lines.append("以上是整个仓库的状态。请聚焦当前工程，勿改动其他应用。") }
        if !hints.documents.isEmpty {
            lines.append("工程说明　" + hints.documents.joined(separator: "、"))
        }
        if !draft.progress.trimmed.isEmpty { lines.append("上次进度　" + draft.progress.trimmed) }
        lines.append("本次任务　" + (draft.nextStep.trimmed.nonEmpty ?? suggestion))
        if !draft.acceptance.trimmed.isEmpty { lines.append("验收要求　" + draft.acceptance.trimmed) }
        if !hints.checks.isEmpty && !draft.nextStep.trimmed.isEmpty {
            lines.append("修改后可在工程目录验证　" + hints.checks.joined(separator: "、"))
        }
        lines.append("先核对目录和分支，保留已有改动。说明做了什么和验证结果，不要自行提交或推送。")
        return lines.joined(separator: "\n")
    }
}

extension Product {
    /// Activity in other windows may change unrelated catalog fields such as favorites.
    func sameResumeSource(as other: Product) -> Bool {
        id == other.id && name == other.name && archived == other.archived
            && active?.resumeSource == other.active?.resumeSource
    }
}

extension Workspace {
    /// Confirming Git in the original directory does not make an unsaved task obsolete.
    var resumeSource: Self {
        var source = self
        source.root = gitBoundary
        return source
    }
}
