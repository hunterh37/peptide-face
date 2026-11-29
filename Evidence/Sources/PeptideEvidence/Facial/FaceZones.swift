import Foundation

/// Measurement zones for one standardised face, mirroring `FaceCore.geometry(for:)` in
/// `App/Sources/FaceCore.swift` (Hunter's What-if engine), with a top-left origin.
/// critic.py reads the same three channels from `{subject}_zones.png`.
public struct FaceZones: Sendable {
    /// Face width W in pixels of the standardised image. All sizes below are fractions of W.
    public let faceWidth: Double
    /// Face outline with eyes, brows and lips removed, before the colour gate (FaceCore `shape`).
    public let skinShape: Plane
    /// zones.g: skin after the colour gate (FaceCore `mask`).
    public let skin: Plane
    /// zones.r: `max(wrinkle zones, 0.5 * skin) * skin`. Wrinkle zones count fully, other skin half.
    public let wrinkleWeight: Plane
    /// zones.b: under-eye ellipses gated by skin.
    public let underEye: Plane
    /// Eye regions (grown x1.45). Not in FaceCore; used only for the sharpness check.
    public let eyes: Plane
    /// Cheek patches below each eye, used for the colour gate and the lighting balance check.
    public let cheekPatches: [FaceRect]
}

enum FaceZoneBuilder {
    /// - Parameters:
    ///   - image: the standardised face (see `FaceNormalizer`).
    ///   - lm, box: landmarks and face box in that image's coordinates.
    ///   - W: face width in that image (the standardised width).
    static func build(image: RGB8Image, landmarks lm: FaceLandmarkSet, box: FaceRect, faceWidth W: Double) -> FaceZones {
        let w = image.width, h = image.height
        let outline = lm.faceContour
        let topY = max(box.minY - box.height * 0.08, 0)

        // Skin shape: contour closed over the forehead, feathered W*0.03.
        var outer = MaskCanvas(width: w, height: h)
        if let first = outline.first, let last = outline.last {
            outer.fillPolygon(outline + [FacePoint(x: last.x, y: topY), FacePoint(x: first.x, y: topY)], value: 1)
        }
        let outerM = ImageFilters.gaussianBlur(outer.plane, sigma: W * 0.03, border: .replicate)

        // Eyes, lips and brows removed with a tight feather.
        var holes = MaskCanvas(width: w, height: h, fill: 1)
        for (region, g) in [(lm.leftEye, 1.45), (lm.rightEye, 1.45), (lm.outerLips, 1.12),
                            (lm.leftEyebrow, 1.2), (lm.rightEyebrow, 1.2)] where region.count > 2 {
            holes.fillPolygon(FaceGeometryMath.grow(region, by: g), value: 0)
        }
        let holesM = ImageFilters.gaussianBlur(holes.plane, sigma: W * 0.008, border: .replicate)
        let skinShape = outerM.combined(with: holesM, *)

        // Wrinkle zones: forehead, glabella, crow's feet, under-eye, nasolabial, perioral; nose removed.
        var wrinkle = MaskCanvas(width: w, height: h)
        let c = FaceGeometryMath.centroid
        if let lb = c(lm.leftEyebrow), let rb = c(lm.rightEyebrow) {
            let browY = min(lb.y, rb.y) // the higher brow
            let midX = (lb.x + rb.x) / 2
            wrinkle.fillEllipse(center: FacePoint(x: midX, y: (browY + topY) / 2 - W * 0.02),
                                width: W * 0.75, height: max(W * 0.12, browY - topY), value: 1)
            wrinkle.fillEllipse(center: FacePoint(x: midX, y: browY + W * 0.01), width: W * 0.16, height: W * 0.14, value: 1)
        }
        let faceCentre = c(outline)
        for eye in [lm.leftEye, lm.rightEye] {
            guard let e = c(eye), let fc = faceCentre else { continue }
            let out: Double = e.x < fc.x ? -1 : 1
            wrinkle.fillEllipse(center: FacePoint(x: e.x + out * W * 0.17, y: e.y), width: W * 0.16, height: W * 0.17, value: 1)
            wrinkle.fillEllipse(center: FacePoint(x: e.x, y: e.y + W * 0.08), width: W * 0.24, height: W * 0.1, value: 1)
        }
        if let nc = c(lm.nose), let lc = c(lm.outerLips), let minX = lm.outerLips.map(\.x).min(),
           let maxX = lm.outerLips.map(\.x).max() {
            for x in [minX - W * 0.05, maxX + W * 0.05] {
                wrinkle.fillEllipse(center: FacePoint(x: (x + nc.x) / 2 + (x - nc.x) * 0.25, y: (nc.y + lc.y) / 2),
                                    width: W * 0.12, height: W * 0.24, value: 1)
            }
            wrinkle.fillEllipse(center: lc, width: (maxX - minX) + W * 0.15, height: W * 0.24, value: 1)
        }
        if lm.nose.count > 2 { wrinkle.fillPolygon(FaceGeometryMath.grow(lm.nose, by: 1.1), value: 0) }
        let wrinkleM = ImageFilters.gaussianBlur(wrinkle.plane, sigma: W * 0.05, border: .replicate)

        var under = MaskCanvas(width: w, height: h)
        for eye in [lm.leftEye, lm.rightEye] {
            guard let e = c(eye) else { continue }
            under.fillEllipse(center: FacePoint(x: e.x, y: e.y + W * 0.085), width: W * 0.22, height: W * 0.09, value: 1)
        }
        let underM = ImageFilters.gaussianBlur(under.plane, sigma: W * 0.04, border: .replicate)

        var eyesCanvas = MaskCanvas(width: w, height: h)
        for eye in [lm.leftEye, lm.rightEye] where eye.count > 2 {
            eyesCanvas.fillPolygon(FaceGeometryMath.grow(eye, by: 1.45), value: 1)
        }

        // Colour gate: keep pixels whose chromaticity and brightness match the cheeks.
        let patches: [FaceRect] = [lm.leftEye, lm.rightEye].compactMap { eye in
            guard let e = c(eye) else { return nil }
            return FaceRect(x: e.x - W * 0.06, y: e.y + W * 0.12, width: W * 0.12, height: W * 0.08)
        }
        let linear = ImageFilters.linearPlanes(image)
        let refs = patches.compactMap { meanRGB(linear, in: $0) }
        var skin = skinShape
        if !refs.isEmpty {
            let soft = linear.map { ImageFilters.gaussianBlur($0, sigma: W * 0.02, border: .replicate) }
            var gate = Plane(width: w, height: h)
            for i in 0..<gate.count {
                gate.values[i] = colourGate(soft[0].values[i], soft[1].values[i], soft[2].values[i], refs: refs)
            }
            let gateM = ImageFilters.gaussianBlur(gate, sigma: W * 0.012, border: .replicate)
            skin = skinShape.combined(with: gateM, *)
        }

        let wrinkleWeight = wrinkleM.combined(with: skin) { max($0, 0.5 * $1) * $1 }
        let underEye = underM.combined(with: skin, *)
        return FaceZones(faceWidth: W, skinShape: skinShape, skin: skin, wrinkleWeight: wrinkleWeight,
                         underEye: underEye, eyes: eyesCanvas.plane, cheekPatches: patches)
    }

