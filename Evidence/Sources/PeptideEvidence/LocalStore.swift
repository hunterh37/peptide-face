import Foundation

/// Files are written atomically. On iOS they use complete file protection (unreadable
/// while the device is locked) and are excluded from backups: the cache is a copy that
/// can always be re-imported from Apple Health, and backups should not carry it.
enum ProtectedFile {
    static func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(iOS) || os(watchOS) || os(visionOS)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url, options: [.atomic])
        #endif
        #if canImport(Darwin)
        var u = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? u.setResourceValues(values)
        #endif
    }

    static func remove(_ url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }
}

/// Where this subsystem keeps personal data: Application Support/PeptideEvidence.
public enum LocalPersonalData {
    public static func directory() throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        return base.appendingPathComponent("PeptideEvidence", isDirectory: true)
    }

    /// Deletes this subsystem's copies of personal data (imported observations, exposure
    /// records, facial measurements and the participant id). It never deletes anything from
    /// Apple Health or the check-in photos themselves. An import running at the same time
    /// writes nothing (see `ObservationStore.generation`).
    public static func removeAll(in directory: URL? = nil) throws {
        let dir = try directory ?? self.directory()
        try ObservationStore.shared(fileURL: dir.appendingPathComponent(ObservationStore.fileName)).removeAll()
        try ProtectedFile.remove(dir.appendingPathComponent(ExposureStore.fileName))
        try FacialMeasurementStore.shared(fileURL: dir.appendingPathComponent(FacialMeasurementStore.fileName)).removeAll()
    }
}

// MARK: - HealthObservation cache

public struct ObservationCache: Codable, Sendable, Equatable {
    public var schemaVersion: String = "1.0.0" // dates stored as seconds since 1970
    /// sampleId -> observation. Keyed by identity so repeated imports cannot duplicate.
    public var observations: [String: HealthObservation] = [:]
    /// metric raw value -> opaque query anchor (an archived HKQueryAnchor on iOS).
    public var anchors: [String: Data] = [:]
    public var lastRefresh: [String: Date] = [:]
    /// metric raw value -> earliest date the person allowed the app to read (limited history).
    public var accessBoundaries: [String: Date] = [:]
    /// metric raw value -> start of the window last read in full. If a later import needs an
    /// earlier start (for example an older start date was entered), it re-reads in full,
    /// because an anchored query only reports changes, never older samples.
    public var importedFrom: [String: Date] = [:]

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(String.self, forKey: .schemaVersion) ?? "1.0.0"
        observations = try c.decodeIfPresent([String: HealthObservation].self, forKey: .observations) ?? [:]
        anchors = try c.decodeIfPresent([String: Data].self, forKey: .anchors) ?? [:]
        lastRefresh = try c.decodeIfPresent([String: Date].self, forKey: .lastRefresh) ?? [:]
        accessBoundaries = try c.decodeIfPresent([String: Date].self, forKey: .accessBoundaries) ?? [:]
        importedFrom = try c.decodeIfPresent([String: Date].self, forKey: .importedFrom) ?? [:]
    }

    public func observations(for metrics: Set<MetricID>? = nil, from: Date? = nil, to: Date? = nil) -> [HealthObservation] {
        observations.values.filter { o in
            (metrics?.contains(o.metric) ?? true) && (from.map { o.end >= $0 } ?? true) && (to.map { o.start <= $0 } ?? true)
        }.sorted { ($0.start, $0.sampleId) < ($1.start, $1.sampleId) }
    }
}

public enum ObservationBatchMode: Sendable, Equatable {
    /// Apply added and deleted samples as reported (anchored query results).
    case incremental
    /// Bounded refresh: afterwards, the cached samples of this metric that start inside the
    /// interval [start, end) are exactly `added`. Removes deletions an anchored query may have missed.
    case replace(DateInterval)
}

/// What to do with a metric's stored limited-history boundary.
public enum AccessBoundaryUpdate: Sendable, Equatable {
    /// HealthKit could not say (older iOS or SDK): keep what is stored.
    case unchanged
    /// The person allows reading only from this date.
    case set(Date)
    /// No limited window is reported any more (full access, or no access at all).
    case clear
}

