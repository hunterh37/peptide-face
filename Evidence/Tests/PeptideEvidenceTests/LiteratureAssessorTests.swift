import XCTest
@testable import PeptideEvidence

final class LiteratureAssessorTests: XCTestCase {
    var bundle: EvidenceBundle!
    var assessor: LiteratureAssessor!

    override func setUpWithError() throws {
        bundle = try bundled()
        assessor = LiteratureAssessor(bundle: bundle)
    }

    // MARK: The real collagen claim

    func testCollagenElasticityClaimIsMixedNotASimpleYes() throws {
        let a = assessor.assess(claimId: "collagen-oral-skin-elasticity")
        XCTAssertEqual(a.retrieval.status, .completed)
        XCTAssertEqual(a.status, .mixed)
        XCTAssertGreaterThan(a.counts.supports, 0)
        // The 2026 re-analysis reports no evidence of benefit: counted as a null result, not a contradiction.
        let grimes = try XCTUnwrap(a.appraisals.first { $0.studyId == "grimes-2026" })
        XCTAssertEqual(grimes.contribution, .nullResult)
        XCTAssertTrue(grimes.counted)
        XCTAssertEqual(a.counts.against, 0)
        XCTAssertFalse(a.conflictingEvidence.isEmpty)
        // Starter-compatible verdict keeps the starter's literal definition; richer status is separate.
        XCTAssertEqual(a.track2.verdict, "rct_supported")
        XCTAssertTrue(a.track2.note.contains("status=mixed"))
        XCTAssertTrue(a.track2.citedIds.allSatisfy { $0.hasPrefix("PMID:") || $0.hasPrefix("NCT") })
    }

    func testCollagenAppraisalsKeepDistinctions() throws {
        let a = assessor.assess(claimId: "collagen-oral-skin-elasticity")
        func appraisal(_ id: String) throws -> StudyAppraisal { try XCTUnwrap(a.appraisals.first { $0.studyId == id }) }
        // Multi-ingredient product: listed, not counted while direct evidence exists.
        XCTAssertEqual(try appraisal("bolke-2019").applicability, .indirect)
        XCTAssertFalse(try appraisal("bolke-2019").counted)
        // Active comparator: cannot test collagen against nothing.
        XCTAssertEqual(try appraisal("chen-2023").applicability, .notApplicable)
        // A synthesis pooling oral and topical peptides of several kinds is a different compound class.
        XCTAssertEqual(try appraisal("nukaly-2026").applicability, .notApplicable)
        // Mouse study: preclinical, never a human effect.
        XCTAssertEqual(try appraisal("oba-2013").contribution, .preclinical)
        XCTAssertFalse(try appraisal("oba-2013").counted)
        // Trials that measured elasticity without a between-group result are uninformative, not support.
        for id in ["vleminckx-2024", "wang-2025", "tak-2020", "evans-2021"] {
            XCTAssertEqual(try appraisal(id).contribution, .uninformative, id)
        }
        // 4-week trial: counted, with a duration caveat.
        let short = try appraisal("sangsuwan-2021")
        XCTAssertEqual(short.applicability, .directWithCaveats)
        XCTAssertTrue(short.applicabilityNotes.contains { $0.contains("shorter than the claim") })
        // Qualifiers carry the context a single label would hide.
        let codes = Set(a.qualifiers.map(\.code))
        for code in ["industry_involvement", "small_trials", "population_narrower", "risk_of_bias",
                     "no_between_group_result", "registrations", "coverage", "extraction_unreviewed",
                     "preclinical_not_counted", "indirect_not_counted"] {
            XCTAssertTrue(codes.contains(code), code)
        }
        XCTAssertEqual(a.registrations?.withPostedResults, 0)
    }

    func testEveryCountedStudyIsTraceableToASource() {
        let a = assessor.assess(claimId: "collagen-oral-skin-elasticity")
        for s in a.appraisals {
            XCTAssertTrue(s.identifiers.contains { $0.kind == "pmid" && $0.url.hasPrefix("https://pubmed.ncbi.nlm.nih.gov/") }, s.studyId)
            XCTAssertFalse(s.passages.isEmpty, s.studyId)
        }
    }

