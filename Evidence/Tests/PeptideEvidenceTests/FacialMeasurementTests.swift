import XCTest
@testable import PeptideEvidence

/// Facial measurement core. Images are SYNTHETIC renders (`SyntheticFace`); OpenCV
/// reference values come from `Fixtures/opencv-reference.json`.
final class FacialMeasurementTests: XCTestCase {

    // Small standard width keeps debug-build tests fast; the app uses 600.
    let options = FacialAnalysisOptions(faceWidth: 160)

    struct OpenCVReference: Decodable {
        struct Blur: Decodable { let width: Int; let height: Int; let input: [Float]; let sigma: [String: [Float]] }
        struct LabCase: Decodable { let rgb: [UInt8]; let lab: [Float] }
        let kernels: [String: [Float]]
        let blur: Blur
        let lab8: [LabCase]
    }

    func reference() throws -> OpenCVReference {
        try JSONDecoder().decode(OpenCVReference.self, from: Data(contentsOf: fixtureURL("opencv-reference.json")))
    }

    func analyze(_ o: SyntheticFaceOptions, metadata: PhotoMetadata? = nil,
                 extraFaces: [DetectedFace] = []) -> FacialPhotoAnalysis {
        let (image, face) = SyntheticFace.render(o)
        return FacialAnalyzer.analyze(image: image, faces: [face] + extraFaces, metadata: metadata, options: options)
    }

    func codes(_ a: FacialPhotoAnalysis) -> Set<FacialQualityCode> { Set(a.issues.map(\.code)) }

    // MARK: OpenCV conventions

    func testGaussianKernelMatchesOpenCV() throws {
        for (sigma, expected) in try reference().kernels {
            let k = ImageFilters.gaussianKernel(sigma: Double(sigma)!)
            XCTAssertEqual(k.count, expected.count, "kernel size for sigma \(sigma)")
            for (a, b) in zip(k, expected) { XCTAssertEqual(a, b, accuracy: 1e-7) }
        }
    }

    func testGaussianBlurMatchesOpenCVIncludingKernelsWiderThanTheImage() throws {
        let r = try reference().blur
        let p = Plane(width: r.width, height: r.height, values: r.input)
        for (sigma, expected) in r.sigma {
            let out = ImageFilters.gaussianBlur(p, sigma: Double(sigma)!)
            for (a, b) in zip(out.values, expected) { XCTAssertEqual(a, b, accuracy: 2e-4, "sigma \(sigma)") }
        }
    }

    func testLabMatchesOpenCVEightBitWithinOneLevel() throws {
        let cases = try reference().lab8
        let img = RGB8Image(width: cases.count, height: 1, pixels: cases.flatMap(\.rgb))
        let lab = ImageFilters.lab8(img)
        for (i, c) in cases.enumerated() {
            XCTAssertEqual(lab.L.values[i], c.lab[0], accuracy: 1, "L for \(c.rgb)")
            XCTAssertEqual(lab.a.values[i], c.lab[1], accuracy: 1, "a for \(c.rgb)")
            XCTAssertEqual(lab.b.values[i], c.lab[2], accuracy: 1, "b for \(c.rgb)")
        }
    }

    func testReflect101AndReplicateBorders() {
        XCTAssertEqual((-3...7).map { ImageFilters.borderIndex($0, 5, .reflect101) }, [3, 2, 1, 0, 1, 2, 3, 4, 3, 2, 1])
        XCTAssertEqual((-2...6).map { ImageFilters.borderIndex($0, 5, .replicate) }, [0, 0, 0, 1, 2, 3, 4, 4, 4])
        XCTAssertEqual(ImageFilters.borderIndex(-9, 3, .reflect101), 1) // repeated reflection
    }

    func testMedianMatchesNumpy() {
        XCTAssertEqual(ImageFilters.median([3, 1, 2]), 2)
        XCTAssertEqual(ImageFilters.median([4, 1, 3, 2]), 2.5)
        XCTAssertNil(ImageFilters.median([]))
    }

