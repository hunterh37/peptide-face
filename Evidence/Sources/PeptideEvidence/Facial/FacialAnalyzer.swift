import Foundation

public struct FacialAnalysisOptions: Sendable, Equatable {
    /// Face width the photo is standardised to, pixels. All band and mask sizes are fractions of it.
    public var faceWidth: Double
    public var thresholds: FacialQualityThresholds
    public var hairMask: HairMaskMode

    public init(faceWidth: Double = FacialAnalyzer.standardFaceWidth, thresholds: FacialQualityThresholds = .default,
                hairMask: HairMaskMode = .creaseSafe) {
        self.faceWidth = faceWidth
        self.thresholds = thresholds
        self.hairMask = hairMask
    }
}

/// The result for one photo: either accepted with metrics, or rejected with reasons.
public struct FacialPhotoAnalysis: Sendable, Equatable {
    public var issues: [FacialQualityIssue]
    public var quality: FacialQualityValues
    /// Present only when the photo passed every gate.
    public var metrics: FacialMetricValues?
    public var accepted: Bool { issues.isEmpty && metrics != nil }
}

/// Measures skin metrics from one iPhone photo.
///
/// 1. Gates: one face, landmarks found, face large enough and inside the frame, head level and
///    facing the camera, eyes open, mouth closed, not smiling, no flash.
/// 2. Standardise: rotate so the eyes are level, scale the face to `faceWidth`, crop.
/// 3. Zones: skin, wrinkle zones and hair mask, as FaceCore and critic.py define them.
/// 4. Metrics: critic.py's crease (wrinkle), severity (wrinkle area), roughness and blotch.
/// 5. Capture gates: exposure, clipping, lighting balance, sharpness, skin coverage.
///
/// Pure and deterministic: the same pixels and landmarks always give the same result.
/// Images and landmark coordinates are not kept.
public enum FacialAnalyzer {
    /// Bump on any change to standardisation, zones, formulas or gates; records measured
    /// with another version are measured again rather than mixed.
    public static let algorithmVersion = "1.0.0"
    public static let standardFaceWidth = 600.0

    /// critic.py's metrics on zones supplied by the caller (zones.r, zones.g as planes 0...1)
    /// with face width W. For parity checks against `docs/validation/critic.py`; the app uses
    /// `analyze`, which builds the zones itself.
    public static func criticMetrics(image: RGB8Image, wrinkleWeight: Plane, skin: Plane, faceWidth: Double,
                                     hairMask: HairMaskMode = .critic) -> FacialMetricValues {
        FacialMetricsComputer.compute(image: image, wrinkleWeight: wrinkleWeight, skin: skin, W: faceWidth,
                                      hairMode: hairMask)
    }

    public static func analyze(image: RGB8Image, faces: [DetectedFace], metadata: PhotoMetadata? = nil,
                               options: FacialAnalysisOptions = FacialAnalysisOptions()) -> FacialPhotoAnalysis {
        let t = options.thresholds
        var q = FacialQualityValues(faceCount: faces.count)
        var issues: [FacialQualityIssue] = []
        if metadata?.flashFired == true { issues.append(.init(.flashUsed)) }

        guard let mainIndex = faces.indices.max(by: { faces[$0].boundingBox.width < faces[$1].boundingBox.width }) else {
            return FacialPhotoAnalysis(issues: issues + [.init(.noFace)], quality: q, metrics: nil)
        }
        let main = faces[mainIndex]
        let box = main.boundingBox
        q.faceWidthPixels = box.width
        q.yawDegrees = main.yaw.map { $0 * 180 / .pi }
        q.pitchDegrees = main.pitch.map { $0 * 180 / .pi }
        let others = faces.indices.filter { $0 != mainIndex && faces[$0].boundingBox.width >= t.secondFaceRatio * box.width }
        if !others.isEmpty {
            issues.append(.init(.multipleFaces, detail: "\(others.count + 1) faces of similar size"))
        }
        guard let lm = main.landmarks, lm.isComplete, let (eL, eR) = FaceGeometryMath.eyeCentres(lm) else {
            return FacialPhotoAnalysis(issues: issues + [.init(.landmarksMissing)], quality: q, metrics: nil)
        }
        let roll = atan2(eR.y - eL.y, eR.x - eL.x) * 180 / .pi
        q.rollDegrees = roll

        if box.width < t.minFaceWidthRatio * options.faceWidth {
            issues.append(.init(.faceTooSmall, detail: "face \(Int(box.width)) px wide, needs \(Int(t.minFaceWidthRatio * options.faceWidth))"))
        }
        if FacialGates.cutOff(box: box, landmarks: lm, width: image.width, height: image.height, tolerance: t.edgeTolerance) {
            issues.append(.init(.faceCutOff))
        }
        if abs(roll) > t.maxRollDegrees {
            issues.append(.init(.headTilted, detail: "roll \(FacialGates.fmt(roll))° > \(FacialGates.fmt(t.maxRollDegrees))°"))
        }
        if let yaw = q.yawDegrees, abs(yaw) > t.maxYawDegrees {
            issues.append(.init(.headTurned, detail: "yaw \(FacialGates.fmt(yaw))° > \(FacialGates.fmt(t.maxYawDegrees))°"))
        }
        if let pitch = q.pitchDegrees, abs(pitch) > t.maxPitchDegrees {
            issues.append(.init(.headPitched, detail: "pitch \(FacialGates.fmt(pitch))° > \(FacialGates.fmt(t.maxPitchDegrees))°"))
        }

        guard let face = FaceNormalizer.standardize(image, box: box, landmarks: lm, faceWidth: options.faceWidth) else {
            return FacialPhotoAnalysis(issues: issues + [.init(.landmarksMissing, detail: "landmarks outside the photo")],
                                       quality: q, metrics: nil)
        }
        let offset = FacialGates.noseOffset(face.landmarks)
        q.noseOffset = offset
        if let offset, abs(offset) > t.maxNoseOffset, !issues.contains(where: { $0.code == .headTurned }) {
            issues.append(.init(.headTurned, detail: "nose offset \(FacialGates.fmt(offset)) > \(FacialGates.fmt(t.maxNoseOffset))"))
        }
        let expr = FacialGates.expression(face.landmarks)
        if let e = expr.eyes {
            q.eyesOpen = e >= t.minEyeOpenness
            if e < t.minEyeOpenness { issues.append(.init(.eyesClosed, detail: "eye openness \(FacialGates.fmt(e))")) }
        }
        if let m = expr.mouthOpen {
            q.mouthClosed = m <= t.maxMouthOpenness
            if m > t.maxMouthOpenness { issues.append(.init(.mouthOpen, detail: "mouth openness \(FacialGates.fmt(m))")) }
        }
        if let lift = expr.cornerLift {
            q.neutralExpression = lift <= t.maxMouthCornerLift
            if lift > t.maxMouthCornerLift { issues.append(.init(.notNeutral, detail: "mouth corner lift \(FacialGates.fmt(lift))")) }
        }

        let zones = FaceZoneBuilder.build(image: face.image, landmarks: face.landmarks, box: face.box, faceWidth: face.faceWidth)
        let measured = FacialMetricsComputer.measure(face, zones: zones, hairMode: options.hairMask)
        q.capture = measured.capture
        issues += FacialGates.captureIssues(measured.capture, t)
        return FacialPhotoAnalysis(issues: issues, quality: q, metrics: issues.isEmpty ? measured.metrics : nil)
    }
}