    // MARK: Matching compound, formulation, route and endpoint

    func testOralEvidenceDoesNotTransferToAnInjectableClaim() {
        let a = assessor.assess(claim: collagenClaim(route: .subcutaneousInjection), retrieval: completedRetrieval,
                                studies: bundle.studies)
        XCTAssertNotEqual(a.status, .supports)
        XCTAssertNotEqual(a.status, .mixed)
        XCTAssertEqual(a.status, .noRelevantEvidenceFound)
        XCTAssertTrue(a.appraisals.filter { $0.species == .human }.allSatisfy { $0.applicability == .notApplicable })
        XCTAssertTrue(a.appraisals.contains { $0.applicabilityNotes.contains { $0.hasPrefix("Route differs") } })
    }

    func testDifferentCompoundIsNotEquated() {
        let a = assessor.assess(claim: collagenClaim(substance: "bpc_157"), retrieval: completedRetrieval,
                                studies: bundle.studies)
        XCTAssertEqual(a.status, .noRelevantEvidenceFound)
        XCTAssertEqual(a.counts.supports, 0)
    }

    func testDifferentFormulationIsNotApplicable() {
        let a = assessor.assess(claim: collagenClaim(formulation: "undenatured_type_ii_collagen"),
                                retrieval: completedRetrieval, studies: bundle.studies)
        XCTAssertEqual(a.status, .noRelevantEvidenceFound)
        XCTAssertTrue(a.appraisals.allSatisfy { $0.applicability == .notApplicable })
    }

    func testDifferentEndpointIsNotApplicable() {
        // An RCT about collagen does not support every claim about collagen.
        let a = assessor.assess(claim: collagenClaim(endpoint: "skin_hydration"), retrieval: completedRetrieval,
                                studies: bundle.studies)
        XCTAssertEqual(a.status, .noRelevantEvidenceFound)
        XCTAssertTrue(a.appraisals.allSatisfy { $0.applicabilityNotes.contains("Did not report skin hydration.") })
    }

    // MARK: Evidence types

    func testRegistrationWithoutResultsIsNeverEvidence() {
        let reg = study("reg", design: .trialRegistration, resultsAvailable: false)
        let a = assessor.assess(claim: collagenClaim(), retrieval: completedRetrieval, studies: [reg])
        XCTAssertEqual(a.appraisals.first?.contribution, .noResults)
        XCTAssertEqual(a.status, .noRelevantEvidenceFound)
        XCTAssertNotEqual(a.track2.verdict, "rct_supported")
    }

    func testAnimalOnlyEvidenceIsPreclinical() {
        let a = assessor.assess(claim: collagenClaim(), retrieval: completedRetrieval,
                                studies: [study("mouse", design: .animalStudy, species: .animal)])
        XCTAssertEqual(a.status, .preclinicalOnly)
        XCTAssertEqual(a.track2.verdict, "animal_only")
    }

    func testNullResultIsNotAContradiction() {
        let null = study("null", direction: .noSignificantDifference, n: 40)
        let a = assessor.assess(claim: collagenClaim(), retrieval: completedRetrieval, studies: [null])
        XCTAssertEqual(a.status, .inconclusive)
        XCTAssertEqual(a.counts.nullResults, 1)
        XCTAssertEqual(a.counts.against, 0)
        // Only an informative null (adequately powered / precise) counts against the claim.
        let powered = study("powered", direction: .noSignificantDifference, nullIsInformative: true)
        XCTAssertEqual(assessor.assess(claim: collagenClaim(), retrieval: completedRetrieval, studies: [powered]).status,
                       .against)
    }

    func testOneNonSupportingStudyMakesItMixedRegardlessOfCounts() {
        let studies = (1...8).map { study("s\($0)") } + [study("worse", direction: .worsened)]
        let a = assessor.assess(claim: collagenClaim(), retrieval: completedRetrieval, studies: studies)
        XCTAssertEqual(a.status, .mixed)
        XCTAssertEqual(a.counts.supports, 8)
        XCTAssertEqual(a.counts.against, 1)
    }

