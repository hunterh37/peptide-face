import Foundation

/// A point in pixel coordinates of an upright image: origin at the top-left corner,
/// x to the right, y downwards, pixel (i, j) covering [i, i+1) x [j, j+1).
/// (Vision reports a lower-left origin; the Apple reader flips y before building these.)
public struct FacePoint: Sendable, Equatable, Hashable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
}

public struct FaceRect: Sendable, Equatable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
    public var minX: Double { x }
    public var maxX: Double { x + width }
    public var minY: Double { y }
    public var maxY: Double { y + height }
    public var center: FacePoint { FacePoint(x: x + width / 2, y: y + height / 2) }
}

/// Landmark regions as Vision's `VNFaceLandmarks2D` reports them, in image pixels.
public struct FaceLandmarkSet: Sendable, Equatable {
    public var faceContour: [FacePoint]
    public var leftEye: [FacePoint]
    public var rightEye: [FacePoint]
    public var leftEyebrow: [FacePoint]
    public var rightEyebrow: [FacePoint]
    public var nose: [FacePoint]
    public var outerLips: [FacePoint]
    /// Optional regions: empty or nil when Vision did not return them.
    public var innerLips: [FacePoint]
    public var leftPupil: FacePoint?
    public var rightPupil: FacePoint?

    public init(faceContour: [FacePoint], leftEye: [FacePoint], rightEye: [FacePoint], leftEyebrow: [FacePoint],
                rightEyebrow: [FacePoint], nose: [FacePoint], outerLips: [FacePoint], innerLips: [FacePoint] = [],
                leftPupil: FacePoint? = nil, rightPupil: FacePoint? = nil) {
        self.faceContour = faceContour; self.leftEye = leftEye; self.rightEye = rightEye
        self.leftEyebrow = leftEyebrow; self.rightEyebrow = rightEyebrow; self.nose = nose
        self.outerLips = outerLips; self.innerLips = innerLips; self.leftPupil = leftPupil; self.rightPupil = rightPupil
    }

    /// Every region the zone construction needs has enough points.
    public var isComplete: Bool {
        faceContour.count > 3 && leftEye.count > 2 && rightEye.count > 2 && leftEyebrow.count > 2
            && rightEyebrow.count > 2 && nose.count > 2 && outerLips.count > 2
    }

    public func transformed(by m: AffineMap) -> FaceLandmarkSet {
        func t(_ p: [FacePoint]) -> [FacePoint] { p.map(m.apply) }
        return FaceLandmarkSet(faceContour: t(faceContour), leftEye: t(leftEye), rightEye: t(rightEye),
                               leftEyebrow: t(leftEyebrow), rightEyebrow: t(rightEyebrow), nose: t(nose),
                               outerLips: t(outerLips), innerLips: t(innerLips), leftPupil: leftPupil.map(m.apply),
                               rightPupil: rightPupil.map(m.apply))
    }

    public var allPoints: [FacePoint] {
        faceContour + leftEye + rightEye + leftEyebrow + rightEyebrow + nose + outerLips + innerLips
    }
}

/// One face found in a photo.
public struct DetectedFace: Sendable, Equatable {
    public var boundingBox: FaceRect
    public var landmarks: FaceLandmarkSet?
    /// Head pose in radians as Vision reports it, when available.
    public var roll: Double?
    public var yaw: Double?
    public var pitch: Double?

    public init(boundingBox: FaceRect, landmarks: FaceLandmarkSet?, roll: Double? = nil, yaw: Double? = nil,
                pitch: Double? = nil) {
        self.boundingBox = boundingBox; self.landmarks = landmarks
        self.roll = roll; self.yaw = yaw; self.pitch = pitch
    }
}

enum FaceGeometryMath {
    static func centroid(_ p: [FacePoint]) -> FacePoint? {
        guard !p.isEmpty else { return nil }
        let n = Double(p.count)
        return FacePoint(x: p.reduce(0) { $0 + $1.x } / n, y: p.reduce(0) { $0 + $1.y } / n)
    }

    /// FaceCore's `grow`: scale a region about its centroid.
    static func grow(_ p: [FacePoint], by s: Double) -> [FacePoint] {
        guard let c = centroid(p) else { return p }
        return p.map { FacePoint(x: c.x + ($0.x - c.x) * s, y: c.y + ($0.y - c.y) * s) }
    }

    static func bounds(_ p: [FacePoint]) -> FaceRect? {
        guard let minX = p.map(\.x).min(), let maxX = p.map(\.x).max(),
              let minY = p.map(\.y).min(), let maxY = p.map(\.y).max() else { return nil }
        return FaceRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    static func distance(_ a: FacePoint, _ b: FacePoint) -> Double { hypot(a.x - b.x, a.y - b.y) }

    /// Eye centres ordered by x (image-left first). Pupils are used when Vision gave both.
    static func eyeCentres(_ lm: FaceLandmarkSet) -> (FacePoint, FacePoint)? {
        let a: FacePoint?, b: FacePoint?
        if let lp = lm.leftPupil, let rp = lm.rightPupil {
            a = lp; b = rp
        } else {
            a = centroid(lm.leftEye); b = centroid(lm.rightEye)
        }
        guard let p = a, let q = b else { return nil }
        return p.x <= q.x ? (p, q) : (q, p)
    }
}
