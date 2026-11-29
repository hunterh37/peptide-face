import Foundation

// Output contracts. The three conclusions are deliberately separate types and
// are never combined into a single score:
//   1. LiteratureAssessment      - what retrieved studies establish about this exact claim
//   2. MeasurementCompatibility  - whether available observations can measure the endpoint
//   3. PersonalObservationResult - what changed in this person's data, described, not explained

// MARK: - 1. Literature

public enum LiteratureStatus: String, Codable, Sendable {
    /// Applicable controlled human evidence reports the claimed effect and none points elsewhere.
    case supports
    /// Applicable controlled human evidence reports the opposite, or an informative null.
    case against
    /// Applicable controlled human evidence points in different directions.
    case mixed
    /// Applicable human evidence exists but neither supports nor contradicts the claim.
    case inconclusive
    /// Only animal or laboratory evidence matches the claim.
    case preclinicalOnly = "preclinical_only"
    /// Retrieval completed and nothing applicable was found.
    case noRelevantEvidenceFound = "no_relevant_evidence_found"
    /// The claim names no checkable outcome.
    case claimTooVague = "claim_too_vague"
    /// Not assessed: retrieval failed or was incomplete, or the claim is synthetic. Never a verdict.
    case notAssessed = "not_assessed"

    public var label: String {
        switch self {
        case .supports: return "Supported by the studies found"
        case .against: return "Studies found point against it"
        case .mixed: return "Mixed evidence"
        case .inconclusive: return "Inconclusive"
        case .preclinicalOnly: return "Animal or lab evidence only"
        case .noRelevantEvidenceFound: return "No relevant evidence found"
        case .claimTooVague: return "Too vague to check"
        case .notAssessed: return "Not assessed"
        }
    }
}

/// How closely a study matches the claim.
public enum Applicability: String, Codable, Sendable {
    /// Same compound, formulation, route and endpoint.
    case direct
    /// As `direct`, but the population or duration is narrower than the claim.
    case directWithCaveats = "direct_with_caveats"
    /// Related but not the same intervention (for example a multi-ingredient product,
    /// or a synthesis pooling several routes). Listed; counted only if nothing direct exists.
    case indirect
    /// Different compound, route, formulation, endpoint or comparator. Not counted.
    case notApplicable = "not_applicable"
}

/// What a study contributes to the assessment.
public enum StudyContribution: String, Codable, Sendable {
    case supports
    case against
    /// No significant difference without evidence of adequate power: not a contradiction.
    case nullResult = "null_result"
    case mixed
    /// Measured the endpoint but reported no between-group result for it.
    case uninformative
    /// Animal or laboratory evidence: listed, never counted as a human effect.
    case preclinical
    /// Registration or record without results: listed, never counted as evidence.
    case noResults = "no_results"
    /// Not applicable to this claim.
    case notCounted = "not_counted"
}

public struct StudyAppraisal: Codable, Sendable, Identifiable {
    public var studyId: String
    public var citation: String
    public var title: String
    public var design: StudyDesign
    public var species: Species
    public var applicability: Applicability
    public var applicabilityNotes: [String]
    public var contribution: StudyContribution
    /// Whether the contribution entered the status calculation.
    public var counted: Bool
    public var findingSummary: String
    /// "between_group" (trial or pooled treatment-vs-control), "within_group", or "none".
    public var effectKind: String
    public var reportedEffect: ReportedEffect?
    public var sampleSize: Int?
    public var durationDays: Int?
    public var industryInvolvement: IndustryInvolvement
    public var fundingStatement: String?
    public var riskOfBiasStatement: String?
    public var identifiers: [SourceIdentifier]
    public var passages: [SupportingPassage]
    public var humanReviewed: Bool

    public var id: String { studyId }
}

public struct Qualifier: Codable, Sendable, Hashable {
    public var code: String
    public var text: String
}

public struct EvidenceCounts: Codable, Sendable, Hashable {
    public var supports = 0
    public var against = 0
    public var nullResults = 0
    public var mixed = 0
    public var uninformative = 0
    public var indirect = 0
    public var preclinical = 0
    public var notApplicable = 0
    public var noResults = 0
}

/// Compatibility export for the hackathon starter's Track 2 scorer, which requires one of
/// six verdicts. Richer status, qualifiers and conflicting evidence are kept elsewhere in
/// LiteratureAssessment; see `mappingRule` for how the verdict was chosen.
public struct Track2Export: Codable, Sendable, Hashable {
    /// nil when no verdict can be given (operational error, synthetic claim). The exporter
    /// then omits the line instead of inventing "no_evidence_found".
    public var verdict: String?
    public var citedIds: [String]
    public var note: String
    public var mappingRule: String
}

public struct LiteratureAssessment: Codable, Sendable {
    public var claimId: String
    public var status: LiteratureStatus
    public var headline: String
    public var retrieval: RetrievalRecord
    /// Operational problems (failed or partial retrieval). Never scientific findings.
    public var operationalErrors: [String]
    public var highestCountedDesign: StudyDesign?
    public var counts: EvidenceCounts
    public var appraisals: [StudyAppraisal]
    public var qualifiers: [Qualifier]
    public var registrations: RegistrationSummary?
    public var coverage: Coverage?
    public var excludedRecords: [ExcludedRecord]
    public var limitations: [String]
    public var track2: Track2Export
    public var evidenceBundleVersion: String
    public var analysisVersion: String

    public var conflictingEvidence: [StudyAppraisal] {
        appraisals.filter { $0.counted && [.against, .nullResult, .mixed].contains($0.contribution) }
    }
}

