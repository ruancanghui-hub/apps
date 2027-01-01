import Darwin
import Foundation

extension StoreListing {
    /// Reads the selected application directory only. Do not follow the user's "open repo root" preference.
    static func discover(product: Product, resource: PromoResource?) throws -> Self {
        guard !product.archived, let workspace = product.active,
            product.selectedWorkspaceID == workspace.id
                || (product.selectedWorkspaceID == nil && product.workspaces.count == 1)
        else { throw PromoFailure("请选择一个有效的应用工作区。") }
        let files = try ListingProject(workspace)
        let matching = resource?.id == product.id ? resource : nil
        let listing = matching?[.ios]
        let release = listing?.plan
        var result = StoreListing(
            bundleID: product.bundleID, version: release?.version.trimmed ?? "", build: release?.build.trimmed ?? "")
        result.isUpdate = listing?.status == .live
        let native = files.nativeVersion(bundle: product.bundleID)
        let flutter = files.text("pubspec.yaml")?.split(whereSeparator: \.isNewline).first {
            $0.hasPrefix("version:")
        }.map { raw in
            String(raw.dropFirst("version:".count).prefix { $0 != "#" }).trimmed
                .trimmingCharacters(in: CharacterSet(charactersIn: "'\"")).components(separatedBy: "+")
        }
        let sourceVersion = flutter?.first ?? native?.version ?? ""
        let sourceBuild = flutter?.dropFirst().first ?? native?.build ?? ""
        if result.version.isEmpty {
            result.version = sourceVersion
        } else if !sourceVersion.isEmpty && result.version != sourceVersion {
            result.diagnostics.append("排期 \(result.version) 与工程 \(sourceVersion) 不同，请核对目标构建。")
        }
        if result.build.isEmpty && sourceVersion == result.version { result.build = sourceBuild }
        if sourceVersion == listing?.releaseVersion, result.isUpdate, sourceVersion == result.version {
            result.diagnostics.append("工程与在售版本相同，请确认新版版本号与构建号。")
        }
        try result.importMetadata(files)
        try result.importProducts(files)
        ShippingAuthor.importListing(&result, from: files)
        let hits = (listing?.checks?.values.compactMap(\.match) ?? []) + [listing?.storefront].compactMap { $0 }
        for hit in hits where hit.bundleId == product.bundleID && !Self.privateText(hit.trackName) {
            if SocialLanguage.containsHan(hit.trackName) {
                if result.zh.name.isEmpty { result.zh.name = hit.trackName }
            } else if result.en.name.isEmpty {
                result.en.name = hit.trackName
            }
        }
        if let target = native?.target { result.importLocalizedStrings(files, target: target) }
        if result.zh.name.isEmpty { result.zh.name = product.name }
        if result.en.name.isEmpty && !SocialLanguage.containsHan(product.name) { result.en.name = product.name }
        if let promo = matching, promo.authorized && !Self.privateText(promo.summary) {
            if result.zh.promotionalText.isEmpty && SocialLanguage.containsHan(promo.summary) {
                result.zh.promotionalText = promo.summary
            } else if result.en.promotionalText.isEmpty && !SocialLanguage.containsHan(promo.summary) {
                result.en.promotionalText = promo.summary
            }
        }
        if !result.isUpdate, result.sku.isEmpty, !result.bundleID.isEmpty {
            result.sku = result.bundleID
            result.diagnostics.append("建议用 Bundle ID 作为首次上架的 SKU。已有 Apple 记录请核对原值。")
        }
        for entry in product.agreements
        where entry.isReady && (entry.version.isEmpty || entry.version == result.version) {
            guard let key = ["隐私政策": \Copy.privacyURL, "用户协议": \Copy.termsURL, "技术支持": \Copy.supportURL][entry.kind]
            else { continue }
            let english = ["英文", "英语", "english", "en", "en-us"].contains(entry.language.lowercased())
            guard english || ["中文", "简体中文", "zh-cn", "zh-hans"].contains(entry.language.lowercased()) else { continue }
            let locale = english ? \Self.en : \Self.zh
            if !entry.version.isEmpty || result[keyPath: locale][keyPath: key].isEmpty {
                result[keyPath: locale][keyPath: key] = entry.url
            }
        }
        try files.checkCurrent()
        return result
    }
}

extension StoreListing {
    /// Only explicit app-level strings from the selected bundle's release target.
    fileprivate mutating func importLocalizedStrings(_ files: ListingProject, target: String) {
        let fields = [
            ("CFBundleDisplayName", \Copy.name), ("appName", \.name), ("app_name", \.name),
            ("appDescription", \.description), ("app_description", \.description), ("app.description", \.description),
        ]
        for (locale, path) in [("en-US", \Self.en), ("en", \Self.en), ("zh-Hans", \Self.zh), ("zh-CN", \Self.zh)] {
            for file in ["InfoPlist", "Localizable"] {
                guard let text = files.text("\(target)/\(locale).lproj/\(file).strings"),
                      let values = try? PropertyListSerialization.propertyList(from: Data(text.utf8), format: nil)
                        as? [String: String] else { continue }
                for (key, field) in fields where self[keyPath: path][keyPath: field].isEmpty {
                    guard let value = values[key]?.trimmed.nonEmpty, !value.contains("%"), !value.contains("$"),
                          StoreCopyAssistant.allowed(value), value.count <= (field == \Copy.name ? 30 : 4000) else { continue }
                    self[keyPath: path][keyPath: field] = value
                }
            }
        }
    }
}

