import Foundation
import Security

/// Offline preflight of an operator-selected App Store IPA. Never runs the payload
/// or expands the archive into the filesystem. Apple validates all resources and
/// nested bundles at upload time.
enum StoreBinary {
    private static let archiveError = PromoFailure("IPA 结构异常、包含链接或有不安全路径。请用 Xcode 重新导出。")
    private static let signingError = PromoFailure("主程序签名无效。请使用 Apple Distribution 导出 App Store 分发包。")
    private static let profileError = PromoFailure("请重新导出带有有效 App Store 分发描述文件的 IPA。")

    static func validate(ipa: URL, listing: StoreListing) async throws {
        try Task.checkCancellation()
        guard ipa.isFileURL, ipa.pathExtension.lowercased() == "ipa",
            let props = try? ipa.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
            props.isRegularFile == true, props.isSymbolicLink == false, let bytes = props.fileSize,
            bytes > 4, bytes < 10_000_000_000
        else { throw PromoFailure("请选择本机导出的 .ipa 文件。") }
        let handle = try FileHandle(forReadingFrom: ipa)
        defer { try? handle.close() }
        guard try handle.read(upToCount: 4) == Data([0x50, 0x4b, 0x03, 0x04]) else { throw archiveError }
        let tmp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(
            at: tmp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: tmp) }

