import Foundation

// MARK: - Calendar dates

/// A calendar day with no time zone attached ("2026-11-29"). Exposure dates are
/// reported by people at day precision, and analysis windows are whole days in
/// the analysis time zone, so both use this type instead of `Date`.
public struct LocalDate: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public let year: Int
    public let month: Int
    public let day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// Parses "YYYY-MM-DD". Returns nil for malformed or impossible dates.
    public init?(_ string: String) {
        let parts = string.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m), (1...31).contains(d) else { return nil }
        let candidate = LocalDate(year: y, month: m, day: d)
        guard LocalDate(ordinal: candidate.ordinal) == candidate else { return nil }
        self = candidate
    }

    /// The calendar day containing `date` in `timeZone`.
    public init(_ date: Date, in timeZone: TimeZone) {
        let c = LocalDate.calendar(timeZone).dateComponents([.year, .month, .day], from: date)
        self.init(year: c.year!, month: c.month!, day: c.day!)
    }

    /// Days since 1970-01-01 (proleptic Gregorian), exact integer arithmetic.
    public var ordinal: Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = (month + 9) % 12
        let doy = (153 * mp + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146097 + doe - 719468
    }

    public init(ordinal: Int) {
        let z = ordinal + 719468
        let era = (z >= 0 ? z : z - 146096) / 146097
        let doe = z - era * 146097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        self.init(year: yoe + era * 400 + (m <= 2 ? 1 : 0), month: m, day: d)
    }

    public func adding(days: Int) -> LocalDate { LocalDate(ordinal: ordinal + days) }
    public func days(until other: LocalDate) -> Int { other.ordinal - ordinal }

    /// The instant this day starts in `timeZone` (handles DST transitions).
    public func startOfDay(in timeZone: TimeZone) -> Date {
        let cal = LocalDate.calendar(timeZone)
        let noon = cal.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
        return cal.startOfDay(for: noon)
    }

    /// `hour` o'clock on this day in `timeZone`.
    public func at(hour: Int, in timeZone: TimeZone) -> Date {
        let cal = LocalDate.calendar(timeZone)
        return cal.date(byAdding: .hour, value: hour, to: startOfDay(in: timeZone))!
    }

    public var description: String { String(format: "%04d-%02d-%02d", year, month, day) }

    public static func < (a: LocalDate, b: LocalDate) -> Bool { a.ordinal < b.ordinal }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        let s = try c.decode(String.self)
        guard let d = LocalDate(s) else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Expected YYYY-MM-DD, got \(s)")
        }
        self = d
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(description)
    }

    /// Gregorian calendars per time zone, cached: aggregation converts every sample's date.
    static func calendar(_ tz: TimeZone) -> Calendar { calendarCache.calendar(for: tz) }

    private static let calendarCache = CalendarCache()
}

/// Lock-guarded cache of calendars keyed by time zone identifier.
final class CalendarCache: @unchecked Sendable {
    private let lock = NSLock()
    private var calendars: [String: Calendar] = [:]

    func calendar(for tz: TimeZone) -> Calendar {
        lock.lock()
        defer { lock.unlock() }
        if let cached = calendars[tz.identifier] { return cached }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        calendars[tz.identifier] = cal
        return cal
    }
}

/// An inclusive range of calendar days.
public struct DateWindow: Hashable, Codable, Sendable, CustomStringConvertible {
    public var start: LocalDate
    public var end: LocalDate

    public init(start: LocalDate, end: LocalDate) {
        self.start = start
        self.end = end
    }

    public var isValid: Bool { start <= end }
    public var dayCount: Int { isValid ? start.days(until: end) + 1 : 0 }
    public var days: [LocalDate] { isValid ? (0..<dayCount).map { start.adding(days: $0) } : [] }
    public func contains(_ day: LocalDate) -> Bool { start <= day && day <= end }
    public var description: String { "\(start) to \(end)" }
}

// MARK: - Compounds and claims

