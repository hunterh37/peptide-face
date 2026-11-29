import Foundation

/// How samples outside a plane are read.
public enum BorderMode: Sendable {
    /// `gfedcb|abcdefgh|gfedcba`: OpenCV's BORDER_REFLECT_101, the default in `cv2.GaussianBlur`.
    case reflect101
    /// `aaaaaa|abcdefgh|hhhhhhh`: Core Image's `clampedToExtent()`, used by FaceCore for its masks.
    case replicate
}

/// Image operations with the exact conventions of OpenCV as used by `docs/validation/critic.py`,
/// so a metric computed here and one computed by the critic on the same pixels agree.
public enum ImageFilters {

    // MARK: Gaussian blur

    /// Kernel used by `cv2.GaussianBlur(x, (0, 0), sigma)` on a float image: size
    /// `cvRound(sigma * 4 * 2 + 1) | 1`, taps `exp(-x^2 / (2 sigma^2))` normalised to sum 1.
    public static func gaussianKernel(sigma: Double) -> [Float] {
        precondition(sigma > 0, "sigma must be positive")
        var n = Int((sigma * 8 + 1).rounded(.toNearestOrEven))
        if n % 2 == 0 { n += 1 }
        let scale = -0.5 / (sigma * sigma)
        var taps = [Float](repeating: 0, count: n)
        var sum = 0.0
        for i in 0..<n {
            let x = Double(i) - Double(n - 1) * 0.5
            taps[i] = Float(exp(scale * x * x))
            sum += Double(taps[i])
        }
        return taps.map { Float(Double($0) / sum) }
    }

    /// Index of the sample read for position `p` along an axis of length `len`.
    @inline(__always)
    static func borderIndex(_ p: Int, _ len: Int, _ mode: BorderMode) -> Int {
        if p >= 0 && p < len { return p }
        switch mode {
        case .replicate:
            return p < 0 ? 0 : len - 1
        case .reflect101:
            if len == 1 { return 0 }
            var q = p
            repeat { q = q < 0 ? -q : 2 * len - 2 - q } while q < 0 || q >= len
            return q
        }
    }

    /// Separable Gaussian blur (`cv2.GaussianBlur(x, (0, 0), sigma)` for float input).
    public static func gaussianBlur(_ src: Plane, sigma: Double, border: BorderMode = .reflect101) -> Plane {
        let k = gaussianKernel(sigma: sigma)
        let r = k.count / 2
        let w = src.width, h = src.height
        var tmp = [Float](repeating: 0, count: w * h)
        let xmap = (0..<(w + 2 * r)).map { borderIndex($0 - r, w, border) }
        var pad = [Float](repeating: 0, count: w + 2 * r)
        src.values.withUnsafeBufferPointer { s in
            tmp.withUnsafeMutableBufferPointer { t in
                pad.withUnsafeMutableBufferPointer { pp in
                    let pb = pp.baseAddress!
                    for y in 0..<h {
                        let row = y * w
                        for i in 0..<xmap.count { pb[i] = s[row + xmap[i]] }
                        let out = t.baseAddress! + row
                        let kc = k[r]
                        for x in 0..<w { out[x] = kc * pb[x + r] }
                        for j in 0..<r {
                            let kj = k[j]
                            let a = pb + j, b = pb + (2 * r - j)
                            for x in 0..<w { out[x] += kj * (a[x] + b[x]) }
                        }
                    }
                }
            }
        }
        var out = [Float](repeating: 0, count: w * h)
        let ymap = (0..<(h + 2 * r)).map { borderIndex($0 - r, h, border) }
        tmp.withUnsafeBufferPointer { t in
            out.withUnsafeMutableBufferPointer { o in
                let tb = t.baseAddress!
                for y in 0..<h {
                    let orow = o.baseAddress! + y * w
                    let c = tb + ymap[y + r] * w
                    let kc = k[r]
                    for x in 0..<w { orow[x] = kc * c[x] }
                    for j in 0..<r {
                        let a = tb + ymap[y + j] * w, b = tb + ymap[y + 2 * r - j] * w
                        let kj = k[j]
                        for x in 0..<w { orow[x] += kj * (a[x] + b[x]) }
                    }
                }
            }
        }
        return Plane(width: w, height: h, values: out)
    }

