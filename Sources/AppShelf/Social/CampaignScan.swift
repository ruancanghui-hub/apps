import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A directory read can stall while macOS waits for file access or a disconnected volume.
/// A task group would wait for even a cancelled open(2) before returning to the studio.
enum CampaignScan {
    static func read<T: Sendable>(
        within limit: Duration = .seconds(4), _ read: @escaping @Sendable () async -> T
    ) async -> T? {
        guard !Task.isCancelled else { return nil }
        let (values, continuation) = AsyncStream<T>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let reader = Task.detached(priority: .userInitiated) {
            let value = await read()
            if !Task.isCancelled { continuation.yield(value) }
            continuation.finish()
        }
        let timer = Task {
            try await Task.sleep(for: limit)
            continuation.finish()
        }
        defer {
            reader.cancel()
            timer.cancel()
            continuation.finish()
        }
        for await value in values { return value }
        return nil
    }

    static func suggestions(for product: Product, resource: PromoResource?) async -> (
        SocialBrief, CampaignDiscovery.Result
    )? {
        await read {
            let brief = await SocialMetadata.brief(for: product, resource: resource)
            guard !Task.isCancelled, let space = product.active else { return (brief, CampaignDiscovery.Result()) }
            return (brief, await CampaignDiscovery.discover(in: space))
        }
    }

    static func imageData(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let encoder = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(encoder, image, nil)
        return CGImageDestinationFinalize(encoder) ? data as Data : nil
    }
}
