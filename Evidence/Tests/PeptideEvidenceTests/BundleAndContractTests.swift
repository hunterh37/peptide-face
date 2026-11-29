import XCTest
@testable import PeptideEvidence

final class BundleAndContractTests: XCTestCase {
    func testBundledEvidenceLoadsAndIsVersioned() throws {
        let b = try bundled()
        XCTAssertEqual(b.schemaVersion, "1.0.0")
        XCTAssertTrue(b.contentHash.hasPrefix("sha256:"))
        XCTAssertTrue(b.bundleVersion.hasPrefix(String(b.generatedAt.prefix(10))))
        XCTAssertEqual(b.generator.starterCommit, "6db89675784e4aff02e4c6ada758a9070534c54c")
        XCTAssertNotNil(b.claim("collagen-oral-skin-elasticity"))
        XCTAssertNotNil(b.endpoint("skin_elasticity"))
    }

    func testEveryStudyIsSourcedAndMarkedUnreviewed() throws {
        for s in try bundled().studies {
            XCTAssertTrue(s.identifiers.contains { $0.kind == "pmid" }, s.id)
            XCTAssertFalse(s.supportingPassages.isEmpty, s.id)
            XCTAssertTrue(s.supportingPassages.allSatisfy { !$0.quote.isEmpty }, s.id)
            XCTAssertEqual(s.extraction.quoteCheck, "passed", s.id)
            XCTAssertFalse(s.extraction.humanReviewed, s.id)
            if let d = s.duration, d.reportedUnit != "day" {
                XCTAssertTrue(d.daysComputedByPipeline, "\(s.id): converted durations are labelled computed")
            }
        }
    }

    func testCollagenClaimKeepsCompoundFormulationAndRouteExplicit() throws {
        let claim = try XCTUnwrap(try bundled().claim("collagen-oral-skin-elasticity"))
        XCTAssertEqual(claim.compound, collagenOral)
        XCTAssertEqual(claim.endpoint, EndpointRef(endpointId: "skin_elasticity", claimedDirection: .increase))
        XCTAssertEqual(claim.timeHorizon?.minDays, 56)
        XCTAssertEqual(claim.retrieval.status, .completed)
        XCTAssertEqual(claim.retrieval.searches.map(\.source), ["pubmed", "europepmc", "clinicaltrials.gov"])
    }

    func testWrinkleClaimIsDefinedButNotCurated() throws {
        let b = try bundled()
        let claim = try XCTUnwrap(b.claim("collagen-oral-facial-wrinkles"))
        XCTAssertEqual(claim.compound, collagenOral)
        XCTAssertEqual(claim.endpoint, EndpointRef(endpointId: "skin_wrinkles", claimedDirection: .decrease))
        XCTAssertEqual(claim.timeHorizon?.minDays, 56)
        XCTAssertEqual(claim.timeHorizon?.maxDays, 84)
        XCTAssertEqual(claim.curation, .notStarted)
        XCTAssertTrue(claim.studyIds.isEmpty)
        XCTAssertEqual(claim.retrieval.searches.map(\.source), ["pubmed", "europepmc", "clinicaltrials.gov"])
        XCTAssertEqual(b.claim("collagen-oral-skin-elasticity")?.curationStatus, .curated)
    }

    func testSkinEndpointsGivePhotoMetricsTheirRoles() throws {
        let b = try bundled()
        func roles(_ id: String) throws -> [String: MetricRoleKind] {
            let e = try XCTUnwrap(b.endpoint(id), id)
            return Dictionary(uniqueKeysWithValues: e.metricRoles.map { ($0.metricId, $0.role) })
        }
        let wrinkles = try XCTUnwrap(b.endpoint("skin_wrinkles"))
        XCTAssertEqual(wrinkles.label, "Facial wrinkles")
        XCTAssertEqual(wrinkles.improvementDirection, .decrease)
        XCTAssertEqual(try roles("skin_wrinkles"), ["facial_wrinkle_index": .proxy, "facial_wrinkle_area": .context,
                                                    "facial_roughness_index": .context])
        XCTAssertEqual(try roles("skin_roughness"), ["facial_roughness_index": .proxy])
        XCTAssertEqual(try roles("skin_tone_unevenness"), ["facial_blotchiness_index": .proxy])
        // A photo index is never the study endpoint itself.
        for id in ["skin_wrinkles", "skin_roughness", "skin_tone_unevenness"] {
            XCTAssertFalse(try XCTUnwrap(b.endpoint(id)).metricRoles.contains { $0.role == .direct }, id)
        }
        let elasticity = try XCTUnwrap(b.endpoint("skin_elasticity"))
        XCTAssertTrue(elasticity.metricRoles.isEmpty)
        XCTAssertTrue(elasticity.notMeasurableExplanation?.contains("Photos cannot measure it") ?? false)
        XCTAssertTrue(elasticity.notMeasurableExplanation?.contains("Cutometer") ?? false)
    }

