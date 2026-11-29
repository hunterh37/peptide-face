import Foundation
import XCTest
@testable import PeptideEvidence

// Shared builders. Everything here is synthetic test data.

let newYork = TimeZone(identifier: "America/New_York")!
let losAngeles = TimeZone(identifier: "America/Los_Angeles")!

func bundled() throws -> EvidenceBundle { try EvidenceBundle.loadBundled() }

func date(_ iso: String) -> Date {
    guard let d = PEJSON.parseDate(iso) else { fatalError("bad test date \(iso)") }
    return d
}

func day(_ s: String) -> LocalDate {
    guard let d = LocalDate(s) else { fatalError("bad test day \(s)") }
    return d
}

let watchSource = ObservationSource(sourceId: "test.watch", name: "TEST Watch")
let phoneSource = ObservationSource(sourceId: "test.phone", name: "TEST iPhone")
let thirdPartySource = ObservationSource(sourceId: "test.sleepapp", name: "TEST Sleep App")

func quantity(_ id: String, _ metric: MetricID, _ value: Double, unit: String, _ start: String, _ end: String? = nil,
              source: ObservationSource = watchSource) -> HealthObservation {
    HealthObservation(sampleId: id, metric: metric, value: .quantity(value: value, unit: unit), start: date(start),
                end: date(end ?? start), source: source, provenance: Provenance(origin: .syntheticFixture))
}

func sleepSample(_ id: String, _ category: SleepCategory, _ start: String, _ end: String,
                 source: ObservationSource = watchSource) -> HealthObservation {
    HealthObservation(sampleId: id, metric: .sleepAnalysis, value: .category(category.rawValue), start: date(start),
                end: date(end), source: source, provenance: Provenance(origin: .syntheticFixture))
}

/// One resting heart rate reading per day at 06:00 New York time.
func dailyRHR(from first: LocalDate, values: [Double], source: ObservationSource = watchSource,
              unit: String = "count/min", idPrefix: String = "rhr") -> [HealthObservation] {
    values.enumerated().map { i, v in
        let d = first.adding(days: i)
        let t = d.at(hour: 6, in: newYork)
        return HealthObservation(sampleId: "\(idPrefix)-\(source.sourceId)-\(d)", metric: .restingHeartRate,
                           value: .quantity(value: v, unit: unit), start: t, end: t, source: source,
                           provenance: Provenance(origin: .syntheticFixture))
    }
}

let collagenOral = CompoundIdentity(substanceId: "collagen_hydrolysate", formulation: "hydrolyzed_collagen_peptides",
                                    route: .oral)

func collagenClaim(route: Route = .oral, substance: String = "collagen_hydrolysate",
                   formulation: String = "hydrolyzed_collagen_peptides", endpoint: String = "skin_elasticity",
                   direction: Direction = .increase) -> ClaimSpec {
    ClaimSpec(id: "test-claim", text: "test", compound: CompoundIdentity(substanceId: substance, formulation: formulation,
                                                                         route: route),
              endpoint: EndpointRef(endpointId: endpoint, claimedDirection: direction),
              population: PopulationSpec(description: "Adults", sex: .any, ageMin: 18),
              timeHorizon: TimeHorizon(minDays: 56, maxDays: 84, description: "8 to 12 weeks"),
              assessable: true, isSynthetic: false)
}

let completedRetrieval = RetrievalRecord(status: .completed, retrievedAt: "2026-11-29T00:00:00Z",
                                         searches: [SearchRecord(source: "pubmed", parameters: [:], status: "completed",
                                                                 hitCount: 1, retrievedCount: 1, truncated: false,
                                                                 error: nil)],
                                         problems: [])

func study(_ id: String, design: StudyDesign = .randomizedControlledTrial, species: Species = .human,
           route: Route = .oral, coInterventions: [String] = [], comparator: StudyComparator = .placebo,
           direction: FindingDirection = .improved, comparison: FindingComparison = .vsPlacebo,
           nullIsInformative: Bool = false, endpoint: String = "skin_elasticity", resultsAvailable: Bool = true,
           sex: Sex = .notReported, n: Int? = 120, days: Int? = 84,
           industry: IndustryInvolvement = .notReported) -> StudyRecord {
    StudyRecord(
        id: id, citation: "\(id) et al. Test J. 2026", title: "Test \(id)", year: 2026, journal: "Test J",
        identifiers: [SourceIdentifier(kind: "pmid", value: id, url: "https://pubmed.ncbi.nlm.nih.gov/0/")],
        design: design, species: species, blinding: nil, resultsAvailable: resultsAvailable,
        population: StudyPopulation(description: "test", sex: sex, ageMin: 30, ageMax: 60, healthStatus: "healthy", n: n),
        intervention: StudyIntervention(substanceId: "collagen_hydrolysate", formulation: "hydrolyzed_collagen_peptides",
                                        route: route, productName: nil, dose: nil, coInterventions: coInterventions),
        comparator: comparator,
        duration: days.map { StudyDuration(reportedValue: Double($0), reportedUnit: "day", days: $0, daysComputedByPipeline: false) },
        outcomes: [StudyOutcome(endpointId: endpoint, measure: "test", method: nil, direction: direction,
                                comparison: comparison, nullIsInformative: nullIsInformative, resultSummary: "test result",
                                effect: nil, subgroup: nil)],
        funding: Funding(industryInvolvement: industry, statement: nil),
        riskOfBias: RiskOfBias(status: "not_assessed", statement: nil), limitations: [],
        supportingPassages: [SupportingPassage(field: "outcomes[0]", quote: "q",
                                               location: PassageLocation(kind: "pubmed_abstract", id: "0"))],
        extraction: ExtractionInfo(method: "test", quoteCheck: "passed", humanReviewed: true, reviewedBy: "test"))
}

func temporaryDirectory() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pe-tests-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func fixtureURL(_ name: String) -> URL {
    Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil)!
}