/// Controlled vocabulary for administration route. Unknown strings decode to `.other`.
public enum Route: String, Codable, Sendable, CaseIterable {
    case oral
    case topical
    case subcutaneousInjection = "subcutaneous_injection"
    case intradermalInjection = "intradermal_injection"
    case intramuscularInjection = "intramuscular_injection"
    case intravenous
    case mixed
    case unspecified
    case notApplicable = "not_applicable"
    case other

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Route(rawValue: raw) ?? .other
    }

    public var isKnown: Bool { ![.unspecified, .other, .notApplicable].contains(self) }

    public var label: String {
        switch self {
        case .oral: return "by mouth"
        case .topical: return "on the skin"
        case .subcutaneousInjection: return "injection under the skin"
        case .intradermalInjection: return "injection into the skin"
        case .intramuscularInjection: return "injection into muscle"
        case .intravenous: return "intravenous"
        case .mixed: return "several routes"
        case .unspecified: return "route not specified"
        case .notApplicable: return "not applicable"
        case .other: return "other route"
        }
    }
}

/// What was (or is claimed to be) taken. Compound identity, formulation and
/// route are kept separate: oral collagen evidence must not transfer to an
/// injectable product, and different compounds are never equated.
public struct CompoundIdentity: Hashable, Codable, Sendable {
    /// Stable substance id, e.g. "collagen_hydrolysate".
    public var substanceId: String
    /// Formulation id, e.g. "hydrolyzed_collagen_peptides". "unspecified" when unknown.
    public var formulation: String
    public var route: Route
    /// Brand or product name when known. Informational only.
    public var productName: String?

    public init(substanceId: String, formulation: String, route: Route, productName: String? = nil) {
        self.substanceId = substanceId
        self.formulation = formulation
        self.route = route
        self.productName = productName
    }

    public var formulationIsKnown: Bool { !["", "unspecified", "unknown"].contains(formulation) }
}

public enum Direction: String, Codable, Sendable {
    case increase
    case decrease
}

public struct EndpointRef: Hashable, Codable, Sendable {
    public var endpointId: String
    public var claimedDirection: Direction

    public init(endpointId: String, claimedDirection: Direction) {
        self.endpointId = endpointId
        self.claimedDirection = claimedDirection
    }
}

public enum Sex: String, Codable, Sendable {
    case female, male, mixed, any
    case notReported = "not_reported"

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Sex(rawValue: raw) ?? .notReported
    }
}

public struct PopulationSpec: Hashable, Codable, Sendable {
    public var description: String
    public var sex: Sex
    public var ageMin: Int?
    public var ageMax: Int?

    public init(description: String, sex: Sex, ageMin: Int? = nil, ageMax: Int? = nil) {
        self.description = description
        self.sex = sex
        self.ageMin = ageMin
        self.ageMax = ageMax
    }
}

public struct TimeHorizon: Hashable, Codable, Sendable {
    public var minDays: Int?
    public var maxDays: Int?
    public var description: String

    public init(minDays: Int?, maxDays: Int?, description: String) {
        self.minDays = minDays
        self.maxDays = maxDays
        self.description = description
    }
}

/// A specific, checkable claim. Input contract "Claim".
public struct ClaimSpec: Hashable, Codable, Sendable, Identifiable {
    public var id: String
    public var text: String
    public var compound: CompoundIdentity
    /// nil when the claim names no measurable outcome.
    public var endpoint: EndpointRef?
    public var population: PopulationSpec?
    public var timeHorizon: TimeHorizon?
    /// false when the claim is too vague to check (see `vaguenessReasons`).
    public var assessable: Bool
    public var vaguenessReasons: [String]
    /// Synthetic claims exist only to exercise the comparison; no literature is assessed for them.
    public var isSynthetic: Bool

    public init(id: String, text: String, compound: CompoundIdentity, endpoint: EndpointRef?,
                population: PopulationSpec?, timeHorizon: TimeHorizon?, assessable: Bool,
                vaguenessReasons: [String] = [], isSynthetic: Bool) {
        self.id = id
        self.text = text
        self.compound = compound
        self.endpoint = endpoint
        self.population = population
        self.timeHorizon = timeHorizon
        self.assessable = assessable
        self.vaguenessReasons = vaguenessReasons
        self.isSynthetic = isSynthetic
    }
}

