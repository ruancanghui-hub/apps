import CoreGraphics
import CoreText
import Foundation

/// A reusable scene. Text shaping, image sampling, gradients and shadows are laid
/// out once; each movie frame composites these layers with the live footage.
struct CampaignArtwork {
    /// A still for a landscape promotion. Keep the title and icon together in
    /// the central crop of a wide header, away from the controls at its edges.
    static func banner(icon: CGImage, title: String, subtitle: String, header: Bool) throws -> CGImage {
        let size = header ? CGSize(width: 3840, height: 1646) : CGSize(width: 1920, height: 1280)
        let bounds = CGRect(origin: .zero, size: size)
        let style: CampaignStyle = header ? .night : .calm
        let palette = CampaignPalette(source: nil, icon: icon, style: style, platform: .x)
        let type = CampaignType(palette: palette, style: style)
        let frame = CGRect(x: header ? 2200 : 1150, y: bounds.midY - (header ? 260 : 300),
                           width: header ? 520 : 600, height: header ? 520 : 600)
        let card = try CampaignCard(image: icon, name: title, frame: frame, index: 0, palette: palette, isIcon: true)
        return try surface(size) { canvas in
            palette.backdrop(in: canvas, bounds: bounds, stage: frame.insetBy(dx: -280, dy: -280),
                             art: nil, style: style, index: header ? 0 : 1)
            card.draw(in: canvas, stage: frame, entrance: 0, drift: 0)
            let left: CGFloat = header ? 1120 : 148
            let width = frame.minX - left - 100
            let y = bounds.midY + (subtitle.isEmpty ? 0 : 100)
            type.draw(title, in: CGRect(x: left, y: y - 180, width: width, height: 360),
                      canvas: canvas, size: 164, lines: 2, centered: false, display: true)
            if !subtitle.isEmpty {
                type.draw(subtitle, in: CGRect(x: left, y: bounds.midY - 280, width: width, height: 164),
                          canvas: canvas, size: 63, lines: 2, centered: false, display: false)
            }
        }
    }

    let film: CampaignFilm?
    var size: CGSize { bounds.size }
    private let bounds: CGRect
    private let stage: CGRect
    private let background: CGImage
    private let copy: CGImage
    private let cards: [CampaignCard]
    private let palette: CampaignPalette
    private let sparks: [Spark]
    private let flare: CGImage
    private let style: CampaignStyle
    private let immersive: Bool
    private let dial: Bool

