import CoreGraphics
import Foundation

extension MotionType {
    /// A sample composition for actions implemented by a painter rather than an
    /// image asset. The same motif is passed between input, layout and export.
    func illustration(variant: Int) throws -> CGImage {
        let isInput = shot.effect == .typing
        let isLandscape = shot.effect == .develop
        let en = cut.style == 1 || cut.style == 3
        let choices =
            en
            ? ["After the rain", "One quiet morning", "A hill in bloom", "Last light"]
            : ["雨停之后", "清晨的山谷", "山花开了", "最后一束光"]
        let subject = choices[cut.style]
        let baseline = cut.brand.unicodeScalars.reduce(0) { ($0 + Int($1.value)) % 283 }
        let theme = (cut.style + variant + baseline) % 4
        let palette = [
            [0xF6D7B7, 0xED8C54, 0x8B4350, 0x4D293B, 0x291F34],
            [0xF9EAC8, 0xB9BDA0, 0x6E9287, 0x386E71, 0x103A47],
            [0xF2D6CD, 0xEA888D, 0xBC617A, 0x673D63, 0x2D2344],
            [0xFCE9BC, 0xF9B967, 0xE46A44, 0x5F3D48, 0x192F42],
        ][theme]
        func ink(_ hex: Int, _ opacity: CGFloat = 1) -> CGColor {
            CGColor(
                srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255,
                alpha: opacity)
        }
        let size = isInput ? 1200 : 1500
        return try canvas(1500, size) { c in
            if isInput {
                type(c, subject, en ? "Baskerville-Italic" : "Kaiti SC", 122, 375, 300, 684, 0xFFF2CF, kern: 2, bold: 1)
                return
            }
            let neutral = 0xFFFAEC
            c.setFillColor(ink(neutral))
            c.fill(CGRect(x: 0, y: 0, width: 750, height: 750))
            c.saveGState()
            let top: CGFloat = isLandscape ? 750 : 710
            let bottom: CGFloat = isLandscape ? 0 : 199
            let margin: CGFloat = isLandscape ? 0 : 40
            c.clip(to: CGRect(x: margin, y: bottom, width: 750 - margin * 2, height: top - bottom))
            c.setFillColor(ink(palette[0]))
            c.fill(CGRect(x: 0, y: 0, width: 750, height: 750))
            let sunX = CGFloat(170 + (baseline + theme * 37) % 370)
            let sunY = top - (top - bottom) * 0.32
            for j in 0..<9 {
                let r: CGFloat = 86 + CGFloat(j) * 23
                c.setFillColor(ink(neutral, j == 0 ? 1 : 0.075))
                c.fillEllipse(in: CGRect(x: sunX - r, y: sunY - r, width: r * 2, height: r * 2))
            }
            let phase = Double(baseline + variant * 37)
            for j in 1...4 {
                let z = Double(j)
                let path = CGMutablePath()
                path.move(to: .zero)
                for i in 0...420 {
                    let x = Double(i) * 1.8
                    let bend = sin(x / 112 + z + phase) * 0.104 + cos(x / 47 + phase + z * 4) * 0.052
                    let crags = sin(x / 4.1 + z) * 0.006 + cos(x / 10.1 + phase) * 0.013 + sin(x * 7.3) * 0.004
                    let h = 0.722 - z * 0.137 + bend + crags
                    path.addLine(to: CGPoint(x: x, y: Double(bottom) + h * Double(top - bottom)))
                }
                path.addLine(to: CGPoint(x: 756, y: 0))
                path.closeSubpath()
                c.setFillColor(ink(palette[j]))
                c.addPath(path)
                c.fillPath()
            }
            for i in 0..<64 {
                let x = CGFloat((baseline + i * 91) % 740)
                let h = CGFloat((i * 479 + baseline) % 85) + 17
                let path = CGMutablePath()
                path.move(to: CGPoint(x: x - 12, y: bottom))
                path.addLine(to: CGPoint(x: x, y: bottom + h))
                path.addLine(to: CGPoint(x: x + 8, y: bottom))
                c.setFillColor(ink(palette[4]))
                c.addPath(path)
                c.fillPath()
            }
            c.setStrokeColor(ink(palette[4], 0.84))
            c.setLineWidth(3)
            for i in 0..<3 {
                let x = CGFloat(159 + i * 45)
                let y = top - CGFloat(120 + i * 16 + (i % 2) * 25)
                c.move(to: CGPoint(x: x - 14, y: y + 4))
                c.addQuadCurve(to: CGPoint(x: x, y: y - 5), control: CGPoint(x: x - 5, y: y + 5))
                c.addQuadCurve(to: CGPoint(x: x + 15, y: y + 4), control: CGPoint(x: x + 7, y: y + 6))
                c.strokePath()
            }
            c.restoreGState()
            if !isLandscape {
                type(
                    c, subject, en ? "Baskerville-Italic" : "Kaiti SC", 92, 375, 622, 640, palette[4], kern: 1.4,
                    bold: 1)
                type(c, cut.brand.uppercased(), "AvenirNext-DemiBold", 22, 375, 699, 554, palette[3], kern: 5)
            }
        }
    }
}