    func testAffineInverseAndComposition() {
        let m = AffineMap(a: 0.8, b: 0.3, c: -0.3, d: 0.8, tx: 12, ty: -4)
        let p = m.inverse.composed(after: m).apply(FacePoint(x: 3.5, y: -7))
        XCTAssertEqual(p.x, 3.5, accuracy: 1e-9)
        XCTAssertEqual(p.y, -7, accuracy: 1e-9)
    }

    // MARK: Rasteriser

    func testPolygonAndEllipseCoverageMatchTheirAreas() {
        var c = MaskCanvas(width: 20, height: 20)
        c.fillPolygon([FacePoint(x: 1.25, y: 1.25), FacePoint(x: 5.75, y: 1.25), FacePoint(x: 5.75, y: 4.75),
                       FacePoint(x: 1.25, y: 4.75)], value: 1)
        XCTAssertEqual(Double(c.plane.values.reduce(0, +)), 4.5 * 3.5, accuracy: 0.01)
        var e = MaskCanvas(width: 40, height: 40)
        e.fillEllipse(center: FacePoint(x: 20, y: 20), width: 24, height: 12, value: 1)
        XCTAssertEqual(Double(e.plane.values.reduce(0, +)), Double.pi * 12 * 6, accuracy: 1.5)
        // A hole painted over a filled canvas removes the same area.
        var h = MaskCanvas(width: 20, height: 20, fill: 1)
        h.fillEllipse(center: FacePoint(x: 10, y: 10), width: 8, height: 8, value: 0)
        XCTAssertEqual(Double(400 - h.plane.values.reduce(0, +)), Double.pi * 16, accuracy: 0.5)
    }

    func testNetpbmRoundTrips() throws {
        let img = RGB8Image(width: 3, height: 2) { x, y in (UInt8(x * 40), UInt8(y * 90), 7) }
        XCTAssertEqual(try Netpbm.readPPM(Netpbm.ppmData(img)), img)
        let planes = [Plane(width: 3, height: 2, values: [0, 1, 2, 3, 4, 5.5]),
                      Plane(width: 3, height: 2, values: [-1, 0, 1, 2, 3, 4]),
                      Plane(width: 3, height: 2, values: [9, 8, 7, 6, 5, 4])]
        XCTAssertEqual(try Netpbm.readPFM(Netpbm.pfmData(planes)), planes)
    }

    // MARK: Zones

    func testZonesWeightWrinkleAreasFullyAndOtherSkinAtHalf() {
        let (image, face) = SyntheticFace.render(SyntheticFaceOptions())
        let std = FaceNormalizer.standardize(image, box: face.boundingBox, landmarks: face.landmarks!, faceWidth: 160)!
        let z = FaceZoneBuilder.build(image: std.image, landmarks: std.landmarks, box: std.box, faceWidth: 160)
        let lm = std.landmarks
        func at(_ p: FacePoint) -> (zr: Float, sk: Float) {
            (z.wrinkleWeight[Int(p.x), Int(p.y)], z.skin[Int(p.x), Int(p.y)])
        }
        let browMid = FaceGeometryMath.centroid(lm.leftEyebrow + lm.rightEyebrow)!
        let forehead = at(FacePoint(x: browMid.x, y: browMid.y - 0.15 * 160))
        XCTAssertGreaterThan(forehead.sk, 0.9)
        XCTAssertGreaterThan(forehead.zr, 0.85)
        // Mid-cheek, away from every wrinkle ellipse: half weight.
        let eye = FaceGeometryMath.centroid(lm.leftEye)!
        let cheek = at(FacePoint(x: eye.x, y: eye.y + 0.25 * 160))
        XCTAssertGreaterThan(cheek.sk, 0.9)
        XCTAssertEqual(cheek.zr / cheek.sk, 0.5, accuracy: 0.12)
        // Eyes are holes; the background fails the colour gate.
        XCTAssertLessThan(at(eye).sk, 0.05)
        XCTAssertLessThan(at(FacePoint(x: 3, y: 3)).sk, 0.01)
        // Dark hair above the hairline fails the colour gate (FaceCore's gate tolerates up to
        // ~9x darker skin of the same hue, so mid-brown hair relies on the hair mask instead).
        let hair = at(FacePoint(x: browMid.x, y: std.box.minY + 0.02 * 160))
        XCTAssertLessThan(hair.sk, 0.2)
    }

