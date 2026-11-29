import SwiftUI

// Vector art for skin measures and peptides. Drawn with Canvas, no UIKit, so tools/artlab renders it on macOS.

struct ArtPalette {
    var ink: Color
    var paper: Color
    var wash: Color
    var rule: Color
    var muted: Color

    static func hex(_ v: UInt32) -> Color {
        Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }

    static let light = ArtPalette(ink: hex(0x11110F), paper: hex(0xFFFEFA), wash: hex(0xF2F0EA),
                                  rule: hex(0xD5D1C8), muted: hex(0x625F58))
    static let dark = ArtPalette(ink: hex(0xF3F1EA), paper: hex(0x141412), wash: hex(0x1F1E1B),
                                 rule: hex(0x3A3833), muted: hex(0xA8A49A))
    #if canImport(UIKit)
    static var app: ArtPalette { ArtPalette(ink: .ink, paper: .paper, wash: .wash, rule: .rule, muted: .muted) }
    #else
    static var app: ArtPalette { .light }
    #endif
}

enum SkinParameter: String, CaseIterable, Identifiable {
    case wrinkle, elasticity, hydration, texture, evenness
    var id: String { rawValue }

    var title: String {
        switch self {
        case .wrinkle: return "Wrinkle depth"
        case .elasticity: return "Elasticity"
        case .hydration: return "Hydration"
        case .texture: return "Roughness"
        case .evenness: return "Tone variance"
        }
    }

    /// Direction of the improvement in the measured value.
    var sign: String {
        switch self {
        case .elasticity, .hydration: return "+"
        default: return "\u{2212}"
        }
    }

    /// Trial percent drawn as the full before/after change.
    var fullScale: Double {
        switch self {
        case .wrinkle: return 35
        case .elasticity: return 14
        case .hydration: return 30
        case .texture: return 20
        case .evenness: return 10
        }
    }
}

struct SkinEffectValue: Identifiable {
    let parameter: SkinParameter
    let percent: Double
    var id: String { parameter.rawValue }
    var amount: Double { min(1, percent / parameter.fullScale) }
}

struct RGB {
    var r: Double
    var g: Double
    var b: Double
    init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
    func mix(_ o: RGB, _ t: Double) -> RGB { RGB(r + (o.r - r) * t, g + (o.g - g) * t, b + (o.b - b) * t) }
    /// Positive lightens, negative darkens.
    func shade(_ k: Double) -> RGB { k >= 0 ? mix(RGB(1, 1, 1), k) : mix(RGB(0, 0, 0), -k) }
    var color: Color { Color(red: r, green: g, blue: b) }
    func alpha(_ a: Double) -> Color { color.opacity(max(0, min(1, a))) }
}

struct ArtRandom {
    private var s: UInt64
    init(_ seed: UInt64) { s = seed &* 6364136223846793005 &+ 1442695040888963407 }
    mutating func next() -> Double {
        s = s &* 6364136223846793005 &+ 1442695040888963407
        return Double((s >> 33) & 0xFFFFFF) / Double(0x1000000)
    }
    mutating func range(_ a: Double, _ b: Double) -> Double { a + (b - a) * next() }
}

private func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
private func clamp01(_ v: Double) -> Double { max(0, min(1, v)) }
private func ease(_ t: Double) -> Double { let x = clamp01(t); return x * x * (3 - 2 * x) }
private func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }

// MARK: - Skin measures

enum SkinArt {
    static let corneum = RGB(0.95, 0.83, 0.73)
    static let epiTop = RGB(0.93, 0.74, 0.63)
    static let epiBottom = RGB(0.87, 0.62, 0.54)
    static let dermTop = RGB(0.87, 0.56, 0.54)
    static let dermBottom = RGB(0.76, 0.43, 0.45)
    static let fat = RGB(0.96, 0.83, 0.52)
    static let fiber = RGB(1.0, 0.90, 0.86)
    static let elastinTone = RGB(0.50, 0.20, 0.32)
    static let line = RGB(0.50, 0.31, 0.27)
    static let water = RGB(0.22, 0.55, 0.88)
    static let period = 4.6

    /// Before -> after -> hold -> reset, 0...1.
    static func loop(_ time: Double) -> Double {
        let x = time.truncatingRemainder(dividingBy: period)
        if x < 0.5 { return 0 }
        if x < 2.7 { return ease((x - 0.5) / 2.2) }
        if x < 4.1 { return 1 }
        return 1 - ease((x - 4.1) / 0.5)
    }

    /// Indentation test: a probe presses the skin and lifts; recoil time falls with elasticity.
    static func press(_ time: Double, a: Double) -> (dent: Double, tip: Double) {
        let c = time.truncatingRemainder(dividingBy: period) / period
        let k = lerp(0.45, 0.05, a)
        if c < 0.25 {
            let tip = lerp(-1, 1, ease(c / 0.25))
            return (max(tip, exp(-(c + 0.65) / k)), tip)
        }
        if c < 0.35 { return (1, 1) }
        return (exp(-(c - 0.35) / k), max(-1, 1 - (c - 0.35) / 0.05 * 2))
    }

    static func draw(_ p: SkinParameter, in ctx: GraphicsContext, rect: CGRect, a: Double, time: Double, palette: ArtPalette) {
        let shape = Path(roundedRect: rect, cornerRadius: rect.height * 0.14, style: .continuous)
        var c = ctx
        c.clip(to: shape)
        switch p {
        case .wrinkle: wrinkle(c, rect, a: a, palette: palette)
        case .elasticity: elasticity(c, rect, a: a, time: time, palette: palette)
        case .hydration: hydration(c, rect, a: a, time: time, palette: palette)
        case .texture: patch(c, rect, rough: 1 - 0.85 * a, blotch: 0)
        case .evenness: patch(c, rect, rough: 0.22, blotch: 1 - 0.9 * a)
        }
        ctx.stroke(shape, with: .color(palette.rule), lineWidth: 1)
    }

