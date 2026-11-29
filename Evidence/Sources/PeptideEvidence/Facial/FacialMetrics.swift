import Foundation

/// Skin measurements from one photo, defined exactly as in `docs/validation/critic.py`
/// (Hunter's critic for the What-if renders). Units are OpenCV 8-bit Lab levels:
/// L* x 2.55 for lightness, a* + 128 and b* + 128 for colour. Band blurs are fractions
/// of the face width W, so values are comparable across photos of the same person taken
/// the same way. They are indices, not clinical units.
public struct FacialMetricValues: Codable, Sendable, Equatable {
    /// critic `crease`: mean visible crease energy, i.e. how far the mid (W*.0035-.016) and
    /// deep (W*.016-.045) lightness bands fall more than 1.5 levels below the local mean,
    /// weighted by the wrinkle zones (other skin at half weight), hair excluded.
    public var wrinkleIndex: Double
    /// critic `severity` (round 7): share of wrinkle-zone area (hair excluded) whose crease depth
    /// -(mid + 0.7 deep) exceeds 4 levels (about 1.6 L*), raised in proportion where local
    /// contrast exceeds 0.13 (strong light on dark skin no longer reads as maximal severity).
    public var wrinkleAreaFraction: Double
    /// critic `rough`: rms of the W*.0015-.008 lightness band on hair-free skin.
    public var roughnessIndex: Double
    /// critic `blotch`: sqrt(mid + deep band energy of a and b on skin) + dark-spot term.
    public var blotchinessIndex: Double
    /// The two parts of `blotchinessIndex`.
    public var blotchChroma: Double
    public var blotchSpots: Double

    public init(wrinkleIndex: Double, wrinkleAreaFraction: Double, roughnessIndex: Double, blotchinessIndex: Double,
                blotchChroma: Double, blotchSpots: Double) {
        self.wrinkleIndex = wrinkleIndex; self.wrinkleAreaFraction = wrinkleAreaFraction
        self.roughnessIndex = roughnessIndex; self.blotchinessIndex = blotchinessIndex
        self.blotchChroma = blotchChroma; self.blotchSpots = blotchSpots
    }
}

/// Image conditions measured on the same pixels, used by the quality gates and, between
/// periods, by the capture-drift check. Skin colour stays on the device (see `FacialExport`).
public struct FacialCaptureValues: Codable, Sendable, Equatable {
    /// Mean L* (0-100) of skin.
    public var skinLightness: Double
    /// Mean a* and b* of skin (colour cast between periods).
    public var skinA: Double
    public var skinB: Double
    /// Share of skin with a channel at 254-255 (blown highlights).
    public var highlightClipping: Double
    /// Share of skin with L* below 4 (crushed shadows).
    public var shadowClipping: Double
    /// |left cheek L* - right cheek L*| / mean of the two.
    public var lightingImbalance: Double
    /// Fine-to-mid band energy around the eyes. Falls with blur, focus misses and heavy compression.
    public var sharpness: Double
    /// critic `tex`: fine band rms on skin.
    public var fineGrain: Double
    /// Skin left after the colour gate as a share of the face outline (hands, hair, scarf lower it).
    public var skinCoverage: Double
}

/// Which pixels count as hair in the wrinkle measures. See `FacialMetricsComputer.hairMasks`.
public enum HairMaskMode: String, Codable, Sendable {
    case creaseSafe = "crease_safe"
    case critic
    case none
}

enum FacialMetricsComputer {
    /// The three lightness bands of critic.py `band()`.
    static func bands(_ x: Plane, W: Double) -> (fine: Plane, mid: Plane, deep: Plane) {
        let b1 = ImageFilters.gaussianBlur(x, sigma: W * 0.0035)
        let b2 = ImageFilters.gaussianBlur(x, sigma: W * 0.016)
        let b3 = ImageFilters.gaussianBlur(x, sigma: W * 0.045)
        return (x.combined(with: b1, -), b1.combined(with: b2, -), b2.combined(with: b3, -))
    }

