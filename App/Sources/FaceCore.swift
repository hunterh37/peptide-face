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
    let mask: CIImage            // skin, feathered, eyes/brows/lips removed, color gated
    let shape: CIImage           // face outline only (for the lift weight)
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
        let outer = drawMask(w: w, h: h, blur: W * 0.03) { ctx in
            ctx.addLines(between: outline + [CGPoint(x: outline.last!.x, y: topY), CGPoint(x: outline.first!.x, y: topY)])
            ctx.closePath(); ctx.fillPath()
        }
        // Eyes, brows, lips: tight feather so lashes, irises and lip lines stay sharp
        let holes = drawMask(w: w, h: h, blur: W * 0.008) { ctx in
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.setFillColor(gray: 0, alpha: 1)
            for (region, g) in [(lEye, 1.45), (rEye, 1.45), (lips, 1.12), (lBrow, 1.2), (rBrow, 1.2)] where region.count > 2 {
                ctx.addLines(between: grow(region, by: CGFloat(g))); ctx.closePath(); ctx.fillPath()
            }
        }
        let skin: CIImage? = outer.flatMap { o in holes.map { o.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: $0]) } }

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
            // nose bridge and tip keep their shape
            if nose.count > 2 {
                ctx.setFillColor(gray: 0, alpha: 1)
                ctx.addLines(between: grow(nose, by: 1.1)); ctx.closePath(); ctx.fillPath()
            }
        }
        let underEye = drawMask(w: w, h: h, blur: W * 0.04) { ctx in
            for eye in [lEye, rEye] {
                guard let c = center(eye) else { continue }
                ellipse(ctx, CGPoint(x: c.x, y: c.y - W * 0.085), W * 0.22, W * 0.09)
            }
        }
        guard let skinShape = skin, let wrinkleM = wrinkle, let eyeM = underEye else { return nil }
        // Color gate: keep pixels whose chromaticity and brightness match the cheeks (drops scarf, hair, hands)
        let extentAll = CGRect(x: 0, y: 0, width: w, height: h)
        let image = CIImage(cgImage: cg)
        var refs: [CIVector] = []
        for eye in [lEye, rEye] {
            guard let c = center(eye) else { continue }
            let r = CGRect(x: c.x - W * 0.06, y: c.y - W * 0.2, width: W * 0.12, height: W * 0.08).intersection(extentAll)
            guard !r.isEmpty else { continue }
            let avg = image.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: r)])
            var px = [Float](repeating: 0, count: 4)
            context.render(avg, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
            refs.append(CIVector(x: CGFloat(px[0]), y: CGFloat(px[1]), z: CGFloat(px[2])))
        }
        var skinM = skinShape
        if let ref = refs.first, let gateK = gateKernel {
            let ref2 = refs.count > 1 ? refs[1] : ref
            let soft = image.clampedToExtent().applyingGaussianBlur(sigma: Double(W * 0.02)).cropped(to: extentAll)
            let gate = gateK.apply(extent: extentAll, arguments: [soft, ref, ref2])?
                .clampedToExtent().applyingGaussianBlur(sigma: Double(W * 0.012)).cropped(to: extentAll)
            if let gate { skinM = skinShape.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: gate]) }
        }

        // zones.r = wrinkle zones (full) + whole skin (0.4), gated by skin; g = skin; b = under-eye gated by skin
        let skinLow = skinM.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0.5, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0.5, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 0.5, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
        let wz = wrinkleM.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: skinLow])
        let wzGated = wz.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: skinM])
        let eyeGated = eyeM.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: skinM])
        let zones = channelMerge(r: wzGated, g: skinM, b: eyeGated)

        let n = outline.count
        let jowls = (outline[max(0, n / 4)], outline[min(n - 1, 3 * n / 4)])
        return FaceGeometry(width: W, mask: skinM, shape: skinShape, zones: zones, jowls: jowls)
    }

    private static let gateKernel: CIColorKernel? = CIColorKernel(source: """
    kernel vec4 pfGate(__sample i, vec4 r1, vec4 r2) {
        float s = i.r + i.g + i.b + 0.003;
        vec3 c = i.rgb / s;
        float L = s / 3.0;
        float best = 1.0;
        for (int k = 0; k < 2; k++) {
            vec3 r = k == 0 ? r1.rgb : r2.rgb;
            float rs = r.r + r.g + r.b + 0.003;
            float d = length(c - r / rs);
            float lr = abs(log((L + 0.01) / (rs / 3.0 + 0.01)));
            float tol = 1.0 + 0.02 / (L + 0.01);                     // chroma is noisy in dark skin
            float g = (1.0 - smoothstep(0.065 * tol, 0.13 * tol, d)) * (1.0 - smoothstep(2.2, 3.2, lr));
            best = k == 0 ? g : max(best, g);
        }
        return vec4(best, best, best, 1.0);
    }
    """)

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

    // Bands: fine = img-b1 (pores, fine lines), mid = b1-b2 (wrinkles, spots), deep = b2-b3 (folds, hollows), base = b3.
    private static let enhanceKernel: CIColorKernel? = CIColorKernel(source: """
    kernel vec4 pfEnhance(__sample img, __sample b1, __sample b2, __sample b3, __sample z, __sample cw,
                          float wr, float tx, float hy, float ev, float ue) {
        vec3 W = vec3(0.299, 0.587, 0.114);
        vec3 fine = img.rgb - b1.rgb;
        vec3 mid  = b1.rgb - b2.rgb;
        vec3 deep = b2.rgb - b3.rgb;
        float fineL = dot(fine, W), midL = dot(mid, W), deepL = dot(deep, W);
        float wz = z.r, sk = z.g, eye = z.b;
        float k  = clamp(wr * wz, 0.0, 0.97);
        float ke = clamp(ev * sk, 0.0, 0.9);
        float kt = clamp(tx * sk, 0.0, 0.75);
        float den = dot(b3.rgb, W) + 0.03;                       // thresholds relative to local brightness
        float rf = fineL / den, rm = midL / den, rd = deepL / den;
        float hair = smoothstep(0.45, 0.8, abs(rf)) * step(1.5 * abs(rm), abs(rf)); // thin strands, not creases
        float mx = max(img.r, max(img.g, img.b)), mn = min(img.r, min(img.g, img.b));
        float sat = (mx - mn) / (mx + 0.001);
        float ssk = (max(b2.r, max(b2.g, b2.b)) - min(b2.r, min(b2.g, b2.b))) / (max(b2.r, max(b2.g, b2.b)) + 0.001);
        hair = max(hair, (1.0 - smoothstep(0.35, 0.7, sat / (ssk + 0.01))) * step(0.02, rf + rm)); // gray strands over skin
        float edge = 1.0 - smoothstep(0.7, 1.3, abs(rd));       // skin/hair/scarf boundaries stay
        float kMid = max(k, ke) * (1.0 - hair) * edge;
        float kd = clamp(wr * max(wz - 0.5, 0.0) / 0.5, 0.0, 0.95) * (1.0 - hair) * edge;
        float crease = min(1.0, cw.r * 1.8);                      // spatially smoothed weights (no mottling)
        float ridge  = min(1.0, cw.g * 1.8);
        vec3 midA  = mid  * (1.0 - kMid * crease - 0.8 * kMid * ridge);
        vec3 deepA = deep * (deepL < 0.0 ? (1.0 - 0.9 * kd * min(1.0, cw.b * 1.6)) : (1.0 - 0.15 * kd));
        float fl = smoothstep(0.03, 0.12, -rf) * (1.0 - hair);
        vec3 fineA = fine * (1.0 - max(0.55 * k, kt) * fl - 0.15 * kt);
        vec3 base = b3.rgb;
        float Lb = dot(base, W);
        vec3 chroma = (base - Lb);
        float L = Lb + clamp(ue * eye, 0.0, 1.0) * max(-deepL, 0.0) * 1.6;
        vec3 o = vec3(L) + chroma + deepA + midA + fineA;
        float g = clamp(hy * sk, 0.0, 1.0);
        float hl = smoothstep(0.3, 0.85, dot(b2.rgb, W));
        o = o * (1.0 + 0.015 * g) + vec3(0.012 * g * hl);
        return vec4(o, img.a);
    }
    """)

    private static let creaseKernel: CIColorKernel? = CIColorKernel(source: """
    kernel vec4 pfCrease(__sample b1, __sample b2, __sample b3) {
        vec3 W = vec3(0.299, 0.587, 0.114);
        float den = dot(b3.rgb, W) + 0.03;
        float rm = dot(b1.rgb - b2.rgb, W) / den, rd = dot(b2.rgb - b3.rgb, W) / den;
        return vec4(smoothstep(0.003, 0.04, -rm), smoothstep(0.003, 0.04, rm), smoothstep(0.01, 0.08, -rd), 1.0);
    }
    """)

    private static func creaseWeights(_ b1: CIImage, _ b2: CIImage, _ b3: CIImage, W: CGFloat, extent: CGRect) -> CIImage {
        let cw = creaseKernel?.apply(extent: extent, arguments: [b1, b2, b3]) ?? CIImage(color: .black).cropped(to: extent)
        return cw.clampedToExtent().applyingGaussianBlur(sigma: Double(W * 0.006)).cropped(to: extent)
    }

    // Restores local tone: o + (blur(src) - blur(o)), so crease removal does not brighten or haze the face.
    private static let toneKernel: CIColorKernel? = CIColorKernel(source:
        "kernel vec4 pfTone(__sample o, __sample ob, __sample sb) { return vec4(o.rgb + (sb.rgb - ob.rgb), o.a); }")

    // Mask-normalized blur pieces: blur(img*m) / blur(m), so scarf, hair and background do not bleed into skin.
    private static let premulKernel: CIColorKernel? = CIColorKernel(source:
        "kernel vec4 pfPremul(__sample i, __sample m) { float a = clamp(m.r * 1.6, 0.0, 1.0); return vec4(i.rgb * a, a); }")
    private static let unpremulKernel: CIColorKernel? = CIColorKernel(source:
        "kernel vec4 pfUnpremul(__sample b, __sample i) { return b.a > 0.02 ? vec4(b.rgb / b.a, 1.0) : vec4(i.rgb, 1.0); }")

    private static func maskedBlur(_ img: CIImage, mask: CIImage?, sigma: CGFloat, extent: CGRect) -> CIImage {
        guard let mask, let pm = premulKernel?.apply(extent: extent, arguments: [img, mask]) else {
            return img.clampedToExtent().applyingGaussianBlur(sigma: Double(sigma)).cropped(to: extent)
        }
        let b = pm.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: sigma]).cropped(to: extent)
        return unpremulKernel?.apply(extent: extent, arguments: [b, img]) ?? b
    }

    // Grain restore: puts back low-amplitude pore texture (not lines) so skin keeps photographic grain.
    private static let grainKernel: CIColorKernel? = CIColorKernel(source: """
    kernel vec4 pfGrain(__sample o, __sample o1, __sample s, __sample b1, __sample m, __sample n, __sample lm, float amt, float synth) {
        vec3 f = s.rgb - b1.rgb;
        float fl = dot(f, vec3(0.299, 0.587, 0.114)) / (dot(b1.rgb, vec3(0.299, 0.587, 0.114)) + 0.03);
        float keep = 1.0 - smoothstep(0.03, 0.07, abs(fl));
        vec3 og = o.rgb;
        vec3 Wl = vec3(0.299, 0.587, 0.114);
        float lost = max(0.0, abs(dot(f, Wl)) - abs(dot(o.rgb - o1.rgb, Wl)));   // fine energy the passes removed
        float den = dot(b1.rgb, Wl) + 0.03;
        float den = dot(b1.rgb, Wl) + 0.03;
        float amp = min(sqrt(max(lm.r, 0.0)), 0.07 * den);       // capped: no speckles where hair or creases were removed
        float pores = (n.r - n.g) * synth * amp * m.r;            // grain rms matched to the texture removed
        return vec4(og + f * amt * keep * m.r + vec3(pores), o.a);
    }
    """)

    // Radiance and tone evenness, applied after the tone restore so it is not cancelled:
    // highlight sheen scaled by hydration, blotch chroma pulled toward the regional skin chroma by evenness.
    private static let glowKernel: CIColorKernel? = CIColorKernel(source: """
    kernel vec4 pfGlow(__sample o, __sample b2, __sample b3, __sample m, float hy, float ev) {
        vec3 Wl = vec3(0.299, 0.587, 0.114);
        float sk = m.r;
        float L = dot(o.rgb, Wl), L2 = dot(b2.rgb, Wl), L3 = dot(b3.rgb, Wl);
        vec3 chroma = o.rgb - L;
        vec3 c3 = b3.rgb - L3;
        float ke = clamp(ev * sk, 0.0, 0.85);
        chroma = mix(chroma, c3 * (L / max(L3, 0.002)), ke * 0.4);
        float g = clamp(hy * sk, 0.0, 1.0);
        float hl = smoothstep(0.85, 1.3, L2 / max(L3, 0.002));    // local highlights: cheekbones, nose bridge, forehead
        float Ln = L * (1.0 + 0.12 * g * hl);
        return vec4(vec3(Ln) + chroma * (Ln / max(L, 0.002)), o.a);
    }
    """)

    // Local energy of fine texture removed by the passes: |fine_src|^2 - |fine_out|^2.
    private static let lostKernel: CIColorKernel? = CIColorKernel(source: """
    kernel vec4 pfLost(__sample s, __sample b1, __sample o, __sample o1) {
        vec3 Wl = vec3(0.299, 0.587, 0.114);
        float fs = dot(s.rgb - b1.rgb, Wl), fo = dot(o.rgb - o1.rgb, Wl);
        float l = max(0.0, fs * fs - fo * fo);
        return vec4(l, l, l, 1.0);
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
        // k = 3.0 scales trial percents to kernel strengths; display gain is profile.gain (2.5), 1 = calibrated view
        let gain = (gainOverride ?? profile.gain) * 3.0
        let m = profile.measured(weeks: weeks)
        let wr = m.wrinkle / 100 * gain * 0.95    // 6 mo collagen at gain 2.5 lands near 1.0, below the clamps
        let tx = m.texture / 100 * gain
        let hy = m.hydration / 100 * gain
        let ev = m.evenness / 100 * gain
        let el = m.elasticity / 100 * gain
        let W = geo?.width ?? extent.width * 0.6

        let src = input

        let zones = geo?.zones ?? CIImage(color: CIColor(red: 0.5, green: 1, blue: 0)).cropped(to: extent)
        let mk = geo?.mask
        let b1 = maskedBlur(src, mask: mk, sigma: W * 0.0035, extent: extent)
        let b2 = maskedBlur(src, mask: mk, sigma: W * 0.016, extent: extent)
        let b3 = maskedBlur(src, mask: mk, sigma: W * 0.045, extent: extent)
        var out = enhanceKernel?.apply(extent: extent, arguments: [src, b1, b2, b3, zones, creaseWeights(b1, b2, b3, W: W, extent: extent), wr, tx, hy, ev, wr * 0.9]) ?? src
        // Second pass on fresh bands for strong settings: residual creases get the same treatment again.
        let wr2 = max(0, wr - 0.55) * 1.6
        if wr2 > 0.01 {
            let c1 = maskedBlur(out, mask: mk, sigma: W * 0.0035, extent: extent)
            let c2 = maskedBlur(out, mask: mk, sigma: W * 0.016, extent: extent)
            let c3 = maskedBlur(out, mask: mk, sigma: W * 0.045, extent: extent)
            out = enhanceKernel?.apply(extent: extent, arguments: [out, c1, c2, c3, zones, creaseWeights(c1, c2, c3, W: W, extent: extent), wr2, 0.0, 0.0, ev * 0.5, 0.0]) ?? out
        }
        let ob = maskedBlur(out, mask: mk, sigma: W * 0.05, extent: extent)
        let sb = maskedBlur(src, mask: mk, sigma: W * 0.05, extent: extent)
        if let geo, let gk = grainKernel {
            let o1 = maskedBlur(out, mask: mk, sigma: W * 0.0035, extent: extent)
            // add back the share of pore texture the passes removed
            let lostMap = (lostKernel?.apply(extent: extent, arguments: [src, b1, out, o1]) ?? out)
                .clampedToExtent().applyingGaussianBlur(sigma: Double(W * 0.012)).cropped(to: extent)
            // zero-mean pore noise: difference of two independent random channels, pore-sized blur
            let noise = CIFilter.randomGenerator().outputImage!.cropped(to: extent)
                .clampedToExtent().applyingGaussianBlur(sigma: Double(max(0.6, W * 0.0012))).cropped(to: extent)
            out = gk.apply(extent: extent, arguments: [out, o1, src, b1, geo.mask, noise, lostMap, 0.0, 7.0]) ?? out
        }
        if let geo, let gl = glowKernel {
            out = gl.apply(extent: extent, arguments: [out, b2, b3, geo.mask, hy, ev]) ?? out
        }
        out = toneKernel?.apply(extent: extent, arguments: [out, ob, sb]) ?? out

        if let geo {
            let blend = CIFilter.blendWithMask()
            blend.inputImage = out
            blend.backgroundImage = src
            blend.maskImage = geo.mask
            out = blend.outputImage ?? out
        }
        // Firmness: lift the lower face (jawline moves with it), weighted to the face so scarf and background stay put.
        if let geo, el > 0, let lift = liftKernel {
            let r = W * 0.2, amt = W * 0.05 * min(el, 1)
            let (a, b) = geo.jowls
            let warped = lift.apply(extent: extent, roiCallback: { _, rect in rect.insetBy(dx: -amt - 2, dy: -amt - 2) },
                                    image: out.clampedToExtent(),
                                    arguments: [CIVector(x: a.x, y: a.y + W * 0.05), CIVector(x: b.x, y: b.y + W * 0.05), r, amt]) ?? out
            let weight = geo.shape.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: W * 0.08])
                .applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 3, y: 0, z: 0, w: 0),
                                                             "inputGVector": CIVector(x: 0, y: 3, z: 0, w: 0),
                                                             "inputBVector": CIVector(x: 0, y: 0, z: 3, w: 0)])
                .applyingFilter("CIColorClamp")
                .clampedToExtent().applyingGaussianBlur(sigma: Double(W * 0.05)).cropped(to: extent)
            let wb = CIFilter.blendWithMask()
            wb.inputImage = warped
            wb.backgroundImage = out
            wb.maskImage = weight
            out = wb.outputImage ?? warped
        }
        return context.createCGImage(out, from: extent) ?? cg
    }
}
