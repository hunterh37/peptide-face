import Foundation

/// The stored result for one check-in photo. Holds scores, gate results and capture details;
/// never the image, landmark coordinates or other face geometry, and never location.
public struct FacialMeasurementRecord: Codable, Sendable, Equatable, Identifiable {
    public static let currentSchema = "pe.facial-measurement/1"

    public var schema: String
    /// Random id of this record.
    public var id: String
    /// `CheckInPhoto.id` of the measured photo.
    public var photoId: String
    /// Pseudonymous id of this installation (see `FacialMeasurementStore.participantId()`).
    public var participantId: String
    public var capture: PhotoCaptureTime
    public var camera: CameraSetup
    public var accepted: Bool
    public var issues: [FacialQualityIssue]
    public var quality: FacialQualityValues
    /// Present only for accepted photos.
    public var metrics: FacialMetricValues?
    public var algorithmVersion: String
    public var appVersion: String?
    public var measuredAt: Date

    public init(id: String = UUID().uuidString, photoId: String, participantId: String, capture: PhotoCaptureTime,
                camera: CameraSetup, accepted: Bool, issues: [FacialQualityIssue], quality: FacialQualityValues,
                metrics: FacialMetricValues?, algorithmVersion: String = FacialAnalyzer.algorithmVersion,
                appVersion: String? = nil, measuredAt: Date) {
        self.schema = Self.currentSchema
        self.id = id; self.photoId = photoId; self.participantId = participantId; self.capture = capture
        self.camera = camera; self.accepted = accepted; self.issues = issues; self.quality = quality
        self.metrics = metrics; self.algorithmVersion = algorithmVersion; self.appVersion = appVersion
        self.measuredAt = measuredAt
    }

    /// Builds the record for one analysed photo.
    public static func make(photoId: String, participantId: String, analysis: FacialPhotoAnalysis,
                            metadata: PhotoMetadata?, appRecordDate: Date, timeZone: TimeZone,
                            appVersion: String? = nil, now: Date = Date()) -> FacialMeasurementRecord {
        let meta = metadata ?? PhotoMetadata()
        return FacialMeasurementRecord(
            photoId: photoId, participantId: participantId,
            capture: meta.captureTime(appRecordDate: appRecordDate, timeZone: timeZone), camera: meta.cameraSetup,
            accepted: analysis.accepted, issues: analysis.issues, quality: analysis.quality,
            metrics: analysis.accepted ? analysis.metrics : nil, appVersion: appVersion, measuredAt: now)
    }

    /// A photo that could not be decoded at all.
    public static func unreadable(photoId: String, participantId: String, appRecordDate: Date, timeZone: TimeZone,
                                  appVersion: String? = nil, now: Date = Date()) -> FacialMeasurementRecord {
        let analysis = FacialPhotoAnalysis(issues: [FacialQualityIssue(.unreadable)],
                                           quality: FacialQualityValues(faceCount: 0), metrics: nil)
        return make(photoId: photoId, participantId: participantId, analysis: analysis, metadata: nil,
                    appRecordDate: appRecordDate, timeZone: timeZone, appVersion: appVersion, now: now)
    }

    /// Observations for the comparison engine: one per metric for an accepted photo, none
    /// for a rejected one. The camera setup is the observation source, so different
    /// setups are never mixed (see `DailyAggregator.photos`).
    public func observations() -> [HealthObservation] {
        guard accepted, let m = metrics else { return [] }
        let source = ObservationSource(sourceId: camera.key, name: camera.description)
        let provenance = Provenance(origin: .photoAnalysis, importedAt: measuredAt)
        var values: [(MetricID, Double)] = [
            (.facialWrinkleIndex, m.wrinkleIndex), (.facialWrinkleArea, m.wrinkleAreaFraction),
            (.facialRoughnessIndex, m.roughnessIndex), (.facialBlotchinessIndex, m.blotchinessIndex),
        ]
        if let c = quality.capture {
            values.append((.photoSkinLightness, c.skinLightness))
            values.append((.photoSharpness, c.sharpness))
        }
        return values.map { metric, v in
            HealthObservation(sampleId: "photo:\(photoId):\(metric.rawValue)", metric: metric,
                              value: .quantity(value: v, unit: MetricCatalog.definition(metric).canonicalUnit),
                              start: capture.date, end: capture.date, source: source, provenance: provenance)
        }
    }
}

