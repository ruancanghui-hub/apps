import CoreGraphics
import CoreText
import Foundation

/// Title and handwriting plates are rasterized once, at print size. The Metal kernel
/// applies the same burn mask to the handwriting and to the actual sheet beneath it.
struct PaperType {
    let direction: PaperDirection
    private let handwriting: CGFont?

    init(direction: PaperDirection, font: Data?) {
        self.direction = direction
        handwriting = font.flatMap { CGDataProvider(data: $0 as CFData) }.flatMap(CGFont.init)
    }

    private func plate(width: Int, height: Int, draw: (CGContext) -> Void) throws -> CGImage {
        guard
            let c = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: SocialArtwork.colorSpace, bitmapInfo: SocialArtwork.bitmapInfo)
        else { throw CocoaError(.fileWriteUnknown) }
        c.scaleBy(x: CGFloat(width) / 1080, y: CGFloat(width) / 1080)
        draw(c)
        guard let image = c.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return image
    }

    // All distances are in a 1080-wide, top-origin layout. Use actual ink bounds for optical alignment.
    private func type(
        _ c: CGContext, _ text: String, _ face: String, _ point: CGFloat, _ x: CGFloat, _ y: CGFloat,
        _ rgb: Int, width: CGFloat = 910, center: Bool = false, kern: CGFloat = 0, slant: CGFloat = 0
    ) {
        var matrix = CGAffineTransform(a: 1, b: 0, c: slant, d: 1, tx: 0, ty: 0)
        let font: CTFont
        if face == "hand", let handwriting {
            font = CTFontCreateWithGraphicsFont(handwriting, point, &matrix, nil)
        } else {
            font = CTFontCreateWithName((face == "hand" ? "Kaiti SC" : face) as CFString, point, &matrix)
        }
        let color = CGColor(
            srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: 1)
        let attr =
            [
                kCTFontAttributeName: font, kCTForegroundColorAttributeName: color, kCTKernAttributeName: kern,
                kCTStrokeWidthAttributeName: (point > 90 && direction.seed == 1 && face != "hand" ? -3.6 : 0.0),
            ] as CFDictionary
        let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, attr))
        let rect = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds, .excludeTypographicLeading])
        let scale = min(1, width / max(1, rect.width))
        c.saveGState()
        c.translateBy(x: x, y: CGFloat(c.height) * 1080 / CGFloat(c.width) - y)
        c.scaleBy(x: scale, y: scale)
        c.textPosition = CGPoint(x: -(center ? rect.midX : rect.minX), y: -rect.midY)
        CTLineDraw(line, c)
        c.restoreGState()
    }

    func notes() throws -> CGImage {
        try plate(width: 1800, height: 1836) { c in
            let casual = direction.seed == 2
            type(
                c, direction.task, "hand", casual ? 101 : 96, 524, casual ? 128 : 181, 0x30241F, width: 830,
                center: true)
            type(c, direction.otherNotes[0], "hand", 92, 520, 551, 0x37413F, width: 835, center: true)
            type(c, direction.otherNotes[1], "hand", 101, 525, 917, 0x513127, width: 812, center: true)
        }
    }

    func overlay(index i: Int) throws -> CGImage {
        try plate(width: 2160, height: 3840) { c in
            let serif = "Baskerville"
            let ink = 0x352119
            let cream = 0xFFF6E6
            let mono = "Menlo-Bold"
            let heading = direction.heading[i]
            let caption = direction.caption[i]
            switch direction.seed {
            case 1:
                let impact = "PingFangSC-Semibold"
                let accent = 0xFF9141
                type(c, heading, impact, 113, 83, 228, cream, width: 840, kern: -3, slant: 0.13)
                type(
                    c, direction.accent[i], impact, i == 2 ? 112 : 151, 68, 399, accent, width: 875, kern: -4,
                    slant: 0.13)
                type(
                    c, caption,
                    "PingFangSC-Semibold", 50, 520, 1673, cream, width: 840, center: true, kern: 2)
                type(
                    c, direction.brand, "AvenirNext-HeavyItalic", 50, 883, 193, cream, width: 250, center: true,
                    kern: -1.7)
            case 2:
                type(
                    c, heading, "hand", i == 2 ? 96 : 124, 514, i == 2 ? 257 : 282, ink, width: 862, center: true,
                    slant: 0.04)
                type(c, caption, "hand", 59, 514, 1650, ink, width: 853, center: true)
                type(c, direction.brand, "Baskerville-SemiBoldItalic", 58, 520, 1758, 0xFFF1CE, center: true)
                if i == 0 { type(c, "\(direction.count - 1) 片", "hand", 61, 517, 476, 0xB4441D, center: true) }
            case 3:
                type(c, "0\(i+1)   /   04", "Menlo-Bold", 33, 79, 164, 0x83F4E8, kern: 3)
                type(c, direction.brand.uppercased(), mono, 33, 787, 164, 0xD7E4E5, width: 193, kern: 4)
                type(c, heading, "AvenirNextCondensed-Heavy", 147, 72, 307, 0xF6F9F5, width: 893, kern: -2)
                type(c, direction.accent[i], "AvenirNext-Bold", 70, 76, 1552, 0xFAFAEE, width: 880, kern: -2)
                type(c, caption, "AvenirNext-Medium", 46, 79, 1654, 0xBED4DB, width: 884)
            default:
                let h = i == 3 ? 216.0 : 236.0
                type(c, heading, serif, 123, 521, h, ink, width: 870, center: true, kern: -2.3)
                type(
                    c, direction.accent[i], "Baskerville-Italic", 137, 516, h + 144, 0x8C3B1D, width: 870, center: true,
                    kern: -2.3)
                type(c, caption, serif, 54, 522, 1623, ink, width: 900, center: true)
                type(c, direction.brand, "Baskerville-SemiBold", 63, 523, 1746, ink, center: true, kern: -1)
            }
        }
    }
}