/// No scanning parent repositories or loading executable project files.
struct ListingProject {
    let root: URL
    private let identity: String

    init(_ space: Workspace) throws {
        guard space.path.hasPrefix("/"), space.path != "/", space.path != NSHomeDirectory(),
            !space.path.split(separator: "/").contains(".."),
            space.path.rangeOfCharacter(from: .controlCharacters) == nil
        else { throw PromoFailure("请选择具体的应用工程。") }
        let folder = URL(fileURLWithPath: space.path, isDirectory: true)
        guard (try? folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false else {
            throw PromoFailure("找不到当前应用工程，或所选目录是链接。")
        }
        root = folder.resolvingSymlinksInPath()
        guard root.path != "/", root != URL.homeDirectory.resolvingSymlinksInPath(),
            (try? root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        else { throw PromoFailure("请选择具体的应用工程目录。") }
        identity = PathTools.identity(root.path)
        guard !identity.isEmpty, space.identity.isEmpty || space.identity == identity else {
            throw PromoFailure("工作区路径已变化，请重新核对。")
        }
    }

    func checkCurrent() throws {
        try Task.checkCancellation()
        guard PathTools.identity(root.path) == identity else { throw PromoFailure("读取期间工作区已切换。") }
    }

    func regularFile(_ relative: String, maxBytes: Int = 256 * 1024) -> URL? {
        guard !Task.isCancelled, !relative.hasPrefix("/"), !relative.split(separator: "/").contains(".."),
            !relative.contains("\\"), relative.rangeOfCharacter(from: .controlCharacters) == nil
        else { return nil }
        let url = root.appending(path: relative)
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
            info.st_nlink == 1, info.st_size > 0, info.st_size <= maxBytes,
            url.path == url.resolvingSymlinksInPath().path
        else { return nil }
        return url
    }

    func text(_ relative: String, maxBytes: Int = 256 * 1024) -> String? {
        guard let url = regularFile(relative, maxBytes: maxBytes) else { return nil }
        let path = url.path
        let canonical = path.hasPrefix("/tmp/") || path.hasPrefix("/var/") ? "/private" + path : path
        let fd = open(canonical, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
            info.st_size > 0, info.st_size <= maxBytes,
            let data = try? file.read(upToCount: Int(info.st_size)), data.count == info.st_size
        else { return nil }
        return String(data: data, encoding: .utf8)?.trimmed
    }

    func children(_ folder: String) -> [String] {
        let dir = folder.isEmpty ? root : root.appending(path: folder)
        guard dir.path == dir.resolvingSymlinksInPath().path else { return [] }
        return (try? FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()) ?? []
    }

    struct ReleaseTarget: Equatable {
        let version: String
        let build: String
        let target: String?
        let minimumOS: String?
    }

    /// A Flutter target may supply its version via pubspec, while its deployment
    /// target lives on the project's Release configuration, not on Runner.
    func nativeVersion(bundle: String) -> ReleaseTarget? {
        guard !bundle.isEmpty else { return nil }
        var result: ReleaseTarget?
        for base in ["", "ios"] {
            for child in children(base) where child.hasSuffix(".xcodeproj") {
                let relative = (base.isEmpty ? "" : base + "/") + child + "/project.pbxproj"
                guard let source = text(relative, maxBytes: 4 * 1024 * 1024),
                    let object = try? PropertyListSerialization.propertyList(from: Data(source.utf8), format: nil)
                        as? [String: Any],
                    let objects = object["objects"] as? [String: [String: Any]]
                else { continue }
                func releaseSettings(_ object: [String: Any]) -> [[String: Any]] {
                    guard let list = object["buildConfigurationList"] as? String,
                          let ids = objects[list]?["buildConfigurations"] as? [String] else { return [] }
                    return ids.compactMap { objects[$0] }.filter { $0["name"] as? String == "Release" }
                }
                let project = (object["rootObject"] as? String).flatMap { objects[$0] }
                let inherited = project.flatMap { releaseSettings($0).first?["buildSettings"] as? [String: Any] }
                let configs: [[String: Any]]
                if let targets = project?["targets"] as? [String] {
                    configs = targets.compactMap { objects[$0] }
                        .filter { $0["productType"] as? String == "com.apple.product-type.application" }
                        .flatMap(releaseSettings)
                } else {
                    configs = objects.values.filter { $0["name"] as? String == "Release" }
                }
                for config in configs {
                    guard let fields = config["buildSettings"] as? [String: Any],
                        fields["PRODUCT_BUNDLE_IDENTIFIER"] as? String == bundle
                    else { continue }
                    func setting(_ name: String) -> String? {
                        let value = fields[name] as? String
                        let resolved = (value == "$(inherited)" ? nil : value) ?? inherited?[name] as? String
                        guard let resolved, !resolved.contains("$") else { return nil }
                        return resolved
                    }
                    let target = (fields["INFOPLIST_FILE"] as? String).flatMap { file -> String? in
                        guard file.hasSuffix("/Info.plist"), !file.hasPrefix("/"), !file.contains("$"),
                              !file.split(separator: "/").contains("..") else { return nil }
                        return (base.isEmpty ? "" : base + "/") + String(file.dropLast("/Info.plist".count))
                    }
                    let release = ReleaseTarget(version: setting("MARKETING_VERSION") ?? "",
                                                build: setting("CURRENT_PROJECT_VERSION") ?? "", target: target,
                                                minimumOS: setting("IPHONEOS_DEPLOYMENT_TARGET"))
                    if let result, result != release { return nil }
                    result = release
                }
            }
        }
        return result
    }
}
