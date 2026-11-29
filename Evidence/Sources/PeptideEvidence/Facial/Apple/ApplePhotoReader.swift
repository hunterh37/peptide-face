#if canImport(ImageIO) && canImport(Vision) && canImport(CoreGraphics)
import Foundation
import CoreGraphics
import ImageIO
import Vision

/// Reads a stored photo (`CheckInPhoto.imageData`: JPEG or HEIC) for measurement, on the device:
/// decodes it upright, converts it to sRGB, reads EXIF and TIFF fields (never GPS), and finds
/// faces, landmarks and head pose with Vision. Nothing is sent anywhere.
///
/// Compiled only where ImageIO and Vision exist; the measurement itself (`FacialAnalyzer`) is
/// portable and tested on Linux.
public enum ApplePhotoReader {
    public struct Output: Sendable {
        public var image: RGB8Image
        public var faces: [DetectedFace]
        public var metadata: PhotoMetadata
    }

    public enum ReadError: Error, CustomStringConvertible {
        case unreadable
        case faceDetectionFailed(String)

        public var description: String {
            switch self {
            case .unreadable: return "The photo data could not be decoded."
            case .faceDetectionFailed(let detail): return "Face detection failed: \(detail)"
            }
        }
    }

    /// Decode, read metadata and detect faces. Runs in its own autorelease pool so a batch of
    /// full-resolution photos never holds more than one decoded image and its Vision buffers.
    public static func read(_ data: Data) throws -> Output {
        try autoreleasepool {
            guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
                  CGImageSourceGetCount(source) > 0 else { throw ReadError.unreadable }
            let index = CGImageSourceGetPrimaryImageIndex(source)
            let meta = metadata(from: source, index: index)
            guard let upright = uprightImage(source, index: index, metadata: meta), let rgb = rgb8(upright) else {
                throw ReadError.unreadable
            }
            let faces: [DetectedFace]
            do { faces = try detectFaces(upright) } catch { throw ReadError.faceDetectionFailed(String(describing: error)) }
            return Output(image: rgb, faces: faces, metadata: meta)
        }
    }

    /// Measure one photo end to end.
    public static func analyze(_ data: Data, options: FacialAnalysisOptions = FacialAnalysisOptions())
        throws -> (analysis: FacialPhotoAnalysis, metadata: PhotoMetadata) {
        let out = try read(data)
        return (FacialAnalyzer.analyze(image: out.image, faces: out.faces, metadata: out.metadata, options: options),
                out.metadata)
    }

    // MARK: Metadata

    /// - Parameter index: the image to read; HEIF files need not store the primary image first.
    public static func metadata(from source: CGImageSource, index: Int = 0) -> PhotoMetadata {
        let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:]
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        func string(_ d: [CFString: Any], _ k: CFString) -> String? {
            guard let s = d[k] as? String else { return nil }
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        func int(_ d: [CFString: Any], _ k: CFString) -> Int? {
            (d[k] as? NSNumber)?.intValue
        }
        return PhotoMetadata(
            pixelWidth: int(props, kCGImagePropertyPixelWidth),
            pixelHeight: int(props, kCGImagePropertyPixelHeight),
            fileType: CGImageSourceGetType(source).map { $0 as String },
            dateTimeOriginal: string(exif, kCGImagePropertyExifDateTimeOriginal),
            subsecTimeOriginal: string(exif, kCGImagePropertyExifSubsecTimeOriginal),
            offsetTimeOriginal: string(exif, kCGImagePropertyExifOffsetTimeOriginal),
            make: string(tiff, kCGImagePropertyTIFFMake),
            model: string(tiff, kCGImagePropertyTIFFModel),
            lensModel: string(exif, kCGImagePropertyExifLensModel),
            focalLength35mm: (exif[kCGImagePropertyExifFocalLenIn35mmFilm] as? NSNumber)?.doubleValue,
            flash: int(exif, kCGImagePropertyExifFlash))
    }

    // MARK: Pixels

