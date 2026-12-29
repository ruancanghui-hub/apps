import Foundation

struct ProjectCandidate: Identifiable, Sendable {
    enum Kind: String, Sendable {
        case app = "应用"
        case repository = "Git 仓库"
        case module = "可能是内部包"
        case legal = "协议来源"
    }
    var name: String
    var path: String
    var kind: Kind
    var reason: String
    var platform = ""
    var iconPath = ""
    var workspaces: [Workspace] = []
    var agreements: [Agreement] = []

    var id: String { (kind == .legal ? "legal:" : "project:") + path }
    var sourcePaths: [String] {
        kind == .legal ? agreements.map { $0.sourceRoot + "/" + $0.sourceFile } : workspaces.map(\.path)
    }
}

struct ScanResult: Sendable {
    var candidates: [ProjectCandidate] = []
    var warnings: [String] = []
    var folders = 0
    var skipped = 0
}

enum ProjectScanner {
    private static let excluded: Set<String> = [
        "build", "dist", "deriveddata", "target", "out", "output", "pods", "carthage", "node_modules",
        "vendor", "third_party", "cache", "caches", "archives", "archive", "venv", "__pycache__",
        "flutter_sdk", "plugins", "keys", "certificates", "credentials", "secrets", "private_keys",
        "keystore", "fastlane", "coverage", "xcuserdata", "logs", "tmp", "temp", "backups", "密钥", "证书",
    ]
    private static let ignoredExtensions: Set<String> = [
        "zip", "tar", "gz", "rar", "7z", "dmg", "xcframework", "framework", "app", "bundle",
        "xcassets", "xcodeproj", "xcworkspace", "xcarchive", "pages", "ipa", "p8", "p12", "key",
    ]
    private static let modules: Set<String> = [
        "packages", "example", "examples", "test", "tests", "tools", "tool", "templates", "template",
    ]

    private struct Folder {
        let url: URL
        var depth = 0
        var repo = ""
        var isModule = false
        var insideFlutter = false
        var enclosingApp = ""
    }

