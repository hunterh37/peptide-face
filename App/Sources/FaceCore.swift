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
        float kMid = max(k, 0.3 * ke) * (1.0 - hair) * edge;     // evenness acts on chroma; luminance mid band only lightly
        float kd = clamp(wr * max(wz - 0.5, 0.0) / 0.5, 0.0, 0.95) * (1.0 - hair) * edge;
        float crease = min(1.0, cw.r * 1.8);                      // spatially smoothed weights (no mottling)
        float ridge  = min(1.0, cw.g * 1.8);
        vec3 midA  = mid  * (1.0 - kMid * crease - 0.25 * kMid * ridge);   // bright ridges mostly kept: skin relief, not creases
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
        return vec4(smoothstep(0.009, 0.035, -rm), smoothstep(0.009, 0.035, rm), smoothstep(0.012, 0.08, -rd), 1.0);   // faint relief below the visible-crease threshold stays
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
        float amp = min(sqrt(max(lm.r, 0.0)), 0.1 * den + 0.003);       // capped: no speckles where hair or creases were removed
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
        float ke = clamp(ev * sk, 0.0, 1.0);
        chroma = mix(chroma, c3 * (L / max(L3, 0.002)), ke * 0.6);   // round 7: spot hue partly kept
        float spot = max(0.0, L3 - L2 - 0.04 * L3) * (1.0 - smoothstep(0.25, 0.5, (L3 - L2) / max(L3, 0.002)));   // blotches, not deep shadows
        L += ke * 0.4 * spot;                                      // round 7: spots fade, ~50% of contrast kept
        float g = clamp(hy * sk, 0.0, 2.0);
        float hl = smoothstep(0.98, 1.2, L2 / max(L3, 0.002));    // local highlights: cheekbones, nose bridge, forehead
        float Ln = L * (1.0 + 0.10 * g * hl) + 0.025 * g * hl * hl * L3;   // specular: multiplicative + soft additive on high points
        return vec4(vec3(Ln) + chroma * (Ln / max(L, 0.002)), o.a);
    }
    """)

    // Real pore restore: replaces the output's finest band (< 1.5 per mille of face width, below the roughness band)
    // with the source photo's own pores and fine chroma, attenuated by amt. Real grain is kept, never synthesized.
    private static let poreKernel: CIColorKernel? = CIColorKernel(source: """
    kernel vec4 pfPore(__sample o, __sample ob, __sample s, __sample sb, __sample m, __sample cw, float amt) {
        float a = clamp(m.r * 1.6, 0.0, 1.0);
        float k = amt * (1.0 - 0.7 * min(1.0, cw.r * 1.8));       // inside visible creases the line is not restored
        return vec4(o.rgb + a * ((s.rgb - sb.rgb) * k - (o.rgb - ob.rgb) * (1.0 - 0.7 * min(1.0, cw.r * 1.8))), o.a);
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

    // MARK: Measurement (mirrors docs/validation/critic.py on 8-bit luma)

    static var poreKeep = 1.0
    static var midKeep = env("PF_M", 0.0)
    static var realism = env("PF_R", 0.45)
    static var grainSynth = 0.0
    // Beauty caps: strengths above these read as airbrushed, gray or waxy. Env PF_W/PF_T/PF_E/PF_H override for tuning.
    static var maxWrinkle = env("PF_W", 4.0)
    static var maxTexture = env("PF_T", 0.95)
    static var maxEvenness = env("PF_E", 4.0)
    static var solveIterations = 11
    static var maxSheen = env("PF_H", 2.0)
    private static func env(_ k: String, _ d: Double) -> Double { ProcessInfo.processInfo.environment[k].flatMap(Double.init) ?? d }          // round 4: real pores restored (pfPore); synthetic grain off
    static let measureContext = CIContext(options: [.workingFormat: CIFormat.RGBAf, .cacheIntermediates: false])

    // Visible crease energy (mid + 0.7 deep darker than 1.5 levels) in wrinkle zones.
    private static let creaseEKernel: CIColorKernel? = CIColorKernel(source: """
    kernel vec4 pfCreaseE(__sample b1, __sample b2, __sample b3, __sample z, __sample h) {
        float m = b1.r - b2.r, d = b2.r - b3.r;
        float e = max(-m - 1.5, 0.0) + 0.7 * max(-d - 1.5, 0.0);
        float zr = z.r <= 0.0031308 ? 12.92 * z.r : 1.055 * pow(z.r, 1.0 / 2.4) - 0.055;   // zone weights as stored in zones.png (sRGB-encoded)
        zr *= 1.0 - clamp(h.r, 0.0, 1.0);                          // round 6: hair excluded, as in critic.py
        return vec4(e * zr, zr, 0.0, 1.0);
    }
    """)
    // Crease area (round 6, mirrors critic.py severity): wrinkle-zone pixels, hair excluded, whose crease depth
    // -(mid + 0.7 deep) exceeds 4 levels.
    private static let creaseAKernel: CIColorKernel? = CIColorKernel(source: """
    kernel vec4 pfCreaseA(__sample b1, __sample b2, __sample b3, __sample z, __sample h, __sample v) {
        float m = b1.r - b2.r, d = b2.r - b3.r;
        float zr = z.r <= 0.0031308 ? 12.92 * z.r : 1.055 * pow(z.r, 1.0 / 2.4) - 0.055;
        zr *= 1.0 - clamp(h.r, 0.0, 1.0);
        float c = sqrt(max(v.r, 0.0)) / max(b3.r, 20.0);          // round 7: local contrast, spread / L
        return vec4((-m - 0.7 * d > 4.0 * max(1.0, c / 0.13) ? 1.0 : 0.0) * zr, zr, 0.0, 1.0);
    }
    """)
    // (a - b)^2 on the red channel, for local spread.
    private static let sqDiffKernel: CIColorKernel? = CIColorKernel(source: """
    kernel vec4 pfSqDiff(__sample a, __sample b) { float x = a.r - b.r; return vec4(x * x, 0.0, 0.0, 1.0); }
    """)
    // Roughness energy: band 1.5-8 per mille of face width, on skin.
    private static let roughEKernel: CIColorKernel? = CIColorKernel(source: """
    kernel vec4 pfRoughE(__sample a, __sample b, __sample z, __sample h) {
        float f = a.r - b.r;
        float zg = z.g <= 0.0031308 ? 12.92 * z.g : 1.055 * pow(z.g, 1.0 / 2.4) - 0.055;
        zg *= 1.0 - clamp(h.r, 0.0, 1.0);                          // stubble and brows are not roughness (critic.py round 4)
        return vec4(f * f * zg, zg, 0.0, 1.0);
    }
    """)
    // Roughness reduction: subtract the 1.5-8 per mille band on skin; pores below 1.5 per mille stay.
    private static let smoothKernel: CIColorKernel? = CIColorKernel(source: """
    kernel vec4 pfSmooth(__sample o, __sample a, __sample b, __sample z, float kt) {
        vec3 r = a.rgb - b.rgb;
        float den = dot(b.rgb, vec3(0.299, 0.587, 0.114)) + 0.03;
        float edge = 1.0 - smoothstep(0.15, 0.35, abs(dot(r, vec3(0.299, 0.587, 0.114))) / den);   // hair, lashes, edges stay
        return vec4(o.rgb - r * clamp(kt * z.g * edge, 0.0, 0.95), o.a);
    }
    """)
    // CIE L* on the 0-255 scale (OpenCV 8-bit Lab) from linear working-space samples.
    private static let lKernel: CIColorKernel? = CIColorKernel(source: """
    kernel vec4 pfL(__sample c) {
        float Y = max(dot(c.rgb, vec3(0.2126, 0.7152, 0.0722)), 0.0);
        float f = Y > 0.008856 ? pow(Y, 1.0 / 3.0) : 7.787 * Y + 16.0 / 116.0;
        float L = (116.0 * f - 16.0) * 2.55;
        return vec4(L, L, L, 1.0);
    }
    """)

    // OpenCV 8-bit Lab (L, a, b on 0-255) from linear samples, for the blotch measure.
    private static let labKernel: CIColorKernel? = CIColorKernel(source: """
    float pff(float t) { return t > 0.008856 ? pow(t, 1.0 / 3.0) : 7.787 * t + 16.0 / 116.0; }
    kernel vec4 pfLab(__sample c) {
        vec3 l = max(c.rgb, vec3(0.0));
        float X = dot(l, vec3(0.4124, 0.3576, 0.1805)) / 0.9505;
        float Y = dot(l, vec3(0.2126, 0.7152, 0.0722));
        float Z = dot(l, vec3(0.0193, 0.1192, 0.9505)) / 1.089;
        float fx = pff(X), fy = pff(Y), fz = pff(Z);
        return vec4((116.0 * fy - 16.0) * 2.55, 500.0 * (fx - fy) + 128.0, 200.0 * (fy - fz) + 128.0, 1.0);
    }
    """)
    // Blotch energy: r = mid+deep chroma energy (a, b) on skin, g = skin, b = dark-spot term.
    private static let blotchKernel: CIColorKernel? = CIColorKernel(source: """
    kernel vec4 pfBlotch(__sample b1, __sample b2, __sample b3, __sample z) {
        vec3 m = b1.rgb - b2.rgb, d = b2.rgb - b3.rgb;
        float c = m.g * m.g + d.g * d.g + m.b * m.b + d.b * d.b;
        float sp = max(-m.r - 3.0, 0.0);              // pigment spots, mid band (critic.py round 3)
        float zg = z.g <= 0.0031308 ? 12.92 * z.g : 1.055 * pow(z.g, 1.0 / 2.4) - 0.055;
        return vec4(c * zg, zg, sp * zg, 1.0);
    }
    """)

    static func blotch(_ i: CIImage, zones: CIImage, W: CGFloat) -> Double {
        let e = i.extent
        guard let l = labKernel?.apply(extent: e, arguments: [i]),
              let bk = blotchKernel?.apply(extent: e, arguments: [gblur(l, W * 0.0035, e), gblur(l, W * 0.016, e), gblur(l, W * 0.045, e), zones]) else { return 0 }
        let avg = bk.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: e)])
        var px = [Float](repeating: 0, count: 4)
        measureContext.render(avg, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
        let sk = max(Double(px[1]), 1e-9)
        return sqrt(Double(px[0]) / sk) + Double(px[2]) / sk
    }

    // Final blend weight: zero in the outer feather (mask < 0.25) so nothing changes just outside the skin.
    private static let edgeKernel: CIColorKernel? = CIColorKernel(source:
        "kernel vec4 pfEdge(__sample m) { float a = smoothstep(0.25, 0.6, m.r); return vec4(a, a, a, 1.0); }")

    // Hair/stubble mask (mirrors critic.py hairmask): local fine-band L* rms well above the skin average marks
    // stubble, beard, brows and hairline strands. Those pixels keep the source photo exactly (no smoothing, no grain synth).
    private static let fine2Kernel: CIColorKernel? = CIColorKernel(source:
        "kernel vec4 pfFine2(__sample a, __sample b) { float f = a.r - b.r; return vec4(f * f, f * f, f * f, 1.0); }")
    private static let rmsWKernel: CIColorKernel? = CIColorKernel(source: """
    kernel vec4 pfRmsW(__sample e, __sample z) {
        float zg = z.g <= 0.0031308 ? 12.92 * z.g : 1.055 * pow(z.g, 1.0 / 2.4) - 0.055;
        zg = step(0.5, zg);
        return vec4(sqrt(max(e.r, 0.0)) * zg, zg, 0.0, 1.0);
    }
    """)
    private static let hairKernel: CIColorKernel? = CIColorKernel(source: """
    kernel vec4 pfHair(__sample e, __sample p, float mean) {
        float b = clamp(p.r, 0.0, 1.0);                             // beard prior (mouth, chin): light stubble counts
        float h = smoothstep(mix(1.6, 1.3, b), mix(2.1, 1.75, b), sqrt(max(e.r, 0.0)) / max(mean, 1e-4));
        return vec4(h, h, h, 1.0);
    }
    """)
    private static let edgeHairKernel: CIColorKernel? = CIColorKernel(source:
        "kernel vec4 pfEdgeHair(__sample m, __sample h) { float a = smoothstep(0.25, 0.6, m.r) * (1.0 - clamp(h.r, 0.0, 1.0)); return vec4(a, a, a, 1.0); }")

    static func hairMask(_ i: CIImage, zones: CIImage, W: CGFloat, jowls: (CGPoint, CGPoint)? = nil) -> CIImage? {
        let e = i.extent
        guard let l = lKernel?.apply(extent: e, arguments: [i]),
              let f2 = fine2Kernel?.apply(extent: e, arguments: [l, gblur(l, W * 0.0035, e)]) else { return nil }
        let en = gblur(f2, W * 0.01, e)
        let mean = areaRatio(rmsWKernel?.apply(extent: e, arguments: [en, zones]), e)
        var prior = CIImage(color: .black).cropped(to: e)
        if let (a, b) = jowls, !(ProcessInfo.processInfo.environment["PF_OFF"] ?? "").contains("beard") {
            let c = CIVector(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 - W * 0.1)
            prior = CIFilter(name: "CIRadialGradient", parameters: ["inputCenter": c, "inputRadius0": W * 0.15, "inputRadius1": W * 0.24,
                "inputColor0": CIColor.white, "inputColor1": CIColor.black])?.outputImage?.cropped(to: e) ?? prior
        }
        guard mean > 0, let h = hairKernel?.apply(extent: e, arguments: [en, prior, mean]) else { return nil }
        return gblur(h.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: max(1, W * 0.002)]), W * 0.002, e)
    }

    private static func gblur(_ i: CIImage, _ s: CGFloat, _ e: CGRect) -> CIImage {
        i.clampedToExtent().applyingGaussianBlur(sigma: Double(s)).cropped(to: e)
    }

    private static func areaRatio(_ img: CIImage?, _ e: CGRect) -> Double {
        guard let img else { return 0 }
        let avg = img.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: e)])
        var px = [Float](repeating: 0, count: 4)
        measureContext.render(avg, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
        return Double(px[0]) / max(Double(px[1]), 1e-9)
    }

    static func creaseEnergy(_ i: CIImage, zones: CIImage, W: CGFloat, hair: CIImage? = nil) -> Double {
        let e = i.extent
        let hair = hair ?? CIImage(color: .black).cropped(to: e)
        let i = lKernel?.apply(extent: e, arguments: [i]) ?? i
        return areaRatio(creaseEKernel?.apply(extent: e, arguments: [gblur(i, W * 0.0035, e), gblur(i, W * 0.016, e), gblur(i, W * 0.045, e), zones, hair]), e)
    }

    /// Severity 0.35...1: crease area fraction relative to the venezuelan reference (0.24), power 1.5, floor 0.35.
    static func severity(_ i: CIImage, zones: CIImage, W: CGFloat, hair: CIImage? = nil) -> Double {
        let e = i.extent
        let hair = hair ?? CIImage(color: .black).cropped(to: e)
        let i = lKernel?.apply(extent: e, arguments: [i]) ?? i
        let b3 = gblur(i, W * 0.045, e)
        let v = gblur(sqDiffKernel?.apply(extent: e, arguments: [i, b3]) ?? i, W * 0.045, e)
        let a = areaRatio(creaseAKernel?.apply(extent: e, arguments: [gblur(i, W * 0.0035, e), gblur(i, W * 0.016, e), b3, zones, hair, v]), e)
        return min(1, max(0.35, pow(a / 0.24, 1.5)))
    }

    static func roughness(_ i: CIImage, zones: CIImage, W: CGFloat, hair: CIImage? = nil) -> Double {
        let e = i.extent
        let hair = hair ?? CIImage(color: .black).cropped(to: e)
        let i = lKernel?.apply(extent: e, arguments: [i]) ?? i
        return sqrt(areaRatio(roughEKernel?.apply(extent: e, arguments: [gblur(i, max(1, W * 0.0015), e), gblur(i, W * 0.008, e), zones, hair]), e))
    }

    // MARK: Render

    /// Share of the 6-month response reached at `weeks`.
    /// Exponent 1.15 below 1 keeps early weeks a little behind the curve so saturated faces stay monotone.
    static func share(_ p: EffectProfile, _ weeks: Double) -> Double {
        let s = (1 - exp(-max(0, weeks) / p.tauWeeks)) / (1 - exp(-26 / p.tauWeeks))
        return s < 1 ? pow(s, 1.15) : s
    }

    /// Displayed targets in percent at `weeks`: wrinkle (trial x progress x gain, cap 45) and texture (12-50 band).
    static func targets(_ p: EffectProfile, weeks: Double, gain g: Double) -> (wrinkle: Double, texture: Double, hydration: Double) {
        let s = share(p, weeks)
        let w6 = min(45, p.wrinkle * p.progress(weeks: 26) * g)
        let t6 = p.texture > 0 ? min(45, max(16, p.texture * p.progress(weeks: 26) * g)) : 0
        return (w6 * s, t6 * s, p.hydration * p.progress(weeks: 26) * g * s)
    }

    /// Renders the face at `weeks` on `profile`. `gainOverride` replaces profile.gain (1 = trial-calibrated).
    /// Wrinkle and roughness strengths are closed-loop: each face is measured and the kernel strength is solved
    /// so the visible reduction equals the displayed target, whatever the subject's crease severity.
    static func render(_ cg: CGImage, geometry geo: FaceGeometry?, profile: EffectProfile, weeks: Double,
                       gainOverride: Double? = nil) -> CGImage {
        let input = CIImage(cgImage: cg)
        let extent = input.extent
        let g0 = gainOverride ?? profile.gain
        let gain = g0 * 3.0
        let m = profile.measured(weeks: weeks)
        let ev6 = profile.evenness * profile.progress(weeks: 26) * g0          // displayed 6 mo claim, %
        let ev = m.evenness / 100 * gain * (ev6 > 0 ? max(1, 15 / ev6) : 1)  // displayed evenness floors at 15%
        let el = m.elasticity / 100 * gain
        let tg = targets(profile, weeks: weeks, gain: g0)
        let W = geo?.width ?? extent.width * 0.6
        let src = input

        let zones = geo?.zones ?? CIImage(color: CIColor(red: 0.5, green: 1, blue: 0)).cropped(to: extent)
        let mk = geo?.mask
        let b1 = maskedBlur(src, mask: mk, sigma: W * 0.0035, extent: extent)
        let b2 = maskedBlur(src, mask: mk, sigma: W * 0.016, extent: extent)
        let b3 = maskedBlur(src, mask: mk, sigma: W * 0.045, extent: extent)
        let cw0 = creaseWeights(b1, b2, b3, W: W, extent: extent)
        let sb = maskedBlur(src, mask: mk, sigma: W * 0.05, extent: extent)
        let hair = geo != nil ? hairMask(src, zones: zones, W: W, jowls: geo?.jowls) : nil
        let sev = geo != nil ? max(0.7, severity(src, zones: zones, W: W, hair: hair)) : 1.0   // round 6: less to remove, less processing
        let blendW = geo.flatMap { g in hair.flatMap { edgeHairKernel?.apply(extent: extent, arguments: [g.mask, $0]) }
            ?? edgeKernel?.apply(extent: extent, arguments: [g.mask]) }

        func blended(_ o: CIImage) -> CIImage {
            guard let blendW else { return o }
            let f = CIFilter.blendWithMask()
            f.inputImage = o; f.backgroundImage = src; f.maskImage = blendW
            return f.outputImage ?? o
        }
        func passes(_ wr: Double, _ kt: Double, _ ev: Double) -> CIImage {
            var out = enhanceKernel?.apply(extent: extent, arguments: [src, b1, b2, b3, zones, cw0, wr, 0.0, 0.0, ev, wr * 0.9]) ?? src
            let wr2 = max(0, wr - 0.55) * 1.6
            if wr2 > 0.01 {
                let c1 = maskedBlur(out, mask: mk, sigma: W * 0.0035, extent: extent)
                let c2 = maskedBlur(out, mask: mk, sigma: W * 0.016, extent: extent)
                let c3 = maskedBlur(out, mask: mk, sigma: W * 0.045, extent: extent)
                out = enhanceKernel?.apply(extent: extent, arguments: [out, c1, c2, c3, zones, creaseWeights(c1, c2, c3, W: W, extent: extent), wr2, 0.0, 0.0, ev * 0.5, 0.0]) ?? out
            }
            let wr3 = max(0, wr - 2.5) * 1.2          // third pass for low-crease faces whose residual lines need more
            if wr3 > 0.01 {
                let c1 = maskedBlur(out, mask: mk, sigma: W * 0.0035, extent: extent)
                let c2 = maskedBlur(out, mask: mk, sigma: W * 0.016, extent: extent)
                let c3 = maskedBlur(out, mask: mk, sigma: W * 0.045, extent: extent)
                out = enhanceKernel?.apply(extent: extent, arguments: [out, c1, c2, c3, zones, creaseWeights(c1, c2, c3, W: W, extent: extent), wr3, 0.0, 0.0, ev * 0.5, 0.0]) ?? out
            }
            // Roughness: up to two passes on fresh bands (strength kt in 0...1.8).
            for k in [min(kt, 0.95), max(0, kt - 0.9)] where k > 0.001 {
                guard let sk = smoothKernel else { break }
                let a = maskedBlur(out, mask: mk, sigma: max(1, W * 0.0015), extent: extent)
                let b = maskedBlur(out, mask: mk, sigma: W * 0.008, extent: extent)
                out = sk.apply(extent: extent, arguments: [out, a, b, zones, k]) ?? out
            }
            return out
        }
        func toned(_ o: CIImage) -> CIImage {
            toneKernel?.apply(extent: extent, arguments: [o, maskedBlur(o, mask: mk, sigma: W * 0.05, extent: extent), sb]) ?? o
        }

        let noise = CIFilter.randomGenerator().outputImage!.cropped(to: extent)
            .clampedToExtent().applyingGaussianBlur(sigma: Double(max(0.5, W * 0.0008))).cropped(to: extent)
        let off = ProcessInfo.processInfo.environment["PF_OFF"] ?? ""   // debug: disable passes by name (wr kt ev)
        func full(_ wr: Double, _ kt: Double, _ ev: Double) -> CIImage {
            let wr = off.contains("wr") ? 0 : wr, kt = off.contains("kt") ? 0 : kt, ev = off.contains("ev") ? 0 : ev
            var out = passes(wr, kt, ev)
            if let geo, grainSynth > 0, let gk = grainKernel {
                let o1 = maskedBlur(out, mask: mk, sigma: W * 0.0035, extent: extent)
                // synthetic pore grain matched to the fine energy the passes removed
                let lostMap = (lostKernel?.apply(extent: extent, arguments: [src, b1, out, o1]) ?? out)
                    .clampedToExtent().applyingGaussianBlur(sigma: Double(W * 0.012)).cropped(to: extent)
                out = gk.apply(extent: extent, arguments: [out, o1, src, b1, geo.mask, noise, lostMap, 0.0, grainSynth]) ?? out
            }
            // Evenness (chroma pull, blotch lift) before the tone restore so the face mean L* stays put.
            if let geo, let gl = glowKernel { out = gl.apply(extent: extent, arguments: [out, b2, b3, geo.mask, 0.0, ev]) ?? out }
            out = toned(out)
            if let geo, let pk = poreKernel {
                let ps = max(0.7, W * (0.0035 + 0.0008 * (1 - sev)))   // round 7: low-crease faces get more source detail back
                out = pk.apply(extent: extent, arguments: [out, maskedBlur(out, mask: mk, sigma: ps, extent: extent), src,
                                                            maskedBlur(src, mask: mk, sigma: ps, extent: extent), geo.mask, cw0, poreKeep]) ?? out
            }
            // Mid-band keep: freckles, spots, pore clusters and under-eye tone partly return so skin reads photographic, not airbrushed.
            if let geo, midKeep > 0, let pk = poreKernel {
                let ms = W * 0.012
                out = pk.apply(extent: extent, arguments: [out, maskedBlur(out, mask: mk, sigma: ms, extent: extent), src,
                                                            maskedBlur(src, mask: mk, sigma: ms, extent: extent), geo.mask, cw0, midKeep]) ?? out
            }
            // Hydration sheen after the tone restore so it is not cancelled; strength follows profile.hydration.
            if let geo, let gl = glowKernel {
                out = gl.apply(extent: extent, arguments: [out, b2, b3, geo.mask, min(maxSheen, tg.hydration / 40) * max(1.0, 0.3 + 0.7 * sev), 0.0]) ?? out
            }
            out = blended(out)
            // Firmness: lift the lower face (jawline moves with it), weighted to the face so scarf and background stay put.
            if let geo, el > 0, let lift = liftKernel {
                let el6 = profile.elasticity * profile.progress(weeks: 26) * gain / 100
                // firmness normalized to the 6 mo claim: ~1.4% face-width lift at 6 mo, curve follows progress
                let r = W * 0.2, amt = W * 0.016 * min(1, el / max(el6, 1e-6))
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
            return out
        }

        // Closed-loop solve on the final image: strengths so visible crease and roughness reductions hit the targets.
        var wr = tg.wrinkle * sev / 100 * 2.2, kt = tg.texture / 100 * 1.5
        let solveW = tg.wrinkle > 0.05, solveT = tg.texture > 0.05
        // 8-bit JPEG output with 4:2:0 chroma keeps less of the float-measured chroma change, so evenness aims 1.2x.
        let te = ev6 > 0 ? min(45, 1.4 * min(35, max(15, ev6))) * share(profile, weeks) * sev : 0
        let solveE = te > 0.05
        var evk = ev
        if !solveW { wr = 0 }
        if !solveT { kt = 0 }
        let debug = ProcessInfo.processInfo.environment["PF_DEBUG"] != nil
        if geo != nil, solveW || solveT || solveE {
            let c0 = creaseEnergy(src, zones: zones, W: W, hair: hair), r0 = roughness(src, zones: zones, W: W, hair: hair), e0 = blotch(src, zones: zones, W: W)
            func measure(_ w: Double, _ t: Double, _ e: Double) -> (Double, Double, Double) {
                let o = full(w, t, e)
                return (100 * (1 - creaseEnergy(o, zones: zones, W: W, hair: hair) / max(c0, 1e-9)),
                        100 * (1 - roughness(o, zones: zones, W: W, hair: hair) / max(r0, 1e-9)),
                        100 * (1 - blotch(o, zones: zones, W: W) / max(e0, 1e-9)))
            }
            // round 6: wrinkle aims 1.1x (8-bit JPEG keeps less of the float-measured change); roughness scales with severity
            // (floor 0.5) so low-crease faces ramp instead of saturating the roughness cap by 1 month.
            var tw = tg.wrinkle * sev * 1.1, tt = tg.texture > 0 ? max(tg.texture * max(0.5, sev), 14 * share(profile, weeks)) : 0
            // Boost cap by measured crease severity: deep-creased faces may take more, low-crease faces stay photographic.
            let wCap = min(maxWrinkle, max(0.6, (c0 - 1) * 0.9, 3.2 * sev))   // round 6: hair-free c0 runs lower; severity keeps deep-crease caps
            if debug { FileHandle.standardError.write("c0 \(c0) wCap \(wCap) sev \(sev)\n".data(using: .utf8)!) }
            if solveW {
                // Ceiling: hair, stubble and edges are protected, so some faces cannot reach 45%.
                // The whole timeline is scaled to 95% of what this face can show, keeping the curve shape.
                let (rmax, _, _) = measure(wCap, solveT ? maxTexture : 0, solveE ? maxEvenness : 0)   // fixed probe at the strength caps: same ceiling every timepoint
                let w6 = min(45, profile.wrinkle * profile.progress(weeks: 26) * g0) * sev
                if rmax * 0.95 < w6 * 1.1 { tw = tg.wrinkle * sev * rmax * 0.95 / w6 }
            }
            var wLo = 0.0, wHi = wCap, tLo = 0.0, tHi = maxTexture, eLo = 0.0, eHi = maxEvenness  // realism caps: no airbrush on low-crease faces
            var best = (wr, kt, evk, Double.infinity)
            func next(_ x: Double, _ r: Double, _ t: Double, _ lo: inout Double, _ hi: inout Double, _ cap: Double) -> Double {
                if r < t { lo = x; if x >= hi * 0.97 { hi = cap } } else { hi = x }   // round 6: reopen a bracket that closed on a noisy probe
                let step = max(x, 0.01) * min(2.5, max(0.4, t / max(0.2, r)))
                return (lo > 0 && hi < cap) || step >= hi || step <= lo ? (lo + hi) / 2 : step
            }
            for it in 0..<solveIterations {
                let (rw, rt, re) = measure(wr, kt, evk)
                let err = (solveW ? 3 * abs(rw - tw) / max(tw, 1) : 0) + (solveT ? abs(rt - tt) / max(tt, 1) : 0) + (solveE ? abs(re - te) / max(te, 1) : 0)
                if err < best.3 { best = (wr, kt, evk, err) }
                if debug { FileHandle.standardError.write("w\(weeks) it\(it) wr \(wr) kt \(kt) ev \(evk) crease \(rw)/\(tw) rough \(rt)/\(tt) blotch \(re)/\(te)\n".data(using: .utf8)!) }
                if err < 0.06 { break }
                if solveW { wr = next(wr, rw, tw, &wLo, &wHi, wCap) }
                if solveT { kt = next(kt, rt, tt, &tLo, &tHi, maxTexture) }
                if solveE { evk = next(evk, re, te, &eLo, &eHi, maxEvenness) }
            }
            (wr, kt, evk) = (best.0, best.1, best.2)
        }
        if geo != nil {
            wr = min(wr, maxWrinkle); kt = min(kt, maxTexture); evk = min(evk, maxEvenness)
        }
        var out = full(wr, kt, evk)
        // Realism blend after the solve: the measured metrics undercount visible airbrushing, so only part of the change is shown.
        if geo != nil, realism < 1 {
            let f = CIFilter.blendWithMask()
            f.inputImage = out; f.backgroundImage = src
            f.maskImage = CIImage(color: CIColor(red: realism, green: realism, blue: realism)).cropped(to: extent)
            out = f.outputImage ?? out
        }
        return context.createCGImage(out, from: extent) ?? cg
    }
}
