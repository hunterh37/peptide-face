import Foundation

// Codable mirror of evidence-bundle.json, written by Evidence/pipeline (pe_pipeline/build.py).
// The bundle is public research data only. It ships inside the app so the
// literature assessment works offline and never needs a server.

public enum StudyDesign: String, Codable, Sendable, CaseIterable {
    case systematicReviewMetaAnalysis = "systematic_review_meta_analysis"
    case systematicReview = "systematic_review"
    case metaResearchReanalysis = "meta_research_reanalysis"
    case randomizedControlledTrial = "randomized_controlled_trial"
    case nonrandomizedControlledTrial = "nonrandomized_controlled_trial"
    case uncontrolledHumanStudy = "uncontrolled_human_study"
    case caseReport = "case_report"
    case animalStudy = "animal_study"
    case inVitroStudy = "in_vitro_study"
    case trialRegistration = "trial_registration"
    case unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = StudyDesign(rawValue: raw) ?? .unknown
    }

    public var isEvidenceSynthesis: Bool {
        [.systematicReviewMetaAnalysis, .systematicReview, .metaResearchReanalysis].contains(self)
    }

    public var isControlledHumanDesign: Bool {
        [.randomizedControlledTrial, .nonrandomizedControlledTrial].contains(self) || isEvidenceSynthesis
    }

    /// Rank used only to report the strongest design present; never to weigh results.
    var rank: Int {
        switch self {
        case .systematicReviewMetaAnalysis: return 7
        case .systematicReview, .metaResearchReanalysis: return 6
        case .randomizedControlledTrial: return 5
        case .nonrandomizedControlledTrial: return 4
        case .uncontrolledHumanStudy: return 3
        case .caseReport: return 2
        case .animalStudy, .inVitroStudy: return 1
        case .trialRegistration, .unknown: return 0
        }
    }

    public var label: String {
        switch self {
        case .systematicReviewMetaAnalysis: return "systematic review with meta-analysis"
        case .systematicReview: return "systematic review"
        case .metaResearchReanalysis: return "re-analysis of meta-analyses"
        case .randomizedControlledTrial: return "randomized controlled trial"
        case .nonrandomizedControlledTrial: return "non-randomized controlled trial"
        case .uncontrolledHumanStudy: return "uncontrolled human study"
        case .caseReport: return "case report"
        case .animalStudy: return "animal study"
        case .inVitroStudy: return "laboratory (in vitro) study"
        case .trialRegistration: return "trial registration (no results)"
        case .unknown: return "unknown design"
        }
    }
}

public enum Species: String, Codable, Sendable {
    case human, animal
    case inVitro = "in_vitro"
    case unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Species(rawValue: raw) ?? .unknown
    }
}

public enum StudyComparator: String, Codable, Sendable {
    case placebo
    case untreatedControl = "untreated_control"
    case activeComparator = "active_comparator"
    case none
    case pooledControls = "pooled_controls"
    case mixedControls = "mixed_controls"
    case unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = StudyComparator(rawValue: raw) ?? .unknown
    }
}

/// Direction of a reported finding, in the endpoint's improvement sense.
public enum FindingDirection: String, Codable, Sendable {
    case improved, worsened
    case noSignificantDifference = "no_significant_difference"
    case mixed, unclear

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = FindingDirection(rawValue: raw) ?? .unclear
    }
}

/// What the reported finding compares.
public enum FindingComparison: String, Codable, Sendable {
    case vsPlacebo = "vs_placebo"
    case vsUntreatedControl = "vs_untreated_control"
    case vsActiveComparator = "vs_active_comparator"
    case withinGroupOnly = "within_group_only"
    case pooledVsControl = "pooled_vs_control"
    case notStated = "not_stated"

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = FindingComparison(rawValue: raw) ?? .notStated
    }

    /// True when the finding is a difference between treated and untreated groups.
    public var isBetweenGroup: Bool { [.vsPlacebo, .vsUntreatedControl, .pooledVsControl].contains(self) }
}

public enum IndustryInvolvement: String, Codable, Sendable {
    case yes, no
    case notReported = "not_reported"
    case unclear

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = IndustryInvolvement(rawValue: raw) ?? .unclear
    }
}

public enum RetrievalStatus: String, Codable, Sendable {
    case completed, partial, failed
    case notPerformed = "not_performed"

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = RetrievalStatus(rawValue: raw) ?? .failed
    }
}