    static func scan(
        roots: [String], depth: Int = 5,
        progress: (@Sendable (Int, Int) -> Void)? = nil
    ) async -> ScanResult {
        var result = ScanResult()
        let roots = Set(
            roots.filter { $0.hasPrefix("/") }.map {
                URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath().path
            }
        ).sorted { $0.count < $1.count }
        // Walk parents first so selecting a nested project as a second root
        // extends its depth without losing the surrounding repository.
        var rootIdentities = Set<String>()
        var queue = roots.filter { path in
            let identity = PathTools.identity(path)
            return identity.isEmpty || rootIdentities.insert(identity).inserted
        }.reversed().map { Folder(url: URL(fileURLWithPath: $0, isDirectory: true)) }
        let explicit = Set(roots)
        var visited: Set<String> = []
        var repositories: Set<String> = []
        var gitFiles = Set<String>()
        var sources: [String: [Agreement]] = [:]
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        let keySet = Set(keys)
        while !Task.isCancelled, var folder = queue.popLast() {
            let url = folder.url
            let path = url.path
            if explicit.contains(path) { folder.depth = 0 }
            let leaf = url.lastPathComponent
            let low = leaf.lowercased()
            if skip(url) {
                result.skipped += 1
                continue
            }
            guard visited.insert(path).inserted else { continue }
            let entries: [URL]
            do {
                entries = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys)
            } catch {
                result.warnings.append("无法读取 " + path)
                continue
            }
            result.folders += 1
            if result.folders == 1 || result.folders.isMultiple(of: 64) {
                progress?(result.folders, result.candidates.count)
            }
            var directories: [URL] = []
            var names = Set<String>()
            var legalPages: [URL] = []
            for item in entries {
                if Task.isCancelled { break }
                let name = item.lastPathComponent
                if name.hasPrefix(".") && name != ".git" { continue }
                guard let values = try? item.resourceValues(forKeys: keySet), values.isSymbolicLink != true else {
                    continue
                }
                names.insert(name)
                if name == ".git" {
                    folder.repo = path
                    repositories.insert(path)
                    if values.isDirectory != true { gitFiles.insert(path) }
                } else if values.isDirectory == true {
                    if skip(item) {
                        result.skipped += 1
                    } else if folder.depth < depth {
                        directories.append(url.appendingPathComponent(name, isDirectory: true))
                    }
                } else if ["html", "htm", "md"].contains(item.pathExtension.lowercased()) {
                    legalPages.append(url.appendingPathComponent(name, isDirectory: false))
                }
            }

            folder.isModule =
                folder.isModule || modules.contains(low)
                || ["old-", ".old", ".bak", "backup", "废弃", "副本", "备份", "参考工程"].contains(where: low.contains)
            let flutter = names.contains("pubspec.yaml")
            let swift = names.contains("Package.swift")
            let wrapper = folder.insideFlutter && ["ios", "macos"].contains(low)
            let xcode = !wrapper && names.contains { $0.hasSuffix(".xcodeproj") }
            if flutter || swift || xcode {
                let platforms = [
                    ("ios", "iOS"), ("macos", "macOS"), ("android", "Android"),
                    ("web", "Web"), ("windows", "Windows"), ("linux", "Linux"),
                ]
                .compactMap { names.contains($0.0) ? $0.1 : nil }
                let entry = flutter && names.contains("lib") && safeFile("lib/main.dart", in: url) != nil
                let packageOnly =
                    flutter && !entry && platforms.isEmpty || swift && !names.contains("Sources") && !xcode
                let module = folder.isModule || packageOnly
                let framework = flutter ? "Flutter" : (swift ? "Swift Package" : "Xcode")
                let repoName = (folder.repo as NSString).lastPathComponent
                let useRepo =
                    !repoName.isEmpty
                    && (["src", "app", "mobile", "ios", "macos"].contains(low)
                        || cleanName(repoName).lowercased() == low)
                let displayName: String
                if !useRepo && ["src", "app", "mobile"].contains(low) {
                    let parent = url.deletingLastPathComponent()
                    let generic = ["apps", "source", "src"].contains(parent.lastPathComponent.lowercased())
                    let base = generic ? parent.deletingLastPathComponent() : parent
                    displayName =
                        roots.contains(where: { base.path.hasPrefix($0 + "/") || base.path == $0 })
                        ? base.lastPathComponent : leaf
                } else {
                    displayName = useRepo ? repoName : leaf
                }
                let name = cleanName(displayName)
                var reason = [flutter ? "pubspec.yaml" : (swift ? "Package.swift" : "Xcode 工程")]
                if entry { reason.append("main.dart") }
                if module { reason.append(folder.isModule ? "包、样例或旧副本目录" : "缺少应用入口") }
                let workspace = Workspace(path: path, root: folder.repo, identity: PathTools.identity(path))
                result.candidates.append(
                    ProjectCandidate(
                        name: name, path: path, kind: module ? .module : .app,
                        reason: reason.joined(separator: " · "),
                        platform: platforms.isEmpty ? framework : platforms.joined(separator: " / "),
                        iconPath: icon(in: url), workspaces: [workspace]))
                if !module { folder.enclosingApp = path }
            }
            if flutter { folder.insideFlutter = true }
            for item in legalPages {
                let base = !folder.repo.isEmpty ? folder.repo : folder.enclosingApp
                if let page = legalPage(item, base: base, minDepth: folder.depth) {
                    sources[page.sourceRoot, default: []].append(page)
                }
            }
            for child in directories {
                queue.append(
                    Folder(
                        url: child, depth: folder.depth + 1, repo: folder.repo,
                        isModule: folder.isModule, insideFlutter: folder.insideFlutter,
                        enclosingApp: folder.enclosingApp))
            }
        }