    /// Masks: 1 on skin, 0 on hair and other non-skin detail.
    ///
    /// `critic` is critic.py `hairmask`: 0 where the local fine-band rms exceeds 2.5x the skin
    /// median. It removes hair, lashes and feature edges. Roughness always uses it.
    ///
    /// `crease` (for the two wrinkle measures) depends on the mode:
    /// - `.creaseSafe` (default): critic's test applied only where the fine band also dominates the
    ///   mid band (rms_fine / rms_mid above 2; hair strands are finer than creases, which put most of
    ///   their energy in the mid band), times a darkness gate that removes pixels darker than about
    ///   half the skin median at the fine scale (hair, hairline edges, nostrils, deep shadow; creases
    ///   are 5-30% darker than the skin around them).
    ///   Why not critic's mask: critic.py computes it once on the control render and reuses it for
    ///   every time point. Computed per photo, its test also catches deep creases, so a crease that
    ///   becomes shallower can raise the index (synthetic check: it fell from 0.91 to 0.68 as crease
    ///   depth rose). This mask gives critic's values where critic is well behaved (0.26 vs 0.24,
    ///   0.71 vs 0.77) and stays monotonic beyond.
    /// - `.critic`: critic's mask (parity checks). `.none`: no exclusion (diagnostics).
    static func hairMasks(lightness L: Plane, fine f: Plane, mid m: Plane, skin: Plane, W: Double,
                          mode: HairMaskMode) -> (critic: Plane, crease: Plane) {
        if mode == .none {
            let ones = Plane(width: f.width, height: f.height, repeating: 1)
            return (ones, ones)
        }
        let rms = ImageFilters.gaussianBlur(f.mapped { $0 * $0 }, sigma: W * 0.01).mapped { $0.squareRoot() }
        func skinMedian(_ p: Plane) -> Float {
            var onSkin: [Float] = []
            onSkin.reserveCapacity(p.count / 3)
            for i in 0..<p.count where skin.values[i] > 0.5 { onSkin.append(p.values[i]) }
            let med = ImageFilters.median(onSkin) ?? Double(p.values.reduce(0, +) / Float(p.count))
            return Float(med) + 1e-6
        }
        let md = skinMedian(rms)
        let hair = rms.mapped { max(0, min(1, ($0 / md - 2) / 0.5)) }
        let critic = hair.mapped { 1 - $0 }
        guard mode == .creaseSafe else { return (critic, critic) }
        let rmsMid = ImageFilters.gaussianBlur(m.mapped { $0 * $0 }, sigma: W * 0.01).mapped { $0.squareRoot() }
        let b1 = L.combined(with: f, -)
        let mb = skinMedian(b1)
        var crease = Plane(width: f.width, height: f.height)
        for i in 0..<crease.count {
            let dominance = max(0, min(1, (rms.values[i] / (rmsMid.values[i] + 1e-6) - 1.5) / 0.5))
            let lit = max(0, min(1, (b1.values[i] / mb - 0.5) / 0.1))
            crease.values[i] = (1 - hair.values[i] * dominance) * lit
        }
        return (critic, crease)
    }

    struct Output {
        var metrics: FacialMetricValues
        var capture: FacialCaptureValues
    }

    /// Metrics with critic.py's zones (`zr` = zones.r, `sk` = zones.g) and face width W.
    /// `hair`, when given, replaces the mask computed from this image (critic uses the control's).
    static func compute(image: RGB8Image, wrinkleWeight zr: Plane, skin sk: Plane, W: Double,
                        hairMode: HairMaskMode = .critic) -> FacialMetricValues {
        let lab = ImageFilters.lab8(image)
        return metrics(lab: lab, zr: zr, sk: sk, W: W, hairMode: hairMode).metrics
    }

