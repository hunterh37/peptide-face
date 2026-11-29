import Foundation

/// Settings for a rendered test face. SYNTHETIC: used by tests and the CLI demo only.
public struct SyntheticFaceOptions: Sendable, Equatable {
    public var imageWidth = 420
    public var imageHeight = 520
    /// Face box width in pixels.
    public var faceWidth = 220.0
    public var centerX: Double? = nil
    public var centerY: Double? = nil
    /// 0 = no creases, 1 = deep creases (lines up to 25% darker than the skin).
    public var creaseDepth = 0.5
    /// Fine multiplicative skin noise amplitude (texture).
    public var roughness = 0.03
    /// Low-frequency redness patches amplitude (evenness).
    public var blotchiness = 0.3
    public var skin: (Double, Double, Double) = (222, 178, 155)
    /// Multiplies every pixel (exposure).
    public var brightness = 1.0
    /// Left-right lighting gradient across the face (0 = even).
    public var lightingGradient = 0.0
    public var rollDegrees = 0.0
    /// Eye height / eye width.
    public var eyeOpenness = 0.37
    /// Inner lip gap / mouth width.
    public var mouthOpenness = 0.0
    /// Mouth corners raised by this share of the mouth width.
    public var smile = 0.0
    /// Gaussian blur applied to the finished image, pixels.
    public var blurSigma = 0.0
    public var seed: UInt32 = 1

    public init() {}

    public static func == (a: SyntheticFaceOptions, b: SyntheticFaceOptions) -> Bool {
        a.imageWidth == b.imageWidth && a.imageHeight == b.imageHeight && a.faceWidth == b.faceWidth
            && a.centerX == b.centerX && a.centerY == b.centerY && a.creaseDepth == b.creaseDepth
            && a.roughness == b.roughness && a.blotchiness == b.blotchiness && a.skin == b.skin
            && a.brightness == b.brightness && a.lightingGradient == b.lightingGradient && a.rollDegrees == b.rollDegrees
            && a.eyeOpenness == b.eyeOpenness && a.mouthOpenness == b.mouthOpenness && a.smile == b.smile
            && a.blurSigma == b.blurSigma && a.seed == b.seed
    }
}