    // MARK: Colour

    /// sRGB transfer function, 8-bit code -> linear 0...1.
    public static let srgbToLinear: [Double] = (0..<256).map { i in
        let c = Double(i) / 255
        return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    /// `cv2.cvtColor(bgr8, cv2.COLOR_BGR2LAB)`: sRGB with D65 white, then L scaled to
    /// 0...255 and a, b offset by 128, rounded to integers as OpenCV's 8-bit output is.
    /// OpenCV's fixed-point tables can differ by one level on some pixels.
    public static func lab8(_ img: RGB8Image) -> (L: Plane, a: Plane, b: Plane) {
        let n = img.width * img.height
        var L = [Float](repeating: 0, count: n), A = L, B = L
        let lut = srgbToLinear
        func f(_ t: Double) -> Double { t > 0.008856 ? cbrt(t) : 7.787 * t + 16.0 / 116.0 }
        img.pixels.withUnsafeBufferPointer { p in
            for i in 0..<n {
                let r = lut[Int(p[3 * i])], g = lut[Int(p[3 * i + 1])], b = lut[Int(p[3 * i + 2])]
                let X = (0.412453 * r + 0.357580 * g + 0.180423 * b) / 0.950456
                let Y = 0.212671 * r + 0.715160 * g + 0.072169 * b
                let Z = (0.019334 * r + 0.119193 * g + 0.950227 * b) / 1.088754
                let fx = f(X), fy = f(Y), fz = f(Z)
                let l = Y > 0.008856 ? 116 * fy - 16 : 903.3 * Y
                L[i] = Float(max(0, min(255, (l * 255 / 100).rounded(.toNearestOrEven))))
                A[i] = Float(max(0, min(255, (500 * (fx - fy) + 128).rounded(.toNearestOrEven))))
                B[i] = Float(max(0, min(255, (200 * (fy - fz) + 128).rounded(.toNearestOrEven))))
            }
        }
        let w = img.width, h = img.height
        return (Plane(width: w, height: h, values: L), Plane(width: w, height: h, values: A),
                Plane(width: w, height: h, values: B))
    }

    /// Linear-light planes (0...1) of an 8-bit sRGB image.
    public static func linearPlanes(_ img: RGB8Image) -> [Plane] {
        let n = img.width * img.height
        var r = [Float](repeating: 0, count: n), g = r, b = r
        let lut = srgbToLinear.map { Float($0) }
        img.pixels.withUnsafeBufferPointer { p in
            for i in 0..<n { r[i] = lut[Int(p[3 * i])]; g[i] = lut[Int(p[3 * i + 1])]; b[i] = lut[Int(p[3 * i + 2])] }
        }
        return [r, g, b].map { Plane(width: img.width, height: img.height, values: $0) }
    }

    // MARK: Resampling

    /// Averages `factor` x `factor` blocks (area downsampling). Output size rounds down.
    public static func boxDownsample(_ p: Plane, factor k: Int) -> Plane {
        precondition(k >= 1)
        if k == 1 { return p }
        let w = max(1, p.width / k), h = max(1, p.height / k)
        var out = [Float](repeating: 0, count: w * h)
        let inv = 1 / Float(k * k)
        p.values.withUnsafeBufferPointer { s in
            for y in 0..<h {
                for x in 0..<w {
                    var acc: Float = 0
                    for dy in 0..<k {
                        let row = (min(p.height - 1, y * k + dy)) * p.width
                        for dx in 0..<k { acc += s[row + min(p.width - 1, x * k + dx)] }
                    }
                    out[y * w + x] = acc * inv
                }
            }
        }
        return Plane(width: w, height: h, values: out)
    }

    /// Bilinear resampling through an affine map from output pixel centres to continuous
    /// source coordinates (pixel (i, j) covers [i, i+1) x [j, j+1)). Outside samples reflect.
    public static func warp(_ src: Plane, width: Int, height: Int, map: AffineMap) -> Plane {
        var out = [Float](repeating: 0, count: width * height)
        let sw = src.width, sh = src.height
        src.values.withUnsafeBufferPointer { s in
            for v in 0..<height {
                for u in 0..<width {
                    let (sx, sy) = map.apply(Double(u) + 0.5, Double(v) + 0.5)
                    let fx = sx - 0.5, fy = sy - 0.5
                    let x0 = Int(fx.rounded(.down)), y0 = Int(fy.rounded(.down))
                    let ax = Float(fx - Double(x0)), ay = Float(fy - Double(y0))
                    let xa = borderIndex(x0, sw, .reflect101), xb = borderIndex(x0 + 1, sw, .reflect101)
                    let ya = borderIndex(y0, sh, .reflect101), yb = borderIndex(y0 + 1, sh, .reflect101)
                    let top = s[ya * sw + xa] * (1 - ax) + s[ya * sw + xb] * ax
                    let bottom = s[yb * sw + xa] * (1 - ax) + s[yb * sw + xb] * ax
                    out[v * width + u] = top * (1 - ay) + bottom * ay
                }
            }
        }
        return Plane(width: width, height: height, values: out)
    }

    // MARK: Statistics

    /// `wmean` in critic.py: sum(a * m) / (sum(m) + 1e-6), accumulated in Double.
    public static func weightedMean(_ a: Plane, _ m: Plane) -> Double {
        precondition(a.count == m.count)
        var num = 0.0, den = 0.0
        a.values.withUnsafeBufferPointer { av in
            m.values.withUnsafeBufferPointer { mv in
                for i in 0..<av.count {
                    let wgt = Double(mv[i])
                    num += Double(av[i]) * wgt
                    den += wgt
                }
            }
        }
        return num / (den + 1e-6)
    }

    /// `np.median`: the middle value, or the mean of the two middle values.
    public static func median(_ values: [Float]) -> Double? {
        guard !values.isEmpty else { return nil }
        let s = values.sorted()
        let n = s.count
        return n % 2 == 1 ? Double(s[n / 2]) : (Double(s[n / 2 - 1]) + Double(s[n / 2])) / 2
    }
}

/// x' = a x + b y + tx, y' = c x + d y + ty.
public struct AffineMap: Sendable, Equatable {
    public var a, b, c, d, tx, ty: Double