    static func metrics(lab: (L: Plane, a: Plane, b: Plane), zr: Plane, sk: Plane, W: Double,
                        hairMode: HairMaskMode) -> (metrics: FacialMetricValues, fine: Plane, mid: Plane) {
        let (f, m, d) = bands(lab.L, W: W)
        let masks = hairMasks(lightness: lab.L, fine: f, mid: m, skin: sk, W: W, mode: hairMode)
        let zrh = zr.combined(with: masks.crease, *)

        // critic.py round 7: the area threshold rises with local contrast, 4 x max(1, c / 0.13), where
        // c = rms(L - b3) over W*.045 / max(b3, 20) and b3 = L blurred at W*.045 (= L - f - m - d).
        var hp2 = Plane(width: f.width, height: f.height)
        for i in 0..<f.count {
            let hp = f.values[i] + m.values[i] + d.values[i]
            hp2.values[i] = hp * hp
        }
        let spread = ImageFilters.gaussianBlur(hp2, sigma: W * 0.045)

        var creaseMap = Plane(width: f.width, height: f.height)
        var deepMask = Plane(width: f.width, height: f.height)
        var spots = Plane(width: f.width, height: f.height)
        for i in 0..<f.count {
            let mi = m.values[i], di = d.values[i]
            creaseMap.values[i] = max(-mi - 1.5, 0) + 0.7 * max(-di - 1.5, 0)
            let b3 = lab.L.values[i] - f.values[i] - mi - di
            let c = spread.values[i].squareRoot() / max(b3, 20)
            deepMask.values[i] = (-mi - 0.7 * di) > 4 * max(1, c / 0.13) ? 1 : 0
            spots.values[i] = max(-mi - 3, 0)
        }
        let crease = ImageFilters.weightedMean(creaseMap, zrh)
        let fraction = ImageFilters.weightedMean(deepMask, zrh)

        let fl = ImageFilters.gaussianBlur(lab.L, sigma: max(1, W * 0.0015))
            .combined(with: ImageFilters.gaussianBlur(lab.L, sigma: W * 0.008), -)
        let rough = ImageFilters.weightedMean(fl.mapped { $0 * $0 }, sk.combined(with: masks.critic, *)).squareRoot()

        var chroma = 0.0
        for c in [lab.a, lab.b] {
            let (_, mc, dc) = bands(c, W: W)
            chroma += ImageFilters.weightedMean(mc.combined(with: dc) { $0 * $0 + $1 * $1 }, sk)
        }
        let spotTerm = ImageFilters.weightedMean(spots, sk)
        let values = FacialMetricValues(wrinkleIndex: crease, wrinkleAreaFraction: fraction, roughnessIndex: rough,
                                        blotchinessIndex: chroma.squareRoot() + spotTerm,
                                        blotchChroma: chroma.squareRoot(), blotchSpots: spotTerm)
        return (values, f, m)
    }

    /// Metrics plus capture conditions for a standardised face and its zones.
    static func measure(_ face: StandardizedFace, zones z: FaceZones, hairMode: HairMaskMode) -> Output {
        let lab = ImageFilters.lab8(face.image)
        let r = metrics(lab: lab, zr: z.wrinkleWeight, sk: z.skin, W: face.faceWidth, hairMode: hairMode)
        let sk = z.skin
        let n = sk.count
        var highlight = Plane(width: sk.width, height: sk.height), shadow = highlight
        face.image.pixels.withUnsafeBufferPointer { px in
            for i in 0..<n {
                let mx = max(px[3 * i], px[3 * i + 1], px[3 * i + 2])
                highlight.values[i] = mx >= 254 ? 1 : 0
                shadow.values[i] = lab.L.values[i] < 10 ? 1 : 0 // L8 < 10 is L* < 3.9
            }
        }
        let fineE = ImageFilters.weightedMean(r.fine.mapped { $0 * $0 }, z.eyes)
        let midE = ImageFilters.weightedMean(r.mid.mapped { $0 * $0 }, z.eyes)
        let cheeks = z.cheekPatches.compactMap { FaceZoneBuilder.meanRGB([lab.L, lab.L, lab.L], in: $0)?[0] }
        let imbalance: Double
        if cheeks.count == 2, cheeks[0] + cheeks[1] > 0 {
            imbalance = abs(cheeks[0] - cheeks[1]) / ((cheeks[0] + cheeks[1]) / 2)
        } else {
            imbalance = 0
        }
        let shapeArea = z.skinShape.values.reduce(0.0) { $0 + Double($1) }
        let skinArea = sk.values.reduce(0.0) { $0 + Double($1) }
        let capture = FacialCaptureValues(
            skinLightness: ImageFilters.weightedMean(lab.L, sk) * 100 / 255,
            skinA: ImageFilters.weightedMean(lab.a, sk) - 128,
            skinB: ImageFilters.weightedMean(lab.b, sk) - 128,
            highlightClipping: ImageFilters.weightedMean(highlight, sk),
            shadowClipping: ImageFilters.weightedMean(shadow, sk),
            lightingImbalance: imbalance,
            sharpness: (fineE / (midE + 1e-6)).squareRoot(),
            fineGrain: ImageFilters.weightedMean(r.fine.mapped { $0 * $0 }, sk).squareRoot(),
            skinCoverage: shapeArea > 0 ? skinArea / shapeArea : 0)
        return Output(metrics: r.metrics, capture: capture)
    }
}