/// Renders a simple frontal face with landmarks in Vision's layout. Coordinates are in face
/// units (u to the right, v down, face width = 1) around the face box centre.
public enum SyntheticFace {
    public static func render(_ o: SyntheticFaceOptions) -> (image: RGB8Image, face: DetectedFace) {
        let W = o.faceWidth
        let cx = o.centerX ?? Double(o.imageWidth) / 2, cy = o.centerY ?? Double(o.imageHeight) * 0.52
        let roll = o.rollDegrees * .pi / 180
        let cr = cos(roll), sr = sin(roll)
        func toImage(_ u: Double, _ v: Double) -> FacePoint {
            FacePoint(x: cx + W * (cr * u - sr * v), y: cy + W * (sr * u + cr * v))
        }
        func pts(_ p: [(Double, Double)]) -> [FacePoint] { p.map { toImage($0.0, $0.1) } }

        // Landmarks (face units).
        let contour = (0...16).map { k -> (Double, Double) in
            let phi = Double.pi * Double(k) / 16
            return (-0.47 * cos(phi), -0.02 + 0.6 * sin(phi))
        }
        func ellipse(_ c: (Double, Double), _ a: Double, _ b: Double, _ n: Int) -> [(Double, Double)] {
            (0..<n).map { i in
                let t = 2 * Double.pi * Double(i) / Double(n)
                return (c.0 + a * cos(t), c.1 + b * sin(t))
            }
        }
        let eyeHalfH = 0.065 * o.eyeOpenness
        let eyes = [(-0.19, -0.12), (0.19, -0.12)]
        let eyeRegions = eyes.map { ellipse($0, 0.065, eyeHalfH, 8) }
        let brows = eyes.map { e -> [(Double, Double)] in
            let s: Double = e.0 < 0 ? -1 : 1
            return [(s * 0.09, -0.205), (s * 0.19, -0.225), (s * 0.30, -0.205),
                    (s * 0.30, -0.185), (s * 0.19, -0.2), (s * 0.09, -0.18)]
        }
        let nose = [(-0.035, -0.1), (0.035, -0.1), (0.075, 0.08), (0.03, 0.12), (-0.03, 0.12), (-0.075, 0.08)]
        let mouthC = (0.0, 0.28), mouthA = 0.15
        let outerLips = ellipse(mouthC, mouthA, 0.05, 12).map { p -> (Double, Double) in
            let cornerness = pow(abs(p.0 - mouthC.0) / mouthA, 4)
            return (p.0, p.1 - o.smile * 2 * mouthA * cornerness)
        }
        let innerLips = ellipse(mouthC, 0.11, max(0.002, o.mouthOpenness * 2 * mouthA / 2), 8)

        let lm = FaceLandmarkSet(faceContour: pts(contour), leftEye: pts(eyeRegions[0]), rightEye: pts(eyeRegions[1]),
                                 leftEyebrow: pts(brows[0]), rightEyebrow: pts(brows[1]), nose: pts(nose),
                                 outerLips: pts(outerLips), innerLips: pts(innerLips),
                                 leftPupil: toImage(eyes[0].0, eyes[0].1), rightPupil: toImage(eyes[1].0, eyes[1].1))
        let boxH = 1.1 * W
        let face = DetectedFace(boundingBox: FaceRect(x: cx - W / 2, y: cy - boxH / 2, width: W, height: boxH),
                                landmarks: lm, roll: roll, yaw: 0, pitch: 0)

        // Crease segments (face units) with the width of their darkening profile: fine lines
        // about 0.004-0.006 W (critic's mid band), nasolabial folds about 0.012 W (deep band).
        var creases: [(a: (Double, Double), b: (Double, Double), width: Double)] = []
        for v in [-0.42, -0.37, -0.32] { creases.append(((-0.24, v), (0.24, v + 0.004), 0.006)) }
        creases.append(((-0.025, -0.25), (-0.02, -0.17), 0.006)); creases.append(((0.025, -0.25), (0.02, -0.17), 0.006))
        for s in [-1.0, 1.0] {
            for a in [-25.0, 0.0, 25.0] {
                let r = a * .pi / 180
                creases.append(((s * 0.27, -0.12), (s * (0.27 + 0.07 * cos(r)), -0.12 + 0.07 * sin(r)), 0.0045))
            }
            creases.append(((s * 0.13, -0.07), (s * 0.25, -0.065), 0.005))
            creases.append(((s * 0.09, 0.07), (s * 0.17, 0.29), 0.012))
        }
        for u in [-0.06, -0.02, 0.03, 0.07] { creases.append(((u, 0.2), (u + 0.005, 0.228), 0.004)) }

        func inPolygon(_ p: (Double, Double), _ poly: [(Double, Double)]) -> Bool {
            var inside = false
            var j = poly.count - 1
            for i in 0..<poly.count {
                let a = poly[i], b = poly[j]
                if (a.1 > p.1) != (b.1 > p.1), p.0 < (b.0 - a.0) * (p.1 - a.1) / (b.1 - a.1) + a.0 { inside.toggle() }
                j = i
            }
            return inside
        }
        func segDist(_ p: (Double, Double), _ a: (Double, Double), _ b: (Double, Double)) -> Double {
            let dx = b.0 - a.0, dy = b.1 - a.1
            let t = max(0, min(1, ((p.0 - a.0) * dx + (p.1 - a.1) * dy) / (dx * dx + dy * dy)))
            return hypot(p.0 - (a.0 + t * dx), p.1 - (a.1 + t * dy))
        }

        var planes = (0..<3).map { _ in Plane(width: o.imageWidth, height: o.imageHeight) }
        for y in 0..<o.imageHeight {
            for x in 0..<o.imageWidth {
                let px = (Double(x) + 0.5 - cx) / W, py = (Double(y) + 0.5 - cy) / W
                let u = cr * px + sr * py, v = -sr * px + cr * py
                var rgb: (Double, Double, Double) = (95, 110, 130) // background
                let head = (u / 0.47) * (u / 0.47) + ((v + 0.02) / 0.6) * ((v + 0.02) / 0.6)
                if head <= 1 {
                    if v < -0.5 + 0.03 * cos(u * 6) {
                        let strand = 1 + 0.35 * noise(u / 0.003, v / 0.03, o.seed &+ 3) // fine strands
                        rgb = (34 * strand, 27 * strand, 24 * strand) // dark hair
                    } else {
                        var k = 1.0 + o.lightingGradient * u + o.roughness * noise(u / 0.004, v / 0.004, o.seed)
                        for (a, b, lw) in creases {
                            let lo0 = min(a.0, b.0) - 4 * lw, hi0 = max(a.0, b.0) + 4 * lw
                            let lo1 = min(a.1, b.1) - 4 * lw, hi1 = max(a.1, b.1) + 4 * lw
                            guard u >= lo0, u <= hi0, v >= lo1, v <= hi1 else { continue }
                            let d = segDist((u, v), a, b) / lw
                            k *= 1 - 0.25 * o.creaseDepth * exp(-d * d)
                        }
                        let blot = o.blotchiness * noise(u / 0.04, v / 0.04, o.seed &+ 7)
                        rgb = (o.skin.0 * k + 14 * blot, o.skin.1 * k - 7 * blot, o.skin.2 * k - 5 * blot)
                        for nostril in [(-0.04, 0.105), (0.04, 0.105)] where hypot(u - nostril.0, v - nostril.1) < 0.016 {
                            rgb = (rgb.0 * 0.45, rgb.1 * 0.45, rgb.2 * 0.45)
                        }
                        for (i, e) in eyes.enumerated() {
                            if inPolygon((u, v), brows[i]) { rgb = (70, 52, 42) }
                            let q = ((u - e.0) / 0.065) * ((u - e.0) / 0.065) + ((v - e.1) / max(eyeHalfH, 1e-4)) * ((v - e.1) / max(eyeHalfH, 1e-4))
                            if q <= 1 {
                                rgb = hypot(u - e.0, v - e.1) < min(0.022, eyeHalfH) ? (55, 38, 30) : (232, 228, 222)
                            } else if q <= 1.25 {
                                rgb = (40, 30, 28) // lid line and lashes
                            }
                        }
                        if inPolygon((u, v), outerLips) { rgb = (178, 92, 92) }
                        if o.mouthOpenness > 0.01, inPolygon((u, v), innerLips) { rgb = (60, 22, 26) }
                    }
                }
                let i = y * o.imageWidth + x
                planes[0].values[i] = Float(rgb.0 * o.brightness)
                planes[1].values[i] = Float(rgb.1 * o.brightness)
                planes[2].values[i] = Float(rgb.2 * o.brightness)
            }
        }
        if o.blurSigma > 0 { planes = planes.map { ImageFilters.gaussianBlur($0, sigma: o.blurSigma) } }
        return (RGB8Image(planes: planes), face)
    }

    /// Smooth value noise in [-1, 1] on a unit lattice.
    static func noise(_ x: Double, _ y: Double, _ seed: UInt32) -> Double {
        let x0 = x.rounded(.down), y0 = y.rounded(.down)
        let fx = x - x0, fy = y - y0
        let sx = fx * fx * (3 - 2 * fx), sy = fy * fy * (3 - 2 * fy)
        let i = Int32(truncatingIfNeeded: Int(x0)), j = Int32(truncatingIfNeeded: Int(y0))
        func h(_ a: Int32, _ b: Int32) -> Double {
            var z = UInt32(bitPattern: a) &* 0x9E3779B1 ^ UInt32(bitPattern: b) &* 0x85EBCA77 ^ seed &* 0xC2B2AE3D
            z ^= z >> 16; z = z &* 0x7FEB352D; z ^= z >> 15; z = z &* 0x846CA68B; z ^= z >> 16
            return Double(z) / Double(UInt32.max) * 2 - 1
        }
        let a = h(i, j) + (h(i &+ 1, j) - h(i, j)) * sx
        let b = h(i, j &+ 1) + (h(i &+ 1, j &+ 1) - h(i, j &+ 1)) * sx
        return a + (b - a) * sy
    }
}
