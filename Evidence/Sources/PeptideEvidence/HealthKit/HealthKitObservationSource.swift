#if canImport(HealthKit)
import Foundation
import HealthKit

/// Read-only Apple Health access for the three implemented metrics: resting heart rate,
/// sleep analysis and step count. It converts HealthKit samples into `HealthSampleRecord`
/// and nothing else; all import, storage and analysis logic is portable and tested
/// separately (HealthObservationImporter, ObservationStore, DailyAggregator).
///
/// Privacy rules this type follows:
/// - It requests read access only (`toShare: []`) and only for the three types.
/// - It never logs sample values and never sends them anywhere.
/// - HealthKit does not reveal whether read access was denied. Finishing the permission
///   request, or `authorizationStatus(for:)` (which describes write access), is never
///   treated as proof of read access. Empty results are "no accessible data".
///
/// Requirements: the HealthKit capability (entitlement `com.apple.developer.healthkit`)
/// and `NSHealthShareUsageDescription` in Info.plist. Without the entitlement the
/// permission request fails and the app reports that Health could not be connected.
public final class HealthKitObservationSource: HealthSampleProvider {
    public enum RequestState: String, Sendable {
        /// HealthKit is not available on this device (for example some iPads).
        case unavailable
        /// The permission sheet has not been shown for these types yet.
        case shouldRequest
        /// The person has already answered. Which read types they allowed cannot be known.
        case alreadyRequested
        case unknown
    }

    public enum AccessError: LocalizedError, Sendable {
        case unavailable
        case requestFailed(String)

        public var errorDescription: String? {
            switch self {
            case .unavailable: return "Health data is not available on this device."
            case let .requestFailed(message): return message
            }
        }
    }

    public static var isHealthDataAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    static let batchSize = 2_000
    static let maxBatches = 500

    private let store = HKHealthStore()

    public init() {}

    /// nil for metrics measured from photos.
    static func sampleType(for metric: MetricID) -> HKSampleType? {
        switch metric {
        case .restingHeartRate: return HKQuantityType(.restingHeartRate)
        case .stepCount: return HKQuantityType(.stepCount)
        case .sleepAnalysis: return HKCategoryType(.sleepAnalysis)
        default: return nil
        }
    }

    public static var readTypes: Set<HKObjectType> {
        Set(MetricID.healthKitMetrics.compactMap { sampleType(for: $0) as HKObjectType? })
    }

    static func unit(for metric: MetricID) -> HKUnit? {
        switch metric {
        case .restingHeartRate: return HKUnit.count().unitDivided(by: .minute())
        case .stepCount: return HKUnit.count()
        case .sleepAnalysis: return nil
        default: return nil
        }
    }

    // MARK: Authorization

    /// Whether the permission sheet would be shown. Says nothing about what was granted.
    public func requestState() async -> RequestState {
        guard Self.isHealthDataAvailable else { return .unavailable }
        return await withCheckedContinuation { continuation in
            store.getRequestStatusForAuthorization(toShare: [], read: Self.readTypes) { status, _ in
                switch status {
                case .shouldRequest: continuation.resume(returning: .shouldRequest)
                case .unnecessary: continuation.resume(returning: .alreadyRequested)
                case .unknown: continuation.resume(returning: .unknown)
                @unknown default: continuation.resume(returning: .unknown)
                }
            }
        }
    }

    /// Shows the read-only permission sheet when needed. Returning normally does NOT mean
    /// any type was granted; HealthKit hides read denials by design.
    public func requestReadAuthorization() async throws {
        guard Self.isHealthDataAvailable else { throw AccessError.unavailable }
        do {
            try await store.requestAuthorization(toShare: [], read: Self.readTypes)
        } catch {
            throw AccessError.requestFailed(error.localizedDescription)
        }
    }

    // MARK: HealthSampleProvider