    private static func band(_ a: [CGPoint], _ b: [CGPoint]) -> Path {
        var p = Path()
        p.addLines(a)
        for q in b.reversed() { p.addLine(to: q) }
        p.closeSubpath()
        return p
    }

    /// Cross-section: stratum corneum, epidermis, rete ridges, dermis with collagen and elastin, fat lobes.
    /// `surface` is the skin line offset (fraction of height, down positive) at x in 0...1. Returns the flat surface y.
    @discardableResult
    private static func section(_ c: GraphicsContext, _ r: CGRect, palette: ArtPalette, follow: Double, collagen: Double,
                                elastin: Double, elastinOpacity: Double, surface: (Double) -> Double) -> Double {
        let w = Double(r.width), h = Double(r.height), u = w / 100
        let x0 = Double(r.minX), top0 = Double(r.minY), bottomY = Double(r.maxY)
        c.fill(Path(r), with: .color(palette.wash))
        let y0 = top0 + h * 0.26
        let n = 72
        var top: [CGPoint] = [], cor: [CGPoint] = [], mid: [CGPoint] = [], dej: [CGPoint] = []
        for i in 0...n {
            let x = Double(i) / Double(n)
            let s = surface(x)
            let px = x0 + w * x
            let d = y0 + h * (s * follow + 0.21 + 0.02 * sin(x * 46))
            top.append(pt(px, y0 + h * s))
            cor.append(pt(px, y0 + h * (s + 0.045)))
            dej.append(pt(px, d))
            mid.append(pt(px, (y0 + h * (s + 0.045) + d) / 2))
        }
        let floor = [pt(x0, bottomY), pt(x0 + w, bottomY)]

        c.fill(band(dej, floor), with: .linearGradient(Gradient(colors: [dermTop.color, dermBottom.color]),
                                                       startPoint: pt(x0, y0 + h * 0.2), endPoint: pt(x0, bottomY)))
        // Fat lobes along the base.
        var lobe = 0.0
        var rng = ArtRandom(11)
        while lobe < 1.05 {
            let rad = h * rng.range(0.085, 0.12)
            let cx = x0 + w * lobe, cy = bottomY + rad * 0.15
            let box = CGRect(x: cx - rad, y: cy - rad, width: rad * 2, height: rad * 2)
            c.fill(Path(ellipseIn: box), with: .radialGradient(
                Gradient(colors: [fat.shade(0.35).color, fat.color, fat.shade(-0.12).color]),
                center: pt(cx - rad * 0.3, cy - rad * 0.4), startRadius: 0, endRadius: rad * 1.3))
            c.stroke(Path(ellipseIn: box), with: .color(fat.shade(-0.3).alpha(0.5)), lineWidth: 0.6 * u)
            lobe += rad * 1.7 / w
        }
        // Collagen bundles: 7 always, 13 more fade in with density.
        var frng = ArtRandom(29)
        for i in 0..<20 {
            let fx = frng.range(-0.1, 0.85), fy = frng.range(0.60, 0.84), len = frng.range(0.22, 0.4)
            let ph = frng.range(0, 6.28), tilt = frng.range(-0.05, 0.05)
            let o = i < 7 ? 1.0 : clamp01(collagen * 13 - Double(i - 7))
            if o <= 0 { continue }
            var path = Path()
            for k in 0...14 {
                let t = Double(k) / 14
                let p = pt(x0 + w * (fx + len * t), top0 + h * (fy + tilt * t) + sin(t * 9 + ph) * 1.6 * u)
                if k == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            let style = StrokeStyle(lineWidth: 2.4 * u, lineCap: .round, lineJoin: .round)
            c.stroke(path, with: .color(dermBottom.shade(-0.18).alpha(0.35 * o)), style: StrokeStyle(lineWidth: 3.4 * u, lineCap: .round, lineJoin: .round))
            c.stroke(path, with: .color(fiber.alpha(0.85 * o)), style: style)
        }
        // Elastin: coils from the junction into the dermis, broken when quality is low.
        if elastinOpacity > 0 {
            for i in 0..<7 {
                let ex = 0.08 + Double(i) * 0.14
                let amp = (1.4 + 2.6 * (1 - elastin)) * u
                var path = Path()
                for k in 0...20 {
                    let t = Double(k) / 20
                    let baseY = Double(dej[min(n, Int(ex * Double(n)))].y) + 1.5 * u
                    let p = pt(x0 + w * ex + sin(t * 11 + Double(i)) * amp, lerp(baseY, top0 + h * 0.86, t))
                    if k == 0 { path.move(to: p) } else { path.addLine(to: p) }
                }
                let dash: [CGFloat] = elastin > 0.95 ? [] : [CGFloat(3.5 * u), CGFloat((1 - elastin) * 4.5 * u + 0.01)]
                c.stroke(path, with: .color(elastinTone.alpha(elastinOpacity)),
                         style: StrokeStyle(lineWidth: 1.1 * u, lineCap: .round, lineJoin: .round, dash: dash))
            }
        }
        c.fill(band(cor, dej), with: .linearGradient(Gradient(colors: [epiTop.color, epiBottom.color]),
                                                     startPoint: pt(x0, y0), endPoint: pt(x0, y0 + h * 0.3)))
        for i in stride(from: 1, to: n, by: 3) {
            let b = dej[i], m = mid[i]
            c.fill(Path(ellipseIn: CGRect(x: Double(b.x) - 1.1 * u, y: Double(b.y) - 3.4 * u, width: 2.2 * u, height: 2.2 * u)),
                   with: .color(line.alpha(0.6)))
            c.fill(Path(ellipseIn: CGRect(x: Double(m.x) + 1.2 * u, y: Double(m.y) - 0.9 * u, width: 1.8 * u, height: 1.4 * u)),
                   with: .color(line.alpha(0.28)))
        }
        var dejLine = Path()
        dejLine.addLines(dej)
        c.stroke(dejLine, with: .color(line.alpha(0.45)), lineWidth: 0.8 * u)
        c.fill(band(top, cor), with: .color(corneum.color))
        var corLine = Path()
        corLine.addLines(cor)
        c.stroke(corLine, with: .color(line.alpha(0.25)), lineWidth: 0.6 * u)
        var topLine = Path()
        topLine.addLines(top)
        c.stroke(topLine, with: .color(line.color), style: StrokeStyle(lineWidth: 1.3 * u, lineCap: .round, lineJoin: .round))
        return y0
    }

    private static func wrinkle(_ c: GraphicsContext, _ r: CGRect, a: Double, palette: ArtPalette) {
        let w = Double(r.width), h = Double(r.height), u = w / 100
        let k = 1 - 0.85 * a
        let creases: [(Double, Double, Double)] = [(0.30, 0.19, 0.045), (0.69, 0.13, 0.036), (0.50, 0.04, 0.02), (0.88, 0.035, 0.02), (0.11, 0.03, 0.02)]
        let surface: (Double) -> Double = { x in
            var s = 0.0
            for (cx, depth, wid) in creases { s += depth * k * exp(-pow((x - cx) / wid, 2)) }
            return s
        }
        let y0 = section(c, r, palette: palette, follow: 0.6, collagen: 0.15 + 0.85 * a, elastin: 0.5 + 0.5 * a,
                         elastinOpacity: 0.35, surface: surface)
        // Reference plane and depth gauge on the main crease.
        var ref = Path()
        ref.move(to: pt(Double(r.minX), y0))
        ref.addLine(to: pt(Double(r.maxX), y0))
        c.stroke(ref, with: .color(palette.muted.opacity(0.7)), style: StrokeStyle(lineWidth: 0.7 * u, dash: [CGFloat(2.5 * u), CGFloat(2.5 * u)]))
        let gx = Double(r.minX) + w * 0.30
        let gy = y0 + h * surface(0.30)
        var gauge = Path()
        gauge.move(to: pt(gx, y0)); gauge.addLine(to: pt(gx, gy))
        gauge.move(to: pt(gx - 2.5 * u, y0)); gauge.addLine(to: pt(gx + 2.5 * u, y0))
        gauge.move(to: pt(gx - 2.5 * u, gy)); gauge.addLine(to: pt(gx + 2.5 * u, gy))
        c.stroke(gauge, with: .color(palette.ink), style: StrokeStyle(lineWidth: 1.1 * u, lineCap: .round))
    }

    private static func elasticity(_ c: GraphicsContext, _ r: CGRect, a: Double, time: Double, palette: ArtPalette) {
        let w = Double(r.width), h = Double(r.height), u = w / 100
        let state = press(time, a: a)
        let depth = 0.17
        let y0 = section(c, r, palette: palette, follow: 0.75, collagen: 0.55, elastin: a, elastinOpacity: 0.9) { x in
            state.dent * depth * exp(-pow((x - 0.5) / 0.17, 2))
        }
        let tipY = y0 + h * depth * state.tip
        let pw = w * 0.2
        let rod = CGRect(x: Double(r.midX) - pw / 2, y: Double(r.minY) - h, width: pw, height: tipY - Double(r.minY) + h)
        c.fill(Path(roundedRect: rod, cornerRadius: pw / 2), with: .color(palette.ink))
        c.fill(Path(ellipseIn: CGRect(x: Double(r.midX) - pw * 0.28, y: tipY - pw * 0.62, width: pw * 0.2, height: pw * 0.34)),
               with: .color(palette.paper.opacity(0.35)))
        _ = u
    }

    private static func hydration(_ c: GraphicsContext, _ r: CGRect, a: Double, time: Double, palette: ArtPalette) {
        let w = Double(r.width), h = Double(r.height), u = w / 100
        let x0 = Double(r.minX), top0 = Double(r.minY), bottomY = Double(r.maxY)
        c.fill(Path(r), with: .color(palette.wash))
        let y0 = top0 + h * 0.2
        let bandH = h * 0.44, rowH = bandH / 4
        // Living epidermis under the corneum.
        let living = CGRect(x: x0, y: y0 + bandH, width: w, height: bottomY - y0 - bandH)
        c.fill(Path(living), with: .linearGradient(Gradient(colors: [epiTop.color, epiBottom.shade(-0.05).color]),
                                                   startPoint: pt(x0, y0 + bandH), endPoint: pt(x0, bottomY)))
        var crng = ArtRandom(5)
        for row in 0..<2 {
            for col in -1..<6 {
                let cw = w / 5.2
                let cx = x0 + (Double(col) + 0.5 + (row == 0 ? 0.0 : 0.5)) * cw + crng.range(-2, 2) * u
                let cy = y0 + bandH + (Double(row) + 0.55) * (h * 0.36 / 2) + crng.range(-1, 1) * u
                let sx = cw * lerp(0.74, 0.92, a), sy = h * 0.36 / 2 * lerp(0.62, 0.9, a)
                let cell = CGRect(x: cx - sx / 2, y: cy - sy / 2, width: sx, height: sy)
                c.fill(Path(roundedRect: cell, cornerRadius: sy * 0.42), with: .color(epiTop.shade(0.18).alpha(0.75)))
                c.stroke(Path(roundedRect: cell, cornerRadius: sy * 0.42), with: .color(line.alpha(0.35)), lineWidth: 0.6 * u)
                c.fill(Path(ellipseIn: CGRect(x: cx - 2.2 * u, y: cy - 1.6 * u, width: 4.4 * u, height: 3.2 * u)), with: .color(line.alpha(0.5)))
            }
        }
        // Mortar: dry lipid to water-filled.
        let mortar = RGB(0.74, 0.66, 0.61).mix(RGB(0.52, 0.74, 0.94), a)
        c.fill(Path(CGRect(x: x0, y: y0, width: w, height: bandH)), with: .color(mortar.color))
        // Bricks: thin, shrunken and lifting when dry, plump when hydrated.
        var rng = ArtRandom(3)
        let bw = w / 5.4
        let tone = RGB(0.86, 0.81, 0.76).mix(RGB(0.97, 0.82, 0.70), a)
        for row in 0..<4 {
            for col in -1..<7 {
                let jitter = rng.range(-1.2, 1.2) * u
                let spin = rng.range(-0.4, 0.4), liftR = rng.next()
                let cx = x0 + (Double(col) + (row % 2 == 0 ? 0.5 : 0.0)) * bw + jitter
                var cy = y0 + (Double(row) + 0.5) * rowH
                let bwid = bw * lerp(0.80, 0.955, a), bh = rowH * lerp(0.5, 0.88, a)
                var angle = 0.0
                if row == 0 {
                    angle = spin * (1 - a)
                    cy -= liftR * rowH * 0.75 * (1 - a)
                }
                var b = c
                b.translateBy(x: cx, y: cy)
                b.rotate(by: .radians(angle))
                let box = CGRect(x: -bwid / 2, y: -bh / 2, width: bwid, height: bh)
                let shape = Path(roundedRect: box, cornerRadius: lerp(1.2 * u, bh * 0.46, a))
                b.fill(shape, with: .linearGradient(Gradient(colors: [tone.shade(0.25).color, tone.shade(-0.06).color]),
                                                    startPoint: pt(0, -bh / 2), endPoint: pt(0, bh / 2)))
                b.stroke(shape, with: .color(line.alpha(0.55)), lineWidth: 0.7 * u)
            }
        }
        // Fissures.
        let crackO = pow(1 - a, 1.5)
        if crackO > 0.01 {
            for (cx, seed) in [(0.27, UInt64(7)), (0.71, UInt64(9))] {
                var zr = ArtRandom(seed)
                var path = Path()
                path.move(to: pt(x0 + w * cx, y0 - 1 * u))
                for k in 1...6 {
                    path.addLine(to: pt(x0 + w * cx + zr.range(-3.5, 3.5) * u, y0 + bandH * 0.86 * Double(k) / 6))
                }
                c.stroke(path, with: .color(RGB(0.30, 0.20, 0.18).alpha(0.9 * crackO)),
                         style: StrokeStyle(lineWidth: 1.5 * u, lineCap: .round, lineJoin: .round))
            }
        }
        // Water rising through the layers.
        var drng = ArtRandom(17)
        for _ in 0..<8 {
            let dx = drng.range(0.06, 0.94), off = drng.next(), size = drng.range(2.4, 3.6) * u
            let f = (time * 0.16 + off).truncatingRemainder(dividingBy: 1)
            let y = bottomY - f * (bottomY - y0 - rowH * 0.5)
            let o = a * min(1, f * 5) * min(1, (1 - f) * 4)
            if o <= 0.01 { continue }
            let x = x0 + w * dx
            var drop = Path()
            drop.move(to: pt(x, y - 2.0 * size))
            drop.addQuadCurve(to: pt(x + size, y), control: pt(x + size, y - 0.9 * size))
            drop.addArc(center: pt(x, y), radius: size, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
            drop.addQuadCurve(to: pt(x, y - 2.0 * size), control: pt(x - size, y - 0.9 * size))
            c.fill(drop, with: .linearGradient(Gradient(colors: [water.shade(0.45).alpha(o), water.alpha(o)]),
                                               startPoint: pt(x, y - 2 * size), endPoint: pt(x, y + size)))
            c.stroke(drop, with: .color(water.shade(-0.3).alpha(o * 0.7)), lineWidth: 0.6 * u)
            c.fill(Path(ellipseIn: CGRect(x: x - size * 0.55, y: y - size * 0.5, width: size * 0.45, height: size * 0.6)),
                   with: .color(Color.white.opacity(0.75 * o)))
        }
        // Surface sheen.
        var sheen = Path()
        sheen.move(to: pt(x0, y0 + 0.4 * u))
        sheen.addLine(to: pt(x0 + w, y0 + 0.4 * u))
        c.stroke(sheen, with: .color(Color.white.opacity(0.85 * a)), lineWidth: 1.6 * u)
    }

    /// Top view of the skin surface: furrow network, pores, pigment and redness.
    private static func patch(_ c: GraphicsContext, _ r: CGRect, rough: Double, blotch: Double) {
        let w = Double(r.width), h = Double(r.height), u = w / 100
        let x0 = Double(r.minX), top0 = Double(r.minY)
        c.fill(Path(r), with: .radialGradient(Gradient(colors: [RGB(0.96, 0.79, 0.69).color, RGB(0.85, 0.63, 0.53).color]),
                                              center: pt(x0 + w * 0.3, top0 + h * 0.2), startRadius: 0, endRadius: w))
        if blotch > 0.01 {
            var brng = ArtRandom(41)
            for _ in 0..<3 {
                let cx = x0 + w * brng.range(0.15, 0.85), cy = top0 + h * brng.range(0.2, 0.8), rad = w * brng.range(0.2, 0.3)
                c.fill(Path(ellipseIn: CGRect(x: cx - rad, y: cy - rad * 0.8, width: rad * 2, height: rad * 1.6)),
                       with: .radialGradient(Gradient(colors: [RGB(0.86, 0.28, 0.30).alpha(0.5 * blotch), RGB(0.86, 0.28, 0.30).alpha(0)]),
                                             center: pt(cx, cy), startRadius: 0, endRadius: rad))
            }
            for _ in 0..<7 {
                let cx = x0 + w * brng.range(0.08, 0.92), cy = top0 + h * brng.range(0.1, 0.9), rad = w * brng.range(0.035, 0.085)
                let squash = brng.range(0.7, 1.0)
                let spot = RGB(0.50, 0.29, 0.19)
                c.fill(Path(ellipseIn: CGRect(x: cx - rad, y: cy - rad * squash, width: rad * 2, height: rad * 2 * squash)),
                       with: .radialGradient(Gradient(colors: [spot.alpha(0.8 * blotch), spot.alpha(0.55 * blotch), spot.alpha(0)]),
                                             center: pt(cx, cy), startRadius: 0, endRadius: rad))
            }
        }
        // Furrow network on a jittered triangular lattice.
        let s = w / 11.5
        let cols = 14, rows = Int(h / (s * 0.866)) + 3
        var rng = ArtRandom(23)
        var grid: [[CGPoint]] = []
        var pore: [[Double]] = []
        for j in 0..<rows {
            var line: [CGPoint] = [], pr: [Double] = []
            for i in 0..<cols {
                let px = x0 + (Double(i) - 1 + (j % 2 == 0 ? 0.0 : 0.5)) * s + rng.range(-0.24, 0.24) * s
                let py = top0 + (Double(j) - 1) * s * 0.866 + rng.range(-0.24, 0.24) * s
                line.append(pt(px, py))
                pr.append(rng.next())
            }
            grid.append(line)
            pore.append(pr)
        }
        var net = Path()
        for j in 0..<rows {
            for i in 0..<cols {
                let p = grid[j][i]
                if i + 1 < cols { net.move(to: p); net.addLine(to: grid[j][i + 1]) }
                if j + 1 < rows {
                    let k = j % 2 == 0 ? i - 1 : i
                    if k >= 0 { net.move(to: p); net.addLine(to: grid[j + 1][k]) }
                    if k + 1 < cols { net.move(to: p); net.addLine(to: grid[j + 1][k + 1]) }
                }
            }
        }
        let lw = (0.4 + 0.75 * rough) * u
        c.stroke(net.offsetBy(dx: 0.9 * u, dy: 0.9 * u), with: .color(Color.white.opacity(0.06 + 0.26 * rough)),
                 style: StrokeStyle(lineWidth: lw, lineCap: .round))
        c.stroke(net, with: .color(RGB(0.52, 0.30, 0.25).alpha(0.12 + 0.40 * rough)), style: StrokeStyle(lineWidth: lw, lineCap: .round))
        for j in 0..<rows {
            for i in 0..<cols where pore[j][i] < 0.5 {
                let p = grid[j][i]
                let rad = (0.5 + 1.7 * rough * (0.5 + pore[j][i])) * u
                let box = CGRect(x: Double(p.x) - rad, y: Double(p.y) - rad * 0.8, width: rad * 2, height: rad * 1.6)
                c.fill(Path(ellipseIn: box.offsetBy(dx: 0.7 * u, dy: 0.7 * u)), with: .color(Color.white.opacity(0.25 * rough)))
                c.fill(Path(ellipseIn: box), with: .color(RGB(0.36, 0.19, 0.16).alpha(0.4 + 0.35 * rough)))
            }
        }
        // Even specular return on smooth skin.
        let sr = w * 0.55
        c.fill(Path(ellipseIn: CGRect(x: x0 + w * 0.3 - sr, y: top0 + h * 0.15 - sr * 0.7, width: sr * 2, height: sr * 1.4)),
               with: .radialGradient(Gradient(colors: [Color.white.opacity(0.06 + 0.3 * (1 - rough)), Color.white.opacity(0)]),
                                     center: pt(x0 + w * 0.3, top0 + h * 0.15), startRadius: 0, endRadius: sr))
    }
}

// MARK: - Peptide glyphs

enum PeptideGlyph {
    static let lipid = RGB(0.86, 0.62, 0.18)

    private static func wave(_ n: Int, x0: Double, dx: Double, y: Double, amp: Double, f: Double) -> [(Double, Double)] {
        var out: [(Double, Double)] = []
        for i in 0..<n {
            let t = Double(i)
            out.append((x0 + t * dx, y + amp * sin(t * f)))
        }
        return out
    }

    static func draw(_ id: String, in ctx: GraphicsContext, rect: CGRect, time: Double, palette: ArtPalette) {
        let tile = Path(roundedRect: rect, cornerRadius: rect.width * 0.22, style: .continuous)
        ctx.fill(tile, with: .color(palette.wash))
        var c = ctx
        c.clip(to: tile)
        let g = Pen(c: c, ox: Double(rect.minX), oy: Double(rect.minY), S: Double(rect.width), time: time,
                    palette: palette, labels: rect.width >= 64)
        switch id {
        case "collagen":
            let cols = [RGB(0.86, 0.36, 0.30), RGB(0.97, 0.76, 0.56), RGB(0.62, 0.30, 0.38)]
            g.helix(x0: 0.09, x1: 0.91, cy: 0.5, amp: 0.15, turns: 1.7, n: 40, r: 0.03, cols: cols,
                    gaps: [0.30...0.37, 0.63...0.70]) { t in t < 0.33 ? -0.05 : (t < 0.67 ? 0.05 : -0.03) }
        case "collagen-lmw":
            let col = RGB(0.93, 0.60, 0.36)
            let groups: [(Double, Double, String, Double)] = [(0.24, 0.26, "GP", 0.3), (0.68, 0.24, "PO", -0.4), (0.44, 0.52, "GPO", 0.15),
                                                               (0.22, 0.76, "PO", -0.2), (0.72, 0.74, "GP", 0.5)]
            for (k, grp) in groups.enumerated() {
                let dx = sin(time * 0.8 + Double(k) * 1.7) * 0.018, dy = cos(time * 0.7 + Double(k) * 2.1) * 0.018
                let letters = Array(grp.2)
                var pts: [(Double, Double)] = []
                for i in 0..<letters.count {
                    let d = (Double(i) - Double(letters.count - 1) / 2) * 0.135
                    pts.append((grp.0 + dx + d * cos(grp.3), grp.1 + dy + d * sin(grp.3)))
                }
                g.chain(grp.2, pts, r: 0.066, col: k % 2 == 0 ? col : col.shade(-0.14), bob: 0)
            }
        case "collagen-cream":
            g.skinSurface(y: 0.70)
            let cols = [RGB(0.86, 0.36, 0.30), RGB(0.97, 0.76, 0.56), RGB(0.62, 0.30, 0.38)]
            g.helix(x0: 0.07, x1: 0.93, cy: 0.38, amp: 0.13, turns: 1.9, n: 44, r: 0.028, cols: cols, gaps: []) { _ in 0 }
        case "ghk-cu":
            let blue = RGB(0.18, 0.44, 0.80)
            let cx = 0.5, cy = 0.62, rr = 0.30
            let angles = [-150.0, -90.0, -30.0]
            let pts = angles.map { (cx + rr * cos($0 * .pi / 180), cy + rr * sin($0 * .pi / 180)) }
            for p in pts { g.bond([(cx, cy), p], dashed: true) }
            let pulse = 0.5 + 0.5 * sin(time * 2.2)
            g.ring(cx, cy, 0.175 + 0.03 * pulse, RGB(0.85, 0.50, 0.22).alpha(0.55 - 0.4 * pulse), 0.02)
            g.chain("GHK", pts, r: 0.098, col: blue, bob: 0.006)
            g.sphere(cx, cy, 0.15, RGB(0.83, 0.49, 0.24), "Cu")
        case "matrixyl":
            let pts = wave(5, x0: 0.40, dx: 0.122, y: 0.5, amp: 0.07, f: 1.5)
            g.tail(to: pts[0], fromX: 0.07)
            g.chain("KTTKS", pts, r: 0.066, col: RGB(0.46, 0.34, 0.72), bob: 0.01)
        case "matrixyl-3000":
            let a = [(0.50, 0.32), (0.64, 0.32), (0.78, 0.32)], b = [(0.44, 0.68), (0.565, 0.68), (0.69, 0.68), (0.815, 0.68)]
            g.tail(to: a[0], fromX: 0.10)
            g.chain("GHK", a, r: 0.064, col: RGB(0.56, 0.32, 0.66), bob: 0.01)
            g.tail(to: b[0], fromX: 0.07)
            g.chain("GQPR", b, r: 0.058, col: RGB(0.26, 0.48, 0.72), bob: 0.01)
        case "argireline":
            let teal = RGB(0.14, 0.56, 0.54)
            let pts = wave(6, x0: 0.16, dx: 0.136, y: 0.34, amp: 0.03, f: 1.3)
            g.chain("EEMQRR", pts, r: 0.062, col: teal, bob: 0.008)
            g.signal(y: 0.73, blockX: 0.5, col: teal)
        case "epitalon":
            let indigo = RGB(0.34, 0.36, 0.66)
            g.chain("AEDG", [(0.26, 0.27), (0.42, 0.27), (0.58, 0.27), (0.74, 0.27)], r: 0.068, col: indigo, bob: 0.008)
            g.chromosome(cx: 0.5, cy: 0.70, col: indigo)
        case "bpc-157":
            var pts: [(Double, Double)] = []
            for row in 0..<3 {
                for i in 0..<5 {
                    let k = row % 2 == 0 ? i : 4 - i
                    pts.append((0.18 + Double(k) * 0.16, 0.27 + Double(row) * 0.23))
                }
            }
            g.chain("GEPPPGKPADDAGLV", pts, r: 0.064, col: RGB(0.42, 0.48, 0.56), bob: 0.006)
        default:
            let pts = wave(5, x0: 0.2, dx: 0.15, y: 0.5, amp: 0.06, f: 1.4)
            g.chain("", pts, r: 0.066, col: RGB(0.45, 0.45, 0.45), bob: 0.01)
        }
        ctx.stroke(tile, with: .color(palette.rule), lineWidth: 1)
    }

    /// Unit-square drawing helpers.
    struct Pen {
        let c: GraphicsContext
        let ox: Double
        let oy: Double
        let S: Double
        let time: Double
        let palette: ArtPalette
        let labels: Bool

        func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: ox + x * S, y: oy + y * S) }

        func sphere(_ x: Double, _ y: Double, _ r: Double, _ col: RGB, _ label: String = "") {
            let center = p(x, y), rad = r * S
            let box = CGRect(x: Double(center.x) - rad, y: Double(center.y) - rad, width: rad * 2, height: rad * 2)
            c.fill(Path(ellipseIn: box.offsetBy(dx: 0, dy: rad * 0.16)), with: .color(Color.black.opacity(0.16)))
            c.fill(Path(ellipseIn: box), with: .radialGradient(
                Gradient(colors: [col.shade(0.5).color, col.color, col.shade(-0.42).color]),
                center: CGPoint(x: Double(center.x) - rad * 0.35, y: Double(center.y) - rad * 0.4), startRadius: 0, endRadius: rad * 1.55))
            c.stroke(Path(ellipseIn: box), with: .color(col.shade(-0.5).alpha(0.6)), lineWidth: max(0.5, rad * 0.06))
            c.fill(Path(ellipseIn: CGRect(x: Double(center.x) - rad * 0.58, y: Double(center.y) - rad * 0.68, width: rad * 0.5, height: rad * 0.32)),
                   with: .color(Color.white.opacity(0.6)))
            if labels && !label.isEmpty {
                let size = rad * (label.count > 1 ? 0.95 : 1.15)
                c.draw(Text(label).font(.system(size: size, weight: .heavy, design: .rounded)).foregroundColor(.white),
                       at: center, anchor: .center)
            }
        }

        func bond(_ pts: [(Double, Double)], dashed: Bool = false) {
            var path = Path()
            path.addLines(pts.map { p($0.0, $0.1) })
            let dash: [CGFloat] = dashed ? [CGFloat(0.025 * S), CGFloat(0.025 * S)] : []
            c.stroke(path, with: .color(palette.ink.opacity(dashed ? 0.45 : 0.7)),
                     style: StrokeStyle(lineWidth: (dashed ? 0.014 : 0.026) * S, lineCap: .round, lineJoin: .round, dash: dash))
        }

        func ring(_ x: Double, _ y: Double, _ r: Double, _ color: Color, _ width: Double) {
            let center = p(x, y), rad = r * S
            c.stroke(Path(ellipseIn: CGRect(x: Double(center.x) - rad, y: Double(center.y) - rad, width: rad * 2, height: rad * 2)),
                     with: .color(color), lineWidth: width * S)
        }

        func chain(_ letters: String, _ pts: [(Double, Double)], r: Double, col: RGB, bob: Double) {
            let chars = Array(letters)
            let moved = pts.enumerated().map { ($1.0, $1.1 + bob * sin(time * 1.8 + Double($0) * 0.8)) }
            bond(moved)
            for (i, q) in moved.enumerated() {
                sphere(q.0, q.1, r, col, i < chars.count ? String(chars[i]) : "")
            }
        }

        /// Palmitoyl chain: zigzag hydrocarbon tail joined to the first residue.
        func tail(to head: (Double, Double), fromX: Double) {
            var path = Path()
            let n = 7
            let step = (head.0 - fromX) / Double(n)
            for i in 0...n {
                let wob = 0.008 * sin(time * 1.8 + Double(i))
                let q = p(fromX + Double(i) * step, head.1 + (i == n ? 0 : (i % 2 == 0 ? 0.034 : -0.034)) + wob)
                if i == 0 { path.move(to: q) } else { path.addLine(to: q) }
            }
            c.stroke(path, with: .color(PeptideGlyph.lipid.shade(-0.35).color),
                     style: StrokeStyle(lineWidth: 0.05 * S, lineCap: .round, lineJoin: .round))
            c.stroke(path, with: .color(PeptideGlyph.lipid.color), style: StrokeStyle(lineWidth: 0.032 * S, lineCap: .round, lineJoin: .round))
        }

        /// Triple helix as depth-sorted beads; rotation runs on `time`.
        func helix(x0: Double, x1: Double, cy: Double, amp: Double, turns: Double, n: Int, r: Double, cols: [RGB],
                   gaps: [ClosedRange<Double>], offset: (Double) -> Double) {
            var beads: [(z: Double, x: Double, y: Double, r: Double, col: RGB)] = []
            for s in 0..<3 {
                for i in 0..<n {
                    let t = Double(i) / Double(n - 1)
                    if gaps.contains(where: { $0.contains(t) }) { continue }
                    let th = t * turns * 2 * .pi + Double(s) * 2 * .pi / 3 + time * 0.9
                    let z = cos(th)
                    beads.append((z, lerp(x0, x1, t), cy + offset(t) + amp * sin(th), r * (0.8 + 0.2 * z), cols[s].shade(-0.22 * (1 - z) / 2)))
                }
            }
            for b in beads.sorted(by: { $0.z < $1.z }) { sphere(b.x, b.y, b.r, b.col) }
        }

        /// Skin line with a water film: topical collagen stays on the surface.
        func skinSurface(y: Double) {
            var top: [CGPoint] = []
            for i in 0...24 {
                let t = Double(i) / 24
                top.append(p(t, y + 0.02 * sin(t * 7)))
            }
            var body = Path()
            body.addLines(top)
            body.addLine(to: p(1, 1)); body.addLine(to: p(0, 1)); body.closeSubpath()
            c.fill(body, with: .linearGradient(Gradient(colors: [SkinArt.epiTop.color, SkinArt.dermTop.color]),
                                               startPoint: p(0, y), endPoint: p(0, 1)))
            var line = Path()
            line.addLines(top)
            let shimmer = 0.6 + 0.2 * sin(time * 2)
            c.stroke(line, with: .color(SkinArt.water.alpha(shimmer)), style: StrokeStyle(lineWidth: 0.06 * S, lineCap: .round))
            c.stroke(line.offsetBy(dx: 0, dy: -0.012 * S), with: .color(Color.white.opacity(0.7)),
                     style: StrokeStyle(lineWidth: 0.012 * S, lineCap: .round, dash: [CGFloat(0.08 * S), CGFloat(0.06 * S)]))
        }

        /// Nerve signal that stops at the block: muscle contraction signalling inhibited.
        func signal(y: Double, blockX: Double, col: RGB) {
            var path = Path()
            for i in 0...80 {
                let x = 0.10 + 0.80 * Double(i) / 80
                let env = x < blockX ? 0.085 * min(1, (x - 0.10) * 12) : 0.085 * exp(-(x - blockX) * 22)
                let q = p(x, y + env * sin(x * 44 - time * 5))
                if i == 0 { path.move(to: q) } else { path.addLine(to: q) }
            }
            c.stroke(path, with: .color(col.shade(-0.1).color), style: StrokeStyle(lineWidth: 0.03 * S, lineCap: .round, lineJoin: .round))
            var bar = Path()
            bar.move(to: p(blockX, y - 0.13)); bar.addLine(to: p(blockX, y + 0.13))
            c.stroke(bar, with: .color(palette.ink), style: StrokeStyle(lineWidth: 0.04 * S, lineCap: .round))
        }

        /// Chromosome with telomere caps.
        func chromosome(cx: Double, cy: Double, col: RGB) {
            let dx = 0.105, dy = 0.15
            let arms = [((cx - dx, cy - dy), (cx + dx, cy + dy)), ((cx + dx, cy - dy), (cx - dx, cy + dy))]
            let pulse = 0.65 + 0.35 * sin(time * 2.4)
            for arm in arms {
                var path = Path()
                path.move(to: p(arm.0.0, arm.0.1)); path.addLine(to: p(arm.1.0, arm.1.1))
                c.stroke(path, with: .color(col.shade(-0.4).color), style: StrokeStyle(lineWidth: 0.105 * S, lineCap: .round))
                c.stroke(path, with: .color(col.shade(0.1).color), style: StrokeStyle(lineWidth: 0.08 * S, lineCap: .round))
                for (end, other) in [(arm.0, arm.1), (arm.1, arm.0)] {
                    var cap = Path()
                    cap.move(to: p(end.0, end.1))
                    cap.addLine(to: p(lerp(end.0, other.0, 0.14), lerp(end.1, other.1, 0.14)))
                    c.stroke(cap, with: .color(RGB(0.97, 0.72, 0.22).alpha(pulse)), style: StrokeStyle(lineWidth: 0.08 * S, lineCap: .round))
                }
            }
            c.fill(Path(ellipseIn: CGRect(origin: p(cx - 0.035, cy - 0.035), size: CGSize(width: 0.07 * S, height: 0.07 * S))),
                   with: .color(col.shade(-0.45).color))
        }
    }
}