    // MARK: Metrics respond to what they claim to measure

    func testWrinkleMetricsRiseWithCreaseDepthAndNothingElse() {
        var o = SyntheticFaceOptions()
        var results: [FacialMetricValues] = []
        for depth in [0.0, 0.5, 1.0] {
            o.creaseDepth = depth
            let a = analyze(o)
            XCTAssertTrue(a.accepted, "depth \(depth): \(a.issues)")
            results.append(a.metrics!)
        }
        XCTAssertLessThan(results[0].wrinkleIndex, results[1].wrinkleIndex)
        XCTAssertLessThan(results[1].wrinkleIndex, results[2].wrinkleIndex)
        XCTAssertLessThan(results[0].wrinkleAreaFraction, results[2].wrinkleAreaFraction)
        XCTAssertGreaterThan(results[2].wrinkleIndex, results[0].wrinkleIndex * 1.3)
        // Evenness barely moves with creases (spots use the mid band, so some coupling is expected).
        XCTAssertEqual(results[2].blotchChroma, results[0].blotchChroma, accuracy: results[0].blotchChroma * 0.1)
    }

    /// critic.py computes its hair mask once on a control image. Computed per photo it also hides
    /// deep creases, so the default mask must keep the wrinkle measures monotonic in crease depth.
    func testWrinkleMeasuresAreMonotonicInCreaseDepthWithThePerPhotoMask() {
        let opts = FacialAnalysisOptions(faceWidth: 200)
        var o = SyntheticFaceOptions()
        o.faceWidth = 260; o.imageWidth = 500; o.imageHeight = 620
        var index: [Double] = [], area: [Double] = []
        for depth in [0.0, 0.25, 0.5, 0.75, 1.0] {
            o.creaseDepth = depth
            let (img, face) = SyntheticFace.render(o)
            let a = FacialAnalyzer.analyze(image: img, faces: [face], options: opts)
            XCTAssertTrue(a.accepted, "\(a.issues)")
            index.append(a.metrics!.wrinkleIndex)
            area.append(a.metrics!.wrinkleAreaFraction)
        }
        for i in 1..<index.count {
            XCTAssertGreaterThan(index[i], index[i - 1], "wrinkle index at step \(i): \(index)")
            XCTAssertGreaterThanOrEqual(area[i], area[i - 1], "area fraction at step \(i): \(area)")
        }
    }

    func testRoughnessRisesWithFineTexture() {
        var o = SyntheticFaceOptions()
        o.creaseDepth = 0
        o.roughness = 0.01
        let smooth = analyze(o).metrics!
        o.roughness = 0.06
        let rough = analyze(o).metrics!
        XCTAssertGreaterThan(rough.roughnessIndex, smooth.roughnessIndex * 1.5)
    }

    func testBlotchinessRisesWithColourPatches() {
        var o = SyntheticFaceOptions()
        o.blotchiness = 0
        let even = analyze(o).metrics!
        o.blotchiness = 2
        let blotchy = analyze(o).metrics!
        // The baseline is mostly colour edges at the feathered mask border (as in critic.py),
        // which stay constant between photos; patches add to it in quadrature.
        XCTAssertGreaterThan(blotchy.blotchChroma, even.blotchChroma * 1.3)
        XCTAssertGreaterThan(blotchy.blotchinessIndex, even.blotchinessIndex)
    }

