import Foundation

/// The subsystem's main entry point.
///
///     let engine = try ClaimComparisonEngine.bundled()
///     let report = engine.compare(request)          // claim + exposure + observations
///     let literature = engine.assessLiterature(claimId: "collagen-oral-skin-elasticity")
///
/// Everything runs locally. Personal observations are never sent anywhere.
public struct ClaimComparisonEngine: Sendable {
    public let bundle: EvidenceBundle

    public init(bundle: EvidenceBundle) {
        self.bundle = bundle
    }

    public static func bundled() throws -> ClaimComparisonEngine {
        ClaimComparisonEngine(bundle: try EvidenceBundle.loadBundled())
    }

    /// Claims the app can offer: every bundle claim plus the clearly labelled synthetic demo claims.
    public var availableClaims: [ClaimSpec] { bundle.claims.map(\.spec) + SyntheticDemo.claims }

    public func claim(_ id: String) -> ClaimSpec? {
        bundle.claim(id)?.spec ?? SyntheticDemo.claims.first { $0.id == id }
    }

    /// Literature assessment only. Works without any personal data.
    public func assessLiterature(claimId: String) -> LiteratureAssessment {
        if bundle.claim(claimId) == nil, let synthetic = SyntheticDemo.claims.first(where: { $0.id == claimId }) {
            return LiteratureAssessor(bundle: bundle).assess(claim: synthetic, retrieval: .notPerformed, studies: [])
        }
        return LiteratureAssessor(bundle: bundle).assess(claimId: claimId)
    }

    /// Measurement compatibility only.
    public func measurementCompatibility(claimId: String, metricsWithData: Set<MetricID>) -> MeasurementCompatibility {
        let spec = claim(claimId)
        let endpointId = spec?.endpoint?.endpointId
        return MeasurementCompatibilityEvaluator.evaluate(endpointId: endpointId,
                                                          endpoint: endpointId.flatMap(bundle.endpoint),
                                                          metricsWithData: metricsWithData)
    }

    /// All three conclusions for one request, kept separate.
    public func compare(_ request: ComparisonRequest, now: Date = Date()) -> ClaimComparisonReport {
        guard let spec = claim(request.claimId) else {
            return unknownClaimReport(request, now: now)
        }
        let literature = assessLiterature(claimId: spec.id)
        let metricsWithData = Set(request.observations.map(\.metric))
        let endpoint = spec.endpoint.flatMap { bundle.endpoint($0.endpointId) }
        let measurement = MeasurementCompatibilityEvaluator.evaluate(
            endpointId: spec.endpoint?.endpointId, endpoint: endpoint, metricsWithData: metricsWithData)
        let personal = ObservationAnalyzer.analyze(claim: spec, endpoint: endpoint, compatibility: measurement,
                                                   request: request)
        var notices = [
            "Three separate results: what the studies found, whether your data can measure the claim, and what changed in your data. They are not combined into a score.",
            "Informational only. Not medical advice.",
        ]
        if spec.isSynthetic {
            notices.insert("SYNTHETIC DEMO: this claim and its observations are invented to show the calculation. They say nothing about any real compound.", at: 0)
        }
        if request.observations.contains(where: { $0.provenance.origin == .syntheticFixture }) && !spec.isSynthetic {
            notices.insert("The observations in this report are synthetic test data, not real measurements.", at: 0)
        }
        return ClaimComparisonReport(
            schemaVersion: PeptideEvidenceVersion.contracts, analysisVersion: PeptideEvidenceVersion.analysis,
            evidenceBundleVersion: bundle.bundleVersion, generatedAt: now,
            claim: ClaimSummary(id: spec.id, text: spec.text, isSynthetic: spec.isSynthetic, compound: spec.compound,
                                endpointLabel: endpoint?.label),
            literature: literature, measurement: measurement, personal: personal, notices: notices)
    }

    func unknownClaimReport(_ request: ComparisonRequest, now: Date) -> ClaimComparisonReport {
        let literature = LiteratureAssessor(bundle: bundle).assess(claimId: request.claimId)
        let measurement = MeasurementCompatibilityEvaluator.evaluate(endpointId: nil, endpoint: nil, metricsWithData: [])
        let personal = PersonalObservationResult(
            status: .notComparable, framing: .none, headline: "Cannot be compared: unknown claim \(request.claimId).",
            metric: nil, basis: nil, windows: nil, baseline: nil, followUp: nil, change: nil, context: [], checks: [],
            reasons: ["Claim \(request.claimId) is not in the evidence bundle."], missingInputs: ["A known claim id"],
            sources: nil, excludedSamples: [:], limitations: ObservationAnalyzer.standardLimitations,
            policy: request.policy ?? .default)
        return ClaimComparisonReport(
            schemaVersion: PeptideEvidenceVersion.contracts, analysisVersion: PeptideEvidenceVersion.analysis,
            evidenceBundleVersion: bundle.bundleVersion, generatedAt: now,
            claim: ClaimSummary(id: request.claimId, text: "", isSynthetic: false,
                                compound: CompoundIdentity(substanceId: "unknown", formulation: "unspecified", route: .unspecified),
                                endpointLabel: nil),
            literature: literature, measurement: measurement, personal: personal,
            notices: ["Unknown claim id."])
    }
}