// MARK: - Exposure

/// A reported amount, kept exactly as the person reported it.
public struct ReportedAmount: Hashable, Codable, Sendable {
    public var value: Double
    public var unit: String
    public var frequency: String?

    public init(value: Double, unit: String, frequency: String? = nil) {
        self.value = value
        self.unit = unit
        self.frequency = frequency
    }
}

/// What the person reports taking and when. Input contract "Exposure".
/// Unknown values stay nil; nothing is guessed.
public struct ExposureRecord: Hashable, Codable, Sendable, Identifiable {
    public var id: String
    public var compound: CompoundIdentity
    /// First day taken, as reported. nil when unknown.
    public var startDate: LocalDate?
    /// Last day taken, as reported. nil when ongoing or unknown (see `isOngoing`).
    public var endDate: LocalDate?
    /// true = still taking, false = stopped, nil = unknown.
    public var isOngoing: Bool?
    public var amount: ReportedAmount?
    /// Where the record came from, e.g. "user_reported".
    public var source: String

    public init(id: String, compound: CompoundIdentity, startDate: LocalDate?, endDate: LocalDate? = nil,
                isOngoing: Bool? = nil, amount: ReportedAmount? = nil, source: String = "user_reported") {
        self.id = id
        self.compound = compound
        self.startDate = startDate
        self.endDate = endDate
        self.isOngoing = isOngoing
        self.amount = amount
        self.source = source
    }
}

// MARK: - Observations

/// HealthObservation types this subsystem can analyse.
public enum MetricID: String, Codable, Sendable, CaseIterable {
    /// HealthKit `restingHeartRate`, count/min.
    case restingHeartRate = "resting_heart_rate"
    /// HealthKit `sleepAnalysis` category intervals; analysed as minutes asleep per night.
    case sleepAnalysis = "sleep_analysis"
    /// HealthKit `stepCount`, count; analysed as steps per day.
    case stepCount = "step_count"
    /// Measured from the person's check-in photos on the device (see Facial/). Indices, not
    /// clinical units; comparable only between photos from the same camera setup.
    /// critic.py crease energy (`FacialMetricValues.wrinkleIndex`).
    case facialWrinkleIndex = "facial_wrinkle_index"
    /// Share of wrinkle-zone area with visible creases (`wrinkleAreaFraction`).
    case facialWrinkleArea = "facial_wrinkle_area"
    case facialRoughnessIndex = "facial_roughness_index"
    case facialBlotchinessIndex = "facial_blotchiness_index"
    /// Capture conditions of the same photos, used to check that two periods are comparable.
    case photoSkinLightness = "photo_skin_lightness"
    case photoSharpness = "photo_sharpness"

    /// Types read from Apple Health. Everything else comes from photos.
    public static let healthKitMetrics: [MetricID] = [.restingHeartRate, .sleepAnalysis, .stepCount]
    public static let facialMetrics: [MetricID] = [.facialWrinkleIndex, .facialWrinkleArea, .facialRoughnessIndex,
                                                   .facialBlotchinessIndex]
    public static let photoConditionMetrics: [MetricID] = [.photoSkinLightness, .photoSharpness]
    public var isFromPhotos: Bool { !MetricID.healthKitMetrics.contains(self) }
}

/// `HKCategoryValueSleepAnalysis`, by meaning rather than raw integer.
public enum SleepCategory: String, Codable, Sendable, CaseIterable {
    case inBed = "in_bed"
    case asleepUnspecified = "asleep_unspecified"
    case awake
    case asleepCore = "asleep_core"
    case asleepDeep = "asleep_deep"
    case asleepREM = "asleep_rem"

    /// Matches HealthKit's `allAsleepValues`. In-bed and awake time are never counted as sleep.
    public var isAsleep: Bool {
        switch self {
        case .asleepUnspecified, .asleepCore, .asleepDeep, .asleepREM: return true
        case .inBed, .awake: return false
        }
    }
}

