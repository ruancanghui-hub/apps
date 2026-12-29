import Foundation

enum BackupError: LocalizedError {
    case malformed, unsupported, invalidPath, unsafeData, tooLarge, changed, failed

    var errorDescription: String? {
        switch self {
        case .malformed: "备份损坏或引用不完整，无法恢复。"
        case .unsupported: "不支持此备份版本，请用兼容版本的应用架打开。"
        case .invalidPath: "目录引用无效、不可访问或超出所选范围。请检查替代目录。"
        case .unsafeData: "备份包含凭据、未经脱敏的网址或本机私有字段。"
        case .tooLarge: "备份文件超过 16 MB，无法处理。"
        case .changed: "预览后资料库或本地目录有变化，请重新选择备份并核对。"
        case .failed: "保存失败，当前资料库未更改。"
        }
    }
}

struct BackupArchive: Codable {
    struct Root: Codable, Identifiable {
        var id: String
        var title: String
        var scan: Bool
    }

    var schemaVersion = 1
    var createdAt = Date()
    var includesNotes: Bool
    var includesPaths: Bool
    var roots: [Root]
    var products: [Product]
    var ignored: [String]
    var redactions = 0

    static let maximumBytes = 16 * 1024 * 1024

    func encoded() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(self)
        guard data.count <= Self.maximumBytes else { throw BackupError.tooLarge }
        return data
    }

    static func read(_ url: URL) throws -> Self {
        guard url.isFileURL, try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        else { throw BackupError.malformed }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try decode(file.read(upToCount: maximumBytes + 1) ?? Data())
    }

    static func decode(_ data: Data) throws -> Self {
        struct Header: Decodable { let schemaVersion: Int }
        guard data.count <= maximumBytes else { throw BackupError.tooLarge }
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: data) else { throw BackupError.malformed }
        guard header.schemaVersion == 1 else { throw BackupError.unsupported }
        guard let archive = try? decoder.decode(Self.self, from: data) else { throw BackupError.malformed }
        try archive.validate()
        return archive
    }

    static func relative(_ value: String) -> Bool {
        !value.contains("\\") && value.rangeOfCharacter(from: .controlCharacters) == nil
            && !value.split(separator: "/", omittingEmptySubsequences: false)
                .contains(where: { $0.isEmpty || $0 == "." || $0 == ".." })
    }

    static func safeURL(_ value: String) -> Bool {
        if value.isEmpty { return true }
        guard PublicPage.url(value) != nil else { return false }
        let decoded = value.removingPercentEncoding ?? value
        return !ToolInstallation.containsSensitiveText(decoded)
            && decoded.range(
                of: #"[?&#](?:key|sig|signature|auth|code|credential|x-amz-[^=]+)="#,
                options: [.caseInsensitive, .regularExpression]) == nil
    }

    static func privateText(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        let decoded = text.removingPercentEncoding ?? text
        return ToolInstallation.containsSensitiveText(decoded)
            || decoded.range(
                of: #"file://|/Users/|/Volumes/|(?:^|\s|[：:])(?:/[^/\s]|~/)"#,
                options: [.regularExpression, .caseInsensitive]) != nil
    }

    func validate() throws {
        guard schemaVersion == 1 else { throw BackupError.unsupported }
        var references = Set<String>()
        var ids = Set<UUID>()
        for root in roots {
            guard !root.id.isEmpty, root.id.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
                references.insert(root.id).inserted, !Self.privateText(root.title),
                includesPaths || !root.scan
            else { throw BackupError.malformed }
        }
        func check(_ path: String) throws {
            guard !path.isEmpty else { return }
            guard Self.relative(path), !ToolInstallation.containsSensitiveText(path),
                let root = path.split(separator: "/").first,
                references.contains(String(root)), includesPaths || !path.contains("/")
            else { throw BackupError.invalidPath }
        }
        for product in products {
            guard ids.insert(product.id).inserted, !product.name.trimmed.isEmpty, product.lastOpened == nil,
                product.selectedWorkspaceID == nil
                    || product.workspaces.contains(where: { $0.id == product.selectedWorkspaceID })
            else { throw BackupError.malformed }
            try check(product.iconPath)
            guard includesPaths || product.iconPath.isEmpty else { throw BackupError.unsafeData }
            var fields = [product.name, product.aliases, product.bundleID, product.platform]
            for space in product.workspaces {
                guard ids.insert(space.id).inserted else { throw BackupError.malformed }
                guard space.identity.isEmpty, Self.safeURL(space.remoteWeb),
                    PathTools.cleanWeb(space.remoteWeb) == space.remoteWeb,
                    includesNotes
                        || (space.savedAt == nil && space.progress.isEmpty && space.nextStep.isEmpty
                            && space.acceptance.isEmpty && space.savedHead.isEmpty && space.savedBranch.isEmpty)
                else { throw BackupError.unsafeData }
                try check(space.root)
                try check(space.path)
                fields += [
                    space.label, space.remoteName, space.progress, space.nextStep, space.acceptance,
                    space.savedHead, space.savedBranch,
                ]
            }
            var slots = Set<[String]>()
            for page in product.agreements {
                guard ids.insert(page.id).inserted, !page.kind.trimmed.isEmpty, !page.language.trimmed.isEmpty,
                    slots.insert([page.language, page.version, page.kind]).inserted
                else { throw BackupError.malformed }
                guard Self.safeURL(page.url), Self.safeURL(page.repoWeb), page.check == nil, page.lastAttempt == nil,
                    includesNotes || page.sourceNote.isEmpty
                else { throw BackupError.unsafeData }
                try check(page.sourceRoot)
                if !page.sourceFile.isEmpty {
                    guard includesPaths, !page.sourceRoot.isEmpty, Self.relative(page.sourceFile),
                        !ToolInstallation.containsSensitiveText(page.sourceFile)
                    else { throw BackupError.invalidPath }
                }
                fields += [page.kind, page.language, page.version, page.sourceNote]
            }
            guard !fields.contains(where: Self.privateText) else { throw BackupError.unsafeData }
        }
        for item in ignored {
            guard includesPaths, let (kind, ref) = Self.ignoreParts(item),
                ["project", "legal"].contains(kind), !ref.isEmpty
            else { throw BackupError.malformed }
            try check(ref)
        }
    }

    static func ignoreParts(_ item: String) -> (String, String)? {
        guard let colon = item.firstIndex(of: ":") else { return nil }
        return (String(item[..<colon]), String(item[item.index(after: colon)...]))
    }
}