    func testOnlySupportingStudiesSupport() {
        let a = assessor.assess(claim: collagenClaim(), retrieval: completedRetrieval, studies: [study("a"), study("b")])
        XCTAssertEqual(a.status, .supports)
    }

    func testWithinGroupResultsDoNotSupport() {
        let a = assessor.assess(claim: collagenClaim(), retrieval: completedRetrieval,
                                studies: [study("pre-post", comparison: .withinGroupOnly)])
        XCTAssertEqual(a.appraisals.first?.contribution, .uninformative)
        XCTAssertEqual(a.status, .noRelevantEvidenceFound)
    }

    func testIndirectEvidenceIsUsedOnlyWhenNothingDirectExists() {
        let combo = study("combo", coInterventions: ["vitamin C"])
        let indirectOnly = assessor.assess(claim: collagenClaim(), retrieval: completedRetrieval, studies: [combo])
        XCTAssertEqual(indirectOnly.status, .supports)
        XCTAssertTrue(indirectOnly.qualifiers.contains { $0.code == "indirect_only" })
        XCTAssertTrue(indirectOnly.headline.contains("related products only"))
        let withDirect = assessor.assess(claim: collagenClaim(), retrieval: completedRetrieval,
                                         studies: [combo, study("direct", direction: .noSignificantDifference)])
        XCTAssertEqual(withDirect.status, .inconclusive)
        XCTAssertFalse(withDirect.appraisals.first { $0.studyId == "combo" }!.counted)
    }

    func testClaimedDirectionIsReadAgainstTheEndpoint() {
        // A study reporting improved elasticity contradicts a claim that elasticity decreases.
        let a = assessor.assess(claim: collagenClaim(direction: .decrease), retrieval: completedRetrieval,
                                studies: [study("x")])
        XCTAssertEqual(a.status, .against)
    }

    // MARK: Operational states are not verdicts

    func testRetrievalFailureIsNotAssessedNotNoEvidence() {
        let failed = RetrievalRecord(status: .failed, retrievedAt: "2026-11-29T00:00:00Z",
                                     searches: [SearchRecord(source: "pubmed", parameters: [:], status: "failed",
                                                             hitCount: nil, retrievedCount: 0, truncated: false,
                                                             error: "ConnectionError: offline")],
                                     problems: [])
        let a = assessor.assess(claim: collagenClaim(), retrieval: failed, studies: [])
        XCTAssertEqual(a.status, .notAssessed)
        XCTAssertNotEqual(a.status, .noRelevantEvidenceFound)
        XCTAssertEqual(a.operationalErrors, ["pubmed: ConnectionError: offline"])
        XCTAssertNil(a.track2.verdict, "operational errors must never be exported as no_evidence_found")
    }

    func testPartialRetrievalCannotConcludeAbsence() {
        let partial = RetrievalRecord(status: .partial, retrievedAt: nil,
                                      searches: [SearchRecord(source: "europepmc", parameters: [:], status: "failed",
                                                              hitCount: nil, retrievedCount: 0, truncated: false,
                                                              error: "ApiError: 503")],
                                      problems: [])
        let empty = assessor.assess(claim: collagenClaim(), retrieval: partial, studies: [])
        XCTAssertEqual(empty.status, .notAssessed)
        let withEvidence = assessor.assess(claim: collagenClaim(), retrieval: partial, studies: [study("a")])
        XCTAssertEqual(withEvidence.status, .supports)
        XCTAssertTrue(withEvidence.qualifiers.contains { $0.code == "retrieval_partial" })
        XCTAssertTrue(withEvidence.operationalErrors.contains { $0.contains("europepmc") })
    }

    func testMissingRetrievalIsNotAssessed() {
        let a = assessor.assess(claim: collagenClaim(), retrieval: .notPerformed, studies: [])
        XCTAssertEqual(a.status, .notAssessed)
    }