        let indexFile = tmp.appending(path: "index")
        try await read(ipa, to: indexFile, maxBytes: 24_000_000)
        let index = try Index(String(contentsOf: indexFile, encoding: .utf8))
        let bundle = tmp.appending(path: "Main.app")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: false)
        func copy(_ name: String, to url: URL, maxBytes: Int) async throws {
            let path = index.main + name
            guard let size = index.files[path], size > 0, size <= maxBytes else { throw archiveError }
            try await read(ipa, path: path, to: url, maxBytes: size)
            guard try url.resourceValues(forKeys: [.fileSizeKey]).fileSize == size else { throw archiveError }
        }

        let info = bundle.appending(path: "Info.plist")
        try await copy("Info.plist", to: info, maxBytes: 4_000_000)
        let plist = try dictionary(Data(contentsOf: info))
        let executable = try checkInfo(plist, listing: listing)
        guard index.files[index.main + "embedded.mobileprovision"] != nil else { throw profileError }
        let profile = tmp.appending(path: "profile")
        try await copy("embedded.mobileprovision", to: profile, maxBytes: 8_000_000)
        let decoded = try decodeProfile(Data(contentsOf: profile))
        let signature = bundle.appending(path: "_CodeSignature")
        try FileManager.default.createDirectory(at: signature, withIntermediateDirectories: false)
        try await copy(
            "_CodeSignature/CodeResources", to: signature.appending(path: "CodeResources"), maxBytes: 64_000_000)
        let binary = bundle.appending(path: executable)
        try await copy(executable, to: binary, maxBytes: 650_000_000)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: binary.path)
        try Task.checkCancellation()
        let signed = try signingInfo(bundle: bundle, id: listing.bundleID)
        try checkProfile(decoded, signing: signed, id: listing.bundleID)
    }

    /// Only list or write a single, literal member to stdout. Never pass a shell
    /// command or let a name in the zip choose the extraction destination.
    private static func read(_ ipa: URL, path: String? = nil, to destination: URL, maxBytes: Int) async throws {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar")
        process.environment = ["PATH": "/usr/bin:/bin", "LC_ALL": "en_US.UTF-8"]
        process.arguments = path.map { ["--no-recursion", "-xOf", ipa.path, "--", $0] } ?? ["-tvf", ipa.path]
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try Data().write(to: destination, options: .withoutOverwriting)
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        process.standardOutput = output
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        let deadline = ContinuousClock.now + .seconds(60)
        while process.isRunning {
            guard try output.offset() <= maxBytes, ContinuousClock.now < deadline else { throw archiveError }
            try await Task.sleep(for: .milliseconds(15))
        }
        guard process.terminationStatus == 0, try output.offset() <= maxBytes else { throw archiveError }
    }

    struct Index {
        var files: [String: Int] = [:]
        let main: String
        init(_ text: String) throws {
            var seen = Set<String>()
            var roots = Set<String>()
            for row in text.split(separator: "\n") {
                let columns = row.split(maxSplits: 8, whereSeparator: \.isWhitespace)
                guard columns.count == 9, let size = Int(columns[4]), size >= 0,
                    row.first == "-" || row.first == "d"
                else { throw archiveError }
                let path = String(columns[8])
                var segments = path.split(separator: "/", omittingEmptySubsequences: false)
                if row.first == "d", segments.last == "" { segments.removeLast() }
                guard !segments.isEmpty, segments.allSatisfy({ !$0.isEmpty && $0 != ".." && $0 != "." }),
                    !path.contains("\\"), !path.contains(":"), path.utf8.count <= 4096,
                    seen.insert(segments.joined(separator: "/").lowercased()).inserted
                else { throw archiveError }
                if segments.count >= 2, segments.first == "Payload", segments[1].hasSuffix(".app") {
                    let name = String(segments[1])
                    guard literal(name) else { throw archiveError }
                    roots.insert("Payload/" + name + "/")
                }
                if row.first == "-" { files[path] = size }
            }
            guard roots.count == 1, let root = roots.first, files[root + "Info.plist"] != nil else {
                throw archiveError
            }
            main = root
        }
    }

    private static func literal(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && name.utf8.count <= 255
            && name.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:?*[]").union(.controlCharacters)) == nil
    }

    static func checkInfo(_ plist: [String: Any], listing: StoreListing) throws -> String {
        for (key, expected, label) in [
            ("CFBundleIdentifier", listing.bundleID, "Bundle ID"),
            ("CFBundleShortVersionString", listing.version, "版本号"),
            ("CFBundleVersion", listing.build, "构建号"),
        ] {
            guard !expected.trimmed.isEmpty, plist[key] as? String == expected
            else { throw PromoFailure("IPA 的\(label)与待上架资料不一致，请核对所选构建。") }
        }
        guard plist["CFBundlePackageType"] as? String == "APPL",
            (plist["CFBundleSupportedPlatforms"] as? [String])?.contains("iPhoneOS") == true,
            let name = plist["CFBundleExecutable"] as? String, literal(name)
        else { throw PromoFailure("请选择导出的 iOS 真机应用主程序。") }
        return name
    }

    struct Signing {
        let team: String
        let entitlements: [String: Any]
        let certificate: Data
    }

    private static func signingInfo(bundle: URL, id: String) throws -> Signing {
        var code: SecStaticCode?
        var rule: SecRequirement?
        var details: CFDictionary?
        let requirement = "anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.4] exists"
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSDoNotValidateResources)
        guard SecStaticCodeCreateWithPath(bundle as CFURL, [], &code) == errSecSuccess, let code,
            SecRequirementCreateWithString(requirement as CFString, [], &rule) == errSecSuccess, let rule,
            SecStaticCodeCheckValidity(code, flags, rule) == errSecSuccess,
            SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &details)
                == errSecSuccess,
            let dict = details as? [CFString: Any], dict[kSecCodeInfoIdentifier] as? String == id,
            let team = dict[kSecCodeInfoTeamIdentifier] as? String,
            let entitlements = dict[kSecCodeInfoEntitlementsDict] as? [String: Any],
            let leaf = (dict[kSecCodeInfoCertificates] as? [SecCertificate])?.first
        else { throw signingError }
        return Signing(team: team, entitlements: entitlements, certificate: SecCertificateCopyData(leaf) as Data)
    }

    private static func dictionary(_ data: Data) throws -> [String: Any] {
        guard let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { throw archiveError }
        return dict
    }

    private static func decodeProfile(_ data: Data) throws -> [String: Any] {
        var decoder: CMSDecoder?
        var count = 0
        var status = CMSSignerStatus.unsigned
        var trust: SecTrust?
        var content: CFData?
        var name: CFString?
        guard CMSDecoderCreate(&decoder) == errSecSuccess, let decoder,
            data.withUnsafeBytes({ bytes in
                guard let base = bytes.baseAddress, !bytes.isEmpty else { return errSecParam }
                return CMSDecoderUpdateMessage(decoder, base, bytes.count)
            }) == errSecSuccess,
            CMSDecoderFinalizeMessage(decoder) == errSecSuccess,
            CMSDecoderGetNumSigners(decoder, &count) == errSecSuccess, count == 1,
            CMSDecoderCopySignerStatus(decoder, 0, SecPolicyCreateBasicX509(), false, &status, &trust, nil)
                == errSecSuccess,
            status == .valid, let trust, SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess,
            SecTrustEvaluateWithError(trust, nil),
            let certs = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
            let leaf = certs.first, let root = certs.last,
            SecCertificateCopyCommonName(leaf, &name) == errSecSuccess,
            (name as String?)?.contains("Provisioning Profile Signing") == true,
            (SecCertificateCopySubjectSummary(root) as String?)?.hasPrefix("Apple Root CA") == true,
            CMSDecoderCopyContent(decoder, &content) == errSecSuccess, let content
        else { throw profileError }
        return try dictionary(content as Data)
    }

    // https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles
    static func checkProfile(_ profile: [String: Any], signing: Signing, id: String) throws {
        guard let expiration = profile["ExpirationDate"] as? Date, expiration > Date(),
            profile["ProvisionedDevices"] == nil, profile["ProvisionsAllDevices"] == nil,
            let allowed = profile["Entitlements"] as? [String: Any],
            (profile["Platform"] as? [String])?.contains("iOS") == true,
            let prefixes = profile["ApplicationIdentifierPrefix"] as? [String],
            (profile["TeamIdentifier"] as? [String])?.contains(signing.team) == true,
            (profile["DeveloperCertificates"] as? [Data])?.contains(signing.certificate) == true,
            let app = allowed["application-identifier"] as? String,
            prefixes.contains(where: { !$0.isEmpty && app == $0 + "." + id }),
            allowed["com.apple.developer.team-identifier"] as? String == signing.team,
            allowed["get-task-allow"] as? Bool == false
        else { throw profileError }
        let entitlements = signing.entitlements
        guard entitlements["com.apple.developer.team-identifier"] as? String == signing.team,
            entitlements["application-identifier"] as? String == app,
            entitlements["get-task-allow"] as? Bool != true
        else { throw signingError }
    }
}