// MARK: - Views

/// Before panel and after panel of one skin measure. The after panel animates from baseline to `amount`.
struct EffectArtView: View {
    let parameter: SkinParameter
    var amount: Double = 1
    var palette: ArtPalette = .app
    var clock: Double? = nil
    var labels = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 4) {
            if let clock {
                canvas(clock)
            } else if reduceMotion {
                canvas(3.0)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { tl in
                    canvas(tl.date.timeIntervalSinceReferenceDate)
                }
            }
            if labels {
                HStack(spacing: 0) {
                    Text("BEFORE").frame(maxWidth: .infinity)
                    Text("AFTER").frame(maxWidth: .infinity)
                }
                .font(.system(size: 9, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(palette.muted)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("\(parameter.title), before and after")
    }

    private func canvas(_ time: Double) -> some View {
        Canvas { ctx, size in
            let gap = size.width * 0.03
            let pw = (size.width - gap) / 2
            let progress = parameter == .elasticity ? 1 : SkinArt.loop(time)
            SkinArt.draw(parameter, in: ctx, rect: CGRect(x: 0, y: 0, width: pw, height: size.height),
                         a: 0, time: time, palette: palette)
            SkinArt.draw(parameter, in: ctx, rect: CGRect(x: pw + gap, y: 0, width: pw, height: size.height),
                         a: amount * progress, time: time, palette: palette)
        }
    }
}

struct PeptideGlyphView: View {
    let id: String
    var palette: ArtPalette = .app
    var clock: Double? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let clock {
                canvas(clock)
            } else if reduceMotion {
                canvas(0)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { tl in
                    canvas(tl.date.timeIntervalSinceReferenceDate)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func canvas(_ time: Double) -> some View {
        Canvas { ctx, size in
            let side = min(size.width, size.height)
            PeptideGlyph.draw(id, in: ctx, rect: CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side),
                              time: time, palette: palette)
        }
    }
}

/// One row per measured effect: animated before/after art, the measure and its trial value.
struct PeptideEffectBoard: View {
    let effects: [SkinEffectValue]
    let weeks: Int
    var palette: ArtPalette = .app
    var clock: Double? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(effects) { e in
                HStack(alignment: .top, spacing: 14) {
                    EffectArtView(parameter: e.parameter, amount: e.amount, palette: palette, clock: clock)
                        .frame(width: 190, height: 84)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(e.parameter.title).font(.subheadline.weight(.semibold)).foregroundStyle(palette.ink)
                        Text("\(e.parameter.sign)\(Int(e.percent.rounded()))% at \(weeks) wk")
                            .font(.caption).monospacedDigit().foregroundStyle(palette.muted)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }
}
