import XCTest
@testable import PeptideEvidence

/// Photo measurements as observations: storage, daily values, coverage, camera setup,
/// capture drift and the change rule. All records are SYNTHETIC.
final class FacialComparisonTests: XCTestCase {
    let front = CameraSetup(key: "f1", lens: .front, description: "TEST phone, front camera")
    let back = CameraSetup(key: "b1", lens: .back, description: "TEST phone, back camera")

    let wrinkleEndpoint = EndpointDefinition(
        id: "skin_wrinkles", label: "Facial wrinkles", category: "skin", unit: nil, improvementDirection: .decrease,
        measurementMethods: ["3D skin topography"],
        metricRoles: [MetricRole(metricId: "facial_wrinkle_index", role: .proxy, rationale: "photo crease index"),
                      MetricRole(metricId: "facial_wrinkle_area", role: .context, rationale: "context")],
        notMeasurableExplanation: nil)

    func record(_ day: String, hour: Int = 9, photo: String? = nil, wrinkle: Double, lightness: Double = 60,
                sharpness: Double = 0.45, camera: CameraSetup? = nil, accepted: Bool = true) -> FacialMeasurementRecord {
        let d = day.split(separator: "-").map { Int($0)! }
        let t = LocalDate(year: d[0], month: d[1], day: d[2]).at(hour: hour, in: newYork)
        var q = FacialQualityValues(faceCount: 1)
        q.capture = FacialCaptureValues(skinLightness: lightness, skinA: 12, skinB: 15, highlightClipping: 0,
                                        shadowClipping: 0, lightingImbalance: 0.05, sharpness: sharpness,
                                        fineGrain: 3, skinCoverage: 0.9)
        let m = FacialMetricValues(wrinkleIndex: wrinkle, wrinkleAreaFraction: wrinkle / 20, roughnessIndex: 3,
                                   blotchinessIndex: 4, blotchChroma: 3, blotchSpots: 1)
        return FacialMeasurementRecord(
            photoId: photo ?? "\(day)-\(hour)", participantId: "test",
            capture: PhotoCaptureTime(date: t, localDay: LocalDate(t, in: newYork), source: .exifOriginal,
                                      utcOffsetSeconds: -18_000),
            camera: camera ?? front, accepted: accepted, issues: accepted ? [] : [FacialQualityIssue(.blurred)],
            quality: q, metrics: accepted ? m : nil, measuredAt: t)
    }

    /// Baseline 2026-01-01...28, start 2026-01-29, follow-up ends 2026-03-27 (as of).
    func compare(_ records: [FacialMeasurementRecord], policy: AnalysisPolicy? = nil) -> PersonalObservationResult {
        let claim = collagenClaim(endpoint: "skin_wrinkles", direction: .decrease)
        let obs = records.flatMap { $0.observations() }
        let compat = MeasurementCompatibilityEvaluator.evaluate(endpointId: "skin_wrinkles", endpoint: wrinkleEndpoint,
                                                                metricsWithData: Set(obs.map(\.metric)))
        let exposure = ExposureRecord(id: "e", compound: collagenOral, startDate: day("2026-01-29"), endDate: nil,
                                      isOngoing: true, amount: nil)
        let request = ComparisonRequest(claimId: claim.id, exposure: exposure, asOf: day("2026-03-27"),
                                        timeZoneIdentifier: newYork.identifier, observations: obs, policy: policy)
        return ObservationAnalyzer.analyze(claim: claim, endpoint: wrinkleEndpoint, compatibility: compat, request: request)
    }

    func baseline(_ values: [Double], lightness: Double = 60, camera: CameraSetup? = nil) -> [FacialMeasurementRecord] {
        values.enumerated().map { record("2026-01-\(String(format: "%02d", 3 + 6 * $0))", wrinkle: $1, lightness: lightness, camera: camera) }
    }

    func followUp(_ values: [Double], lightness: Double = 60, sharpness: Double = 0.45,
                  camera: CameraSetup? = nil) -> [FacialMeasurementRecord] {
        values.enumerated().map {
            record("2026-03-\(String(format: "%02d", 2 + 6 * $0))", wrinkle: $1, lightness: lightness, sharpness: sharpness,
                   camera: camera)
        }
    }

    // MARK: Comparison rules

    func testClearDecreaseInTheClaimedDirection() {
        let r = compare(baseline([2.0, 2.1, 1.9, 2.0]) + followUp([1.6, 1.55, 1.65, 1.6]))
        XCTAssertEqual(r.status, .observedInClaimedDirection, r.headline)
        XCTAssertEqual(r.metric, .facialWrinkleIndex)
        XCTAssertEqual(r.basis, .proxy)
        XCTAssertEqual(r.change!.relativePercent!, -20, accuracy: 0.5)
        XCTAssertTrue(r.checks.contains { $0.code == "capture_conditions" && $0.outcome == .passed })
        XCTAssertTrue(r.limitations.contains { $0.contains("not the 3D wrinkle") })
    }