    func testUncuratedClaimIsNotAssessedEvenAfterCompletedRetrieval() {
        let wrinkles = collagenClaim(endpoint: "skin_wrinkles", direction: .decrease)
        let a = assessor.assess(claim: wrinkles, retrieval: completedRetrieval, studies: [], curation: .notStarted)
        XCTAssertEqual(a.status, .notAssessed)
        XCTAssertNotEqual(a.status, .noRelevantEvidenceFound)
        XCTAssertEqual(a.headline,
                       "Not assessed. 1 record was retrieved for this claim but has not been extracted and reviewed yet.")
        XCTAssertEqual(a.retrieval, completedRetrieval)
        XCTAssertTrue(a.operationalErrors.isEmpty, "not curated is not a retrieval problem")
        XCTAssertTrue(a.qualifiers.contains { $0.code == "not_curated" && $0.text.contains("pubmed 1") })
        XCTAssertNil(a.track2.verdict, "an uncurated claim is never exported as no_evidence_found")
        // The same empty study list after curation is a finding.
        XCTAssertEqual(assessor.assess(claim: wrinkles, retrieval: completedRetrieval, studies: []).status,
                       .noRelevantEvidenceFound)
        // An unknown curation state is not curated, whatever studies are passed.
        XCTAssertEqual(assessor.assess(claim: wrinkles, retrieval: completedRetrieval,
                                       studies: [study("a", endpoint: "skin_wrinkles")], curation: .unknown).status,
                       .notAssessed)
        // A failed retrieval still reports the failure first.
        let failed = RetrievalRecord(status: .failed, retrievedAt: nil, searches: [], problems: ["pubmed: offline"])
        let f = assessor.assess(claim: wrinkles, retrieval: failed, studies: [], curation: .notStarted)
        XCTAssertEqual(f.status, .notAssessed)
        XCTAssertTrue(f.headline.contains("retrieval failed"))
    }

    func testBundledWrinkleClaimIsNotAssessedUntilCurated() throws {
        let claim = try XCTUnwrap(bundle.claim("collagen-oral-facial-wrinkles"))
        XCTAssertEqual(claim.curationStatus, .notStarted)
        XCTAssertEqual(claim.retrieval.status, .completed)
        let a = assessor.assess(claimId: claim.id)
        XCTAssertEqual(a.status, .notAssessed)
        XCTAssertNotEqual(a.status, .noRelevantEvidenceFound)
        XCTAssertEqual(a.retrieval, claim.retrieval)
        let n = claim.retrieval.searches.reduce(0) { $0 + $1.retrievedCount }
        XCTAssertGreaterThan(n, 0)
        XCTAssertEqual(a.headline,
                       "Not assessed. \(n) records were retrieved for this claim but have not been extracted and reviewed yet.")
        XCTAssertTrue(a.appraisals.isEmpty)
        XCTAssertTrue(a.operationalErrors.isEmpty)
        XCTAssertEqual(a.coverage?.curatedStudies, 0)
        XCTAssertNil(a.track2.verdict)
        XCTAssertTrue(a.track2.note.contains("status=not_assessed"))
        // The comparison engine reports the same.
        XCTAssertEqual(ClaimComparisonEngine(bundle: bundle).assessLiterature(claimId: claim.id).status, .notAssessed)
    }

    func testVagueClaimIsTooVague() {
        let a = assessor.assess(claimId: "collagen-vague-skin-health")
        XCTAssertEqual(a.status, .claimTooVague)
        XCTAssertEqual(a.track2.verdict, "not_a_factual_claim")
        XCTAssertFalse(a.limitations.isEmpty)
    }

    func testSyntheticClaimIsNeverAssessedAgainstLiterature() {
        let engine = ClaimComparisonEngine(bundle: bundle)
        let a = engine.assessLiterature(claimId: SyntheticDemo.restingHeartRateClaim.id)
        XCTAssertEqual(a.status, .notAssessed)
        XCTAssertNil(a.track2.verdict)
    }

    func testUnknownClaimIsNotAssessed() {
        let a = assessor.assess(claimId: "no-such-claim")
        XCTAssertEqual(a.status, .notAssessed)
        XCTAssertFalse(a.operationalErrors.isEmpty)
    }
}