    public init(a: Double, b: Double, c: Double, d: Double, tx: Double, ty: Double) {
        self.a = a; self.b = b; self.c = c; self.d = d; self.tx = tx; self.ty = ty
    }

    public static let identity = AffineMap(a: 1, b: 0, c: 0, d: 1, tx: 0, ty: 0)

    @inline(__always)
    public func apply(_ x: Double, _ y: Double) -> (Double, Double) {
        (a * x + b * y + tx, c * x + d * y + ty)
    }

    public func apply(_ p: FacePoint) -> FacePoint {
        let (x, y) = apply(p.x, p.y)
        return FacePoint(x: x, y: y)
    }

    public var inverse: AffineMap {
        let det = a * d - b * c
        precondition(abs(det) > 1e-12, "singular map")
        let ia = d / det, ib = -b / det, ic = -c / det, id = a / det
        return AffineMap(a: ia, b: ib, c: ic, d: id, tx: -(ia * tx + ib * ty), ty: -(ic * tx + id * ty))
    }

    /// self after other: p -> self(other(p)).
    public func composed(after other: AffineMap) -> AffineMap {
        AffineMap(a: a * other.a + b * other.c, b: a * other.b + b * other.d,
                  c: c * other.a + d * other.c, d: c * other.b + d * other.d,
                  tx: a * other.tx + b * other.ty + tx, ty: c * other.tx + d * other.ty + ty)
    }
}