    func testStandardisationMakesMetricsStableUnderRollAndScale() {
        let base = analyze(SyntheticFaceOptions()).metrics!
        var rolled = SyntheticFaceOptions()
        rolled.rollDegrees = 9
        var larger = SyntheticFaceOptions()
        larger.faceWidth = 330
        larger.imageWidth = 640
        larger.imageHeight = 780
        for (name, o) in [("rolled", rolled), ("larger", larger)] {
            let a = analyze(o)
            XCTAssertTrue(a.accepted, "\(name): \(a.issues)")
            guard let m = a.metrics else { continue }
            XCTAssertEqual(m.wrinkleIndex, base.wrinkleIndex, accuracy: base.wrinkleIndex * 0.12, name)
            XCTAssertEqual(m.roughnessIndex, base.roughnessIndex, accuracy: base.roughnessIndex * 0.15, name)
            XCTAssertEqual(m.blotchinessIndex, base.blotchinessIndex, accuracy: base.blotchinessIndex * 0.12, name)
        }
    }

    func testDarkSkinIsMeasuredNotRejected() {
        var o = SyntheticFaceOptions()
        o.skin = (110, 72, 52)
        let a = analyze(o)
        XCTAssertTrue(a.accepted, "\(a.issues)")
        XCTAssertLessThan(a.quality.capture!.skinLightness, 40)
    }

    func testAnalysisIsDeterministic() {
        XCTAssertEqual(analyze(SyntheticFaceOptions()), analyze(SyntheticFaceOptions()))
    }

    // MARK: Gates

    func testGatesRejectUnusablePhotosWithReasons() {
        var o = SyntheticFaceOptions()
        XCTAssertTrue(analyze(o).accepted)

        let (img, _) = SyntheticFace.render(o)
        XCTAssertEqual(codes(FacialAnalyzer.analyze(image: img, faces: [], options: options)), [.noFace])

        let second = SyntheticFace.render(o).face
        XCTAssertTrue(codes(analyze(o, extraFaces: [second])).contains(.multipleFaces))
        var tiny = second
        tiny.boundingBox.width = 30
        XCTAssertTrue(analyze(o, extraFaces: [tiny]).accepted, "a small background face is ignored")

        var noLandmarks = second
        noLandmarks.landmarks = nil
        XCTAssertEqual(codes(FacialAnalyzer.analyze(image: img, faces: [noLandmarks], options: options)), [.landmarksMissing])

        XCTAssertTrue(codes(analyze(o, metadata: PhotoMetadata(flash: 0x19))).contains(.flashUsed))
        XCTAssertTrue(analyze(o, metadata: PhotoMetadata(flash: 0x10)).accepted, "flash off")

        o = SyntheticFaceOptions(); o.rollDegrees = 22
        XCTAssertTrue(codes(analyze(o)).contains(.headTilted))
        o = SyntheticFaceOptions(); o.eyeOpenness = 0.08
        XCTAssertTrue(codes(analyze(o)).contains(.eyesClosed))
        o = SyntheticFaceOptions(); o.mouthOpenness = 0.3
        XCTAssertTrue(codes(analyze(o)).contains(.mouthOpen))
        o = SyntheticFaceOptions(); o.smile = 0.2
        XCTAssertTrue(codes(analyze(o)).contains(.notNeutral))
        o = SyntheticFaceOptions(); o.faceWidth = 120
        XCTAssertTrue(codes(analyze(o)).contains(.faceTooSmall))
        o = SyntheticFaceOptions(); o.centerY = 60
        XCTAssertTrue(codes(analyze(o)).contains(.faceCutOff))
        o = SyntheticFaceOptions(); o.blurSigma = 2.5
        XCTAssertTrue(codes(analyze(o)).contains(.blurred))
        o = SyntheticFaceOptions(); o.lightingGradient = 0.9
        XCTAssertTrue(codes(analyze(o)).contains(.unevenLighting))
        o = SyntheticFaceOptions(); o.brightness = 1.6
        XCTAssertTrue(codes(analyze(o)).contains(.overexposed))
        o = SyntheticFaceOptions(); o.brightness = 0.12
        XCTAssertTrue(codes(analyze(o)).contains(.underexposed))
    }

