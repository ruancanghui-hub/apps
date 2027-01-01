import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

extension StoreMedia {
    // App Review screenshots use a supported screen size, not the square IAP promotional artwork.
    // https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/
    private static let reviewSizes: Set<String> = [
        "1398x2034", "2007x2853", "1260x2736", "1290x2796", "1320x2868", "1284x2778", "1242x2688",
        "1179x2556", "1206x2622", "1170x2532", "1125x2436", "1080x2340", "1242x2208", "750x1334",
        "640x1096", "640x1136", "600x1136", "640x920", "640x960", "600x960",
        "2064x2752", "2048x2732", "1488x2266", "1512x2316", "1668x2420", "1668x2388", "1640x2360",
        "1668x2224", "1536x2008", "1536x2048", "1496x2048", "768x1004", "768x1024", "748x1024",
    ]

    static func validateReviewScreenshot(_ url: URL) throws {
        try verifyFile(url, extensions: ["png", "jpg", "jpeg"], limit: 64 * 1024 * 1024)
        let size = try dimensions(url)
        let key = "\(Int(min(size.width, size.height)))x\(Int(max(size.width, size.height)))"
        guard reviewSizes.contains(key) else {
            throw PromoFailure("审核截图尺寸不符。请使用商品购买界面原图，例如 1206×2622 或 2064×2752。")
        }
        let type = url.pathExtension.lowercased() == "png" ? UTType.png : UTType.jpeg
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
            CGImageSourceGetType(src) as String? == type.identifier,
            let image = CGImageSourceCreateImageAtIndex(
                src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
            CGImageSourceGetStatus(src) == .statusComplete,
            [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        else { throw PromoFailure("请使用无透明通道的完整 PNG 或 JPEG 截图。") }
    }

    static func validateScreenshot(_ url: URL) throws {
        try validateReviewScreenshot(url)
        let size = try dimensions(url)
        guard let device = Device(size), device.screenshot == size else {
            throw PromoFailure("上架包内截图须为标准化的 iPhone 或 iPad 截图，请重新生成。")
        }
    }

    static func dimensions(_ url: URL) throws -> CGSize {
        try verifyFile(url, extensions: ["png", "jpg", "jpeg", "heic", "heif", "webp"], limit: 64 * 1024 * 1024)
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(src) == 1,
            let type = CGImageSourceGetType(src) as String?,
            [UTType.jpeg, .png, .heic, .heif, .webP].contains(where: { $0.identifier == type }),
            let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
            let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
            (1...8192).contains(w), (1...8192).contains(h), w * h <= 32_000_000
        else { throw PromoFailure("截图无法读取，请重新选择 PNG 或 JPEG 文件。") }
        let rotate = (props[kCGImagePropertyOrientation] as? Int ?? 1) > 4
        return CGSize(width: rotate ? h : w, height: rotate ? w : h)
    }

    static func renderScreenshot(_ source: URL, app: String, caption: String, size: CGSize, into dest: URL) throws {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(max(size.width, size.height)),
        ]
        guard let src = CGImageSourceCreateWithURL(source as CFURL, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary),
            CGImageSourceGetStatus(src) == .statusComplete,
            let canvas = CGContext(
                data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                bytesPerRow: 0, space: SocialArtwork.colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw PromoFailure("无法读取截图或创建商店宣传图画布。") }
        let bounds = CGRect(origin: .zero, size: size)
        canvas.setFillColor(CGColor(gray: 1, alpha: 1))
        canvas.fill(bounds)
        canvas.interpolationQuality = .high
        var region = bounds
        if !caption.isEmpty {
            let edge = min(size.width, size.height)
            let landscape = size.width > size.height
            let margin = edge * 0.055
            let head = edge * (landscape ? 0.18 : 0.30)
            let colors =
                [
                    CGColor(red: 0.03, green: 0.09, blue: 0.18, alpha: 1),
                    CGColor(red: 0.08, green: 0.23, blue: 0.38, alpha: 1),
                ] as CFArray
            if let gradient = CGGradient(colorsSpace: SocialArtwork.colorSpace, colors: colors, locations: [0, 1]) {
                canvas.drawLinearGradient(
                    gradient, start: CGPoint(x: 0, y: size.height),
                    end: CGPoint(x: size.width, y: 0), options: [])
            }
            if !app.trimmed.isEmpty {
                try writeLine(
                    app.trimmed, weight: "SFProDisplay-Medium", fontSize: edge * 0.034,
                    center: CGPoint(x: size.width / 2, y: size.height - margin),
                    width: size.width - 2 * margin, alpha: 0.78, context: canvas)
            }
            try writeLine(
                caption, weight: "SFProDisplay-Bold", fontSize: edge * (landscape ? 0.067 : 0.082),
                center: CGPoint(x: size.width / 2, y: size.height - head * 0.65),
                width: size.width - 2 * margin, alpha: 1, context: canvas)
            region = CGRect(x: margin, y: margin, width: size.width - 2 * margin, height: size.height - head - margin)
            canvas.setShadow(
                offset: CGSize(width: 0, height: -edge * 0.012), blur: edge * 0.026,
                color: CGColor(gray: 0, alpha: 0.38))
        }
        // Aspect-fit the entire capture. Do not crop out status bars, safe areas or app controls.
        let factor = min(region.width / CGFloat(image.width), region.height / CGFloat(image.height))
        let width = (CGFloat(image.width) * factor).rounded()
        let height = (CGFloat(image.height) * factor).rounded()
        canvas.draw(
            image,
            in: CGRect(
                x: (region.midX - width / 2).rounded(), y: (region.midY - height / 2).rounded(),
                width: width, height: height))
        guard let result = canvas.makeImage(),
            let output = CGImageDestinationCreateWithURL(dest as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw PromoFailure("商店截图无法写入。") }
        CGImageDestinationAddImage(output, result, nil)
        guard CGImageDestinationFinalize(output) else { throw PromoFailure("商店截图导出失败。") }
    }

    private static func writeLine(
        _ string: String, weight: String, fontSize: CGFloat, center: CGPoint, width: CGFloat, alpha: CGFloat,
        context: CGContext
    ) throws {
        guard string.count <= 120, string.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw PromoFailure("宣传图标题过长或有换行，请精简为单行。")
        }
        for scale in stride(from: 1.0, through: 0.40, by: -0.05) {
            let font = CTFontCreateWithName(weight as CFString, fontSize * scale, nil)
            let attrs: [NSAttributedString.Key: Any] = [
                .init(kCTFontAttributeName as String): font,
                .init(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: alpha),
            ]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attrs))
            let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            if bounds.width <= width {
                context.textPosition = CGPoint(x: center.x - bounds.midX, y: center.y - bounds.midY)
                CTLineDraw(line, context)
                return
            }
        }
        throw PromoFailure("宣传图标题放不下，请精简标题。")
    }
}