    public func changes(for metric: MetricID, since anchor: Data?, start: Date) async throws -> HealthSampleChanges {
        guard Self.isHealthDataAvailable else { throw AccessError.unavailable }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: nil, options: .strictStartDate)
        let initial = anchor.flatMap(Self.unarchive)
        let drained: (added: [HealthSampleRecord], deleted: [String], anchor: HKQueryAnchor?)
        switch metric {
        case .restingHeartRate:
            drained = try await drain(HKSamplePredicate.quantitySample(type: HKQuantityType(.restingHeartRate), predicate: predicate),
                                      from: initial, metric: metric)
        case .stepCount:
            drained = try await drain(HKSamplePredicate.quantitySample(type: HKQuantityType(.stepCount), predicate: predicate),
                                      from: initial, metric: metric)
        case .sleepAnalysis:
            drained = try await drain(HKSamplePredicate.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: predicate),
                                      from: initial, metric: metric)
        default:
            return HealthSampleChanges(added: [], deletedIds: [], newAnchor: nil) // photo metrics are not in Health
        }
        return HealthSampleChanges(added: drained.added, deletedIds: drained.deleted,
                                   newAnchor: drained.anchor.flatMap(Self.archive))
    }

    public func samples(for metric: MetricID, in interval: DateInterval) async throws -> [HealthSampleRecord] {
        guard Self.isHealthDataAvailable else { throw AccessError.unavailable }
        let predicate = HKQuery.predicateForSamples(withStart: interval.start, end: interval.end,
                                                    options: .strictStartDate)
        switch metric {
        case .restingHeartRate:
            return try await read(HKSamplePredicate.quantitySample(type: HKQuantityType(.restingHeartRate), predicate: predicate), metric: metric)
        case .stepCount:
            return try await read(HKSamplePredicate.quantitySample(type: HKQuantityType(.stepCount), predicate: predicate), metric: metric)
        case .sleepAnalysis:
            return try await read(HKSamplePredicate.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: predicate), metric: metric)
        default:
            return [] // photo metrics are not in Health
        }
    }

    /// Limited-history access (people can share only a recent window). The API exists from
    /// iOS 27. Returns nil when it is unavailable (older SDK or system) or the call fails,
    /// meaning "not known"; an empty dictionary means no type is limited.
    public func earliestAuthorizedDates(for metrics: [MetricID]) async -> [MetricID: Date]? {
        #if compiler(>=6.4)
        if #available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *) {
            let types = Set(metrics.compactMap { Self.sampleType(for: $0) as HKObjectType? })
            guard let dates = try? await store.earliestAuthorizedSampleDate(for: types) else { return nil }
            var out: [MetricID: Date] = [:]
            for metric in metrics {
                if let type = Self.sampleType(for: metric), let date = dates[type as HKObjectType] { out[metric] = date }
            }
            return out
        }
        #endif
        return nil
    }

    // MARK: Queries

    /// Reads anchored batches until HealthKit reports no further changes.
    private func drain<Sample: HKSample>(_ predicate: HKSamplePredicate<Sample>, from anchor: HKQueryAnchor?,
                                         metric: MetricID) async throws
        -> (added: [HealthSampleRecord], deleted: [String], anchor: HKQueryAnchor?) {
        var current = anchor
        var added: [HealthSampleRecord] = []
        var deleted: [String] = []
        for _ in 0..<Self.maxBatches {
            let descriptor = HKAnchoredObjectQueryDescriptor(predicates: [predicate], anchor: current,
                                                             limit: Self.batchSize)
            let result = try await descriptor.result(for: store)
            added.append(contentsOf: result.addedSamples.compactMap { Self.record(from: $0, metric: metric) })
            deleted.append(contentsOf: result.deletedObjects.map { $0.uuid.uuidString })
            current = result.newAnchor
            if result.addedSamples.isEmpty && result.deletedObjects.isEmpty { break }
        }
        return (added, deleted, current)
    }

    private func read<Sample: HKSample>(_ predicate: HKSamplePredicate<Sample>,
                                        metric: MetricID) async throws -> [HealthSampleRecord] {
        let descriptor = HKSampleQueryDescriptor(predicates: [predicate],
                                                 sortDescriptors: [SortDescriptor(\.startDate)])
        let samples = try await descriptor.result(for: store)
        return samples.compactMap { Self.record(from: $0, metric: metric) }
    }

    /// HKSample -> HealthSampleRecord. Quantities are converted to the metric's canonical unit;
    /// a sample whose quantity is not compatible with that unit is skipped.
    static func record(from sample: HKSample, metric: MetricID) -> HealthSampleRecord? {
        var value: Double?
        var unitString: String?
        var category: Int?
        if let quantitySample = sample as? HKQuantitySample {
            guard let unit = unit(for: metric), quantitySample.quantity.is(compatibleWith: unit) else { return nil }
            value = quantitySample.quantity.doubleValue(for: unit)
            unitString = MetricCatalog.definition(metric).canonicalUnit
        } else if let categorySample = sample as? HKCategorySample {
            category = categorySample.value
        } else {
            return nil
        }
        let revision = sample.sourceRevision
        return HealthSampleRecord(
            uuid: sample.uuid.uuidString,
            typeIdentifier: sample.sampleType.identifier,
            startDate: sample.startDate,
            endDate: sample.endDate,
            quantityValue: value,
            quantityUnit: unitString,
            categoryValue: category,
            sourceBundleIdentifier: revision.source.bundleIdentifier,
            sourceName: revision.source.name,
            deviceName: sample.device?.name,
            deviceModel: sample.device?.model,
            productType: revision.productType,
            timeZoneIdentifier: sample.metadata?[HKMetadataKeyTimeZone] as? String,
            wasUserEntered: sample.metadata?[HKMetadataKeyWasUserEntered] as? Bool)
    }

    static func archive(_ anchor: HKQueryAnchor) -> Data? {
        try? NSKeyedArchiver.archivedData(withRootObject: anchor, requiringSecureCoding: true)
    }

    static func unarchive(_ data: Data) -> HKQueryAnchor? {
        try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: data)
    }
}
#endif
