import Foundation

/// A read-only snapshot of the Markdown that was actually exported. It never
/// starts a scan, creates a draft, or resolves a link outside this card's package.
struct ShippingDocument: Sendable {
    struct Section: Identifiable, Sendable {
        let id: Int
        let title: String
        var rows: [Row] = []
        var isMedia: Bool { title == "宣传图与视频路径" }
        var isEnglishEntry: Bool { title.hasPrefix("一、英文版") }
        var navigationTitle: String {
            if isEnglishEntry { return "一、英文填写" }
            if title.hasPrefix("二、中文对照") { return "二、中文对照" }
            if title.hasPrefix("三、提审前") { return "三、提审前核对" }
            guard title.hasPrefix("商品 "), let number = title.split(separator: "·").first else { return title }
            for label in ["中文名称", "English display name", "参考名称", "Product ID"] {
                if let name = rows.first(where: { $0.kind == .field && $0.label == label })?.value.nonEmpty {
                    return "\(number)· \(name)"
                }
            }
            return title
        }

        func filtered(by filter: String, group: Int?, bannerVideosOnly: Bool = false) -> [Row] {
            let query = filter.trimmed
            if isMedia && bannerVideosOnly {
                var seen = Set<String>()
                return rows.compactMap { row in
                    guard let video = row.bannerVideo, video.matches(query), seen.insert(video.value).inserted else { return nil }
                    return video
                }
            }
            if group == nil && query.isEmpty { return rows }
            var heading: Row?
            var output: [Row] = []
            for row in rows {
                if row.kind == .heading { heading = row; continue }
                if let group, heading?.id != group { continue }
                guard row.matches(query) || heading?.matches(query) == true else { continue }
                if let heading, output.last.map({ $0.id < heading.id }) ?? true { output.append(heading) }
                output.append(row)
            }
            return output
        }
    }

    struct Row: Identifiable, Sendable {
        let id: Int
        let label: String
        let value: String
        let kind: Kind
        enum Kind: Equatable, Sendable { case field, text, heading, link }
        func matches(_ text: String) -> Bool {
            text.isEmpty || label.localizedCaseInsensitiveContains(text) || value.localizedCaseInsensitiveContains(text)
        }

        /// Match the four delivery paths emitted by ShippingMediaIndex, excluding
        /// alternate encodes, preview clips, stills and arbitrary Markdown links.
        var bannerVideo: Row? {
            guard kind == .link else { return nil }
            let language: String
            switch value {
            case "creative/zh-Hans/creative/header.mp4", "creative/zh-Hans/creative/search.mp4": language = "简体中文"
            case "creative/en/creative/header.mp4", "creative/en/creative/search.mp4": language = "英文"
            default: return nil
            }
            return Row(id: id, label: language + " · " + label, value: value, kind: .link)
        }
    }

    let package: ShippingPackage
    let source: String
    let sections: [Section]
    let available: Set<String>
    let modified: Bool
    var file: URL { package.markdown }

    static func readingOrder(_ sections: [Section]) -> [Section] {
        // The bilingual draft already has a numbered reading order. Keep older
        // packages' original shortcuts to metadata and media ahead of diagnostics.
        if sections.contains(where: \.isEnglishEntry) { return sections }
        let priority = ["应用与版本", "简体中文 · zh-Hans", "English · en-US", "宣传图与视频路径", "上架包文件"]
        return priority.compactMap { title in sections.first { $0.title == title } }
            + sections.filter { !priority.contains($0.title) }
    }