/// Whether a claim's retrieved records have been extracted into study records (pipeline `curation`).
public enum CurationStatus: String, Codable, Sendable {
    /// Records were retrieved but none has been extracted or reviewed. The literature is
    /// "not assessed": zero curated studies is not a finding about the claim.
    case notStarted = "not_started"
    /// Studies were extracted for this claim; the assessment rules apply.
    case curated
    /// A state this app version does not know. Treated as not curated.
    case unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CurationStatus(rawValue: raw) ?? .unknown
    }
}

public enum MetricRoleKind: String, Codable, Sendable {
    /// The observation measures the endpoint itself.
    case direct
    /// The observation is an indirect stand-in for the endpoint.
    case proxy
    /// Shown alongside the result to explain it; never used as the result.
    case context
    /// Not related to this endpoint.
    case unrelated
}

public struct MetricRole: Hashable, Codable, Sendable {
    public var metricId: String
    public var role: MetricRoleKind
    public var rationale: String
}

public struct EndpointDefinition: Hashable, Codable, Sendable, Identifiable {
    public var id: String
    public var label: String
    public var category: String
    public var unit: String?
    /// Which direction studies call "improved" for this endpoint. Used only to read a
    /// study's "improved"/"worsened" against a claim's stated direction.
    public var improvementDirection: Direction
    public var measurementMethods: [String]
    public var metricRoles: [MetricRole]
    public var notMeasurableExplanation: String?

    public func role(of metric: MetricID) -> MetricRole? { metricRoles.first { $0.metricId == metric.rawValue } }
}

public struct SearchRecord: Hashable, Codable, Sendable {
    public var source: String
    public var parameters: [String: String]
    public var status: String
    public var hitCount: Int?
    public var retrievedCount: Int
    public var truncated: Bool
    public var error: String?

    public init(source: String, parameters: [String: String], status: String, hitCount: Int?, retrievedCount: Int,
                truncated: Bool, error: String?) {
        self.source = source
        self.parameters = parameters
        self.status = status
        self.hitCount = hitCount
        self.retrievedCount = retrievedCount
        self.truncated = truncated
        self.error = error
    }
}

public struct RetrievalRecord: Hashable, Codable, Sendable {
    public var status: RetrievalStatus
    public var retrievedAt: String?
    public var searches: [SearchRecord]
    public var problems: [String]

    public init(status: RetrievalStatus, retrievedAt: String?, searches: [SearchRecord], problems: [String]) {
        self.status = status
        self.retrievedAt = retrievedAt
        self.searches = searches
        self.problems = problems
    }

    public static let notPerformed = RetrievalRecord(status: .notPerformed, retrievedAt: nil, searches: [], problems: [])
}

public struct ExcludedRecord: Hashable, Codable, Sendable {
    public var id: String
    public var reason: String
}

public struct Coverage: Hashable, Codable, Sendable {
    public var retrievedPublications: Int
    public var pubmedRecords: Int
    public var humanTrialRecords: Int
    public var curatedStudies: Int
    public var screenedOut: Int
    public var uncuratedTrialRecords: [String]
    public var uncuratedSynthesisRecords: [String]
    public var europePmcOnlyRecordsBySource: [String: Int]
    public var note: String
}

public struct RegistrationLink: Hashable, Codable, Sendable {
    public var nctId: String
    public var studyId: String
    public var postedResultsOnRegistry: Bool
    public var foundByRegistrySearch: Bool
}

public struct RegistrationRef: Hashable, Codable, Sendable {
    public var nctId: String
    public var title: String?
    public var overallStatus: String?
    public var hasResults: Bool
}

public struct RegistrationSummary: Hashable, Codable, Sendable {
    public var matched: Int
    public var withPostedResults: Int
    public var linkedToCuratedStudies: [RegistrationLink]
    public var possiblyRelevant: [RegistrationRef]
    public var note: String
}

public struct BundleClaim: Hashable, Codable, Sendable, Identifiable {
    public var id: String
    public var text: String
    public var compound: CompoundIdentity
    public var endpoint: EndpointRef?
    public var population: PopulationSpec?
    public var timeHorizon: TimeHorizon?
    public var assessable: Bool
    public var vaguenessReasons: [String]
    public var isSynthetic: Bool
    /// As written by the pipeline. Absent from bundles built before the field existed; those
    /// shipped only curated claims, so a missing value reads as `.curated` (see `curationStatus`).
    public var curation: CurationStatus?
    public var retrieval: RetrievalRecord
    public var studyIds: [String]
    public var excludedRecords: [ExcludedRecord]
    public var coverage: Coverage?
    public var registrations: RegistrationSummary?

