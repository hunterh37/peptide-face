import Foundation

/// Why a photo cannot be measured. Each reason says how to take a usable photo.
public enum FacialQualityCode: String, Codable, Sendable, CaseIterable {
    case unreadable = "unreadable_image"
    case noFace = "no_face"
    case multipleFaces = "multiple_faces"
    case landmarksMissing = "landmarks_missing"
    case faceTooSmall = "face_too_small"
    case faceCutOff = "face_cut_off"
    case headTilted = "head_tilted"
    case headTurned = "head_turned"
    case headPitched = "head_pitched"
    case eyesClosed = "eyes_closed"
    case mouthOpen = "mouth_open"
    case notNeutral = "not_neutral"
    case flashUsed = "flash_used"
    case overexposed
    case underexposed
    case unevenLighting = "uneven_lighting"
    case blurred
    case skinObscured = "skin_obscured"

    public var title: String {
        switch self {
        case .unreadable: return "The photo could not be read"
        case .noFace: return "No face found"
        case .multipleFaces: return "More than one face"
        case .landmarksMissing: return "Eyes, brows, nose or mouth not found"
        case .faceTooSmall: return "Face too small in the photo"
        case .faceCutOff: return "Face cut off by the frame"
        case .headTilted: return "Head tilted to the side"
        case .headTurned: return "Head turned"
        case .headPitched: return "Chin raised or lowered"
        case .eyesClosed: return "Eyes closed or squinting"
        case .mouthOpen: return "Mouth open"
        case .notNeutral: return "Not a neutral expression"
        case .flashUsed: return "Flash used"
        case .overexposed: return "Too bright"
        case .underexposed: return "Too dark"
        case .unevenLighting: return "Light falls unevenly on the face"
        case .blurred: return "Blurred"
        case .skinObscured: return "Face partly covered"
        }
    }

    public var guidance: String {
        switch self {
        case .unreadable: return "Take or import the photo again."
        case .noFace, .landmarksMissing: return "Face the camera with your whole face visible and uncovered."
        case .multipleFaces: return "Take the photo with only your face in the frame."
        case .faceTooSmall: return "Hold the camera closer so your face fills more of the frame."
        case .faceCutOff: return "Keep your whole face, forehead to chin, inside the frame."
        case .headTilted: return "Keep your head level."
        case .headTurned: return "Look straight into the camera."
        case .headPitched: return "Hold the camera at eye height and keep your chin level."
        case .eyesClosed: return "Keep your eyes open and relaxed."
        case .mouthOpen, .notNeutral: return "Close your mouth and relax your face. Smiling deepens lines around the eyes and mouth."
        case .flashUsed: return "Turn the flash off and use soft daylight instead."
        case .overexposed: return "Avoid direct sun or a bright lamp on your face."
        case .underexposed: return "Use more light, for example facing a window."
        case .unevenLighting: return "Face the light so both cheeks are lit evenly."
        case .blurred: return "Hold still and let the camera focus on your face."
        case .skinObscured: return "Move hair, hands and glasses away from your face."
        }
    }
}

public struct FacialQualityIssue: Codable, Sendable, Equatable {
    public var code: FacialQualityCode
    /// The measured value that failed and its limit, for people checking the algorithm.
    public var detail: String?
    public init(_ code: FacialQualityCode, detail: String? = nil) { self.code = code; self.detail = detail }
}

/// Limits for a usable photo. PROVISIONAL: set from the critic's validation images,
/// synthetic tests and published capture protocols; calibrate on real iPhone photos.
public struct FacialQualityThresholds: Codable, Sendable, Equatable {
    /// Faces narrower than `minFaceWidthRatio * standard width` would be upsampled.
    public var minFaceWidthRatio = 1.0
    /// Other faces at least this share of the main face's width make the photo ambiguous.
    public var secondFaceRatio = 0.4
    /// How far the face may extend past the frame, as a share of face width.
    public var edgeTolerance = 0.02
    public var maxRollDegrees = 15.0
    public var maxYawDegrees = 12.0
    public var maxPitchDegrees = 15.0
    /// |nose centre - eye midpoint| / eye distance, after levelling (head turn without Vision's yaw).
    public var maxNoseOffset = 0.12
    /// Eye height / eye width (each eye).
    public var minEyeOpenness = 0.18
    /// Inner-lip gap / mouth width.
    public var maxMouthOpenness = 0.10
    /// Mouth corners above the lip centre, / mouth width (smiling).
    public var maxMouthCornerLift = 0.10
    public var maxHighlightClipping = 0.05
    public var maxShadowClipping = 0.05
    /// Mean skin L*. Kept low so dark skin in ordinary light is never rejected for its tone.
    public var minSkinLightness = 12.0
    public var maxLightingImbalance = 0.25
    /// Fine/mid band energy around the eyes. On the critic's six validation photos at W = 600:
    /// sharp 0.33-0.67, 1.5 px blur 0.25-0.37, 2.5 px blur 0.17-0.24 (`tools/facial_parity.py
    /// sharpness`). The value depends on the eyes as well as on focus, so this floor catches only
    /// gross blur; consistency between periods is checked against the person's own photos.
    public var minSharpness = 0.22
    public var minSkinCoverage = 0.6

