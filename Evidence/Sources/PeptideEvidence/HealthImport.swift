import Foundation

/// A HealthKit sample reduced to plain values. The iOS adapter fills this from
/// HKSample; tests and fixtures build it directly. Keeping HealthKit types out of
/// everything past this point lets the import logic run and be tested anywhere.
public struct HealthSampleRecord: Codable, Sendable, Hashable {
    /// HKObject.uuid
    public var uuid: String
    /// HKSampleType.identifier, e.g. "HKQuantityTypeIdentifierRestingHeartRate".
    public var typeIdentifier: String
    public var startDate: Date
    public var endDate: Date
    /// Quantity converted by the adapter to `quantityUnit` (the metric's canonical unit).
    public var quantityValue: Double?
    public var quantityUnit: String?
    /// Raw HKCategoryValueSleepAnalysis value.
    public var categoryValue: Int?
    public var sourceBundleIdentifier: String
    public var sourceName: String
    public var deviceName: String?
    public var deviceModel: String?
    public var productType: String?
    /// HKMetadataKeyTimeZone
    public var timeZoneIdentifier: String?
    /// HKMetadataKeyWasUserEntered
    public var wasUserEntered: Bool?

    public init(uuid: String, typeIdentifier: String, startDate: Date, endDate: Date, quantityValue: Double? = nil,
                quantityUnit: String? = nil, categoryValue: Int? = nil, sourceBundleIdentifier: String,
                sourceName: String, deviceName: String? = nil, deviceModel: String? = nil,
                productType: String? = nil, timeZoneIdentifier: String? = nil, wasUserEntered: Bool? = nil) {
        self.uuid = uuid
        self.typeIdentifier = typeIdentifier
        self.startDate = startDate
        self.endDate = endDate
        self.quantityValue = quantityValue
        self.quantityUnit = quantityUnit
        self.categoryValue = categoryValue
        self.sourceBundleIdentifier = sourceBundleIdentifier
        self.sourceName = sourceName
        self.deviceName = deviceName
        self.deviceModel = deviceModel
        self.productType = productType
        self.timeZoneIdentifier = timeZoneIdentifier
        self.wasUserEntered = wasUserEntered
    }
}

/// HealthSampleRecord -> HealthObservation. Pure and deterministic.
public enum HealthSampleMapper {
    /// HKCategoryValueSleepAnalysis raw values: inBed 0, asleepUnspecified 1 (formerly
    /// `asleep`), awake 2, asleepCore 3, asleepDeep 4, asleepREM 5.
    public static func sleepCategory(rawValue: Int) -> SleepCategory? {
        switch rawValue {
        case 0: return .inBed
        case 1: return .asleepUnspecified
        case 2: return .awake
        case 3: return .asleepCore
        case 4: return .asleepDeep
        case 5: return .asleepREM
        default: return nil
        }
    }

    public enum Issue: String, Codable, Sendable, Error {
        case unexpectedType = "unexpected_type"
        case missingValue = "missing_value"
    }

    /// Maps one record. Unknown sleep categories are kept (as "unknown_<raw>") so the
    /// analysis can report them as excluded rather than silently dropping them.
    public static func observation(from r: HealthSampleRecord, expected metric: MetricID,
                                   importedAt: Date) -> Result<HealthObservation, Issue> {
        guard MetricCatalog.metric(forHealthKitType: r.typeIdentifier) == metric else { return .failure(.unexpectedType) }
        let value: ObservationValue
        switch metric {
        case .restingHeartRate, .stepCount:
            guard let v = r.quantityValue, let unit = r.quantityUnit else { return .failure(.missingValue) }
            value = .quantity(value: v, unit: unit)
        case .sleepAnalysis:
            guard let raw = r.categoryValue else { return .failure(.missingValue) }
            value = .category(sleepCategory(rawValue: raw)?.rawValue ?? "unknown_\(raw)")
        default:
            return .failure(.unexpectedType) // photo metrics never come from Health
        }
        return .success(HealthObservation(
            sampleId: r.uuid, metric: metric, value: value, start: r.startDate, end: r.endDate,
            source: ObservationSource(sourceId: r.sourceBundleIdentifier, name: r.sourceName, deviceName: r.deviceName,
                                      deviceModel: r.deviceModel, productType: r.productType),
            provenance: Provenance(origin: .healthKit, importedAt: importedAt, recordedTimeZone: r.timeZoneIdentifier,
                                   wasUserEntered: r.wasUserEntered)))
    }
}

/// Changes reported by an anchored query.
public struct HealthSampleChanges: Sendable {
    public var added: [HealthSampleRecord]
    public var deletedIds: [String]
    public var newAnchor: Data?

    public init(added: [HealthSampleRecord], deletedIds: [String], newAnchor: Data?) {
        self.added = added
        self.deletedIds = deletedIds
        self.newAnchor = newAnchor
    }
}