/// On-device store of facial measurement records:
/// `Application Support/PeptideEvidence/facial-measurements.json`, written atomically with
/// complete file protection and excluded from backups (`ProtectedFile`). Nothing is uploaded;
/// the format is ready for a later, consented export (records carry a pseudonymous
/// participant id, no images and no face geometry).
public final class FacialMeasurementStore: @unchecked Sendable {
    public static let fileName = "facial-measurements.json"
    public static let participantFileName = "participant.json"

    struct FileContents: Codable {
        var schema = "pe.facial-measurements/1"
        /// photoId -> record. One record per photo: re-measuring replaces it.
        var records: [String: FacialMeasurementRecord] = [:]
    }

    struct Participant: Codable {
        var participantId: String
        var createdAt: Date
    }

    public let fileURL: URL
    private let lock = NSLock()

    private init(fileURL: URL) { self.fileURL = fileURL }

    private static let registryLock = NSLock()
    nonisolated(unsafe) private static var registry: [URL: FacialMeasurementStore] = [:]

    /// One shared instance per file, so its lock covers every caller in the process.
    public static func shared(fileURL: URL) -> FacialMeasurementStore {
        registryLock.lock(); defer { registryLock.unlock() }
        let key = fileURL.standardizedFileURL
        if let s = registry[key] { return s }
        let s = FacialMeasurementStore(fileURL: key)
        registry[key] = s
        return s
    }

    public static func appDefault() throws -> FacialMeasurementStore {
        shared(fileURL: try LocalPersonalData.directory().appendingPathComponent(fileName))
    }

    private var directory: URL { fileURL.deletingLastPathComponent() }

    // MARK: Records

    /// All records, oldest capture first.
    public func records() throws -> [FacialMeasurementRecord] {
        lock.lock(); defer { lock.unlock() }
        return try loadUnlocked().records.values.sorted { ($0.capture.date, $0.photoId) < ($1.capture.date, $1.photoId) }
    }

    /// Photo ids that need measuring: not measured yet, or measured with another algorithm version.
    public func photosNeedingMeasurement(_ photoIds: [String]) throws -> [String] {
        lock.lock(); defer { lock.unlock() }
        let current = try loadUnlocked().records
        return photoIds.filter { current[$0]?.algorithmVersion != FacialAnalyzer.algorithmVersion }
    }

    /// Adds or replaces records (keyed by photo id), so measuring twice never duplicates.
    public func upsert(_ new: [FacialMeasurementRecord]) throws {
        lock.lock(); defer { lock.unlock() }
        var contents = try loadUnlocked()
        for r in new { contents.records[r.photoId] = r }
        try saveUnlocked(contents)
    }

    /// Removes records whose photo no longer exists (deleted from the check-in library).
    @discardableResult
    public func reconcile(existingPhotoIds: Set<String>) throws -> Int {
        lock.lock(); defer { lock.unlock() }
        var contents = try loadUnlocked()
        let stale = contents.records.keys.filter { !existingPhotoIds.contains($0) }
        guard !stale.isEmpty else { return 0 }
        for k in stale { contents.records[k] = nil }
        try saveUnlocked(contents)
        return stale.count
    }

    /// Observations from every accepted record.
    public func observations() throws -> [HealthObservation] {
        try records().flatMap { $0.observations() }
    }

    /// Deletes all records and the participant id.
    public func removeAll() throws {
        lock.lock(); defer { lock.unlock() }
        try ProtectedFile.remove(fileURL)
        try ProtectedFile.remove(directory.appendingPathComponent(Self.participantFileName))
    }

    // MARK: Participant id

    /// Random id created on first use and kept on this device. Shared by every record (and,
    /// later, exposure records) so a future consented export can group one person's data
    /// without a name, account or device identifier.
    public func participantId() throws -> String {
        lock.lock(); defer { lock.unlock() }
        let url = directory.appendingPathComponent(Self.participantFileName)
        if let data = try? Data(contentsOf: url),
           let p = try? PEJSON.cacheDecoder().decode(Participant.self, from: data) {
            return p.participantId
        }
        let p = Participant(participantId: UUID().uuidString.lowercased(), createdAt: Date())
        try ProtectedFile.write(try PEJSON.cacheEncoder().encode(p), to: url)
        return p.participantId
    }

    // MARK: File

    private func loadUnlocked() throws -> FileContents {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return FileContents() }
        return try PEJSON.cacheDecoder().decode(FileContents.self, from: Data(contentsOf: fileURL))
    }

    private func saveUnlocked(_ contents: FileContents) throws {
        try ProtectedFile.write(try PEJSON.cacheEncoder().encode(contents), to: fileURL)
    }
}