public enum ObservationValue: Hashable, Sendable {
    case quantity(value: Double, unit: String)
    case category(String)
}

extension ObservationValue: Codable {
    private enum CodingKeys: String, CodingKey { case kind, value, unit, category }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "quantity":
            self = .quantity(value: try c.decode(Double.self, forKey: .value),
                             unit: try c.decode(String.self, forKey: .unit))
        case "category":
            self = .category(try c.decode(String.self, forKey: .category))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .kind, in: c,
                                                   debugDescription: "Unknown observation value kind \(other)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .quantity(value, unit):
            try c.encode("quantity", forKey: .kind)
            try c.encode(value, forKey: .value)
            try c.encode(unit, forKey: .unit)
        case let .category(category):
            try c.encode("category", forKey: .kind)
            try c.encode(category, forKey: .category)
        }
    }
}

/// The app or device that recorded a sample.
public struct ObservationSource: Hashable, Codable, Sendable {
    /// Stable source id (HealthKit source bundle identifier).
    public var sourceId: String
    public var name: String
    public var deviceName: String?
    public var deviceModel: String?
    /// e.g. "Watch7,1" from HKSourceRevision.productType.
    public var productType: String?

    public init(sourceId: String, name: String, deviceName: String? = nil, deviceModel: String? = nil,
                productType: String? = nil) {
        self.sourceId = sourceId
        self.name = name
        self.deviceName = deviceName
        self.deviceModel = deviceModel
        self.productType = productType
    }
}

public enum ObservationOrigin: String, Codable, Sendable {
    case healthKit = "healthkit"
    case syntheticFixture = "synthetic_fixture"
    case manualEntry = "manual_entry"
    /// Measured on the device from a check-in photo (`FacialAnalyzer`).
    case photoAnalysis = "photo_analysis"
}

public struct Provenance: Hashable, Codable, Sendable {
    public var origin: ObservationOrigin
    public var importedAt: Date?
    /// Time zone recorded with the sample (HKMetadataKeyTimeZone), if any.
    public var recordedTimeZone: String?
    /// HKMetadataKeyWasUserEntered, if present.
    public var wasUserEntered: Bool?

    public init(origin: ObservationOrigin, importedAt: Date? = nil, recordedTimeZone: String? = nil,
                wasUserEntered: Bool? = nil) {
        self.origin = origin
        self.importedAt = importedAt
        self.recordedTimeZone = recordedTimeZone
        self.wasUserEntered = wasUserEntered
    }
}

/// One recorded sample. Input contract "HealthObservation".
public struct HealthObservation: Hashable, Codable, Sendable, Identifiable {
    /// Stable identity (HealthKit sample UUID). Re-importing the same sample never duplicates it.
    public var sampleId: String
    public var metric: MetricID
    public var value: ObservationValue
    public var start: Date
    public var end: Date
    public var source: ObservationSource
    public var provenance: Provenance

    public var id: String { sampleId }

    public init(sampleId: String, metric: MetricID, value: ObservationValue, start: Date, end: Date,
                source: ObservationSource, provenance: Provenance) {
        self.sampleId = sampleId
        self.metric = metric
        self.value = value
        self.start = start
        self.end = end
        self.source = source
        self.provenance = provenance
    }
}

// MARK: - Comparison request

public struct AnalysisWindows: Hashable, Codable, Sendable {
    public var baseline: DateWindow
    public var followUp: DateWindow

    public init(baseline: DateWindow, followUp: DateWindow) {
        self.baseline = baseline
        self.followUp = followUp
    }
}

