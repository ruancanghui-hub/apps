import CryptoKit
import Darwin
import Foundation
import ImageIO
import Observation
import UniformTypeIdentifiers

/// Only an icon's pixels are observed. A newly mounted card can read a warm image
/// synchronously without clearing it or scheduling a trip to a background actor.
@MainActor @Observable
final class IconSlot {
    let path: String
    fileprivate(set) var image: CGImage?
    @ObservationIgnored fileprivate var stamp: IconStamp?
    @ObservationIgnored fileprivate var checked: ContinuousClock.Instant?
    @ObservationIgnored fileprivate var pending: Task<Void, Never>?
    @ObservationIgnored fileprivate var access: UInt64 = 0

    fileprivate init(_ path: String) { self.path = path }
}

@MainActor
final class IconCache {
    static let shared: IconCache = {
        #if DEBUG
            if let path = ProcessInfo.processInfo.environment["APPSHELF_TEST_DIRECTORY"], path.hasPrefix("/") {
                return IconCache(directory: URL(fileURLWithPath: path).appendingPathComponent("TestIcons"))
            }
        #endif
        return IconCache()
    }()
    private let disk: IconDisk
    private let source = IconSource()
    private var slots: [String: IconSlot] = [:]
    private var clock: UInt64 = 0
    private var catalog = Set<String>()
    private var cleanup: Task<Void, Never>?
    private let limit: Int

    init(directory: URL? = nil, limit: Int = 96) {
        disk = IconDisk(
            folder: directory
                ?? URL.cachesDirectory
                .appending(path: "local.appshelf.desktop/Icons-v1", directoryHint: .isDirectory))
        self.limit = max(1, limit)
    }

    func slot(for path: String) -> IconSlot {
        clock &+= 1
        if let slot = slots[path] {
            slot.access = clock
            return slot
        }
        if slots.count >= limit, let oldest = slots.values.min(by: { $0.access < $1.access }) {
            slots.removeValue(forKey: oldest.path)
        }
        let slot = IconSlot(path)
        slot.access = clock
        slots[path] = slot
        return slot
    }

    /// Only persisted products may leave thumbnails on disk. Previews stay in memory.
    func prepare(_ paths: [String], force: Bool = false) {
        let live = Set(paths.filter { $0.hasPrefix("/") })
        if cleanup == nil || live != catalog {
            for removed in catalog.subtracting(live) {
                slots.removeValue(forKey: removed)?.pending?.cancel()
            }
            for added in live.subtracting(catalog) {
                // A previously previewed icon now needs a persistent copy.
                slots[added]?.checked = nil
            }
            catalog = live
            cleanup?.cancel()
            cleanup = Task(priority: .utility) { await disk.retainOnly(live) }
        }
        // Keep a bounded working set for large catalogs. Visible cards also request
        // their own slots independently, including cards outside this prefix.
        var upcoming = Set(paths.lazy.filter { !$0.isEmpty }.prefix(min(limit, 64)))
        for slot in slots.values where live.contains(slot.path) && !upcoming.contains(slot.path) {
            request(slot, force: force)
        }
        for path in paths where upcoming.remove(path) != nil {
            request(slot(for: path), force: force)
        }
    }

    @discardableResult
    func request(_ slot: IconSlot, force: Bool = false) -> Task<Void, Never>? {
        if let pending = slot.pending { return pending }
        guard slot.path.hasPrefix("/"), !slot.path.contains("\0") else { return nil }
        let retry: Duration = slot.image == nil ? .seconds(5) : .seconds(60)
        if !force, let date = slot.checked, date.duration(to: .now) < retry { return nil }
        let task = Task(priority: .utility) {
            defer { slot.pending = nil }
            let path = slot.path
            // Restore before touching the source. A slow disk or a pending folder
            // permission must not block other cards' reads from the thumbnail cache.
            if slot.image == nil, let saved = await disk.read(path), !Task.isCancelled {
                slot.image = saved.image
                slot.stamp = saved.stamp
            }
            guard !Task.isCancelled else { return }
            let fresh = await source.read(path, unless: slot.stamp)
            guard !Task.isCancelled else { return }
            slot.checked = .now
            if let fresh {
                slot.stamp = fresh.stamp
                slot.image = fresh.image
                if catalog.contains(path) { await disk.write(fresh, for: path) }
            } else if catalog.contains(path), let image = slot.image, let stamp = slot.stamp {
                await disk.ensureStored(IconValue(stamp: stamp, image: image), for: path)
            }
        }
        slot.pending = task
        return task
    }
}