// MARK: - 2. Measurement compatibility

public enum MeasurementStatus: String, Codable, Sendable {
    /// An available observation type measures the endpoint directly.
    case measurableDirect = "measurable_direct"
    /// Only an indirect proxy is available.
    case measurableByProxyOnly = "measurable_by_proxy_only"
    /// A supported observation type could measure it, but no accessible data was found.
    case noAccessibleData = "no_accessible_data"
    /// None of the supported observation types measures this endpoint.
    case notMeasurable = "not_measurable"
    /// The claim names no endpoint.
    case endpointNotSpecified = "endpoint_not_specified"
    /// The endpoint is not in the catalogue.
    case endpointUnknown = "endpoint_unknown"
}

public enum DataAvailability: String, Codable, Sendable {
    case hasData = "has_data"
    /// No samples were readable. HealthKit does not reveal whether that is because none
    /// exist or because read access was not granted, so neither is assumed.
    case noAccessibleData = "no_accessible_data"
}

public struct MetricMatch: Codable, Sendable, Hashable {
    public var metric: MetricID
    public var metricLabel: String
    public var role: MetricRoleKind
    public var availability: DataAvailability
    public var usedAsResult: Bool
    public var rationale: String
}

public struct MeasurementCompatibility: Codable, Sendable {
    public var status: MeasurementStatus
    public var endpointId: String?
    public var endpointLabel: String?
    public var studyMeasurementMethods: [String]
    public var metrics: [MetricMatch]
    public var explanation: String
    public var missingInputs: [String]
}

// MARK: - 3. Personal observation

public enum PersonalObservationStatus: String, Codable, Sendable {
    case observedInClaimedDirection = "observed_in_claimed_direction"
    case observedOppositeDirection = "observed_opposite_direction"
    case noClearChange = "no_clear_change"
    case insufficientData = "insufficient_data"
    case notComparable = "not_comparable"

    public var label: String {
        switch self {
        case .observedInClaimedDirection: return "Changed in the claimed direction"
        case .observedOppositeDirection: return "Changed in the opposite direction"
        case .noClearChange: return "No clear change"
        case .insufficientData: return "Not enough data"
        case .notComparable: return "Cannot be compared"
        }
    }
}

public enum ObservationFraming: String, Codable, Sendable {
    /// Windows placed before and after a reported start date.
    case beforeAfterExposure = "before_after_exposure"
    /// Two windows without a reported start date: a trend, not a response to anything.
    case descriptiveTrend = "descriptive_trend"
    /// No comparison was made.
    case none
}

public struct WindowSummary: Codable, Sendable, Hashable {
    public var window: DateWindow
    public var dayCount: Int
    public var coveredDays: Int
    public var coverage: Double
    /// Days before the earliest date the person allowed the app to read (unknown, not missing).
    public var inaccessibleDays: Int
    public var unit: String
    public var median: Double?
    public var mean: Double?
    public var p25: Double?
    public var p75: Double?
    public var min: Double?
    public var max: Double?
    public var meetsCoverageRule: Bool
}

public struct ObservedChange: Codable, Sendable, Hashable {
    /// follow-up median minus baseline median, in `unit`. Computed by this code.
    public var absolute: Double
    /// 100 x absolute / baseline median. nil when the baseline median is zero.
    public var relativePercent: Double?
    public var relativeNote: String?
    public var unit: String
    public var observedDirection: String
    public var threshold: Double
    public var thresholdRule: String
    public var isClear: Bool
}

public struct AnalysisCheck: Codable, Sendable, Hashable {
    public enum Outcome: String, Codable, Sendable { case passed, warning, failed, notApplicable = "not_applicable" }
    public var code: String
    public var outcome: Outcome
    public var detail: String
}

public struct ContextMetricResult: Codable, Sendable, Hashable {
    public var metric: MetricID
    public var rationale: String
    public var baseline: WindowSummary?
    public var followUp: WindowSummary?
    public var change: ObservedChange?
    public var note: String
}

public struct SourceUsage: Codable, Sendable, Hashable {
    /// source id -> number of days that source supplied the daily value.
    public var daysBySource: [String: Int]
    public var sourceNames: [String: String]
    public var note: String?
}

public struct PersonalObservationResult: Codable, Sendable {
    public var status: PersonalObservationStatus
    public var framing: ObservationFraming
    public var headline: String
    public var metric: MetricID?
    public var basis: MetricRoleKind?
    public var windows: AnalysisWindows?
    public var baseline: WindowSummary?
    public var followUp: WindowSummary?
    public var change: ObservedChange?
    public var context: [ContextMetricResult]
    public var checks: [AnalysisCheck]
    public var reasons: [String]
    public var missingInputs: [String]
    public var sources: SourceUsage?
    public var excludedSamples: [String: Int]
    public var limitations: [String]
    public var policy: AnalysisPolicy
}

// MARK: - Combined report

public struct ClaimSummary: Codable, Sendable {
    public var id: String
    public var text: String
    public var isSynthetic: Bool
    public var compound: CompoundIdentity
    public var endpointLabel: String?
}

/// Output contract "ClaimComparisonReport": three separate conclusions plus versions.
public struct ClaimComparisonReport: Codable, Sendable {
    public var schemaVersion: String
    public var analysisVersion: String
    public var evidenceBundleVersion: String
    public var generatedAt: Date
    public var claim: ClaimSummary
    public var literature: LiteratureAssessment
    public var measurement: MeasurementCompatibility
    public var personal: PersonalObservationResult
    public var notices: [String]
}