    init(
        size: CGSize, platform: SocialPlatform, name: String, icon: CGImage?, images: [CGImage],
        isArtwork: Bool, scene: CampaignScene, index: Int, style: CampaignStyle, hasRecording: Bool = false,
        videoSize: CGSize? = nil, continuous: Bool = false, motion: CampaignMotion? = nil, changed: CGPoint? = nil
    ) throws {
        let w = size.width
        let h = size.height
        guard w > 0, h > 0, w <= 8192, h <= 8192 else { throw PromoFailure("无效的推广画幅。") }
        let area = CGRect(origin: .zero, size: size)
        let tall = h > w
        let primary = images.first
        let art = isArtwork && primary != nil && (scene.layout == .hero || scene.layout == .finale)
        let theme = CampaignPalette(source: primary, icon: icon, style: style, platform: platform)
        let detail = scene.detail.trimmingCharacters(in: .whitespacesAndNewlines)
        let short = h / w > 1.6
        let banner = !tall && detail.isEmpty && primary.map { $0.width > $0.height } == true
        let below =
            tall && platform.captionBelow(at: index) && !detail.isEmpty && !art && primary != nil && videoSize != nil
        let stage: CGRect
        if below {
            stage = CGRect(
                x: w * 0.074, y: h * (short ? 0.402 : 0.353), width: w * 0.83, height: h * (short ? 0.433 : 0.498))
        } else if short {
            stage = CGRect(x: w * 0.071, y: h * 0.133, width: w * 0.822, height: h * (detail.isEmpty ? 0.54 : 0.455))
        } else if tall {
            stage = CGRect(x: w * 0.058, y: h * 0.051, width: w * 0.884, height: h * (detail.isEmpty ? 0.602 : 0.505))
        } else if banner {
            stage = CGRect(x: w * 0.06, y: h * 0.065, width: w * 0.88, height: h * 0.65)
        } else {
            stage = CGRect(x: w * 0.505, y: h * 0.067, width: w * 0.45, height: h * 0.866)
        }
        self.bounds = area
        self.stage = stage
        self.palette = theme
        self.style = style
        self.immersive = art
        let textOnly = images.isEmpty && !hasRecording
        let spotlight = textOnly && index == 2
        let phrase = scene.headline + " " + detail
        let number =
            textOnly && index == 1
            ? phrase.range(
                of: #"(?<![\d.,])\d{1,3}(?=\s*(?:[- ]?(?:minute|second|hour|day)s?\b|秒|分钟|小时|天))"#,
                options: [.regularExpression, .caseInsensitive]
            ).map { String(phrase[$0]) } : nil
        self.dial = number != nil
        let useFilm = videoSize != nil && CampaignFilm.available
        background = try surface(useFilm ? CGSize(width: 1, height: 1) : size) { context in
            guard !useFilm else { return }
            theme.backdrop(
                in: context, bounds: area, stage: stage,
                art: art ? primary : nil, style: style, index: index)
        }
        copy = try surface(size) { context in
            let type = CampaignType(palette: theme, style: style, platform: platform)
            type.titles(
                in: context, bounds: area, name: name, icon: icon,
                headline: scene.headline, detail: detail, layout: scene.layout, spotlight: spotlight, banner: banner,
                below: below)
            if let number {
                let unit = min(stage.width, stage.height)
                type.draw(
                    number, in: stage.square(unit * 0.58), canvas: context, size: unit * 0.42, lines: 1, centered: true,
                    display: true)
            }
        }
        if let videoSize, useFilm {
            var plates = images
            if textOnly && !spotlight && number == nil {
                if let icon {
                    plates = [icon]
                } else {
                    let badge = CGRect(x: 0, y: 0, width: 1024, height: 1024)
                    plates = [
                        try surface(badge.size) { canvas in
                            gradient(
                                canvas, from: .zero, to: CGPoint(x: 768, y: 1024), colors: [theme.base, theme.glow])
                            CampaignType(palette: theme, style: style).draw(
                                String(name.trimmed.prefix(1)).uppercased(), in: badge.insetBy(dx: 100, dy: 100),
                                canvas: canvas, size: 720, lines: 1, centered: true, display: true)
                        }
                    ]
                }
            }
            film = try CampaignFilm(
                videoSize: videoSize, stage: stage, platform: platform, type: copy, plates: plates, scene: scene,
                index: index, style: style, tint: theme.glow, immersive: art, icon: images.isEmpty,
                dial: number != nil, continuous: continuous, paper: motion?.paper ?? false, changed: changed)
            cards = []
            sparks = []
            flare = background
            return
        }
        film = nil
        if art || spotlight || number != nil {
            cards = []
        } else if images.isEmpty {
            let side = min(stage.width, stage.height) * (index == 3 ? 0.71 : index == 1 ? 0.44 : 0.58)
            cards = [
                try CampaignCard(
                    image: icon, name: name, frame: stage.square(side), index: 0,
                    palette: theme, isIcon: true)
            ]
        } else {
            let fan = scene.layout == .gallery || scene.layout == .finale
            let sources = Array(images.prefix(fan ? 3 : 1))
            cards = try sources.indices.reversed().map { i in
                let position = i == 0 ? 0 : (i == 1 ? -1 : 1)
                let box: CGRect
                if sources.count == 1 {
                    box = stage
                } else {
                    let x: CGFloat =
                        position == 0 ? (sources.count == 2 ? 0.63 : 0.50) : 0.50 + 0.24 * CGFloat(position)
                    let width = stage.width * (i == 0 ? 0.68 : 0.51)
                    let height = stage.height * (i == 0 ? 0.96 : 0.78)
                    box = CGRect(
                        x: stage.minX + stage.width * x - width / 2, y: stage.midY - height / 2,
                        width: width, height: height)
                }
                return try CampaignCard(
                    image: sources[i], name: name, frame: box.fitting(sources[i]),
                    index: position, palette: theme, isIcon: false)
            }
        }
        let diameter = max(1, (min(w, h) * 0.48).rounded())
        flare = try surface(CGSize(width: diameter, height: diameter)) { canvas in
            let colors = [theme.spark, theme.spark.opacity(0.48), theme.spark.opacity(0.13), theme.spark.opacity(0)]
            if let ramp = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil) {
                let center = CGPoint(x: diameter / 2, y: diameter / 2)
                canvas.drawRadialGradient(
                    ramp, startCenter: center, startRadius: 0, endCenter: center,
                    endRadius: diameter / 2, options: [])
            }
        }
        let count = style == .minimal ? 13 : style == .festive ? 92 : 46
        sparks = (0..<count).map { Spark(seed: $0 + index * 113) }
    }

    func draw(in context: CGContext, progress: CGFloat, movieFrame: CGImage?) {
        let t = min(1, max(0, progress))
        let delta = 1 - min(1, t / 0.26)
        let entrance = delta * delta * delta
        let unit = min(bounds.width, bounds.height)
        let drift = unit * 0.008 * sin(2 * .pi * t)
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: bounds)
        let zoom: CGFloat = immersive ? 0.034 : 0.012
        context.draw(background, in: bounds.insetBy(dx: -bounds.width * zoom * t, dy: -bounds.height * zoom * t))
        context.saveGState()
        if style != .minimal {
            let phase = t * 2 * CGFloat.pi
            for direction: CGFloat in [-1, 1] {
                let side = CGFloat(flare.width)
                let x = stage.midX + direction * stage.width * (0.28 + 0.11 * cos(phase))
                let y = stage.midY + direction * stage.height * sin(phase) * 0.33
                context.setAlpha((immersive || palette.soft ? 0.14 : 0.33) * (0.8 + 0.2 * cos(phase + direction)))
                context.draw(
                    flare,
                    in: CGRect(x: (x - side / 2).rounded(), y: (y - side / 2).rounded(), width: side, height: side))
            }
        }
        for spark in sparks {
            spark.draw(in: context, bounds: bounds, t: t, color: palette.spark, festive: style == .festive)
        }
        context.restoreGState()
        if dial {
            let r = min(stage.width, stage.height) * 0.416
            let center = CGPoint(x: stage.midX, y: stage.midY)
            context.saveGState()
            context.translateBy(x: center.x, y: center.y)
            context.setLineCap(.round)
            for tick in 0..<60 {
                let major = tick.isMultiple(of: 5)
                context.setStrokeColor(palette.light.opacity(major ? 0.85 : 0.43))
                context.setLineWidth(r * (major ? 0.014 : 0.007))
                context.move(to: CGPoint(x: 0, y: r * 0.90))
                context.addLine(to: CGPoint(x: 0, y: r * (major ? 0.80 : 0.86)))
                context.strokePath()
                context.rotate(by: .pi / 30)
            }
            context.setStrokeColor(palette.light.opacity(0.18))
            context.setLineWidth(r * 0.055)
            context.strokeEllipse(in: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))
            context.setStrokeColor(palette.light)
            context.addArc(
                center: .zero, radius: r, startAngle: .pi / 2, endAngle: .pi / 2 - .pi * (0.56 + t * 1.42),
                clockwise: true)
            context.strokePath()
            context.restoreGState()
        }
        if let frame = movieFrame {
            // The source frame can change orientation independently of the cover.
            let rect = stage.fitting(frame)
            context.setFillColor(palette.rim)
            context.fill(rect.insetBy(dx: -unit * 0.004, dy: -unit * 0.004))
            context.draw(frame, in: rect)
        } else {
            for card in cards {
                card.draw(in: context, stage: stage, entrance: entrance, drift: drift)
            }
        }
        context.draw(copy, in: bounds.offsetBy(dx: 0, dy: (-unit * 0.019 * entrance).rounded()))
    }
}