/// Read-only access to health samples. HealthKitObservationSource implements it on iOS;
/// tests use an in-memory fake.
public protocol HealthSampleProvider: AnyObject {
    /// Samples added and deleted since `anchor`, limited to samples starting at or after
    /// `start`. A nil anchor returns everything that matches.
    func changes(for metric: MetricID, since anchor: Data?, start: Date) async throws -> HealthSampleChanges
    /// Every sample that starts inside `interval`, for bounded reconciliation.
    func samples(for metric: MetricID, in interval: DateInterval) async throws -> [HealthSampleRecord]
    /// Limited-history status. nil: unknown (API unavailable before iOS 27, or the call
    /// failed); keep whatever is stored. Non-nil: metrics with a date are limited to reading
    /// from that date; metrics without one are not limited (full access and denied access
    /// look the same by design).
    func earliestAuthorizedDates(for metrics: [MetricID]) async -> [MetricID: Date]?
}

public struct MetricImportOutcome: Codable, Sendable {
    public enum Status: String, Codable, Sendable { case updated, failed }
    public var metric: MetricID
    public var status: Status
    public var summary: ImportSummary?
    /// Samples of this metric now in the local cache.
    public var cachedCount: Int
    public var availability: DataAvailability
    public var accessBoundary: Date?
    public var mappingIssues: Int
    public var error: String?
}

public struct HealthImportReport: Codable, Sendable {
    public var startedAt: Date
    public var outcomes: [MetricImportOutcome]

    /// Short text for the UI. Says "no accessible data", never "permission denied",
    /// because HealthKit does not reveal read denials.
    public var userSummary: String {
        outcomes.map { o in
            let label = MetricCatalog.definition(o.metric).label
            switch (o.status, o.availability) {
            case (.failed, _):
                return "\(label): import failed (\(o.error ?? "unknown error")); earlier data kept."
            case (.updated, .noAccessibleData):
                return "\(label): no accessible data (none recorded, or read access not granted)."
            case (.updated, .hasData):
                var s = "\(label): \(o.cachedCount) samples stored on this device"
                if let b = o.accessBoundary {
                    s += "; readable from \(PEJSON.formatDate(b).prefix(10)) only (limited history)"
                }
                return s + "."
            }
        }.joined(separator: "\n")
    }
}

/// Foreground import from a HealthSampleProvider into the local ObservationStore.
///
/// - `historyDays` bounds how far back samples are imported (default 120 days; the app
///   widens it to cover a baseline before the earliest recorded start date, see
///   `historyDays(coveringStart:asOf:)`). Older samples are never read.
///
/// - `refresh()` uses each metric's anchor for incremental adds and deletes. With no anchor
///   (first import or lost anchor) it re-reads the history window and replaces it.
/// - `reconcile(window:)` re-reads a bounded window and replaces it, removing deletions or
///   replacements an anchored query can miss (HealthKit discards deleted-object records
///   after a while). The app runs it for the analysis windows before comparing.
/// - Errors are per metric: one failing type never blocks the others, and a failure keeps
///   the previously cached data.
public final class HealthObservationImporter {
    public let provider: HealthSampleProvider
    public let store: ObservationStore
    public let historyDays: Int
    public let metrics: [MetricID]
    private let clock: () -> Date

    public init(provider: HealthSampleProvider, store: ObservationStore, historyDays: Int = 120,
                metrics: [MetricID] = MetricID.healthKitMetrics, clock: @escaping () -> Date = Date.init) {
        self.provider = provider
        self.store = store
        self.historyDays = historyDays
        self.metrics = metrics
        self.clock = clock
    }

    /// History window that covers a baseline before the earliest recorded start date.
    /// Never shorter than the default; capped at two years.
    public static func historyDays(coveringStart earliestStart: LocalDate?, asOf: LocalDate,
                                   policy: AnalysisPolicy = .default, minimum: Int = 120) -> Int {
        guard let earliestStart else { return minimum }
        let needed = earliestStart.adding(days: -(policy.baselineDays + 2)).days(until: asOf)
        return min(max(minimum, needed), 730)
    }