    public init() {}
    public static let `default` = FacialQualityThresholds()
}

/// What the gates measured. Stored with each record. Pose and expression are kept as
/// angles and pass/fail flags only, so no face geometry is stored.
public struct FacialQualityValues: Codable, Sendable, Equatable {
    public var faceCount: Int
    /// Width of the face box in the original photo, pixels.
    public var faceWidthPixels: Double?
    public var rollDegrees: Double?
    public var yawDegrees: Double?
    public var pitchDegrees: Double?
    /// Head-turn proxy from the landmarks (see `FacialQualityThresholds.maxNoseOffset`).
    public var noseOffset: Double?
    public var eyesOpen: Bool?
    public var mouthClosed: Bool?
    public var neutralExpression: Bool?
    public var capture: FacialCaptureValues?

    public init(faceCount: Int) { self.faceCount = faceCount }
}

enum FacialGates {
    static func fmt(_ x: Double) -> String { String(format: "%.3g", x) }

    /// Expression measures on a levelled face: eye openness, mouth opening, corner lift.
    static func expression(_ lm: FaceLandmarkSet) -> (eyes: Double?, mouthOpen: Double?, cornerLift: Double?) {
        let eyes = [lm.leftEye, lm.rightEye].compactMap(FaceGeometryMath.bounds).filter { $0.width > 0 }
            .map { $0.height / $0.width }.min()
        guard let mouth = FaceGeometryMath.bounds(lm.outerLips), mouth.width > 0,
              let centre = FaceGeometryMath.centroid(lm.outerLips),
              let left = lm.outerLips.min(by: { $0.x < $1.x }), let right = lm.outerLips.max(by: { $0.x < $1.x }) else {
            return (eyes, nil, nil)
        }
        let open = FaceGeometryMath.bounds(lm.innerLips).map { $0.height / mouth.width }
        let lift = (centre.y - (left.y + right.y) / 2) / mouth.width
        return (eyes, open, lift)
    }

    static func noseOffset(_ lm: FaceLandmarkSet) -> Double? {
        guard let (a, b) = FaceGeometryMath.eyeCentres(lm), let nose = FaceGeometryMath.centroid(lm.nose) else { return nil }
        let iod = FaceGeometryMath.distance(a, b)
        guard iod > 0 else { return nil }
        return (nose.x - (a.x + b.x) / 2) / iod
    }

    /// The skin region (contour plus forehead extension) must lie inside the photo.
    static func cutOff(box: FaceRect, landmarks lm: FaceLandmarkSet, width: Int, height: Int, tolerance: Double) -> Bool {
        let tol = tolerance * box.width
        let top = box.minY - box.height * 0.08
        let pts = lm.faceContour + [FacePoint(x: box.minX, y: top), FacePoint(x: box.maxX, y: top)]
        return pts.contains { $0.x < -tol || $0.y < -tol || $0.x > Double(width) + tol || $0.y > Double(height) + tol }
    }

    static func captureIssues(_ c: FacialCaptureValues, _ t: FacialQualityThresholds) -> [FacialQualityIssue] {
        var out: [FacialQualityIssue] = []
        if c.highlightClipping > t.maxHighlightClipping {
            out.append(.init(.overexposed, detail: "clipped highlights \(fmt(c.highlightClipping)) > \(fmt(t.maxHighlightClipping))"))
        }
        if c.shadowClipping > t.maxShadowClipping || c.skinLightness < t.minSkinLightness {
            out.append(.init(.underexposed, detail: "skin L* \(fmt(c.skinLightness)), crushed shadows \(fmt(c.shadowClipping))"))
        }
        if c.lightingImbalance > t.maxLightingImbalance {
            out.append(.init(.unevenLighting, detail: "cheek imbalance \(fmt(c.lightingImbalance)) > \(fmt(t.maxLightingImbalance))"))
        }
        if c.sharpness < t.minSharpness {
            out.append(.init(.blurred, detail: "sharpness \(fmt(c.sharpness)) < \(fmt(t.minSharpness))"))
        }
        if c.skinCoverage < t.minSkinCoverage {
            out.append(.init(.skinObscured, detail: "skin coverage \(fmt(c.skinCoverage)) < \(fmt(t.minSkinCoverage))"))
        }
        return out
    }
}