    public var curationStatus: CurationStatus { curation ?? .curated }

    public var spec: ClaimSpec {
        ClaimSpec(id: id, text: text, compound: compound, endpoint: endpoint, population: population,
                  timeHorizon: timeHorizon, assessable: assessable, vaguenessReasons: vaguenessReasons,
                  isSynthetic: isSynthetic)
    }
}

public struct SourceIdentifier: Hashable, Codable, Sendable {
    /// "pmid", "doi", "pmcid" or "nct".
    public var kind: String
    public var value: String
    public var url: String
}

public struct StudyPopulation: Hashable, Codable, Sendable {
    public var description: String
    public var sex: Sex
    public var ageMin: Int?
    public var ageMax: Int?
    public var healthStatus: String
    public var n: Int?
}

public struct StudyIntervention: Hashable, Codable, Sendable {
    public var substanceId: String
    public var formulation: String
    public var route: Route
    public var productName: String?
    public var dose: String?
    /// Other active ingredients given only to the intervention group.
    public var coInterventions: [String]
}

public struct StudyDuration: Hashable, Codable, Sendable {
    /// As reported by the source.
    public var reportedValue: Double
    public var reportedUnit: String
    /// Converted by the pipeline (true unless the source reported days).
    public var days: Int
    public var daysComputedByPipeline: Bool
}

public struct ReportedEffect: Hashable, Codable, Sendable {
    public var metric: String
    public var value: Double
    public var ciLower: Double?
    public var ciUpper: Double?
    public var ciLevel: Double?
}

public struct StudyOutcome: Hashable, Codable, Sendable {
    public var endpointId: String
    public var measure: String
    public var method: String?
    public var direction: FindingDirection
    public var comparison: FindingComparison
    /// A null result counts against a claim only when the source reports adequate power or precision.
    public var nullIsInformative: Bool
    public var resultSummary: String
    /// Source-reported effect estimate, if any. Never computed by this code.
    public var effect: ReportedEffect?
    public var subgroup: String?
}

public struct Funding: Hashable, Codable, Sendable {
    public var industryInvolvement: IndustryInvolvement
    public var statement: String?
}

public struct RiskOfBias: Hashable, Codable, Sendable {
    /// "not_assessed" (by us) or "reported_by_source".
    public var status: String
    public var statement: String?
}

public struct Limitation: Hashable, Codable, Sendable {
    public var text: String
    /// "source" (stated by the authors) or "pipeline" (noted during extraction).
    public var origin: String
}

public struct PassageLocation: Hashable, Codable, Sendable {
    /// "pubmed_abstract", "pubmed_coi", "pubmed_grants" or "europepmc_fulltext".
    public var kind: String
    public var id: String
}

public struct SupportingPassage: Hashable, Codable, Sendable {
    public var field: String
    public var quote: String
    public var location: PassageLocation
}

public struct ExtractionInfo: Hashable, Codable, Sendable {
    public var method: String
    public var quoteCheck: String
    public var humanReviewed: Bool
    public var reviewedBy: String?
}

/// Structured record of one study. Input contract "Study evidence".
public struct StudyRecord: Hashable, Codable, Sendable, Identifiable {
    public var id: String
    public var citation: String
    public var title: String
    public var year: Int?
    public var journal: String
    public var identifiers: [SourceIdentifier]
    public var design: StudyDesign
    public var species: Species
    public var blinding: String?
    public var resultsAvailable: Bool
    public var population: StudyPopulation
    public var intervention: StudyIntervention
    public var comparator: StudyComparator
    public var duration: StudyDuration?
    public var outcomes: [StudyOutcome]
    public var funding: Funding
    public var riskOfBias: RiskOfBias
    public var limitations: [Limitation]
    public var supportingPassages: [SupportingPassage]
    public var extraction: ExtractionInfo

    public func outcome(for endpointId: String) -> StudyOutcome? { outcomes.first { $0.endpointId == endpointId } }
    public var primaryURL: String? { identifiers.first?.url }
}

public struct BundleGenerator: Hashable, Codable, Sendable {
    public var name: String
    public var version: String
    public var starterCommit: String
}