/// Analysis settings. Every default is an engineering choice for a descriptive
/// MVP, not a clinically validated threshold. Missing keys decode to defaults,
/// so a request can override just one value.
public struct AnalysisPolicy: Hashable, Codable, Sendable {
    /// Days before the reported start date used as the baseline window.
    public var baselineDays: Int
    /// Length of the follow-up window, ending at the exposure end or "as of" date.
    public var followUpDays: Int
    /// Each window needs at least this many days with a usable daily value...
    public var minCoveredDays: Int
    /// ...and at least this fraction of its days covered.
    public var minCoverageFraction: Double
    /// A change counts as clear only if |difference of medians| is at least
    /// max(minimumDifference[metric], spreadFactor x baseline interquartile range).
    public var spreadFactor: Double
    /// Smallest difference worth calling a change, per metric, in canonical units.
    public var minimumDifference: [String: Double]
    /// Sleep is attributed to the night ending on day D: [D-1 hh:00, D hh:00).
    public var sleepDayBoundaryHour: Int
    /// Resting heart rate readings outside this range are treated as implausible and excluded.
    public var plausibleRestingHeartRateMin: Double
    public var plausibleRestingHeartRateMax: Double
    /// Photo metrics: each window needs at least this many days with an accepted photo
    /// (the fraction rule above does not apply: nobody photographs their face daily).
    public var minPhotoDays: Int
    /// Per metric, the smallest change worth calling clear as a share of the baseline median.
    public var minimumRelativeChange: [String: Double]
    /// Photo metrics: periods whose photos differ more than this in median skin L* ...
    public var maxLightnessShift: Double
    /// ... or in median sharpness (as a share) were taken in different conditions and are not compared.
    public var maxSharpnessShift: Double

    public init(baselineDays: Int = 28, followUpDays: Int = 28, minCoveredDays: Int = 7,
                minCoverageFraction: Double = 0.5, spreadFactor: Double = 0.5,
                minimumDifference: [String: Double] = AnalysisPolicy.defaultMinimumDifference,
                sleepDayBoundaryHour: Int = 12, plausibleRestingHeartRateMin: Double = 25,
                plausibleRestingHeartRateMax: Double = 220, minPhotoDays: Int = 3,
                minimumRelativeChange: [String: Double] = AnalysisPolicy.defaultMinimumRelativeChange,
                maxLightnessShift: Double = 6, maxSharpnessShift: Double = 0.25) {
        self.baselineDays = baselineDays
        self.followUpDays = followUpDays
        self.minCoveredDays = minCoveredDays
        self.minCoverageFraction = minCoverageFraction
        self.spreadFactor = spreadFactor
        self.minimumDifference = minimumDifference
        self.sleepDayBoundaryHour = sleepDayBoundaryHour
        self.plausibleRestingHeartRateMin = plausibleRestingHeartRateMin
        self.plausibleRestingHeartRateMax = plausibleRestingHeartRateMax
        self.minPhotoDays = minPhotoDays
        self.minimumRelativeChange = minimumRelativeChange
        self.maxLightnessShift = maxLightnessShift
        self.maxSharpnessShift = maxSharpnessShift
    }

    /// Photo indices: 10% of the baseline median. PROVISIONAL (engineering default), to be
    /// replaced by measured repeatability once real repeated photos exist.
    public static let defaultMinimumRelativeChange: [String: Double] = Dictionary(
        uniqueKeysWithValues: MetricID.facialMetrics.map { ($0.rawValue, 0.10) })

    public func minimumRelativeChange(for metric: MetricID) -> Double {
        minimumRelativeChange[metric.rawValue] ?? AnalysisPolicy.defaultMinimumRelativeChange[metric.rawValue] ?? 0
    }

    public static let defaultMinimumDifference: [String: Double] = [
        MetricID.restingHeartRate.rawValue: 2,   // count/min
        MetricID.sleepAnalysis.rawValue: 20,     // minutes asleep per night
        MetricID.stepCount.rawValue: 1000,       // steps per day
    ]

    public static let `default` = AnalysisPolicy()

    public func minimumDifference(for metric: MetricID) -> Double {
        minimumDifference[metric.rawValue] ?? AnalysisPolicy.defaultMinimumDifference[metric.rawValue] ?? 0
    }

