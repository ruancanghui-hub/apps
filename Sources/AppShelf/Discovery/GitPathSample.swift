import Foundation

/// Keep a small excerpt of porcelain v2 without touching files. Status is in
/// Git order, not modification-time order. Keep that order within each rank.
struct GitPathSample {
    private static let limit = 8
    private static let excluded: Set<Substring> = [
        "build", "dist", "deriveddata", "node_modules", "pods", "xcuserdata", "generated", "vendor",
        "secrets", "credentials", "credentials.json", "google-services.json", "googleservice-info.plist",
        "key.properties", "local.properties", "secrets.plist", "id_rsa", "id_ed25519", "auth.json",
        "generatedpluginregistrant.swift", "generatedpluginregistrant.m", "generatedpluginregistrant.h",
    ]
    private static let excludedExtensions: Set<Substring> = [
        "key", "p8", "p12", "jks", "keystore", "pem", "pfx", "mobileprovision", "xcuserstate", "log", "o",
    ]
    private static let sourceExtensions: Set<Substring> = [
        "dart", "swift", "m", "mm", "h", "c", "cpp", "kt", "java", "js", "ts", "tsx", "jsx", "vue",
        "py", "rs", "go", "cs", "rb", "sh", "css", "html", "xib", "storyboard",
    ]

    private var ranked: [(rank: Int, path: String)] = []
    private let projectPrefix: String
    init(projectPrefix: String = "") { self.projectPrefix = projectPrefix }
    var paths: [String] { ranked.map(\.path) }

    mutating func consider(_ record: Data, fields: Int, conflict: Bool = false) {
        if ranked.count == Self.limit, let worst = ranked.last?.rank, worst <= (conflict ? 0 : 1) { return }
        // Stop splitting at the exact field count. Leading and embedded
        // spaces are legal in the path, which Git emits unquoted with -z.
        let parts = record.split(separator: 32, maxSplits: fields, omittingEmptySubsequences: false)
        guard parts.count == fields + 1, let bytes = parts.last, !bytes.isEmpty, bytes.count <= 512,
            let path = String(data: bytes, encoding: .utf8), !path.hasPrefix("/"), !path.contains("//"),
            path.hasPrefix(projectPrefix),
            path.rangeOfCharacter(from: CharacterSet.controlCharacters.union(.newlines)) == nil
        else { return }
        let segments = path.lowercased().split(separator: "/")
        guard let file = segments.last,
            !segments.contains(where: { $0.hasPrefix(".") || Self.excluded.contains($0) }),
            !file.hasSuffix(".g.dart"), !file.hasSuffix(".freezed.dart"), !file.hasSuffix(".generated.swift")
        else { return }
        let ext = file.lastIndex(of: ".").map { file[file.index(after: $0)...] } ?? ""
        guard !Self.excludedExtensions.contains(ext) else { return }
        let rank = conflict ? 0 : Self.sourceExtensions.contains(ext) ? 1 : path.hasSuffix("/") ? 3 : 2
        let index = ranked.firstIndex { $0.rank > rank } ?? ranked.count
        guard index < Self.limit, !ranked.contains(where: { $0.path == path }),
            !ToolInstallation.containsSensitiveText(path)
        else { return }
        ranked.insert((rank, path), at: index)
        if ranked.count > Self.limit { ranked.removeLast() }
    }
}
