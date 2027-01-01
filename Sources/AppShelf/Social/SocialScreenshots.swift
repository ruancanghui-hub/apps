import Foundation
import ImageIO

enum SocialScreenshots {
    private static let galleries: Set<String> = [
        "screenshot", "screenshots", "appscreenshots", "appstorescreenshots", "phonescreenshots",
        "seveninchscreenshots", "teninchscreenshots", "storescreenshots", "appstore", "playstore",
        "截图", "应用截图", "app截图", "商店截图", "应用商店截图", "上架截图", "宣传截图", "推广截图", "产品截图",
    ]
    private static let containers: Set<String> = [
        "ios", "android", "macos", "fastlane", "metadata", "images", "docs", "store", "marketing", "promo",
        "appstoreconnect", "googleplay", "推广", "推广素材", "商店", "商店素材", "上架", "上架素材", "宣传素材",
    ]

    /// Search the selected project only, even when the editor opens the parent Git tree.
    static func discover(in workspace: Workspace) async -> [URL] {
        let path = workspace.path
        let identity = PathTools.identity(path)
        guard !identity.isEmpty, workspace.identity.isEmpty || identity == workspace.identity, path != "/" else {
            return []
        }
        let root = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath()
        // Foundation may either remove or add /private for the two macOS system aliases.
        func canonical(_ value: String) -> String {
            value.hasPrefix("/tmp/") || value.hasPrefix("/var/") ? "/private" + value : value
        }
        guard canonical(root.path) == canonical(path) else { return [] }

        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey, .fileSizeKey]
        var remainingFolders = 96
        var results: [URL] = []
        func visit(_ folder: URL, depth: Int, gallery: Bool) {
            guard depth <= 8, remainingFolders > 0 else { return }
            remainingFolders -= 1
            guard
                let entries = try? FileManager.default.contentsOfDirectory(
                    at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
            else { return }
            let preferred = ["docs", "app_store_connect", "screenshots", "zh-hans"]
            let priority = depth < preferred.count ? preferred[depth] : ""
            for entry in entries.sorted(by: {
                let left = $0.lastPathComponent
                let right = $1.lastPathComponent
                let lhs = left.lowercased() == priority
                let rhs = right.lowercased() == priority
                if lhs != rhs { return lhs }
                return left.localizedStandardCompare(right) == .orderedAscending
            }) {
                guard !Task.isCancelled, results.count < 12 else { return }
                guard let info = try? entry.resourceValues(forKeys: keys), info.isSymbolicLink == false else {
                    continue
                }
                if info.isDirectory == true {
                    let name = entry.lastPathComponent.lowercased().filter { !" _-".contains($0) }
                    let isGallery = galleries.contains(name)
                    let isLocale =
                        entry.lastPathComponent.range(
                            of: #"^[a-z]{2,3}([-_][a-zA-Z0-9]{2,4}){0,2}$"#, options: .regularExpression) != nil
                    let device =
                        gallery && ["iphone", "ipad", "mac", "pixel", "手机", "平板"].contains(where: name.hasPrefix)
                    guard
                        isGallery || containers.contains(name) || device
                            || (isLocale && (gallery || folder.lastPathComponent == "android"))
                    else { continue }
                    visit(entry, depth: depth + 1, gallery: gallery || isGallery)
                } else if gallery, info.isRegularFile == true, let size = info.fileSize, size > 0,
                    size <= 40 * 1024 * 1024,
                    ["png", "jpg", "jpeg", "heic", "webp"].contains(entry.pathExtension.lowercased()),
                    let source = CGImageSourceCreateWithURL(entry as CFURL, nil), isScreenshot(source)
                {
                    results.append(entry)
                }
            }
        }
        visit(root, depth: 0, gallery: false)
        return Task.isCancelled ? [] : results
    }

    private static func isScreenshot(_ source: CGImageSource) -> Bool {
        guard let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int
        else { return false }
        // Exclude app icons, thumbnails and oversized artwork before decoding any pixels.
        return width != height && min(width, height) >= 200 && max(width, height) <= 8192
    }

    enum Failure: String, LocalizedError {
        case bundle = "请先在应用卡片中填写有效的 iOS 包标识。"
        case tools = "无法读取模拟器列表，请检查 Xcode 和命令行工具。"
        case noDevice = "请先在 Xcode 中启动一台 iOS 模拟器并安装此应用。"
        case multiple = "有多台 iOS 模拟器正在运行，请只保留要截图的那一台。"
        case notInstalled = "模拟器中找不到此应用，请核对包标识或先安装应用。"
        case launch = "无法打开模拟器中的应用，请在 Xcode 中检查运行状态。"
        case screenshot = "模拟器截图失败，请确认应用已显示后重试。"
        case write = "无法保存截图，请检查本地空间和目录权限。"
        case timeout = "模拟器响应超时，请等待启动完成后重试。"

        var errorDescription: String? { rawValue }
    }

    static func capture(bundleID: String, into file: URL) async throws {
        try await capture(bundleID: bundleID, into: file, delay: .milliseconds(1500), run: simctl)
    }

    static func capture(
        bundleID: String, into file: URL, delay: Duration, run: ([String], Failure) async throws -> Data
    ) async throws {
        let id = bundleID.trimmed
        guard id.utf8.count <= 255,
            id.range(of: #"^[a-zA-Z0-9][a-zA-Z0-9-]*(\.[a-zA-Z0-9][a-zA-Z0-9-]*)+$"#, options: .regularExpression)
                != nil
        else { throw Failure.bundle }
        guard file.isFileURL, !FileManager.default.fileExists(atPath: file.path) else { throw Failure.write }
        try Task.checkCancellation()
        let inventory = try await run(["list", "devices", "--json"], .tools)
        let device = try bootedDevice(in: inventory)
        _ = try await run(["get_app_container", device, id, "app"], .notInstalled)
        try Task.checkCancellation()
        // With no --terminate-running-process, launch foregrounds a running app
        // so the user can navigate to another screen between captures.
        _ = try await run(["launch", device, id], .launch)
        try await Task.sleep(for: delay)
        // Some Xcode versions interpret "-" as a literal filename. Always use a private scratch folder.
        let fm = FileManager.default
        let scratch = fm.temporaryDirectory.appending(path: UUID().uuidString)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: scratch) }
        let snapshot = scratch.appending(path: "screen.png")
        _ = try await run(["io", device, "screenshot", "--type=png", snapshot.path], .screenshot)
        try Task.checkCancellation()
        guard let png = try? Data(contentsOf: snapshot),
            let source = CGImageSourceCreateWithData(png as CFData, nil),
            CGImageSourceGetType(source) as String? == "public.png", isScreenshot(source),
            CGImageSourceGetStatus(source) == .statusComplete
        else { throw Failure.screenshot }
        do { try png.write(to: file, options: .withoutOverwriting) } catch { throw Failure.write }
    }

    private static func bootedDevice(in data: Data) throws -> String {
        struct Inventory: Decodable {
            struct Device: Decodable {
                let udid: UUID
                let state: String
                let isAvailable: Bool?
            }
            let devices: [String: [Device]]
        }
        guard let list = try? JSONDecoder().decode(Inventory.self, from: data) else { throw Failure.tools }
        let devices = list.devices.filter { $0.key.hasPrefix("com.apple.CoreSimulator.SimRuntime.iOS-") }
            .flatMap(\.value).filter { $0.state == "Booted" && $0.isAvailable != false }
        guard let device = devices.first else { throw Failure.noDevice }
        guard devices.count == 1 else { throw Failure.multiple }
        return device.udid.uuidString
    }

    private static func simctl(_ arguments: [String], failure: Failure) async throws -> Data {
        try Task.checkCancellation()
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["simctl"] + arguments
        process.environment = [
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory(),
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw Failure.tools }
        let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: timeout)
        defer { timeout.cancel() }
        let data: Data = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let output = pipe.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    continuation.resume(returning: output)
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
        try Task.checkCancellation()
        if process.terminationReason == .uncaughtSignal { throw Failure.timeout }
        guard process.terminationStatus == 0 else { throw failure }
        return data
    }
}
