import Foundation
import CoreGraphics
import Vision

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
        guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.setFillColor(gray: 0, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
        let s = CGFloat(size) / r.width
        // Draw full image so the crop rect lands on the canvas (CG origin bottom-left).
        ctx.draw(cg, in: CGRect(x: -r.minX * s, y: -(H - r.maxY) * s, width: W * s, height: H * s))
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
            // Close the contour over the forehead: brows lifted by 0.55 eye-mouth distance.
            let lift = abs(m.y - (e1.y + e2.y) / 2) * 0.55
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
    static func matte(_ crop: FaceCrop, feather: CGFloat = 0.06) -> CGImage? {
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
            let k = 1 - feather * 2 * (1 - t) - 0.02          // outer ring first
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

    /// Mean cheek color (sRGB 0...1) under the eyes, for the body skin tone.
    static func cheekColor(_ crop: FaceCrop) -> SIMD3<Float> {
        let n = crop.size
        guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = ctx.data else { return SIMD3(0.7, 0.55, 0.45) }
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
        return cnt > 0 ? acc / cnt : SIMD3(0.7, 0.55, 0.45)
    }

    /// HumanHD skin tone (0 fair ... 1 deep) from a cheek color, by relative luminance.
    static func tone(for rgb: SIMD3<Float>) -> Float {
        func lin(_ c: Float) -> Float { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let y = 0.2126 * lin(rgb.x) + 0.7152 * lin(rgb.y) + 0.0722 * lin(rgb.z)
        // y 0.45 (fair) -> 0.05, y 0.04 (deep) -> 0.9.
        return min(0.95, max(0.02, 0.05 + (0.45 - y) / 0.41 * 0.85))
    }
}