private struct CampaignCard {
    let layer: CGImage
    let frame: CGRect
    let index: Int

    init(image: CGImage?, name: String, frame: CGRect, index: Int, palette: CampaignPalette, isIcon: Bool) throws {
        let unit = min(frame.width, frame.height)
        let pad = (unit * 0.14).rounded(.up)
        let outer = frame.insetBy(dx: -pad, dy: -pad).integral
        self.frame = outer
        self.index = index
        layer = try surface(outer.size) { context in
            let rect = frame.offsetBy(dx: -outer.minX, dy: -outer.minY)
            let trim = max(1, unit * 0.007)
            let edge = rect.insetBy(dx: -trim, dy: -trim)
            let radius = unit * (isIcon ? 0.235 : 0.012)
            let path = CGPath(roundedRect: edge, cornerWidth: radius, cornerHeight: radius, transform: nil)
            context.saveGState()
            context.setShadow(
                offset: CGSize(width: 0, height: -unit * 0.032), blur: unit * 0.09,
                color: CGColor(gray: 0, alpha: 0.48))
            context.setFillColor(palette.rim)
            context.addPath(path)
            context.fillPath()
            context.restoreGState()
            context.addPath(path)
            context.clip()
            gradient(
                context, from: CGPoint(x: edge.minX, y: edge.maxY), to: CGPoint(x: edge.maxX, y: edge.minY),
                colors: [palette.light, palette.rim, palette.base, palette.rim, palette.light])
            if isIcon {
                let rounded = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
                context.addPath(rounded)
                context.clip()
            }
            context.setFillColor(palette.base)
            context.fill(rect)
            if let image {
                context.draw(image, in: isIcon ? rect.fitting(image) : rect)
            } else {
                let mark = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1)).uppercased()
                CampaignType(palette: palette, style: .vivid).draw(
                    mark, in: rect.insetBy(dx: unit * 0.12, dy: 0),
                    canvas: context, size: unit * 0.68, lines: 1, centered: true, display: true)
            }
        }
    }

    func draw(in context: CGContext, stage: CGRect, entrance: CGFloat, drift: CGFloat) {
        let side = CGFloat(index)
        let x = frame.midX - side * stage.width * entrance * 0.21
        let y = frame.midY - stage.height * entrance * 0.055 + (side == 0 ? drift : -drift)
        context.saveGState()
        context.translateBy(x: x.rounded(), y: y.rounded())
        if index != 0 { context.rotate(by: -0.13 * (1 - entrance) * side) }
        context.draw(
            layer,
            in: CGRect(
                x: -frame.width / 2, y: -frame.height / 2,
                width: frame.width, height: frame.height))
        context.restoreGState()
    }
}