    func testSmallChangeIsBelowTheTenPercentFloor() {
        let r = compare(baseline([2.0, 2.0, 2.0, 2.0]) + followUp([1.95, 1.94, 1.95, 1.96]))
        XCTAssertEqual(r.status, .noClearChange, r.headline)
        XCTAssertEqual(r.change!.threshold, 0.2, accuracy: 1e-9, "10% of the baseline median")
    }

    func testFewerThanThreePhotoDaysIsInsufficient() {
        let r = compare(baseline([2.0, 2.1, 1.9]) + followUp([1.5, 1.5]))
        XCTAssertEqual(r.status, .insufficientData)
        XCTAssertTrue(r.headline.contains("at least 3 days with an accepted photo"), r.headline)
    }

    func testSeveralPhotosOnOneDayCountAsOneDay() {
        var recs = baseline([2.0, 2.1, 1.9])
        recs += [record("2026-03-02", hour: 9, wrinkle: 1.5), record("2026-03-02", hour: 10, wrinkle: 1.6),
                 record("2026-03-02", hour: 11, wrinkle: 1.7), record("2026-03-08", wrinkle: 1.5)]
        let r = compare(recs)
        XCTAssertEqual(r.status, .insufficientData, "two follow-up days, however many photos")
        XCTAssertEqual(r.followUp?.coveredDays, 2)
    }

    func testLightingDriftBetweenPeriodsIsNotCompared() {
        let r = compare(baseline([2.0, 2.1, 1.9, 2.0], lightness: 58) + followUp([1.5, 1.5, 1.5, 1.5], lightness: 70))
        XCTAssertEqual(r.status, .notComparable, r.headline)
        XCTAssertTrue(r.checks.contains { $0.code == "capture_conditions" && $0.outcome == .failed })
    }

    func testSharpnessDriftBetweenPeriodsIsNotCompared() {
        let r = compare(baseline([2.0, 2.1, 1.9, 2.0]) + followUp([1.5, 1.5, 1.5, 1.5], sharpness: 0.3))
        XCTAssertEqual(r.status, .notComparable, r.headline)
    }

    func testOtherCameraSetupsAreLeftOutNotMixed() {
        // Main setup (front) has 4 + 4 days; two back-camera photos with very different values are excluded.
        let recs = baseline([2.0, 2.1, 1.9, 2.0]) + followUp([2.0, 2.05, 1.95, 2.0])
            + [record("2026-03-04", wrinkle: 0.5, camera: back), record("2026-03-10", wrinkle: 0.5, camera: back)]
        let r = compare(recs)
        XCTAssertEqual(r.status, .noClearChange, r.headline)
        XCTAssertEqual(r.excludedSamples["other_camera_setup"], 2)
        XCTAssertTrue(r.checks.contains { $0.code == "camera_setup" && $0.outcome == .warning })
    }

    func testAllFollowUpPhotosFromAnotherCameraLeaveTheFollowUpEmpty() {
        let r = compare(baseline([2.0, 2.1, 1.9, 2.0, 2.0]) + followUp([1.2, 1.2, 1.2, 1.2], camera: back))
        XCTAssertEqual(r.status, .insufficientData, r.headline)
        XCTAssertEqual(r.followUp?.coveredDays, 0)
    }

    func testRejectedPhotosAddNoObservations() {
        XCTAssertTrue(record("2026-01-03", wrinkle: 2, accepted: false).observations().isEmpty)
        let obs = record("2026-01-03", wrinkle: 2).observations()
        XCTAssertEqual(Set(obs.map(\.metric)), Set(MetricID.facialMetrics + MetricID.photoConditionMetrics))
        XCTAssertTrue(obs.allSatisfy { $0.provenance.origin == .photoAnalysis && $0.source.sourceId == "f1" })
        XCTAssertEqual(Set(obs.map(\.sampleId)).count, obs.count)
    }

    func testHealthImportsNeverAskForPhotoMetrics() {
        XCTAssertEqual(MetricID.healthKitMetrics, [.restingHeartRate, .sleepAnalysis, .stepCount])
        XCTAssertTrue(MetricID.facialMetrics.allSatisfy { $0.isFromPhotos && MetricCatalog.definition($0).healthKitTypeIdentifier == nil })
        let importer = HealthObservationImporter(provider: FakeProvider(), store: ObservationStore.shared(
            fileURL: temporaryDirectory().appendingPathComponent("o.json")))
        XCTAssertEqual(importer.metrics, MetricID.healthKitMetrics)
    }

