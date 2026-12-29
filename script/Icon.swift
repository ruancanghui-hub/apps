import AppKit

let target = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
for dim in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = dim * scale
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let g = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.current = g
        g.cgContext.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
        let shape = NSBezierPath(roundedRect: NSRect(x: 86, y: 86, width: 852, height: 852), xRadius: 196, yRadius: 196)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -CGFloat(px) * 0.021)
        shadow.shadowBlurRadius = CGFloat(px) * 0.046
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
        shadow.set()
        NSColor.systemBlue.setFill()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()
        func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor {
            NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: 1)
        }
        NSGradient(colors: [rgb(99, 180, 255), rgb(37, 102, 247), rgb(30, 47, 182)])!.draw(in: shape, angle: -65)
        for (n, y) in [CGFloat(352), 505, 658].enumerated() {
            let tile = NSBezierPath()
            tile.move(to: NSPoint(x: 495, y: y + 133))
            tile.curve(
                to: NSPoint(x: 529, y: y + 133), controlPoint1: NSPoint(x: 506, y: y + 138),
                controlPoint2: NSPoint(x: 518, y: y + 138))
            tile.line(to: NSPoint(x: 788, y: y + 24))
            tile.curve(
                to: NSPoint(x: 788, y: y - 24), controlPoint1: NSPoint(x: 814, y: y + 13),
                controlPoint2: NSPoint(x: 814, y: y - 13))
            tile.line(to: NSPoint(x: 530, y: y - 136))
            tile.curve(
                to: NSPoint(x: 494, y: y - 136), controlPoint1: NSPoint(x: 519, y: y - 141),
                controlPoint2: NSPoint(x: 505, y: y - 141))
            tile.line(to: NSPoint(x: 236, y: y - 24))
            tile.curve(
                to: NSPoint(x: 236, y: y + 24), controlPoint1: NSPoint(x: 210, y: y - 13),
                controlPoint2: NSPoint(x: 210, y: y + 13))
            tile.close()
            NSGraphicsContext.saveGraphicsState()
            shadow.shadowColor = rgb(9, 35, 153).withAlphaComponent(0.38)
            shadow.set()
            [rgb(109, 176, 255), rgb(178, 219, 255), NSColor.white][n].setFill()
            tile.fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        g.flushGraphics()
        let file = "icon_\(dim)x\(dim)" + (scale == 1 ? "" : "@2x") + ".png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: target.appendingPathComponent(file))
    }
}