    static func read(base: URL, product: Product) throws -> Self? {
        guard let current = try ShippingRecord.read(base, product: product), let package = current.package else { return nil }
        let manifest = package.manifest
        let expected = base.appending(path: "Packages").appending(path: manifest.packageID.uuidString)
        guard package.folder.isFileURL, expected.standardizedFileURL.path == package.folder.standardizedFileURL.path,
              expected.resolvingSymlinksInPath().path == base.resolvingSymlinksInPath().appending(path: "Packages/\(manifest.packageID.uuidString)").path,
              manifest.bundleID == product.bundleID, manifest.version == current.draft.listing.version,
              manifest.build == current.draft.listing.build, let digest = manifest.files[package.markdown.lastPathComponent],
              let url = checkedURL(package.markdown.lastPathComponent, in: package),
              let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize, size > 0, size <= 8_388_608
        else { throw PromoFailure("当前版本的填写资料已移动、丢失或与应用不符，请重新生成本地资料。") }
        let data = try Data(contentsOf: url)
        guard let source = String(data: data, encoding: .utf8) else { throw PromoFailure("无法读取填写资料的 UTF-8 文本。") }
        let sections = parse(source)
        let candidates = Set(sections.flatMap(\.rows).filter { $0.kind == .link }.map(\.value))
        let available = candidates.filter { checkedURL($0, in: package) != nil }
        return Self(package: package, source: source, sections: sections, available: available, modified: StorePages.hash(data) != digest)
    }

    func localURL(_ relative: String) -> URL? { Self.checkedURL(relative, in: package) }

    /// Markdown is editable outside the app. Treat it only as text, never as
    /// authority to open an arbitrary app, web URL, file or symbolic link.
    static func checkedURL(_ relative: String, in package: ShippingPackage) -> URL? {
        let parts = relative.components(separatedBy: "/")
        guard package.manifest.files[relative] != nil, !relative.contains("\\"),
              !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }),
              relative.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        let folder = package.folder
        let url = folder.appending(path: relative)
        guard ["png", "jpeg", "jpg", "mp4", "mov", "md", "json", "html"].contains(url.pathExtension.lowercased()),
              url.resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().appending(path: relative).path,
              let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .linkCountKey]),
              info.isRegularFile == true, info.isSymbolicLink != true, info.linkCount == 1 else { return nil }
        return url
    }

    // Only interpret the small subset written by StoreListing and ShippingMediaIndex.
    // Values within a variable length fence remain verbatim, including Markdown syntax.
    static func parse(_ source: String) -> [Section] {
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var result: [Section] = []
        var section = Section(id: -1, title: "文档说明")
        var i = 0
        func append(_ kind: Row.Kind, _ value: String, label: String = "") {
            section.rows.append(Row(id: section.rows.count, label: label, value: value, kind: kind))
        }
        while i < lines.count {
            let line = lines[i]
            i += 1
            if line.trimmed.isEmpty || line.hasPrefix("# ") { continue }
            if line.hasPrefix("## ") {
                if !section.rows.isEmpty { result.append(section) }
                section = Section(id: i, title: String(line.dropFirst(3)).trimmed)
            } else if line.hasPrefix("### ") {
                let label = String(line.dropFirst(4)).trimmed
                while i < lines.count && lines[i].isEmpty { i += 1 }
                if i < lines.count, lines[i].hasPrefix("~~~"), lines[i].hasSuffix("text"),
                   lines[i].dropLast(4).allSatisfy({ $0 == "~" }) {
                    let fence = String(lines[i].dropLast(4))
                    i += 1
                    let start = i
                    while i < lines.count && lines[i] != fence { i += 1 }
                    append(.field, lines[start..<i].joined(separator: "\n"), label: label)
                    if i < lines.count { i += 1 }
                } else if i < lines.count && lines[i] == "—" {
                    append(.field, "", label: label)
                    i += 1
                } else {
                    append(.heading, label)
                }
            } else if let open = line.lastIndex(of: "["), let mid = line.range(of: "](", options: .backwards),
                      open < mid.lowerBound, line.hasSuffix(")"), mid.upperBound < line.endIndex {
                let value = String(line[mid.upperBound...].dropLast()).removingPercentEncoding ?? ""
                let name = String(line[line.index(after: open)..<mid.lowerBound])
                let prefix = String(line[..<open]).trimmingCharacters(in: CharacterSet(charactersIn: "-! ").union(.whitespaces))
                if line.hasPrefix("!["), section.rows.last?.value == value { continue }
                append(.link, value, label: prefix.isEmpty ? name : prefix)
            } else {
                append(.text, line)
            }
        }
        if !section.rows.isEmpty { result.append(section) }
        return result
    }
}