    func testRejectedPhotosCarryNoMetrics() {
        var o = SyntheticFaceOptions()
        o.smile = 0.25
        let a = analyze(o)
        XCTAssertFalse(a.accepted)
        XCTAssertNil(a.metrics)
        XCTAssertNotNil(a.quality.capture, "conditions are still reported so the person can fix them")
        XCTAssertEqual(a.quality.neutralExpression, false)
    }

    func testHeadTurnUsesVisionYawWhenPresent() {
        var (img, face) = SyntheticFace.render(SyntheticFaceOptions())
        face.yaw = 20 * .pi / 180
        let a = FacialAnalyzer.analyze(image: img, faces: [face], options: options)
        XCTAssertTrue(codes(a).contains(.headTurned))
        XCTAssertEqual(a.quality.yawDegrees!, 20, accuracy: 1e-9)
    }

    // MARK: Capture time and camera

    func testExifTimeWithOffsetGivesInstantAndLocalDay() {
        let m = PhotoMetadata(dateTimeOriginal: "2026:03:01 23:30:05", subsecTimeOriginal: "250", offsetTimeOriginal: "-05:00")
        let t = m.captureTime(appRecordDate: date("2026-03-10T12:00:00Z"), timeZone: losAngeles)
        XCTAssertEqual(t.source, .exifOriginal)
        XCTAssertEqual(t.localDay, day("2026-03-01"))
        XCTAssertEqual(t.utcOffsetSeconds, -18_000)
        XCTAssertEqual(t.date.timeIntervalSince(date("2026-03-02T04:30:05Z")), 0.25, accuracy: 1e-6)
    }

    func testExifTimeWithoutOffsetKeepsTheWallClockDay() {
        let m = PhotoMetadata(dateTimeOriginal: "2026:03:01 23:30:05")
        let t = m.captureTime(appRecordDate: date("2026-03-10T12:00:00Z"), timeZone: newYork)
        XCTAssertEqual(t.localDay, day("2026-03-01"))
        XCTAssertNil(t.utcOffsetSeconds)
        XCTAssertEqual(t.date, date("2026-03-02T04:30:05Z"))
    }

    func testMissingOrInvalidExifFallsBackToTheAppDateAndSaysSo() {
        for bad in [nil, "0000:00:00 00:00:00", "2026:02:30 10:00:00", "yesterday"] {
            let t = PhotoMetadata(dateTimeOriginal: bad).captureTime(appRecordDate: date("2026-03-10T03:00:00Z"),
                                                                    timeZone: newYork)
            XCTAssertEqual(t.source, .appRecordDate, "\(bad ?? "nil")")
            XCTAssertEqual(t.localDay, day("2026-03-09"), "local day in the given zone")
        }
    }

    func testCameraSetupSeparatesLensesAndHidesTheModelInTheKey() {
        let front = PhotoMetadata(make: "Apple", model: "iPhone 15 Pro", lensModel: "iPhone 15 Pro front TrueDepth camera 2.69mm f/1.9",
                                  focalLength35mm: 23).cameraSetup
        let back = PhotoMetadata(make: "Apple", model: "iPhone 15 Pro", lensModel: "iPhone 15 Pro back triple camera 6.765mm f/1.78",
                                 focalLength35mm: 24).cameraSetup
        XCTAssertEqual(front.lens, .front)
        XCTAssertEqual(back.lens, .back)
        XCTAssertNotEqual(front.key, back.key)
        XCTAssertFalse(front.key.contains("iPhone"))
        XCTAssertEqual(front, PhotoMetadata(make: "Apple", model: "iPhone 15 Pro",
                                            lensModel: "iPhone 15 Pro front TrueDepth camera 2.69mm f/1.9",
                                            focalLength35mm: 23).cameraSetup, "stable")
        let unknown = PhotoMetadata(pixelWidth: 3024, pixelHeight: 4032).cameraSetup
        XCTAssertEqual(unknown.lens, .unknown)
        XCTAssertEqual(unknown.key, PhotoMetadata(pixelWidth: 4032, pixelHeight: 3024).cameraSetup.key, "rotation-independent")
    }
}