        let appRepos = Set(result.candidates.filter { $0.kind == .app }.compactMap { $0.workspaces.first?.root })
        for root in repositories.subtracting(appRepos).subtracting(sources.keys) {
            guard !result.candidates.contains(where: { $0.path == root }) else { continue }
            result.candidates.append(
                ProjectCandidate(
                    name: cleanName((root as NSString).lastPathComponent), path: root, kind: .repository,
                    reason: "仅检测到 Git 仓库",
                    workspaces: [Workspace(path: root, root: root, identity: PathTools.identity(root))]))
        }
        for (base, pages) in sources {
            let sorted = pages.sorted {
                if $0.sourceFile.hasSuffix(".md") != $1.sourceFile.hasSuffix(".md") {
                    return $1.sourceFile.hasSuffix(".md")
                }
                return $0.sourceFile.localizedStandardCompare($1.sourceFile) == .orderedAscending
            }
            result.candidates.append(
                ProjectCandidate(
                    name: (base as NSString).lastPathComponent, path: base, kind: .legal,
                    reason: "\(sorted.count) 个源文件 · 公开网址待填写", agreements: sorted))
        }
        var groups: [String: [String]] = [:]
        for path in gitFiles.sorted() where groups[path] == nil {
            if Task.isCancelled { break }
            let associated = await GitReader.worktrees(at: path)
                .map { URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL.path }
                .filter { repositories.contains($0) }
            if associated.count > 1 { for member in associated { groups[member] = associated } }
        }
        result.candidates = grouped(result.candidates, groups: groups)
        return result
    }

    private static func grouped(_ candidates: [ProjectCandidate], groups: [String: [String]]) -> [ProjectCandidate] {
        var merged: [ProjectCandidate] = []
        var indices: [String: Int] = [:]
        let ranked = candidates.sorted { a, b in
            let ar = a.workspaces.first?.root ?? ""
            let br = b.workspaces.first?.root ?? ""
            let ai = groups[ar]?.firstIndex(of: ar) ?? 0
            let bi = groups[br]?.firstIndex(of: br) ?? 0
            return ai == bi ? a.path < b.path : ai < bi
        }
        for item in ranked {
            guard let workspace = item.workspaces.first, let primary = groups[workspace.root]?.first else {
                merged.append(item)
                continue
            }
            let key = primary + item.path.dropFirst(workspace.root.count)
            if let index = indices[key] {
                merged[index].workspaces.append(workspace)
                merged[index].reason = "同仓工作树 × \(merged[index].workspaces.count)"
            } else {
                indices[key] = merged.count
                merged.append(item)
            }
        }
        let order: [ProjectCandidate.Kind: Int] = [.app: 0, .legal: 1, .repository: 2, .module: 3]
        return merged.sorted {
            if $0.kind != $1.kind { return order[$0.kind, default: 4] < order[$1.kind, default: 4] }
            return $0.path.localizedStandardCompare($1.path) == .orderedAscending
        }
    }

    private static func skip(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        return name.hasPrefix(".") || excluded.contains(name) || name.hasSuffix("_p8")
            || ignoredExtensions.contains(url.pathExtension.lowercased())
    }

    private static func cleanName(_ candidate: String) -> String {
        let value = candidate.replacingOccurrences(of: #"^\d+[_ -]+"#, with: "", options: .regularExpression)
        return value.isEmpty ? candidate : value
    }

    private static func safeFile(_ relative: String, in folder: URL) -> String? {
        var url = folder
        for component in relative.split(separator: "/") {
            url = url.appendingPathComponent(String(component))
            guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false else { return nil }
        }
        guard FileManager.default.isReadableFile(atPath: url.path) else { return nil }
        return url.path
    }

    private static func icon(in folder: URL) -> String {
        let prefix = "ios/Runner/Assets.xcassets/AppIcon.appiconset/"
        let options = [
            prefix + "Icon-App-1024x1024@1x.png", prefix + "AppIcon-1024.png",
            prefix + "icon-any-1024.png", prefix + "icon-64@2x.png",
            "macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_1024.png",
            "macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_128.png",
            "assets/icon/app_icon.png", "assets/icons/app_icon.png", "assets/icon.png", "AppIcon.png",
        ]
        return options.lazy.compactMap { safeFile($0, in: folder) }.first ?? ""
    }

    private static func legalPage(_ file: URL, base: String, minDepth: Int) -> Agreement? {
        let parent = file.deletingLastPathComponent()
        let stem = file.deletingPathExtension().lastPathComponent.lowercased()
        let index = stem == "index"
        let name = index ? parent.lastPathComponent.lowercased() : stem
        let parts = name.split(whereSeparator: { "-_.".contains($0) }).map(String.init)
        let kind: String
        switch parts.first {
        case "privacy", "隐私政策", "隐私协议", "privacypolicy": kind = "隐私政策"
        case "terms", "eula", "agreement", "用户协议", "服务条款": kind = "用户协议"
        case "support", "技术支持": kind = "技术支持"
        default: return nil
        }
        if !Set(parts).isDisjoint(with: ["questionnaire", "checklist", "review", "manifest", "report"]) { return nil }
        var source = parent
        let locale = parent.lastPathComponent.lowercased()
        if minDepth > 0, index || ["en", "en-us", "zh", "zh-hans", "zh-cn"].contains(locale) {
            source = parent.deletingLastPathComponent()
        }
        let root = base.isEmpty ? source.path : base
        guard file.path.hasPrefix(root + "/") else { return nil }
        let lang: String
        if parts.contains("en") || locale == "en" || locale.hasPrefix("en-") {
            lang = "English"
        } else if parts.contains("zh") || locale == "zh" || locale.hasPrefix("zh-") || name.first?.isASCII == false {
            lang = "简体中文"
        } else {
            lang = "默认"
        }
        return Agreement(
            kind: kind, language: lang, sourceRoot: root,
            sourceFile: String(file.path.dropFirst(root.count + 1)))
    }
}