    public init(from decoder: Decoder) throws {
        let d = AnalysisPolicy()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        baselineDays = try c.decodeIfPresent(Int.self, forKey: .baselineDays) ?? d.baselineDays
        followUpDays = try c.decodeIfPresent(Int.self, forKey: .followUpDays) ?? d.followUpDays
        minCoveredDays = try c.decodeIfPresent(Int.self, forKey: .minCoveredDays) ?? d.minCoveredDays
        minCoverageFraction = try c.decodeIfPresent(Double.self, forKey: .minCoverageFraction) ?? d.minCoverageFraction
        spreadFactor = try c.decodeIfPresent(Double.self, forKey: .spreadFactor) ?? d.spreadFactor
        minimumDifference = try c.decodeIfPresent([String: Double].self, forKey: .minimumDifference) ?? d.minimumDifference
        sleepDayBoundaryHour = try c.decodeIfPresent(Int.self, forKey: .sleepDayBoundaryHour) ?? d.sleepDayBoundaryHour
        plausibleRestingHeartRateMin = try c.decodeIfPresent(Double.self, forKey: .plausibleRestingHeartRateMin)
            ?? d.plausibleRestingHeartRateMin
        plausibleRestingHeartRateMax = try c.decodeIfPresent(Double.self, forKey: .plausibleRestingHeartRateMax)
            ?? d.plausibleRestingHeartRateMax
        minPhotoDays = try c.decodeIfPresent(Int.self, forKey: .minPhotoDays) ?? d.minPhotoDays
        minimumRelativeChange = try c.decodeIfPresent([String: Double].self, forKey: .minimumRelativeChange)
            ?? d.minimumRelativeChange
        maxLightnessShift = try c.decodeIfPresent(Double.self, forKey: .maxLightnessShift) ?? d.maxLightnessShift
        maxSharpnessShift = try c.decodeIfPresent(Double.self, forKey: .maxSharpnessShift) ?? d.maxSharpnessShift
    }
}

/// Everything needed to compare one claim with one person's observations.
/// Input contract "ComparisonRequest".
public struct ComparisonRequest: Codable, Sendable {
    public var schemaVersion: String
    public var claimId: String
    /// Optional. Without it the result is a descriptive trend between two windows.
    public var exposure: ExposureRecord?
    /// Explicit windows. When nil they are derived from `exposure.startDate` and `policy`.
    public var windows: AnalysisWindows?
    /// The analysis date ("today"); windows never extend past it.
    public var asOf: LocalDate
    /// IANA time zone used for day boundaries, e.g. "America/New_York".
    public var timeZoneIdentifier: String
    public var observations: [HealthObservation]
    /// Earliest date the person allowed this app to read, per metric raw value, when
    /// HealthKit reports limited history access. Days before it are unknown, not missing.
    public var accessBoundaries: [String: Date]
    public var policy: AnalysisPolicy?

    public init(claimId: String, exposure: ExposureRecord? = nil, windows: AnalysisWindows? = nil,
                asOf: LocalDate, timeZoneIdentifier: String, observations: [HealthObservation],
                accessBoundaries: [String: Date] = [:], policy: AnalysisPolicy? = nil,
                schemaVersion: String = PeptideEvidenceVersion.contracts) {
        self.schemaVersion = schemaVersion
        self.claimId = claimId
        self.exposure = exposure
        self.windows = windows
        self.asOf = asOf
        self.timeZoneIdentifier = timeZoneIdentifier
        self.observations = observations
        self.accessBoundaries = accessBoundaries
        self.policy = policy
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decode(String.self, forKey: .schemaVersion)
        claimId = try c.decode(String.self, forKey: .claimId)
        exposure = try c.decodeIfPresent(ExposureRecord.self, forKey: .exposure)
        windows = try c.decodeIfPresent(AnalysisWindows.self, forKey: .windows)
        asOf = try c.decode(LocalDate.self, forKey: .asOf)
        timeZoneIdentifier = try c.decode(String.self, forKey: .timeZoneIdentifier)
        observations = try c.decodeIfPresent([HealthObservation].self, forKey: .observations) ?? []
        accessBoundaries = try c.decodeIfPresent([String: Date].self, forKey: .accessBoundaries) ?? [:]
        policy = try c.decodeIfPresent(AnalysisPolicy.self, forKey: .policy)
    }

    public func accessBoundary(for metric: MetricID) -> Date? { accessBoundaries[metric.rawValue] }
}