public enum EvidenceBundleError: Error, CustomStringConvertible, Equatable {
    case resourceMissing
    case unsupportedSchema(String)
    case integrity(String)
    case decoding(String)

    public var description: String {
        switch self {
        case .resourceMissing: return "The evidence bundle is missing from the app."
        case let .unsupportedSchema(v): return "Evidence bundle schema \(v) is not supported by this app version."
        case let .integrity(m): return "The evidence bundle failed an integrity check: \(m)"
        case let .decoding(m): return "The evidence bundle could not be read: \(m)"
        }
    }
}

/// The offline evidence bundle: claims, endpoint catalogue and structured studies.
public struct EvidenceBundle: Hashable, Codable, Sendable {
    public var schemaVersion: String
    public var bundleVersion: String
    public var generatedAt: String
    public var contentHash: String
    public var generator: BundleGenerator
    public var notice: String
    public var endpoints: [EndpointDefinition]
    public var claims: [BundleClaim]
    public var studies: [StudyRecord]

    public func claim(_ id: String) -> BundleClaim? { claims.first { $0.id == id } }
    public func endpoint(_ id: String) -> EndpointDefinition? { endpoints.first { $0.id == id } }
    public func study(_ id: String) -> StudyRecord? { studies.first { $0.id == id } }
    public func studies(for claim: BundleClaim) -> [StudyRecord] { claim.studyIds.compactMap(study) }

    /// Claims about a given substance, e.g. for a peptide detail screen.
    public func claims(forSubstance substanceId: String) -> [BundleClaim] {
        claims.filter { $0.compound.substanceId == substanceId }
    }

    /// Loads the bundle shipped inside this package.
    public static func loadBundled() throws -> EvidenceBundle {
        guard let url = Bundle.module.url(forResource: "evidence-bundle", withExtension: "json") else {
            throw EvidenceBundleError.resourceMissing
        }
        return try load(from: url)
    }

    public static func load(from url: URL) throws -> EvidenceBundle {
        let data: Data
        do { data = try Data(contentsOf: url) } catch { throw EvidenceBundleError.resourceMissing }
        return try decode(data)
    }

    public static func decode(_ data: Data) throws -> EvidenceBundle {
        let bundle: EvidenceBundle
        do {
            bundle = try PEJSON.decoder().decode(EvidenceBundle.self, from: data)
        } catch {
            throw EvidenceBundleError.decoding(String(describing: error))
        }
        try bundle.validate()
        return bundle
    }

    /// Structural checks: supported schema, unique ids, and every reference resolvable.
    public func validate() throws {
        let major = Int(schemaVersion.split(separator: ".").first ?? "") ?? -1
        guard major == PeptideEvidenceVersion.supportedBundleSchemaMajor else {
            throw EvidenceBundleError.unsupportedSchema(schemaVersion)
        }
        func unique(_ ids: [String], _ what: String) throws {
            var seen = Set<String>()
            for id in ids where !seen.insert(id).inserted {
                throw EvidenceBundleError.integrity("duplicate \(what) id \(id)")
            }
        }
        try unique(endpoints.map(\.id), "endpoint")
        try unique(claims.map(\.id), "claim")
        try unique(studies.map(\.id), "study")
        let endpointIds = Set(endpoints.map(\.id))
        let studyIds = Set(studies.map(\.id))
        for claim in claims {
            if let e = claim.endpoint, !endpointIds.contains(e.endpointId) {
                throw EvidenceBundleError.integrity("claim \(claim.id) references unknown endpoint \(e.endpointId)")
            }
            for sid in claim.studyIds where !studyIds.contains(sid) {
                throw EvidenceBundleError.integrity("claim \(claim.id) references unknown study \(sid)")
            }
            if claim.assessable && claim.endpoint == nil {
                throw EvidenceBundleError.integrity("claim \(claim.id) is assessable but names no endpoint")
            }
        }
        for study in studies {
            if study.supportingPassages.isEmpty {
                throw EvidenceBundleError.integrity("study \(study.id) has no supporting passages")
            }
            if study.identifiers.isEmpty {
                throw EvidenceBundleError.integrity("study \(study.id) has no source identifier")
            }
            for o in study.outcomes where !endpointIds.contains(o.endpointId) {
                throw EvidenceBundleError.integrity("study \(study.id) references unknown endpoint \(o.endpointId)")
            }
        }
    }
}
