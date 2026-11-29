import Foundation
import CoreGraphics
import Vision
import simd

/// Tight face crop of an imported photo plus the landmarks the 3D transfer needs. Runs on device (Vision).
struct FaceCrop: @unchecked Sendable {
    /// Square crop around the face, `size` px, origin top-left.
    let image: CGImage
    /// Pixel coordinates in `image`, y down.
    let eyeA: CGPoint, eyeB: CGPoint, mouth: CGPoint, nose: CGPoint
    /// Face outline (jaw + brow line) in crop pixels, used for the alpha matte.
    let outline: [CGPoint]
    let size: Int
    /// Image-left eye and image-right eye.
    var eyes: (left: CGPoint, right: CGPoint) { eyeA.x <= eyeB.x ? (eyeA, eyeB) : (eyeB, eyeA) }
}

enum FacePhotoImport {
    static let cropSize = 512
    /// Face box padding: the crop spans the face box plus this fraction on each side.
    static let pad: CGFloat = 0.28

    static func crop(_ cg: CGImage, size: Int = cropSize) -> FaceCrop? {
        guard let first = detect(cg) else { return nil }
        let W = CGFloat(cg.width), H = CGFloat(cg.height)
        // Vision box is normalized, origin bottom-left.
        let b = first.boundingBox
        let box = CGRect(x: b.minX * W, y: (1 - b.maxY) * H, width: b.width * W, height: b.height * H)
        let side = max(box.width, box.height) * (1 + 2 * pad)
        var r = CGRect(x: box.midX - side / 2, y: box.midY - side / 2 - box.height * 0.06, width: side, height: side)
        r = r.integral
        guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data else { return nil }
        ctx.interpolationQuality = .high
        ctx.setFillColor(gray: 0, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
        let s = CGFloat(size) / r.width
        // Draw full image so the crop rect lands on the canvas (CG origin bottom-left).
        ctx.draw(cg, in: CGRect(x: -r.minX * s, y: -(H - r.maxY) * s, width: W * s, height: H * s))
        // Margin outside the source image: edge-clamp the nearest image pixel instead of black.
        let ix0 = Int(ceil(-r.minX * s)), ix1 = Int(floor((W - r.minX) * s)) - 1
        let iy0 = Int(ceil(-r.minY * s)), iy1 = Int(floor((H - r.minY) * s)) - 1   // rows top-down in memory
        if ix0 > 0 || iy0 > 0 || ix1 < size - 1 || iy1 < size - 1, ix0 <= ix1, iy0 <= iy1 {
            let px = data.bindMemory(to: UInt32.self, capacity: size * size)
            let lx = max(0, ix0), hx = min(size - 1, ix1), ly = max(0, iy0), hy = min(size - 1, iy1)
            for y in 0..<size {
                let sy = min(hy, max(ly, y))
                for x in 0..<size where x < lx || x > hx || y < ly || y > hy {
                    px[y * size + x] = px[sy * size + min(hx, max(lx, x))]
                }
            }
        }
        guard let out = ctx.makeImage() else { return nil }
        // Landmarks: re-detect on the crop for clean coordinates.
        guard let f = detect(out), let lm = f.landmarks else { return nil }
        let sz = CGSize(width: size, height: size)
        func pts(_ reg: VNFaceLandmarkRegion2D?) -> [CGPoint] {
            (reg?.pointsInImage(imageSize: sz) ?? []).map { CGPoint(x: $0.x, y: CGFloat(size) - $0.y) }
        }
        func mean(_ p: [CGPoint]) -> CGPoint? {
            p.isEmpty ? nil : CGPoint(x: p.map(\.x).reduce(0, +) / CGFloat(p.count), y: p.map(\.y).reduce(0, +) / CGFloat(p.count))
        }
        guard let e1 = mean(pts(lm.leftPupil)) ?? mean(pts(lm.leftEye)),
              let e2 = mean(pts(lm.rightPupil)) ?? mean(pts(lm.rightEye)),
              let m = mean(pts(lm.outerLips)) else { return nil }
        let n = mean(pts(lm.noseCrest)) ?? CGPoint(x: (e1.x + e2.x) / 2, y: (e1.y + m.y) / 2)
        var outline = pts(lm.faceContour)
        let brows = pts(lm.leftEyebrow) + pts(lm.rightEyebrow)
        if !brows.isEmpty {
            // Close the contour over the forehead: brows lifted by 0.42 eye-mouth distance (stays under hairline and headwear).
            let lift = abs(m.y - (e1.y + e2.y) / 2) * 0.42
            outline += brows.sorted { $0.x > $1.x }.map { CGPoint(x: $0.x, y: $0.y - lift) }
        }
        return FaceCrop(image: out, eyeA: e1, eyeB: e2, mouth: m, nose: n, outline: outline, size: size)
    }

    private static func detect(_ cg: CGImage) -> VNFaceObservation? {
        let req = VNDetectFaceLandmarksRequest()
        try? VNImageRequestHandler(cgImage: cg).perform([req])
        return req.results?.max { $0.boundingBox.width < $1.boundingBox.width }
    }

    /// Feathered face matte for `crop` (white inside the outline), same size.
    static func matte(_ crop: FaceCrop, feather: CGFloat = 0.09) -> CGImage? {
        let n = crop.size
        guard crop.outline.count > 5,
              let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.setFillColor(gray: 0, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: n, height: n))
        // Hull in CG space (flip y), shrunk toward centroid, drawn with concentric rings for a soft edge.
        let pts = hull(crop.outline.map { CGPoint(x: $0.x, y: CGFloat(n) - $0.y) })
        let c = CGPoint(x: pts.map(\.x).reduce(0, +) / CGFloat(pts.count), y: pts.map(\.y).reduce(0, +) / CGFloat(pts.count))
        let steps = 16
        for i in 0..<steps {
            let t = CGFloat(i) / CGFloat(steps - 1)
            let k = 1 - feather * 2 * t                         // outer ring first (largest, transparent), inner rings paint over it
            ctx.setFillColor(gray: t * t * (3 - 2 * t), alpha: 1)
            ctx.beginPath()
            for (j, p) in pts.enumerated() {
                let q = CGPoint(x: c.x + (p.x - c.x) * k, y: c.y + (p.y - c.y) * k)
                j == 0 ? ctx.move(to: q) : ctx.addLine(to: q)
            }
            ctx.closePath(); ctx.fillPath()
        }
        return ctx.makeImage()
    }

