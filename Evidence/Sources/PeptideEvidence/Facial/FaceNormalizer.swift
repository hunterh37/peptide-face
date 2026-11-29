import Foundation

/// A face rotated so the eyes are level and scaled to a fixed face width, cropped with a
/// margin wide enough that every blur used by the metrics stays inside the crop.
public struct StandardizedFace: Sendable {
    public let image: RGB8Image
    public let landmarks: FaceLandmarkSet
    /// Face box in the standardised image (width = `faceWidth`).
    public let box: FaceRect
    public let faceWidth: Double
    /// Standardised pixels per source pixel.
    public let scale: Double
    /// Rotation removed from the source, radians (eye line angle).
    public let rotation: Double
}

enum FaceNormalizer {
    /// Margin on every side, in face widths. The widest blur (W * 0.045, kernel radius ~4 sigma
    /// = 0.18 W) and the mask feathering stay inside it.
    static let margin = 0.25

    static func standardize(_ img: RGB8Image, box: FaceRect, landmarks lm: FaceLandmarkSet,
                            faceWidth W: Double) -> StandardizedFace? {
        guard box.width > 1, box.height > 1, let (eL, eR) = FaceGeometryMath.eyeCentres(lm) else { return nil }
        let theta = atan2(eR.y - eL.y, eR.x - eL.x)
        let s = W / box.width
        let cs = cos(theta), sn = sin(theta)
        let c0 = box.center
        // Source -> standardised (before the crop offset): s * R(-theta) * (p - c0).
        let f = AffineMap(a: s * cs, b: s * sn, c: -s * sn, d: s * cs,
                          tx: -s * (cs * c0.x + sn * c0.y), ty: -s * (-sn * c0.x + cs * c0.y))
        let boxH = box.height * s
        var xs: [Double] = [-W / 2, W / 2], ys: [Double] = [-boxH / 2 - 0.08 * boxH, boxH / 2]
        for p in lm.allPoints.map(f.apply) { xs.append(p.x); ys.append(p.y) }
        let m = margin * W
        let minX = (xs.min()! - m).rounded(.down), maxX = (xs.max()! + m).rounded(.up)
        let minY = (ys.min()! - m).rounded(.down), maxY = (ys.max()! + m).rounded(.up)
        let cw = Int(maxX - minX), ch = Int(maxY - minY)
        guard cw > 8, ch > 8, cw <= 8192, ch <= 8192 else { return nil }
        let g = AffineMap(a: f.a, b: f.b, c: f.c, d: f.d, tx: f.tx - minX, ty: f.ty - minY)
        let inv = g.inverse

        // Source region read for the crop (plus room for the pre-filter), clamped to the image.
        let k = s < 1 ? max(1, Int((1 / s).rounded(.down))) : 1
        let corners = [(0.0, 0.0), (Double(cw), 0), (0, Double(ch)), (Double(cw), Double(ch))].map { inv.apply($0.0, $0.1) }
        let pad = Double(3 * k + 2)
        let rx0 = max(0, Int((corners.map(\.0).min()! - pad).rounded(.down)))
        let ry0 = max(0, Int((corners.map(\.1).min()! - pad).rounded(.down)))
        let rx1 = min(img.width, Int((corners.map(\.0).max()! + pad).rounded(.up)))
        let ry1 = min(img.height, Int((corners.map(\.1).max()! + pad).rounded(.up)))
        guard rx1 - rx0 >= k, ry1 - ry0 >= k else { return nil }

        var region = [Plane](repeating: Plane(width: rx1 - rx0, height: ry1 - ry0), count: 3)
        img.pixels.withUnsafeBufferPointer { px in
            for y in ry0..<ry1 {
                for x in rx0..<rx1 {
                    let i = (y * img.width + x) * 3, o = (y - ry0) * (rx1 - rx0) + (x - rx0)
                    region[0].values[o] = Float(px[i]); region[1].values[o] = Float(px[i + 1]); region[2].values[o] = Float(px[i + 2])
                }
            }
        }
        // Area-average by an integer factor, then a Gaussian for the remaining reduction.
        region = region.map { ImageFilters.boxDownsample($0, factor: k) }
        let sk = s * Double(k)
        if sk < 1 {
            let sigma = 0.5 * (1 / (sk * sk) - 1).squareRoot()
            if sigma > 0.05 { region = region.map { ImageFilters.gaussianBlur($0, sigma: sigma) } }
        }
        let toRegion = AffineMap(a: 1 / Double(k), b: 0, c: 0, d: 1 / Double(k),
                                 tx: -Double(rx0) / Double(k), ty: -Double(ry0) / Double(k)).composed(after: inv)
        let out = region.map { ImageFilters.warp($0, width: cw, height: ch, map: toRegion) }
        let centre = g.apply(c0)
        return StandardizedFace(image: RGB8Image(planes: out), landmarks: lm.transformed(by: g),
                                box: FaceRect(x: centre.x - W / 2, y: centre.y - boxH / 2, width: W, height: boxH),
                                faceWidth: W, scale: s, rotation: theta)
    }
}