extension CGRect {
    fileprivate func fitting(_ image: CGImage) -> CGRect {
        let scale = min(width / CGFloat(image.width), height / CGFloat(image.height))
        let w = CGFloat(image.width) * scale
        let h = CGFloat(image.height) * scale
        return CGRect(x: midX - w / 2, y: midY - h / 2, width: w, height: h)
    }

    fileprivate func square(_ side: CGFloat) -> CGRect {
        CGRect(x: midX - side / 2, y: midY - side / 2, width: side, height: side)
    }
}

private let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

private func surface(_ size: CGSize, paint: (CGContext) -> Void) throws -> CGImage {
    let failure = PromoFailure("无法生成推广画面。")
    guard
        let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
            bytesPerRow: 0, space: space,
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
    else { throw failure }
    context.interpolationQuality = .high
    paint(context)
    guard let image = context.makeImage() else { throw failure }
    return image
}

private func gradient(_ context: CGContext, from: CGPoint, to: CGPoint, colors: [CGColor]) {
    guard let ramp = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil) else { return }
    context.drawLinearGradient(
        ramp, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

// Sample chromatic pixels into hue buckets so white app backgrounds and black
// screen borders don't drown out the actual brand colors.
private func dominant(_ image: CGImage?) -> CGColor? {
    let side = 28
    guard let image,
        let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8,
            bytesPerRow: side * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
        let data = context.data?.assumingMemoryBound(to: UInt8.self)
    else { return nil }
    context.interpolationQuality = .medium
    context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
    var bins = Array(repeating: SIMD4<Double>.zero, count: 18)
    for i in stride(from: 0, to: side * side * 4, by: 4) {
        let r = Double(data[i])
        let g = Double(data[i + 1])
        let b = Double(data[i + 2])
        let low = min(r, g, b)
        let span = max(r, g, b) - low
        guard span > 22 else { continue }
        let angle = atan2(1.732 * (g - b), 2 * r - g - b)
        let bucket = (Int((angle * 9 / .pi).rounded()) + 18) % 18
        bins[bucket] += SIMD4(r - low, g - low, b - low, span) * span
    }
    guard let color = bins.max(by: { $0.w < $1.w }), color.w > 3000 else { return nil }
    return CGColor(
        red: min(1, color.x / color.w), green: min(1, color.y / color.w), blue: min(1, color.z / color.w), alpha: 1)
}

extension CGColor {
    fileprivate func toned(_ brightness: CGFloat, saturation: CGFloat) -> CGColor {
        guard let parts = components, parts.count >= 3 else { return self }
        func adjusted(_ i: Int) -> CGFloat { brightness * (1 - saturation + saturation * parts[i]) }
        return CGColor(red: adjusted(0), green: adjusted(1), blue: adjusted(2), alpha: 1)
    }

    fileprivate func opacity(_ alpha: CGFloat) -> CGColor { copy(alpha: alpha) ?? self }
}

private struct CampaignPalette {
    let base: CGColor
    let glow: CGColor
    let light: CGColor
    let rim: CGColor
    let spark: CGColor
    let soft: Bool

    init(source: CGImage?, icon: CGImage?, style: CampaignStyle, platform: SocialPlatform) {
        let fallback: CGColor =
            switch platform {
            case .rednote, .youtube: CGColor(red: 1, green: 0.04, blue: 0.21, alpha: 1)
            case .bilibili, .facebook: CGColor(red: 0, green: 0.57, blue: 1, alpha: 1)
            case .kuaishou: CGColor(red: 1, green: 0.39, blue: 0.08, alpha: 1)
            case .x, .douyin: CGColor(red: 0.27, green: 0.39, blue: 1, alpha: 1)
            }
        let hue = dominant(source) ?? dominant(icon) ?? fallback
        soft = style == .calm || style == .minimal
        if style == .festive {
            base = CGColor(red: 0.42, green: 0.005, blue: 0.035, alpha: 1)
            glow = CGColor(red: 0.98, green: 0.13, blue: 0.035, alpha: 1)
            light = CGColor(red: 1, green: 0.987, blue: 0.84, alpha: 1)
            rim = CGColor(red: 1, green: 0.76, blue: 0.37, alpha: 1)
            spark = CGColor(red: 1, green: 0.93, blue: 0.64, alpha: 1)
        } else if soft {
            base = hue.toned(1, saturation: style == .minimal ? 0.045 : 0.15)
            glow = hue.toned(0.93, saturation: style == .minimal ? 0.16 : 0.45)
            light = hue.toned(0.172, saturation: 0.48)
            rim = hue.toned(0.31, saturation: 0.77)
            spark = hue.toned(0.56, saturation: 0.84)
        } else {
            base = hue.toned(style == .night ? 0.1 : 0.32, saturation: 0.83)
            glow = hue.toned(style == .night ? 0.69 : 1, saturation: 0.94)
            light = hue.toned(1, saturation: 0.028)
            rim = hue.toned(1, saturation: 0.45)
            spark = hue.toned(1, saturation: 0.25)
        }
    }

    func backdrop(in canvas: CGContext, bounds: CGRect, stage: CGRect, art: CGImage?, style: CampaignStyle, index: Int)
    {
        let w = bounds.width
        let h = bounds.height
        let tall = h > w
        canvas.setFillColor(base)
        canvas.fill(bounds)
        if let art {
            // Only original artwork is permitted to bleed. Fade its quiet edge
            // into the text field instead of stretching it to the canvas ratio.
            let target = tall ? bounds : CGRect(x: w * 0.35, y: 0, width: w * 0.65, height: h)
            let scale = max(target.width / CGFloat(art.width), target.height / CGFloat(art.height))
            let iw = CGFloat(art.width) * scale
            let ih = CGFloat(art.height) * scale
            // A landscape banner extends behind the headline, keeping its right-hand subject in frame.
            let x = !tall && iw > w ? target.maxX - iw : target.midX - iw / 2
            let frame = CGRect(x: x, y: (h - ih) * (tall ? 0.38 : 0.34), width: iw, height: ih)
            canvas.draw(art, in: frame)
            let start = tall ? CGPoint(x: 0, y: h) : CGPoint.zero
            let end = tall ? CGPoint(x: 0, y: h * 0.42) : CGPoint(x: w * 0.62, y: 0)
            let colors =
                tall
                ? [base, base.opacity(0.91), base.opacity(0.74), base.opacity(0.46), base.opacity(0)]
                : [base, base, base, base, base.opacity(0.58), base.opacity(0)]
            gradient(canvas, from: start, to: end, colors: colors)
            return
        }
        let center = CGPoint(x: stage.midX, y: stage.midY)
        let unit = min(stage.width, stage.height)
        let blend = CGGradient(
            colorsSpace: space, colors: [glow, glow.opacity(0.54), glow.opacity(0)] as CFArray, locations: nil)
        if let blend {
            canvas.drawRadialGradient(
                blend, startCenter: center, startRadius: 0, endCenter: center,
                endRadius: unit * 1.08, options: [])
        }
        // Concentric, inclined light trails behind the actual product.
        canvas.saveGState()
        canvas.translateBy(x: center.x, y: center.y)
        canvas.rotate(by: index.isMultiple(of: 2) ? 0.48 : -0.41)
        for ring in 0..<(style == .minimal ? 2 : 12) {
            let r = unit * (0.53 + CGFloat(ring) * 0.026)
            let orbit = CGRect(x: -r, y: -r * 0.46, width: r * 2, height: r * 0.92)
            canvas.setStrokeColor(spark.opacity(ring == 1 ? 0.4 : 0.12))
            canvas.setLineWidth(max(1, unit * 0.0012))
            canvas.strokeEllipse(in: orbit)
            canvas.rotate(by: 0.026)
        }
        canvas.restoreGState()
    }
}

private struct Spark {
    let x: CGFloat
    let phase: CGFloat
    let speed: CGFloat
    let star: Bool

    init(seed: Int) {
        func sample(_ offset: Int) -> CGFloat {
            let v = sin(CGFloat(seed + offset) * 47.55 + 21.3) * 4096
            return v - floor(v)
        }
        x = sample(171)
        phase = sample(41)
        speed = sample(7)
        star = seed.isMultiple(of: 8)
    }

    func draw(in context: CGContext, bounds: CGRect, t: CGFloat, color: CGColor, festive: Bool) {
        let drift = phase + (0.075 + speed * 0.17) * t
        let shimmer = 0.5 + 0.5 * sin(13 * t + phase * 36)
        let center = CGPoint(
            x: bounds.width * (x + 0.018 * sin(5 * t + phase * 60)),
            y: bounds.height * (drift - floor(drift)))
        let radius = min(bounds.width, bounds.height) * (star ? 0.009 : 0.002) * (0.46 + speed + shimmer * 0.32)
        context.setFillColor(color)
        context.setAlpha((0.10 + shimmer * 0.68) * (festive ? 1 : 0.66))
        if star {
            context.saveGState()
            context.translateBy(x: center.x, y: center.y)
            context.move(to: CGPoint(x: 0, y: -radius))
            for _ in 0..<4 {
                context.addQuadCurve(
                    to: CGPoint(x: radius, y: 0), control: CGPoint(x: radius * 0.08, y: -radius * 0.08))
                context.rotate(by: .pi / 2)
            }
            context.fillPath()
            context.restoreGState()
        } else {
            context.fillEllipse(
                in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }
    }
}

private struct CampaignType {
    let palette: CampaignPalette
    let style: CampaignStyle
    var platform: SocialPlatform? = nil

    func titles(
        in canvas: CGContext, bounds: CGRect, name: String, icon: CGImage?, headline: String, detail: String,
        layout: CampaignLayout, spotlight: Bool, banner: Bool, below: Bool
    ) {
        let w = bounds.width
        let h = bounds.height
        let tall = h > w
        let unit = min(w, h)
        let short = h / w > 1.6
        let left = w * (short ? 0.09 : tall ? 0.068 : 0.059)
        let width = tall ? w - 2 * left : w * (banner ? 0.22 : 0.421)
        let side = unit * (tall ? 0.069 : 0.083)
        let base = h * (short ? 0.89 : tall ? 0.936 : banner ? 0.85 : 0.872)
        let offset = icon == nil ? 0 : side * 1.28
        let logoText = fitted(
            name, box: CGSize(width: width - offset, height: side), size: side * 0.62, lines: 1,
            display: style == .festive)
        if let line = logoText.first {
            let start = tall && platform != .youtube && platform != .douyin ? (w - line.rect.width - offset) / 2 : left
            if let icon {
                let rect = CGRect(x: start, y: base - side / 2, width: side, height: side)
                canvas.saveGState()
                canvas.addPath(
                    CGPath(roundedRect: rect, cornerWidth: side * 0.218, cornerHeight: side * 0.218, transform: nil))
                canvas.clip()
                canvas.draw(icon, in: rect.fitting(icon))
                canvas.restoreGState()
            }
            canvas.setFillColor(palette.light)
            canvas.textPosition = CGPoint(x: start + offset - line.rect.minX, y: base - line.rect.midY)
            CTLineDraw(line.run, canvas)
        }
        if banner {
            draw(
                headline, in: CGRect(x: w * 0.30, y: h * 0.76, width: w * 0.64, height: h * 0.18),
                canvas: canvas, size: h * 0.085, lines: 2, centered: true, display: true)
            return
        }
        if spotlight {
            let header = CGRect(x: left, y: h * 0.305, width: w - 2 * left, height: h * 0.475)
            let caption = CGRect(x: left, y: h * 0.08, width: w - 2 * left, height: h * 0.155)
            draw(
                headline, in: header, canvas: canvas, size: unit * 0.25, lines: tall ? 3 : 2, centered: true,
                display: true)
            draw(detail, in: caption, canvas: canvas, size: unit * 0.063, lines: 2, centered: true, display: false)
            return
        }
        let title: CGRect
        let subtitle: CGRect
        if below {
            title = CGRect(x: left, y: h * (short ? 0.22 : 0.144), width: width, height: h * (short ? 0.116 : 0.147))
            subtitle = CGRect(
                x: left, y: h * (short ? 0.143 : 0.045), width: width, height: h * (short ? 0.054 : 0.073))
        } else if short {
            title = CGRect(x: left, y: h * (detail.isEmpty ? 0.71 : 0.708), width: width, height: h * 0.127)
            subtitle = CGRect(x: left, y: h * 0.642, width: width, height: h * 0.054)
        } else if tall {
            title = CGRect(
                x: left, y: h * (detail.isEmpty ? 0.65 : 0.697), width: width,
                height: h * (detail.isEmpty ? 0.23 : 0.19))
            subtitle = CGRect(x: left, y: h * 0.604, width: width, height: h * 0.079)
        } else {
            title = CGRect(x: left, y: h * (detail.isEmpty ? 0.252 : 0.366), width: width, height: h * 0.386)
            subtitle = CGRect(x: left, y: h * 0.177, width: width, height: h * 0.135)
        }
        let centered = tall && platform != .douyin && platform != .youtube
        let emphasis: CGFloat = layout == .hero || layout == .finale ? 1 : 0.89
        let size = unit * (tall ? 0.216 : 0.19) * emphasis
        if !tall || headline.count >= 8, let (lead, ending) = phrases(headline) {
            // Give the closing phrase its own scale instead of padding both lines
            // to the width of the longest one.
            let firstHeight: CGFloat = lead.count > ending.count ? 0.415 : 0.445
            let first = title.divided(atDistance: firstHeight * title.height, from: .maxYEdge).slice
            let last = title.divided(atDistance: (0.89 - firstHeight) * title.height, from: .minYEdge).slice
            draw(lead, in: first, canvas: canvas, size: size, lines: 1, centered: centered, display: true)
            draw(ending, in: last, canvas: canvas, size: size, lines: 1, centered: centered, display: true)
        } else {
            draw(
                headline, in: title, canvas: canvas, size: size, lines: tall ? 2 : 3, centered: centered, display: true)
        }
        if !detail.isEmpty {
            draw(
                detail, in: subtitle, canvas: canvas, size: unit * (tall ? 0.05 : 0.048),
                lines: 2, centered: centered, display: false)
        }
    }

    // Avoid breaking a short Chinese headline inside a word. The platform
    // typesetter still handles mixed languages and longer paragraphs below.
    private func phrases(_ text: String) -> (String, String)? {
        guard (6...13).contains(text.count), SocialLanguage.containsHan(text) else { return nil }
        if let mark = text.firstIndex(where: { "，、。！？".contains($0) }) {
            let first = text[...mark]
            let ending = text[text.index(after: mark)...]
            if first.count >= 2 && ending.count >= 2 { return (String(first), String(ending)) }
        }
        let parts = text.split(whereSeparator: \.isNewline)
        if parts.count == 2 { return (String(parts[0]), String(parts[1])) }
        var candidates: [Int] = []
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .byWords) { _, span, _, _ in
            let i = text.distance(from: text.startIndex, to: span.lowerBound)
            if i >= text.count / 3 && i <= text.count * 2 / 3 { candidates.append(i) }
        }
        let target = Double(text.count) * 0.57
        guard let best = candidates.min(by: { abs(Double($0) - target) < abs(Double($1) - target) }) else { return nil }
        return (String(text.prefix(best)), String(text.dropFirst(best)))
    }

    private struct Line {
        let run: CTLine
        let rect: CGRect

        init(_ run: CTLine) {
            self.run = run
            let path = CTLineGetBoundsWithOptions(run, .useGlyphPathBounds)
            rect = path.isEmpty ? CTLineGetBoundsWithOptions(run, []) : path
        }
    }

    private func fitted(_ value: String, box: CGSize, size: CGFloat, lines: Int, display: Bool) -> [Line] {
        let text = String(value.prefix(256)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        let latin = !SocialLanguage.containsHan(text)
        let fontName: String
        if display && latin && platform == .facebook {
            fontName = "Baskerville-SemiBoldItalic"
        } else if display && latin && platform == .youtube {
            fontName = "AvenirNextCondensed-Heavy"
        } else if display && !latin && platform == .kuaishou {
            fontName = "STKaitiSC-Bold"
        } else if display && style == .festive {
            fontName = latin ? "Baskerville-Bold" : "STSongti-SC-Black"
        } else if display && latin {
            fontName = style == .calm ? "Baskerville-SemiBold" : "AvenirNext-Bold"
        } else {
            fontName = latin ? "AvenirNext-DemiBold" : display ? "PingFangSC-Semibold" : "PingFangSC-Medium"
        }
        var point = size
        while true {
            let attributes: [NSAttributedString.Key: Any] = [
                .init(kCTFontAttributeName as String): CTFontCreateWithName(fontName as CFString, point, nil),
                .init(kCTForegroundColorFromContextAttributeName as String): true,
            ]
            let input = NSAttributedString(string: text, attributes: attributes)
            let typesetter = CTTypesetterCreateWithAttributedString(input)
            let full = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(input), nil, nil, nil)
            let target = ceil(full / box.width)
            var offset = 0
            var result = [Line]()
            while result.count < lines, offset < input.length {
                let even = CGFloat(result.count + 1) < target && target <= CGFloat(lines)
                let width = even ? min(box.width, full / target + point * 0.92) : box.width
                let count = CTTypesetterSuggestLineBreak(typesetter, offset, width)
                guard count > 0 else { break }
                result.append(Line(CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: count))))
                offset += count
            }
            if offset == input.length && self.height(result) <= box.height
                && result.allSatisfy({ $0.rect.width <= box.width })
            {
                return result
            }
            if point <= size * 0.32 {
                let start = result.popLast().map { CTLineGetStringRange($0.run).location } ?? 0
                let rest = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: 0))
                let dots = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
                if let shorter = CTLineCreateTruncatedLine(rest, box.width, .end, dots) { result.append(Line(shorter)) }
                return result
            }
            point *= 0.93
        }
    }

    private func height(_ lines: [Line]) -> CGFloat {
        let row = lines.map(\.rect.height).max() ?? 0
        return row * (CGFloat(lines.count) * 1.24 - 0.24)
    }

    func draw(
        _ text: String, in box: CGRect, canvas: CGContext, size: CGFloat, lines: Int, centered: Bool, display: Bool
    ) {
        let rows = fitted(text, box: box.size, size: size, lines: lines, display: display)
        let row = rows.map(\.rect.height).max() ?? 0
        let emoji = text.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation })
        var y = box.midY + height(rows) / 2 - row / 2
        for line in rows {
            let left = centered ? box.midX - line.rect.width / 2 : box.minX
            canvas.saveGState()
            canvas.setFillColor(palette.light)
            if display && !palette.soft {
                canvas.setShadow(
                    offset: CGSize(width: 0, height: -row * 0.043), blur: row * 0.09,
                    color: CGColor(gray: 0, alpha: 0.42))
            }
            canvas.beginTransparencyLayer(auxiliaryInfo: nil)
            canvas.textPosition = CGPoint(x: left - line.rect.minX, y: y - line.rect.midY)
            CTLineDraw(line.run, canvas)
            if display && !emoji && style == .festive {
                canvas.setBlendMode(.sourceIn)
                let half = line.rect.height / 2
                gradient(
                    canvas, from: CGPoint(x: 0, y: y + half), to: CGPoint(x: 0, y: y - half),
                    colors: [palette.light, palette.light, palette.rim, palette.spark])
            }
            canvas.endTransparencyLayer()
            canvas.restoreGState()
            y -= row * 1.24
        }
    }
}
