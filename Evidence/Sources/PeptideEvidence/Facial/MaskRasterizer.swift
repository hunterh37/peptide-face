import Foundation

/// Anti-aliased filling of polygons and ellipses into a mask, like a Core Graphics fill on a
/// grey bitmap: each fill blends `value` in proportion to pixel coverage (4 x 4 samples).
/// Polygons use the non-zero winding rule, as `CGContext.fillPath()` does.
struct MaskCanvas {
    private(set) var plane: Plane
    private static let s = 4

    init(width: Int, height: Int, fill: Float = 0) {
        plane = Plane(width: width, height: height, repeating: fill)
    }

    mutating func fillPolygon(_ pts: [FacePoint], value: Float) {
        guard pts.count > 2, let minY = pts.map(\.y).min(), let maxY = pts.map(\.y).max() else { return }
        let n = pts.count
        fill(yMin: minY, yMax: maxY, value: value) { ys in
            var xs: [(x: Double, dir: Int)] = []
            for i in 0..<n {
                let p = pts[i], q = pts[(i + 1) % n]
                if p.y <= ys && q.y > ys {
                    xs.append((p.x + (ys - p.y) * (q.x - p.x) / (q.y - p.y), 1))
                } else if q.y <= ys && p.y > ys {
                    xs.append((p.x + (ys - p.y) * (q.x - p.x) / (q.y - p.y), -1))
                }
            }
            xs.sort { $0.x < $1.x }
            var spans: [(Double, Double)] = []
            var winding = 0, start = 0.0
            for c in xs {
                let before = winding
                winding += c.dir
                if before == 0 && winding != 0 { start = c.x } else if before != 0 && winding == 0 { spans.append((start, c.x)) }
            }
            return spans
        }
    }

    /// `CGContext.fillEllipse(in:)` for the rectangle centred on `center` with the given size.
    mutating func fillEllipse(center: FacePoint, width: Double, height: Double, value: Float) {
        let a = width / 2, b = height / 2
        guard a > 0, b > 0 else { return }
        fill(yMin: center.y - b, yMax: center.y + b, value: value) { ys in
            let t = (ys - center.y) / b
            guard abs(t) < 1 else { return [] }
            let dx = a * (1 - t * t).squareRoot()
            return [(center.x - dx, center.x + dx)]
        }
    }

    private mutating func fill(yMin: Double, yMax: Double, value: Float, spans: (Double) -> [(Double, Double)]) {
        let w = plane.width, h = plane.height, s = Self.s
        let j0 = max(0, Int(yMin.rounded(.down))), j1 = min(h - 1, Int(yMax.rounded(.down)))
        guard j0 <= j1 else { return }
        var hits = [Int](repeating: 0, count: w)
        let scale = 1 / Float(s * s)
        for j in j0...j1 {
            var lo = w, hi = -1
            for k in 0..<s {
                let ys = Double(j) + (Double(k) + 0.5) / Double(s)
                for (xa, xb) in spans(ys) where xb > xa {
                    let i0 = max(0, Int(xa.rounded(.down))), i1 = min(w - 1, Int(xb.rounded(.down)))
                    guard i0 <= i1 else { continue }
                    for i in i0...i1 {
                        let first = max(0, Int((((xa - Double(i)) * Double(s)) - 0.5).rounded(.up)))
                        let end = min(s, Int((((xb - Double(i)) * Double(s)) - 0.5).rounded(.up)))
                        if end > first { hits[i] += end - first }
                    }
                    lo = min(lo, i0); hi = max(hi, i1)
                }
            }
            guard lo <= hi else { continue }
            for i in lo...hi where hits[i] > 0 {
                let c = Float(hits[i]) * scale
                let old = plane[i, j]
                plane[i, j] = old + (value - old) * c
                hits[i] = 0
            }
        }
    }
}