    /// Full-resolution image with the EXIF orientation applied.
    static func uprightImage(_ source: CGImageSource, index: Int, metadata: PhotoMetadata) -> CGImage? {
        let longSide = max(metadata.pixelWidth ?? 0, metadata.pixelHeight ?? 0)
        var options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        if longSide > 0 { options[kCGImageSourceThumbnailMaxPixelSize] = longSide }
        return CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
    }

    /// Draws into an 8-bit sRGB context (converting from Display P3 and other spaces) and
    /// returns interleaved RGB with a top-left origin.
    static func rgb8(_ image: CGImage) -> RGB8Image? {
        let w = image.width, h = image.height
        guard w > 0, h > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        // The pixel memory belongs to the context: keep it alive while reading.
        return withExtendedLifetime(ctx) { () -> RGB8Image? in
            guard let base = ctx.data else { return nil }
            let stride = ctx.bytesPerRow
            let src = base.bindMemory(to: UInt8.self, capacity: stride * h)
            var px = [UInt8](repeating: 0, count: w * h * 3)
            px.withUnsafeMutableBufferPointer { out in
                for y in 0..<h {
                    let row = src + y * stride
                    for x in 0..<w {
                        let o = (y * w + x) * 3
                        out[o] = row[4 * x]; out[o + 1] = row[4 * x + 1]; out[o + 2] = row[4 * x + 2]
                    }
                }
            }
            return RGB8Image(width: w, height: h, pixels: px)
        }
    }

    // MARK: Faces

    /// All faces with landmarks and pose, in top-left pixel coordinates of `image`.
    static func detectFaces(_ image: CGImage) throws -> [DetectedFace] {
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        let rectangles = VNDetectFaceRectanglesRequest()
        try handler.perform([rectangles])
        let found = rectangles.results ?? []
        guard !found.isEmpty else { return [] }
        let landmarksRequest = VNDetectFaceLandmarksRequest()
        landmarksRequest.inputFaceObservations = found
        try handler.perform([landmarksRequest])
        let withLandmarks = landmarksRequest.results ?? []

        let w = image.width, h = image.height
        let size = CGSize(width: w, height: h)
        func flip(_ p: CGPoint) -> FacePoint { FacePoint(x: Double(p.x), y: Double(h) - Double(p.y)) }
        func region(_ r: VNFaceLandmarkRegion2D?) -> [FacePoint] { r?.pointsInImage(imageSize: size).map(flip) ?? [] }
        func centre(_ r: CGRect) -> CGPoint { CGPoint(x: r.midX, y: r.midY) }

        func distance(_ a: VNFaceObservation, _ b: VNFaceObservation) -> CGFloat {
            hypot(centre(a.boundingBox).x - centre(b.boundingBox).x, centre(a.boundingBox).y - centre(b.boundingBox).y)
        }
        return found.map { face in
            // Pose comes from the rectangles pass; landmarks from the matching landmarks result.
            // A match must lie within a quarter face width (normalised coordinates), so a face
            // Vision returned without landmarks never borrows another face's landmarks.
            let match = withLandmarks.min { distance($0, face) < distance($1, face) }
                .flatMap { distance($0, face) <= 0.25 * face.boundingBox.width ? $0 : nil }
            let r = VNImageRectForNormalizedRect(face.boundingBox, w, h)
            let box = FaceRect(x: Double(r.minX), y: Double(h) - Double(r.maxY), width: Double(r.width), height: Double(r.height))
            var landmarks: FaceLandmarkSet?
            if let lm = match?.landmarks {
                landmarks = FaceLandmarkSet(
                    faceContour: region(lm.faceContour), leftEye: region(lm.leftEye), rightEye: region(lm.rightEye),
                    leftEyebrow: region(lm.leftEyebrow), rightEyebrow: region(lm.rightEyebrow), nose: region(lm.nose),
                    outerLips: region(lm.outerLips), innerLips: region(lm.innerLips),
                    leftPupil: region(lm.leftPupil).first, rightPupil: region(lm.rightPupil).first)
            }
            return DetectedFace(boundingBox: box, landmarks: landmarks, roll: face.roll?.doubleValue,
                                yaw: face.yaw?.doubleValue, pitch: face.pitch?.doubleValue)
        }
    }
}
#endif