public struct ObservationBatch: Sendable {
    public var metric: MetricID
    public var mode: ObservationBatchMode
    public var added: [HealthObservation]
    public var deletedSampleIds: [String]
    /// New anchor to store; nil keeps the existing one.
    public var newAnchor: Data?
    public var accessBoundary: AccessBoundaryUpdate
    /// Set when this batch is a full read of the history window starting at this date.
    public var importedFrom: Date?

    public init(metric: MetricID, mode: ObservationBatchMode, added: [HealthObservation], deletedSampleIds: [String] = [],
                newAnchor: Data? = nil, accessBoundary: AccessBoundaryUpdate = .unchanged, importedFrom: Date? = nil) {
        self.metric = metric
        self.mode = mode
        self.added = added
        self.deletedSampleIds = deletedSampleIds
        self.newAnchor = newAnchor
        self.accessBoundary = accessBoundary
        self.importedFrom = importedFrom
    }
}

public struct ImportSummary: Codable, Sendable, Equatable {
    public var inserted = 0
    public var updated = 0
    public var unchanged = 0
    public var deleted = 0

    public init(inserted: Int = 0, updated: Int = 0, unchanged: Int = 0, deleted: Int = 0) {
        self.inserted = inserted
        self.updated = updated
        self.unchanged = unchanged
        self.deleted = deleted
    }
}

public enum ObservationStoreError: LocalizedError, Equatable {
    /// The local data was deleted while an import was running; the import wrote nothing.
    case deletedDuringImport

    public var errorDescription: String? {
        "The imported data was deleted while this import was running, so nothing was saved."
    }
}

/// Local, protected cache of imported observations. Applying the same batch twice
/// leaves the cache unchanged (idempotent); samples are identified by `sampleId`.
/// Use `shared(fileURL:)` or `appDefault()` so every caller in the process shares one
/// instance, and therefore one lock and one deletion generation, per file.
public final class ObservationStore: @unchecked Sendable {
    public static let fileName = "observations.json"
    public let fileURL: URL
    private let lock = NSLock()
    private var deletions = 0 // guarded by lock

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// The single instance for `fileURL` in this process.
    public static func shared(fileURL: URL) -> ObservationStore { registry.store(for: fileURL) }

    /// The app's store in Application Support/PeptideEvidence.
    public static func appDefault() throws -> ObservationStore {
        shared(fileURL: try LocalPersonalData.directory().appendingPathComponent(fileName))
    }

    private static let registry = StoreRegistry()

    /// Increments every time the cache is deleted. An import captures it before reading
    /// Health data and passes it to `apply(_:now:ifGeneration:)`, so data deleted during
    /// the import is not written back.
    public var generation: Int {
        lock.lock(); defer { lock.unlock() }
        return deletions
    }

    public func load() throws -> ObservationCache {
        lock.lock(); defer { lock.unlock() }
        return try loadUnlocked()
    }