    /// Monotone chain convex hull.
    static func hull(_ p: [CGPoint]) -> [CGPoint] {
        let s = p.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
        guard s.count > 2 else { return s }
        func cross(_ o: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat { (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x) }
        var lo: [CGPoint] = [], hi: [CGPoint] = []
        for q in s { while lo.count >= 2 && cross(lo[lo.count - 2], lo[lo.count - 1], q) <= 0 { lo.removeLast() }; lo.append(q) }
        for q in s.reversed() { while hi.count >= 2 && cross(hi[hi.count - 2], hi[hi.count - 1], q) <= 0 { hi.removeLast() }; hi.append(q) }
        return Array(lo.dropLast() + hi.dropLast())
    }

    /// Mean cheek color (sRGB 0...1) under the eyes, exposure-normalized, for the body skin tone.
    /// Underexposed selfies read as deep skin; the crop's 97th-percentile luma is lifted toward 0.92 (gain 1...2.5).
    static func cheekColor(_ crop: FaceCrop, normalize: Bool = true) -> SIMD3<Float> {
        let fallback = SIMD3<Float>(0.86, 0.68, 0.58)
        let n = crop.size
        guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = ctx.data else { return fallback }
        ctx.draw(crop.image, in: CGRect(x: 0, y: 0, width: n, height: n))
        let px = data.bindMemory(to: UInt8.self, capacity: n * n * 4)
        let (l, r) = crop.eyes
        let d = r.x - l.x
        var acc = SIMD3<Float>(0, 0, 0), cnt: Float = 0
        for e in [l, r] {
            let cx = Int(e.x), cy = Int(e.y + d * 0.55), rad = max(2, Int(d * 0.12))
            for y in (cy - rad)...(cy + rad) where y >= 0 && y < n {
                for x in (cx - rad)...(cx + rad) where x >= 0 && x < n {
                    let i = (y * n + x) * 4   // bitmap rows are top-down in memory
                    acc += SIMD3(Float(px[i]), Float(px[i + 1]), Float(px[i + 2])) / 255; cnt += 1
                }
            }
        }
        guard cnt > 0 else { return fallback }
        // Raw photo albedo: the shell shows the photo pixels as is, so the body matches them without exposure gain.
        if !normalize { return acc / cnt }
        // Exposure: 97th percentile of max(r,g,b) over the face matte region (center 60% of the crop).
        var hist = [Int](repeating: 0, count: 256), total = 0
        let lo = n / 5, hi = n - n / 5
        for y in stride(from: lo, to: hi, by: 2) {
            for x in stride(from: lo, to: hi, by: 2) {
                let i = (y * n + x) * 4
                hist[Int(max(px[i], px[i + 1], px[i + 2]))] += 1; total += 1
            }
        }
        var p97: Float = 1, run = 0
        for v in stride(from: 255, through: 0, by: -1) { run += hist[v]; if Float(run) >= Float(total) * 0.03 { p97 = Float(v) / 255; break } }
        func lin(_ c: Float) -> Float { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        func srgb(_ c: Float) -> Float { c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055 }
        let gain = min(2.5, max(1, lin(0.92) / max(lin(p97), 0.001)))
        let m = acc / cnt
        return SIMD3(srgb(min(1, lin(m.x) * gain)), srgb(min(1, lin(m.y) * gain)), srgb(min(1, lin(m.z) * gain)))
    }

    /// Per-pixel skin weight (row-major, top-down, 0...1) for the forehead: pixels above the brows whose CIELAB
    /// chroma or lightness is far from the cheek color (headwear, hair) go to 0; below the brows everything is 1.
    static func foreheadSkin(_ crop: FaceCrop) -> [Float] {
        let n = crop.size
        var w = [Float](repeating: 1, count: n * n)
        guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = ctx.data else { return w }
        ctx.draw(crop.image, in: CGRect(x: 0, y: 0, width: n, height: n))
        let px = data.bindMemory(to: UInt8.self, capacity: n * n * 4)
        func lab(_ i: Int) -> SIMD3<Float> {
            func lin(_ c: UInt8) -> Float { let v = Float(c) / 255; return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            let R = lin(px[i]), G = lin(px[i + 1]), B = lin(px[i + 2])
            let X = (0.4124 * R + 0.3576 * G + 0.1805 * B) / 0.9505, Y = 0.2126 * R + 0.7152 * G + 0.0722 * B
            let Z = (0.0193 * R + 0.1192 * G + 0.9505 * B) / 1.089
            func f(_ t: Float) -> Float { t > 0.008856 ? pow(t, 1 / 3) : 7.787 * t + 16 / 116 }
            return SIMD3(116 * f(Y) - 16, 500 * (f(X) - f(Y)), 200 * (f(Y) - f(Z)))
        }
        let (l, r) = crop.eyes
        let d = r.x - l.x
        // Reference: cheeks and the brow-to-eye band center (forehead skin just above the nose bridge).
        var ref: [SIMD3<Float>] = []
        for c in [CGPoint(x: l.x, y: l.y + d * 0.55), CGPoint(x: r.x, y: r.y + d * 0.55), CGPoint(x: (l.x + r.x) / 2, y: (l.y + r.y) / 2 - d * 0.45)] {
            let rad = max(2, Int(d * 0.1))
            for y in (Int(c.y) - rad)...(Int(c.y) + rad) where y >= 0 && y < n {
                for x in (Int(c.x) - rad)...(Int(c.x) + rad) where x >= 0 && x < n { ref.append(lab((y * n + x) * 4)) }
            }
        }
        guard !ref.isEmpty else { return w }
        let mean = ref.reduce(.zero, +) / Float(ref.count)
        let browY = Float(min(l.y, r.y) - d * 0.3)
        let ramp = Float(d * 0.25)
        var raw = [Float](repeating: 1, count: n * n)
        for y in 0..<min(n, Int(browY + ramp) + 1) {
            let above = min(1, max(0, (browY + ramp - Float(y)) / ramp))   // 0 at brow line + ramp, 1 above browY
            for x in 0..<n {
                let q = lab((y * n + x) * 4)
                let dc = simd_length(SIMD2(q.y - mean.y, q.z - mean.z)), dl = abs(q.x - mean.x)
                let dist = max(dc, dl * 0.45)
                let t = min(1, max(0, (dist - 10) / 12))
                let skin = 1 - t * t * (3 - 2 * t)
                raw[y * n + x] = 1 - above * (1 - skin)
            }
        }
        // Box blur (radius ~1.5 % of the crop) so the mask edge is soft.
        let k = max(2, n / 64)
        var tmp = raw
        for y in 0..<n {
            var acc: Float = 0
            for x in -k...k { acc += raw[y * n + min(n - 1, max(0, x))] }
            for x in 0..<n {
                tmp[y * n + x] = acc / Float(2 * k + 1)
                acc += raw[y * n + min(n - 1, x + k + 1)] - raw[y * n + max(0, x - k)]
            }
        }
        for x in 0..<n {
            var acc: Float = 0
            for y in -k...k { acc += tmp[min(n - 1, max(0, y)) * n + x] }
            for y in 0..<n {
                // Remap the blurred mask so the soft edge sits inside the skin side (headwear rims do not bleed in).
                let b = acc / Float(2 * k + 1), t = min(1, max(0, (b - 0.45) / 0.5))
                w[y * n + x] = t * t * (3 - 2 * t)
                acc += tmp[min(n - 1, y + k + 1) * n + x] - tmp[max(0, y - k) * n + x]
            }
        }
        return w
    }

    /// Median sRGB iris color: annulus 0.03-0.075 eye distance around both pupils, side band only (|dy| < 0.03), highlights and sclera dropped.
    static func irisColor(_ crop: FaceCrop) -> SIMD3<Float>? {
        let n = crop.size
        guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = ctx.data else { return nil }
        ctx.draw(crop.image, in: CGRect(x: 0, y: 0, width: n, height: n))
        let px = data.bindMemory(to: UInt8.self, capacity: n * n * 4)
        let (l, r) = crop.eyes
        let d = Float(r.x - l.x)
        var cs: [SIMD3<Float>] = []
        for e in [l, r] {
            let R = Int(ceil(d * 0.075))
            for dy in -R...R {
                for dx in -R...R {
                    let rr = sqrt(Float(dx * dx + dy * dy))
                    guard rr >= d * 0.03, rr <= d * 0.075, Float(abs(dy)) < d * 0.03 else { continue }   // side band: lids excluded
                    let x = Int(e.x) + dx, y = Int(e.y) + dy
                    guard x >= 0, y >= 0, x < n, y < n else { continue }
                    let i = (y * n + x) * 4
                    let c = SIMD3(Float(px[i]), Float(px[i + 1]), Float(px[i + 2])) / 255
                    let lum = 0.299 * c.x + 0.587 * c.y + 0.114 * c.z
                    guard lum > 0.06, lum < 0.7 else { continue }
                    cs.append(c)
                }
            }
        }
        guard cs.count > 10 else { return nil }
        func med(_ k: Int) -> Float { cs.map { $0[k] }.sorted()[cs.count / 2] }
        return SIMD3(med(0), med(1), med(2))
    }

    /// Median sRGB color of the band above the forehead outline (hair). Nil when the band is saturated (headwear) or missing.
    static func hairColor(_ crop: FaceCrop) -> SIMD3<Float>? {
        let n = crop.size
        guard let top = crop.outline.map(\.y).min(), let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = ctx.data else { return nil }
        ctx.draw(crop.image, in: CGRect(x: 0, y: 0, width: n, height: n))
        let px = data.bindMemory(to: UInt8.self, capacity: n * n * 4)
        let (l, r) = crop.eyes
        let d = r.x - l.x, cx = (l.x + r.x) / 2
        var rs: [Float] = [], gs: [Float] = [], bs: [Float] = []
        for y in Int(top - d * 0.45)..<Int(top - d * 0.15) where y >= 0 && y < n {
            for x in Int(cx - d * 0.5)..<Int(cx + d * 0.5) where x >= 0 && x < n {
                let i = (y * n + x) * 4
                rs.append(Float(px[i]) / 255); gs.append(Float(px[i + 1]) / 255); bs.append(Float(px[i + 2]) / 255)
            }
        }
        guard rs.count > 20 else { return nil }
        func med(_ a: [Float]) -> Float { a.sorted()[a.count / 2] }
        let c = SIMD3(med(rs), med(gs), med(bs))
        let mx = max(c.x, c.y, c.z), mn = min(c.x, c.y, c.z)
        guard mx > 0, (mx - mn) / mx < 0.45 else { return nil }
        return c
    }

    /// HumanHD tone and undertone whose plain-skin albedo is closest (CIELAB) to `rgb` (sRGB 0...1).
    /// Matches hue as well as lightness, so the body around the face shell has the photo's undertone.
    static func skinTone(for rgb: SIMD3<Float>) -> (tone: Float, undertone: Float) {
        func lin(_ c: Float) -> Float { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        func lab(_ R: Float, _ G: Float, _ B: Float) -> SIMD3<Float> {
            let X = (0.4124 * R + 0.3576 * G + 0.1805 * B) / 0.9505, Y = 0.2126 * R + 0.7152 * G + 0.0722 * B
            let Z = (0.0193 * R + 0.1192 * G + 0.9505 * B) / 1.089
            func f(_ t: Float) -> Float { t > 0.008856 ? pow(t, 1 / 3) : 7.787 * t + 16 / 116 }
            return SIMD3(116 * f(Y) - 16, 500 * (f(X) - f(Y)), 200 * (f(Y) - f(Z)))
        }
        // HumanHD skin renders ~15-20 % brighter than the same albedo on the unlit-photo shell (subsurface, sheen);
        // measured shell/body ratio 0.81-0.90 on man and grayman in the lab, so the fit aims at 0.82 x the photo.
        let k: Float = 0.82
        let target = lab(lin(rgb.x) * k, lin(rgb.y) * k, lin(rgb.z) * k)
        var best = (tone: tone(for: rgb), undertone: Float(0.1)), bestD = Float.greatestFiniteMagnitude
        for ti in 0...46 {
            let t = 0.03 + Float(ti) * 0.02
            for ui in 0...20 {
                let u = -1 + Float(ui) * 0.1
                let a = albedo(tone: t, undertone: u)
                let d = target - lab(a.x, a.y, a.z)
                // Lightness weighs 1.5x hue: shading in the photo shifts L more than a*, b*.
                let e = d.x * d.x * 1.5 + d.y * d.y + d.z * d.z
                if e < bestD { bestD = e; best = (t, u) }
            }
        }
        return best
    }

    /// Linear albedo of HumanHD plain skin (HumanCore SkinTone.albedo, flush 0.5), duplicated so this file needs no HumanCore import.
    static func albedo(tone: Float, undertone: Float) -> SIMD3<Float> {
        let m = 0.049 + 3.074 * pow(max(0, tone), 1.669)
        let mel = (SIMD3<Float>(1.0, 1.136, 1.169) + SIMD3(0, 0.03, 0.08) * undertone) * m
        let h = (0.17 + 0.22 * 0.5) * (1 - 0.35 * tone)
        let a = mel + SIMD3(0.05, 1.0, 0.72) * h + SIMD3(0.085, 0.372, 0.849) + SIMD3(0, 0.04, 0.22) * undertone
        return SIMD3(exp(-a.x), exp(-a.y), exp(-a.z))
    }

    /// HumanHD skin tone (0 fair ... 1 deep) from a cheek color, by Individual Typology Angle (CIELAB L*, b*).
    /// ITA 55 (very light) -> 0.05, 28 (intermediate) -> 0.28, -30 (brown) -> 0.78.
    static func tone(for rgb: SIMD3<Float>) -> Float {
        func lin(_ c: Float) -> Float { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let R = lin(rgb.x), G = lin(rgb.y), B = lin(rgb.z)
        let Y = 0.2126 * R + 0.7152 * G + 0.0722 * B
        let Z = (0.0193 * R + 0.1192 * G + 0.9505 * B) / 1.089
        func f(_ t: Float) -> Float { t > 0.008856 ? pow(t, 1 / 3) : 7.787 * t + 16 / 116 }
        let L = 116 * f(Y) - 16, b = 200 * (f(Y) - f(Z))
        let ita = atan2(L - 50, max(b, 0.5)) * 180 / .pi
        return min(0.95, max(0.03, 0.05 + (55 - ita) / 105 * 0.9))
    }
}
