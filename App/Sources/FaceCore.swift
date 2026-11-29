import Foundation
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Vision

/// Measured trial endpoints for one peptide, as percent change at `refWeeks`.
struct EffectProfile: Codable, Hashable {
    var wrinkle: Double      // % reduction in wrinkle depth / volume
    var elasticity: Double   // % gain in skin elasticity (R2 / cutometer)
    var hydration: Double    // % gain in corneometer hydration
    var texture: Double      // % reduction in roughness
    var evenness: Double     // % reduction in tone / redness variance
    var refWeeks: Double     // trial endpoint week
    var tauWeeks: Double     // time constant of the response curve
    var gain: Double         // display gain applied on top of measured values

    static let none = EffectProfile(wrinkle: 0, elasticity: 0, hydration: 0, texture: 0, evenness: 0,
                                    refWeeks: 12, tauWeeks: 6, gain: 1)

    /// Fraction of the trial endpoint reached at `weeks`: saturating 1 - e^(-t/tau),
    /// equal to 1 at refWeeks, capped at the plateau.
    func progress(weeks: Double) -> Double {
        let ref = 1 - exp(-refWeeks / tauWeeks)
        return (1 - exp(-max(0, weeks) / tauWeeks)) / ref
    }

    /// Percent values at `weeks`, without display gain.
    func measured(weeks: Double) -> (wrinkle: Double, elasticity: Double, hydration: Double, texture: Double, evenness: Double) {
        let p = progress(weeks: weeks)
        return (wrinkle * p, elasticity * p, hydration * p, texture * p, evenness * p)
    }
}

struct Timepoint: Hashable, Identifiable {
    let weeks: Double
    let label: String
    var id: Double { weeks }
    static let standard: [Timepoint] = [
        Timepoint(weeks: 2, label: "2 weeks"), Timepoint(weeks: 4.3, label: "1 month"),
        Timepoint(weeks: 13, label: "3 months"), Timepoint(weeks: 26, label: "6 months")
    ]
}

struct FaceGeometry {
    let width: CGFloat           // face box width in px
    let mask: CIImage            // skin, feathered, eyes/brows/lips removed
    let zones: CIImage           // r = wrinkle zones, g = skin, b = under-eye
    let jowls: (CGPoint, CGPoint)
}

enum FaceCore {
    static let context = CIContext(options: [.cacheIntermediates: false])

    // MARK: Geometry