    private func loadUnlocked() throws -> ObservationCache {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return ObservationCache() }
        return try PEJSON.cacheDecoder().decode(ObservationCache.self, from: Data(contentsOf: fileURL))
    }

    @discardableResult
    public func apply(_ batch: ObservationBatch, now: Date = Date()) throws -> ImportSummary {
        try apply([batch], now: now)[0]
    }

    /// Applies several batches with a single read and a single protected write. With
    /// `ifGeneration`, nothing is written if the cache was deleted since that generation.
    @discardableResult
    public func apply(_ batches: [ObservationBatch], now: Date = Date(), ifGeneration: Int? = nil) throws -> [ImportSummary] {
        lock.lock(); defer { lock.unlock() }
        if let expected = ifGeneration, expected != deletions { throw ObservationStoreError.deletedDuringImport }
        var cache = try loadUnlocked()
        let summaries = batches.map { apply($0, to: &cache, now: now) }
        try ProtectedFile.write(try PEJSON.cacheEncoder().encode(cache), to: fileURL)
        return summaries
    }

    private func apply(_ batch: ObservationBatch, to cache: inout ObservationCache, now: Date) -> ImportSummary {
        var summary = ImportSummary()
        let addedIds = Set(batch.added.map(\.sampleId))

        if case let .replace(interval) = batch.mode {
            // [start, end): matches HKQuery.predicateForSamples(withStart:end:options: .strictStartDate).
            for (id, o) in cache.observations
            where o.metric == batch.metric && o.start >= interval.start && o.start < interval.end
                && !addedIds.contains(id) {
                cache.observations.removeValue(forKey: id)
                summary.deleted += 1
            }
        }
        for id in batch.deletedSampleIds where cache.observations[id]?.metric == batch.metric {
            cache.observations.removeValue(forKey: id)
            summary.deleted += 1
        }
        for o in batch.added where o.metric == batch.metric {
            if let existing = cache.observations[o.sampleId] {
                if sameContent(existing, o) {
                    summary.unchanged += 1
                    continue
                }
                summary.updated += 1
            } else {
                summary.inserted += 1
            }
            cache.observations[o.sampleId] = o
        }
        if let anchor = batch.newAnchor { cache.anchors[batch.metric.rawValue] = anchor }
        switch batch.accessBoundary {
        case .unchanged: break
        case let .set(date): cache.accessBoundaries[batch.metric.rawValue] = date
        case .clear: cache.accessBoundaries.removeValue(forKey: batch.metric.rawValue)
        }
        if let from = batch.importedFrom { cache.importedFrom[batch.metric.rawValue] = from }
        cache.lastRefresh[batch.metric.rawValue] = now
        return summary
    }

    /// Forgets a metric's anchor so the next refresh re-reads its full history window.
    public func resetAnchor(for metric: MetricID) throws {
        lock.lock(); defer { lock.unlock() }
        var cache = try loadUnlocked()
        cache.anchors.removeValue(forKey: metric.rawValue)
        try ProtectedFile.write(try PEJSON.cacheEncoder().encode(cache), to: fileURL)
    }

    /// Deletes the cache file. Apple Health data is not touched.
    public func removeAll() throws {
        lock.lock(); defer { lock.unlock() }
        deletions += 1
        try ProtectedFile.remove(fileURL)
    }

    /// Two copies of a sample are the same if everything except the import time matches.
    private func sameContent(_ a: HealthObservation, _ b: HealthObservation) -> Bool {
        var a2 = a
        a2.provenance.importedAt = b.provenance.importedAt
        return a2 == b
    }
}

/// One ObservationStore per file path, process-wide.
final class StoreRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private var stores: [String: ObservationStore] = [:]

    func store(for url: URL) -> ObservationStore {
        lock.lock(); defer { lock.unlock() }
        let key = url.standardizedFileURL.path
        if let existing = stores[key] { return existing }
        let store = ObservationStore(fileURL: url)
        stores[key] = store
        return store
    }
}

// MARK: - Exposure records (provisional storage)

/// Provisional, protected storage for exposure records. The main app does not yet store
/// which compound a person takes or since when; until that contract is agreed, this file
/// holds it. Replace with the team's storage by mapping into `ExposureRecord`.
public final class ExposureStore: @unchecked Sendable {
    public static let fileName = "exposures.json"
    public let fileURL: URL
    private let lock = NSLock()

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public static func appDefault() throws -> ExposureStore {
        ExposureStore(fileURL: try LocalPersonalData.directory().appendingPathComponent(fileName))
    }

    public func all() throws -> [ExposureRecord] {
        lock.lock(); defer { lock.unlock() }
        return try loadUnlocked()
    }

    public func record(id: String) throws -> ExposureRecord? { try all().first { $0.id == id } }

    public func save(_ record: ExposureRecord) throws {
        lock.lock(); defer { lock.unlock() }
        var records = try loadUnlocked().filter { $0.id != record.id }
        records.append(record)
        try ProtectedFile.write(try PEJSON.cacheEncoder().encode(records.sorted { $0.id < $1.id }), to: fileURL)
    }

    public func remove(id: String) throws {
        lock.lock(); defer { lock.unlock() }
        let records = try loadUnlocked().filter { $0.id != id }
        try ProtectedFile.write(try PEJSON.cacheEncoder().encode(records), to: fileURL)
    }

    public func removeAll() throws {
        lock.lock(); defer { lock.unlock() }
        try ProtectedFile.remove(fileURL)
    }

    private func loadUnlocked() throws -> [ExposureRecord] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        return try PEJSON.cacheDecoder().decode([ExposureRecord].self, from: Data(contentsOf: fileURL))
    }
}