    /// - Parameter fullRead: re-read the whole history window instead of applying anchored
    ///   changes. Use it for user-initiated refreshes: HealthKit never reports that read
    ///   access was withdrawn (the data just stops being visible), so only a full read makes
    ///   the cache mirror what is currently readable. It also drops samples older than the window.
    public func refresh(fullRead forceFullRead: Bool = false) async -> HealthImportReport {
        let now = clock()
        let historyStart = now.addingTimeInterval(-Double(historyDays) * 86_400)
        let generation = store.generation
        let boundaries = await provider.earliestAuthorizedDates(for: metrics)
        let state: ObservationCache
        do {
            state = try store.load()
        } catch {
            return HealthImportReport(startedAt: now, outcomes: metrics.map { failure($0, error, cache: nil) })
        }
        var batches: [ObservationBatch] = []
        var issues: [MetricID: Int] = [:]
        var failures: [MetricID: Error] = [:]
        for metric in metrics {
            // The query is not clamped to a limited-history boundary: HealthKit enforces it
            // against each sample's end date, and clamping on start dates would drop samples
            // that straddle it.
            let start = historyStart
            let boundaryUpdate: AccessBoundaryUpdate = boundaries.map { dates in
                dates[metric].map { .set($0) } ?? .clear
            } ?? .unchanged
            // Full read when there is no anchor (first import, lost anchor) or when the window
            // now starts earlier than anything read before; otherwise anchored changes only.
            let coveredFrom = state.importedFrom[metric.rawValue]
            let fullRead = forceFullRead || state.anchors[metric.rawValue] == nil || coveredFrom == nil
                || coveredFrom! > start
            let anchor = fullRead ? nil : state.anchors[metric.rawValue]
            do {
                let changes = try await provider.changes(for: metric, since: anchor, start: start)
                let (mapped, mappingIssues) = map(changes.added, metric: metric, now: now)
                issues[metric] = mappingIssues
                // A full read replaces everything cached for the metric up to now, so samples that are
                // no longer readable (deleted, or access withdrawn) and samples older than the window go.
                let mode: ObservationBatchMode = fullRead ? .replace(DateInterval(start: .distantPast, end: now)) : .incremental
                batches.append(ObservationBatch(metric: metric, mode: mode, added: mapped,
                                                deletedSampleIds: changes.deletedIds,
                                                newAnchor: changes.newAnchor, accessBoundary: boundaryUpdate,
                                                importedFrom: fullRead ? start : nil))
            } catch {
                failures[metric] = error
            }
        }
        return finish(batches: batches, failures: failures, issues: issues, generation: generation, now: now)
    }

    public func reconcile(window: DateInterval) async -> HealthImportReport {
        let now = clock()
        let generation = store.generation
        var batches: [ObservationBatch] = []
        var issues: [MetricID: Int] = [:]
        var failures: [MetricID: Error] = [:]
        for metric in metrics {
            do {
                let records = try await provider.samples(for: metric, in: window)
                let (mapped, mappingIssues) = map(records, metric: metric, now: now)
                issues[metric] = mappingIssues
                batches.append(ObservationBatch(metric: metric, mode: .replace(window), added: mapped))
            } catch {
                failures[metric] = error
            }
        }
        return finish(batches: batches, failures: failures, issues: issues, generation: generation, now: now)
    }

    /// One protected write for all successful batches; failed metrics keep their earlier data.
    private func finish(batches: [ObservationBatch], failures: [MetricID: Error], issues: [MetricID: Int],
                        generation: Int, now: Date) -> HealthImportReport {
        var summaries: [MetricID: ImportSummary] = [:]
        var writeError: Error?
        if !batches.isEmpty {
            do {
                for (batch, summary) in zip(batches, try store.apply(batches, now: now, ifGeneration: generation)) {
                    summaries[batch.metric] = summary
                }
            } catch {
                writeError = error
            }
        }
        let cache = try? store.load()
        let outcomes = metrics.map { metric -> MetricImportOutcome in
            if let error = failures[metric] ?? writeError { return failure(metric, error, cache: cache) }
            let count = cache?.observations.values.filter { $0.metric == metric }.count ?? 0
            return MetricImportOutcome(metric: metric, status: .updated, summary: summaries[metric], cachedCount: count,
                                       availability: count > 0 ? .hasData : .noAccessibleData,
                                       accessBoundary: cache?.accessBoundaries[metric.rawValue],
                                       mappingIssues: issues[metric] ?? 0, error: nil)
        }
        return HealthImportReport(startedAt: now, outcomes: outcomes)
    }

    private func map(_ records: [HealthSampleRecord], metric: MetricID, now: Date) -> ([HealthObservation], Int) {
        var out: [HealthObservation] = []
        var issues = 0
        for r in records {
            switch HealthSampleMapper.observation(from: r, expected: metric, importedAt: now) {
            case let .success(o): out.append(o)
            case .failure: issues += 1
            }
        }
        return (out, issues)
    }

    private func failure(_ metric: MetricID, _ error: Error, cache: ObservationCache?) -> MetricImportOutcome {
        let count = cache?.observations.values.filter { $0.metric == metric }.count ?? 0
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        return MetricImportOutcome(metric: metric, status: .failed, summary: nil, cachedCount: count,
                                   availability: count > 0 ? .hasData : .noAccessibleData, accessBoundary: nil,
                                   mappingIssues: 0, error: message)
    }
}