    static func geometry(for cg: CGImage) -> FaceGeometry? {
        let request = VNDetectFaceLandmarksRequest()
        try? VNImageRequestHandler(cgImage: cg).perform([request])
        guard let face = request.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }),
              let lm = face.landmarks, let contour = lm.faceContour else { return nil }
        let w = cg.width, h = cg.height
        let size = CGSize(width: w, height: h)
        let box = VNImageRectForNormalizedRect(face.boundingBox, w, h)
        let W = box.width
        let outline = contour.pointsInImage(imageSize: size)
        guard outline.count > 3 else { return nil }
        func pts(_ r: VNFaceLandmarkRegion2D?) -> [CGPoint] { r?.pointsInImage(imageSize: size) ?? [] }
        func center(_ p: [CGPoint]) -> CGPoint? {
            guard !p.isEmpty else { return nil }
            return CGPoint(x: p.map(\.x).reduce(0, +) / CGFloat(p.count), y: p.map(\.y).reduce(0, +) / CGFloat(p.count))
        }
        let lEye = pts(lm.leftEye), rEye = pts(lm.rightEye)
        let lBrow = pts(lm.leftEyebrow), rBrow = pts(lm.rightEyebrow)
        let lips = pts(lm.outerLips), nose = pts(lm.nose)

        // Skin mask
        let topY = min(box.maxY + box.height * 0.08, CGFloat(h))
        let skin = drawMask(w: w, h: h, blur: W * 0.03) { ctx in
            ctx.addLines(between: outline + [CGPoint(x: outline.last!.x, y: topY), CGPoint(x: outline.first!.x, y: topY)])
            ctx.closePath(); ctx.fillPath()
            ctx.setFillColor(gray: 0, alpha: 1)
            for region in [lEye, rEye, lips, lBrow, rBrow] where region.count > 2 {
                ctx.addLines(between: grow(region, by: 1.15)); ctx.closePath(); ctx.fillPath()
            }
        }

        // Wrinkle zones: forehead, glabella, crow's feet, under-eye, nasolabial, perioral
        let wrinkle = drawMask(w: w, h: h, blur: W * 0.05) { ctx in
            if let lb = center(lBrow), let rb = center(rBrow) {
                let browY = max(lb.y, rb.y)
                ellipse(ctx, CGPoint(x: (lb.x + rb.x) / 2, y: (browY + topY) / 2 + W * 0.02), W * 0.75, max(W * 0.12, topY - browY))
                ellipse(ctx, CGPoint(x: (lb.x + rb.x) / 2, y: browY - W * 0.01), W * 0.16, W * 0.14)
            }
            for eye in [lEye, rEye] {
                guard let c = center(eye), let fc = center(outline) else { continue }
                let out: CGFloat = c.x < fc.x ? -1 : 1
                ellipse(ctx, CGPoint(x: c.x + out * W * 0.17, y: c.y), W * 0.16, W * 0.17)
                ellipse(ctx, CGPoint(x: c.x, y: c.y - W * 0.08), W * 0.24, W * 0.1)
            }
            if let nc = center(nose), let lc = center(lips), let minX = lips.map(\.x).min(), let maxX = lips.map(\.x).max() {
                for x in [minX - W * 0.05, maxX + W * 0.05] {
                    ellipse(ctx, CGPoint(x: (x + nc.x) / 2 + (x - nc.x) * 0.25, y: (nc.y + lc.y) / 2), W * 0.12, W * 0.24)
                }
                ellipse(ctx, lc, (maxX - minX) + W * 0.15, W * 0.24)
            }
        }
        let underEye = drawMask(w: w, h: h, blur: W * 0.04) { ctx in
            for eye in [lEye, rEye] {
                guard let c = center(eye) else { continue }
                ellipse(ctx, CGPoint(x: c.x, y: c.y - W * 0.085), W * 0.22, W * 0.09)
            }
        }
        guard let skinM = skin, let wrinkleM = wrinkle, let eyeM = underEye else { return nil }

        // zones.r = wrinkle zones (full) + whole skin (0.4), gated by skin; g = skin; b = under-eye gated by skin
        let skinLow = skinM.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0.4, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0.4, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 0.4, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
        let wz = wrinkleM.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: skinLow])
        let wzGated = wz.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: skinM])
        let eyeGated = eyeM.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: skinM])
        let zones = channelMerge(r: wzGated, g: skinM, b: eyeGated)

        let n = outline.count
        let jowls = (outline[max(0, n / 4)], outline[min(n - 1, 3 * n / 4)])
        return FaceGeometry(width: W, mask: skinM, zones: zones, jowls: jowls)
    }

    private static func grow(_ p: [CGPoint], by s: CGFloat) -> [CGPoint] {
        let cx = p.map(\.x).reduce(0, +) / CGFloat(p.count), cy = p.map(\.y).reduce(0, +) / CGFloat(p.count)
        return p.map { CGPoint(x: cx + ($0.x - cx) * s, y: cy + ($0.y - cy) * s) }
    }

    private static func ellipse(_ ctx: CGContext, _ c: CGPoint, _ w: CGFloat, _ h: CGFloat) {
        ctx.fillEllipse(in: CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h))
    }

    private static func drawMask(w: Int, h: Int, blur: CGFloat, _ draw: (CGContext) -> Void) -> CIImage? {
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(gray: 1, alpha: 1)
        draw(ctx)
        guard let img = ctx.makeImage() else { return nil }
        let extent = CGRect(x: 0, y: 0, width: w, height: h)
        return CIImage(cgImage: img).clampedToExtent().applyingGaussianBlur(sigma: Double(blur)).cropped(to: extent)
    }

    private static let mergeKernel: CIColorKernel? = CIColorKernel(source:
        "kernel vec4 pfMerge(__sample r, __sample g, __sample b) { return vec4(r.r, g.r, b.r, 1.0); }")

    private static func channelMerge(r: CIImage, g: CIImage, b: CIImage) -> CIImage {
        mergeKernel?.apply(extent: g.extent, arguments: [r, g, b]) ?? g
    }

    // MARK: Kernels

    private static let enhanceKernel: CIColorKernel? = CIColorKernel(source: """
    kernel vec4 pfEnhance(__sample img, __sample b1, __sample b2, __sample b3, __sample z,
                          float wr, float tx, float hy, float ev, float ue) {
        vec3 W = vec3(0.299, 0.587, 0.114);
        vec3 fine = img.rgb - b1.rgb;
        vec3 mid  = b1.rgb - b2.rgb;
        float midL = dot(mid, W);
        float fineL = dot(fine, W);
        float wz = z.r; float sk = z.g; float eye = z.b;
        float k = clamp(wr * wz, 0.0, 0.95);
        vec3 midA = mid * (midL < 0.0 ? (1.0 - k) : (1.0 - 0.45 * k));
        float kt = clamp(tx * sk, 0.0, 0.8);
        vec3 fineA = fine * (fineL < 0.0 ? (1.0 - kt - 0.5 * k) : (1.0 - 0.6 * kt));
        fineA = max(fineA, fine * 0.3);
        vec3 base = b2.rgb;
        float Lb = dot(base, W); float L3 = dot(b3.rgb, W);
        float ke = clamp(ev * sk, 0.0, 0.9);
        vec3 chroma = mix(base - Lb, b3.rgb - L3, ke);
        float L = mix(Lb, max(Lb, L3), 0.6 * ke);
        L += clamp(ue * eye, 0.0, 1.0) * max(L3 - Lb, 0.0) * 1.4;
        vec3 o = vec3(L) + chroma + midA + fineA;
        float g = clamp(hy * sk, 0.0, 1.0);
        float hl = smoothstep(0.35, 0.9, Lb);
        o = o * (1.0 + 0.04 * g) + vec3(0.025 * g * hl);
        return vec4(o, img.a);
    }
    """)

    private static let liftKernel: CIWarpKernel? = CIWarpKernel(source: """
    kernel vec2 pfLift(vec2 c1, vec2 c2, float r, float amt) {
        vec2 d = destCoord();
        float g = exp(-dot(d - c1, d - c1) / (r * r)) + exp(-dot(d - c2, d - c2) / (r * r));
        return d - vec2(0.0, amt * g);
    }
    """)

    // MARK: Render

    /// Renders the face at `weeks` on `profile`. `gainOverride` replaces profile.gain (1 = trial-calibrated).
    static func render(_ cg: CGImage, geometry geo: FaceGeometry?, profile: EffectProfile, weeks: Double,
                       gainOverride: Double? = nil) -> CGImage {
        let input = CIImage(cgImage: cg)
        let extent = input.extent
        // calibration: k = 3.0 makes the image-metric change equal the trial endpoint at gain 1
        // (docs/validation/metrics.py, zero-dose control baseline, 5 subjects)
        let gain = (gainOverride ?? profile.gain) * 3.0
        let m = profile.measured(weeks: weeks)
        let wr = m.wrinkle / 100 * gain * 1.25
        let tx = m.texture / 100 * gain
        let hy = m.hydration / 100 * gain
        let ev = m.evenness / 100 * gain
        let el = m.elasticity / 100 * gain
        let W = geo?.width ?? extent.width * 0.6

        var src = input
        if let geo, el > 0, let lift = liftKernel {
            let r = W * 0.22, amt = W * 0.06 * min(el, 1)
            let (a, b) = geo.jowls
            src = lift.apply(extent: extent, roiCallback: { _, rect in rect.insetBy(dx: -amt - 2, dy: -amt - 2) },
                             image: input.clampedToExtent(),
                             arguments: [CIVector(x: a.x, y: a.y + W * 0.05), CIVector(x: b.x, y: b.y + W * 0.05), r, amt]) ?? input
        }

        let zones = geo?.zones ?? CIImage(color: CIColor(red: 0.5, green: 1, blue: 0)).cropped(to: extent)
        let c = src.clampedToExtent()
        let b1 = c.applyingGaussianBlur(sigma: Double(W * 0.0035)).cropped(to: extent)
        let b2 = c.applyingGaussianBlur(sigma: Double(W * 0.016)).cropped(to: extent)
        let b3 = c.applyingGaussianBlur(sigma: Double(W * 0.055)).cropped(to: extent)
        var out = enhanceKernel?.apply(extent: extent, arguments: [src, b1, b2, b3, zones, wr, tx, hy, ev, wr * 0.9]) ?? src

        if let geo {
            let blend = CIFilter.blendWithMask()
            blend.inputImage = out
            blend.backgroundImage = src
            blend.maskImage = geo.mask
            out = blend.outputImage ?? out
        }
        return context.createCGImage(out, from: extent) ?? cg
    }
}