private struct IconStamp: Codable, Equatable, Sendable {
    let device: Int32
    let inode: UInt64
    let bytes: Int64
    let seconds: Int
    let nanoseconds: Int

    init?(_ path: String) {
        var info = stat()
        guard path.withCString({ fstatat(AT_FDCWD, $0, &info, 0) }) == 0,
            info.st_mode & S_IFMT == S_IFREG
        else { return nil }
        device = info.st_dev
        inode = info.st_ino
        bytes = info.st_size
        seconds = info.st_mtimespec.tv_sec
        nanoseconds = info.st_mtimespec.tv_nsec
    }
}

private struct IconValue: Sendable {
    let stamp: IconStamp
    let image: CGImage
}

private actor IconSource {
    func read(_ path: String, unless previous: IconStamp?) -> IconValue? {
        guard !Task.isCancelled, let stamp = IconStamp(path), stamp != previous else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 128,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        let url = URL(fileURLWithPath: path) as CFURL
        guard let source = CGImageSourceCreateWithURL(url, [kCGImageSourceShouldCache: false] as CFDictionary),
            !Task.isCancelled, let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        return IconValue(stamp: stamp, image: image)
    }
}

/// The key is a digest of the local path. One atomic record holds the source
/// fingerprint and a metadata-free, resized PNG. Cache loss is always recoverable.
private actor IconDisk {
    private struct Record: Codable {
        let stamp: IconStamp
        let png: Data
    }

    let folder: URL
    init(folder: URL) { self.folder = folder }

    private func file(_ path: String) -> URL {
        let digest = SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(digest + ".icon")
    }

    func read(_ path: String) -> IconValue? {
        guard let data = try? Data(contentsOf: file(path)), data.count < 512 * 1024,
            let record = try? PropertyListDecoder().decode(Record.self, from: data),
            let source = CGImageSourceCreateWithData(record.png as CFData, nil),
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = props[kCGImagePropertyPixelWidth] as? Int, width <= 128,
            let height = props[kCGImagePropertyPixelHeight] as? Int, height <= 128,
            let image = CGImageSourceCreateImageAtIndex(
                source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { return nil }
        return IconValue(stamp: record.stamp, image: image)
    }

    func ensureStored(_ value: IconValue, for path: String) {
        if !FileManager.default.fileExists(atPath: file(path).path) { write(value, for: path) }
    }

    func write(_ value: IconValue, for path: String) {
        let png = NSMutableData()
        guard !Task.isCancelled,
            let target = CGImageDestinationCreateWithData(
                png, UTType.png.identifier as CFString, 1, nil)
        else { return }
        CGImageDestinationAddImage(target, value.image, nil)
        guard CGImageDestinationFinalize(target), !Task.isCancelled else { return }
        let data = try? PropertyListEncoder().encode(Record(stamp: value.stamp, png: png as Data))
        try? FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? data?.write(to: file(path), options: .atomic)
    }

    func retainOnly(_ paths: Set<String>) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        let keep = Set(paths.map { file($0).lastPathComponent })
        for url in files where url.pathExtension == "icon" && !keep.contains(url.lastPathComponent) {
            guard !Task.isCancelled else { return }
            try? fm.removeItem(at: url)
        }
    }
}