    /// Mean of three planes over pixels whose centres lie in `rect`; nil if none do.
    static func meanRGB(_ p: [Plane], in rect: FaceRect) -> [Double]? {
        let w = p[0].width, h = p[0].height
        let x0 = max(0, Int((rect.minX - 0.5).rounded(.up))), x1 = min(w - 1, Int((rect.maxX - 0.5).rounded(.down)))
        let y0 = max(0, Int((rect.minY - 0.5).rounded(.up))), y1 = min(h - 1, Int((rect.maxY - 0.5).rounded(.down)))
        guard x0 <= x1, y0 <= y1 else { return nil }
        var sum = [0.0, 0.0, 0.0]
        for y in y0...y1 {
            for x in x0...x1 { for k in 0..<3 { sum[k] += Double(p[k][x, y]) } }
        }
        let n = Double((x1 - x0 + 1) * (y1 - y0 + 1))
        return sum.map { $0 / n }
    }

    /// FaceCore's `pfGate` kernel on linear RGB.
    static func colourGate(_ r: Float, _ g: Float, _ b: Float, refs: [[Double]]) -> Float {
        func smoothstep(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
            let t = max(0, min(1, (x - e0) / (e1 - e0)))
            return t * t * (3 - 2 * t)
        }
        let s = Double(r) + Double(g) + Double(b) + 0.003
        let cr = Double(r) / s, cg = Double(g) / s, cb = Double(b) / s
        let L = s / 3
        var best = 0.0
        for ref in refs {
            let rs = ref[0] + ref[1] + ref[2] + 0.003
            let d = ((cr - ref[0] / rs) * (cr - ref[0] / rs) + (cg - ref[1] / rs) * (cg - ref[1] / rs)
                     + (cb - ref[2] / rs) * (cb - ref[2] / rs)).squareRoot()
            let lr = abs(log((L + 0.01) / (rs / 3 + 0.01)))
            let tol = 1 + 0.02 / (L + 0.01)
            let gv = (1 - smoothstep(0.065 * tol, 0.13 * tol, d)) * (1 - smoothstep(2.2, 3.2, lr))
            best = max(best, gv)
        }
        return Float(best)
    }
}