    func testElasticityCannotBeMeasuredFromPhotos() throws {
        let b = try bundled()
        guard let elasticity = b.endpoints.first(where: { $0.id == "skin_elasticity" }) else { return XCTFail("no endpoint") }
        let c = MeasurementCompatibilityEvaluator.evaluate(endpointId: elasticity.id, endpoint: elasticity,
                                                           metricsWithData: Set(MetricID.facialMetrics))
        XCTAssertEqual(c.status, .notMeasurable)
        XCTAssertTrue(c.metrics.filter { $0.metric.isFromPhotos }.allSatisfy { $0.role == .unrelated })
    }

    // MARK: Store

    func testStoreIsIdempotentReconcilesDeletionsAndIsWipedByDeleteAll() throws {
        let dir = temporaryDirectory()
        let store = FacialMeasurementStore.shared(fileURL: dir.appendingPathComponent(FacialMeasurementStore.fileName))
        let pid = try store.participantId()
        XCTAssertEqual(try store.participantId(), pid, "stable")
        let a = record("2026-01-03", photo: "A", wrinkle: 2), b = record("2026-01-09", photo: "B", wrinkle: 2.1)
        try store.upsert([a, b])
        try store.upsert([record("2026-01-03", photo: "A", wrinkle: 2.2)]) // re-measured
        XCTAssertEqual(try store.records().count, 2)
        XCTAssertEqual(try store.records().first { $0.photoId == "A" }?.metrics?.wrinkleIndex, 2.2)
        XCTAssertEqual(try store.photosNeedingMeasurement(["A", "B", "C"]), ["C"])
        var old = b
        old.algorithmVersion = "0.9"
        try store.upsert([old])
        XCTAssertEqual(try store.photosNeedingMeasurement(["A", "B"]), ["B"], "older algorithm versions are re-measured")
        XCTAssertEqual(try store.reconcile(existingPhotoIds: ["A"]), 1)
        XCTAssertEqual(try store.records().map(\.photoId), ["A"])
        XCTAssertEqual(try store.observations().count, 6)

        // Nothing identifying in the file: no image, no landmarks.
        let text = try String(contentsOf: store.fileURL, encoding: .utf8)
        XCTAssertFalse(text.contains("landmark") || text.contains("imageData") || text.contains("faceContour"))

        try LocalPersonalData.removeAll(in: dir)
        XCTAssertEqual(try store.records().count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent(FacialMeasurementStore.participantFileName).path))
        XCTAssertNotEqual(try store.participantId(), pid, "a new id after deletion")
    }

    func testRecordFromAnalysisCarriesCaptureTimeAndCamera() {
        let analysis = FacialPhotoAnalysis(issues: [], quality: FacialQualityValues(faceCount: 1),
                                           metrics: FacialMetricValues(wrinkleIndex: 1, wrinkleAreaFraction: 0.1,
                                                                       roughnessIndex: 2, blotchinessIndex: 3,
                                                                       blotchChroma: 2, blotchSpots: 1))
        let meta = PhotoMetadata(dateTimeOriginal: "2026:02:01 08:00:00", offsetTimeOriginal: "-05:00", make: "Apple",
                                 model: "TEST", lensModel: "TEST front camera 2.7mm", focalLength35mm: 23)
        let r = FacialMeasurementRecord.make(photoId: "P", participantId: "x", analysis: analysis, metadata: meta,
                                             appRecordDate: date("2026-02-05T12:00:00Z"), timeZone: newYork)
        XCTAssertTrue(r.accepted)
        XCTAssertEqual(r.capture.source, .exifOriginal)
        XCTAssertEqual(r.capture.date, date("2026-02-01T13:00:00Z"))
        XCTAssertEqual(r.camera.lens, .front)
        let unreadable = FacialMeasurementRecord.unreadable(photoId: "Q", participantId: "x",
                                                            appRecordDate: date("2026-02-05T12:00:00Z"), timeZone: newYork)
        XCTAssertFalse(unreadable.accepted)
        XCTAssertEqual(unreadable.issues.map(\.code), [.unreadable])
        XCTAssertEqual(unreadable.capture.source, .appRecordDate)
    }
}

private final class FakeProvider: HealthSampleProvider {
    func changes(for metric: MetricID, since anchor: Data?, start: Date) async throws -> HealthSampleChanges {
        HealthSampleChanges(added: [], deletedIds: [], newAnchor: nil)
    }
    func samples(for metric: MetricID, in interval: DateInterval) async throws -> [HealthSampleRecord] { [] }
    func earliestAuthorizedDates(for metrics: [MetricID]) async -> [MetricID: Date]? { nil }
}