    func testBundlesWithoutTheCurationFieldStillLoad() throws {
        let data = try PEJSON.encoder().encode(try bundled())
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var claims = try XCTUnwrap(object["claims"] as? [[String: Any]])
        XCTAssertTrue(claims.contains { $0["curation"] as? String == "not_started" })
        for i in claims.indices { claims[i].removeValue(forKey: "curation") }
        object["claims"] = claims
        let old = try EvidenceBundle.decode(JSONSerialization.data(withJSONObject: object))
        // Older bundles shipped only curated claims.
        XCTAssertTrue(old.claims.allSatisfy { $0.curation == nil && $0.curationStatus == .curated })
        XCTAssertEqual(try JSONDecoder().decode([CurationStatus].self, from: Data(#"["in_review"]"#.utf8)), [.unknown])
    }

    func testUnsupportedSchemaIsRejected() throws {
        var b = try bundled()
        b.schemaVersion = "2.0.0"
        let data = try PEJSON.encoder().encode(b)
        XCTAssertThrowsError(try EvidenceBundle.decode(data)) { error in
            XCTAssertEqual(error as? EvidenceBundleError, .unsupportedSchema("2.0.0"))
        }
    }

    func testDanglingReferencesAreRejected() throws {
        var b = try bundled()
        b.claims[0].studyIds.append("no-such-study")
        XCTAssertThrowsError(try b.validate())
    }

    func testUnknownVocabularyDecodesConservatively() throws {
        let json = #"["future_design_type"]"#.data(using: .utf8)!
        XCTAssertEqual(try JSONDecoder().decode([StudyDesign].self, from: json), [.unknown])
        let comparison = #"["vs_something_new"]"#.data(using: .utf8)!
        XCTAssertEqual(try JSONDecoder().decode([FindingComparison].self, from: comparison), [.notStated])
        XCTAssertFalse(FindingComparison.notStated.isBetweenGroup, "unknown comparisons never count as support")
    }

    func testRequestAndReportRoundTripThroughJSON() throws {
        let engine = ClaimComparisonEngine(bundle: try bundled())
        let request = SyntheticDemo.request(scenario: .clearDecrease)
        let decodedRequest = try PEJSON.decoder().decode(ComparisonRequest.self, from: PEJSON.encoder().encode(request))
        XCTAssertEqual(decodedRequest.observations, request.observations)
        XCTAssertEqual(decodedRequest.exposure, request.exposure)
        let report = engine.compare(request, now: date("2026-11-29T12:00:00Z"))
        let data = try PEJSON.encoder().encode(report)
        let decoded = try PEJSON.decoder().decode(ClaimComparisonReport.self, from: data)
        XCTAssertEqual(try PEJSON.encoder().encode(decoded), data)
        XCTAssertEqual(decoded.schemaVersion, PeptideEvidenceVersion.contracts)
        XCTAssertEqual(decoded.analysisVersion, PeptideEvidenceVersion.analysis)
        XCTAssertEqual(decoded.evidenceBundleVersion, engine.bundle.bundleVersion)
    }

    func testDatesWithAndWithoutFractionalSecondsDecode() {
        XCTAssertNotNil(PEJSON.parseDate("2026-11-10T06:00:00Z"))
        XCTAssertNotNil(PEJSON.parseDate("2026-11-10T06:00:00.123-05:00"))
        XCTAssertNil(PEJSON.parseDate("10/11/2026"))
    }

    func testTrack2ExportUsesOnlyStarterVerdicts() throws {
        let starter: Set<String> = ["rct_supported", "human_uncontrolled", "animal_only", "contradicted",
                                    "no_evidence_found", "not_a_factual_claim"]
        let engine = ClaimComparisonEngine(bundle: try bundled())
        for claim in engine.bundle.claims {
            if let v = engine.assessLiterature(claimId: claim.id).track2.verdict {
                XCTAssertTrue(starter.contains(v), v)
            }
        }
    }

    func testThreeConclusionsStaySeparate() throws {
        // The report has no field that merges literature, measurement and personal results.
        let engine = ClaimComparisonEngine(bundle: try bundled())
        let report = engine.compare(SyntheticDemo.request(scenario: .clearDecrease))
        let object = try JSONSerialization.jsonObject(with: PEJSON.encoder().encode(report)) as! [String: Any]
        XCTAssertEqual(Set(object.keys), ["schemaVersion", "analysisVersion", "evidenceBundleVersion", "generatedAt",
                                          "claim", "literature", "measurement", "personal", "notices"])
    }
}
