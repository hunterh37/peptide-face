import Foundation

/// Deterministic assessment of a claim against the structured studies in the bundle.
///
/// Rules (documented in Evidence/README.md, "Literature assessment rules"):
///  1. Applicability. A study counts only if it matches the claim's compound, formulation,
///     route and endpoint and compares against no treatment (placebo, untreated or pooled
///     controls). Narrower populations or shorter durations are caveats, not exclusions.
///     Multi-ingredient products and syntheses pooling several routes are "indirect" and are
///     counted only when no direct evidence exists.
///  2. Contribution. Only human results with a between-group comparison for the claim's
///     endpoint are informative. "No significant difference" is a null result, not a
///     contradiction, unless the source reports adequate power or precision.
///     Animal and laboratory studies are listed as preclinical and never counted as human
///     evidence. Registrations without results are never counted.
///  3. Status. supports = some support and nothing else; against = against without support;
///     mixed = support plus any null/against/mixed; inconclusive = only null/mixed.
///     Publication counts never decide the status: one informative non-supporting study is
///     enough to make it "mixed", and many supporting ones do not make it "supports" alone.
///  4. Operational state. Failed or missing retrieval gives "not_assessed", never
///     "no_relevant_evidence_found". So does a claim whose retrieved records nobody has extracted
///     yet (curation "not_started"), even after a completed search. Absence of evidence is only
///     reported after a completed search whose records were curated.
public struct LiteratureAssessor: Sendable {
    public let bundle: EvidenceBundle

    public init(bundle: EvidenceBundle) {
        self.bundle = bundle
    }

    /// Assess a claim that lives in the bundle.
    public func assess(claimId: String) -> LiteratureAssessment {
        guard let claim = bundle.claim(claimId) else {
            return notAssessed(claimId: claimId, retrieval: .notPerformed,
                               reason: "Claim \(claimId) is not in evidence bundle \(bundle.bundleVersion).",
                               operational: ["Unknown claim id \(claimId)."])
        }
        return assess(claim: claim.spec, retrieval: claim.retrieval, studies: bundle.studies(for: claim),
                      registrations: claim.registrations, coverage: claim.coverage,
                      excludedRecords: claim.excludedRecords, curation: claim.curationStatus)
    }

    /// Assess any claim against an explicit set of studies (used for synthetic claims and tests).
    /// `curation` other than `.curated` means the studies were never extracted: "not assessed".
    public func assess(claim: ClaimSpec, retrieval: RetrievalRecord, studies: [StudyRecord],
                       registrations: RegistrationSummary? = nil, coverage: Coverage? = nil,
                       excludedRecords: [ExcludedRecord] = [],
                       curation: CurationStatus = .curated) -> LiteratureAssessment {
        if !claim.assessable {
            let first = claim.vaguenessReasons.first ?? "It names no checkable outcome."
            var a = base(claim.id, .claimTooVague, retrieval, headline: "Too vague to check. \(first)")
            a.limitations = claim.vaguenessReasons
            a.track2 = track2(status: .claimTooVague, counted: [], qualifiers: [])
            return a
        }
        if claim.isSynthetic {
            return notAssessed(claimId: claim.id, retrieval: retrieval,
                               reason: "This is a synthetic demonstration claim. No literature exists for it by design.",
                               operational: [])
        }
        switch retrieval.status {
        case .failed:
            let errors = retrieval.searches.compactMap { s in s.error.map { "\(s.source): \($0)" } } + retrieval.problems
            return notAssessed(claimId: claim.id, retrieval: retrieval,
                               reason: "Evidence retrieval failed, so the literature was not assessed. This is a technical problem, not a finding about the claim.",
                               operational: errors.isEmpty ? ["Retrieval failed."] : errors)
        case .notPerformed:
            return notAssessed(claimId: claim.id, retrieval: retrieval,
                               reason: "No evidence retrieval has been run for this claim.",
                               operational: ["No retrieval snapshot for this claim."])
        case .completed, .partial:
            break
        }
        if curation != .curated {
            return notCurated(claimId: claim.id, retrieval: retrieval, registrations: registrations,
                              coverage: coverage)
        }
        guard let endpointRef = claim.endpoint, let endpoint = bundle.endpoint(endpointRef.endpointId) else {
            return notAssessed(claimId: claim.id, retrieval: retrieval,
                               reason: "The claim's endpoint is not in the endpoint catalogue.",
                               operational: ["Unknown endpoint \(claim.endpoint?.endpointId ?? "none")."])
        }

        var appraisals = studies.map { appraise($0, claim: claim, endpointRef: endpointRef, endpoint: endpoint) }
        let informative: Set<StudyContribution> = [.supports, .against, .nullResult, .mixed]
        let isPrimary: (StudyAppraisal) -> Bool = {
            ($0.applicability == .direct || $0.applicability == .directWithCaveats) && $0.species == .human
        }
        let primaryInformative = appraisals.contains { isPrimary($0) && informative.contains($0.contribution) }
        let usingIndirect = !primaryInformative && appraisals.contains {
            $0.applicability == .indirect && $0.species == .human && informative.contains($0.contribution)
        }
        for i in appraisals.indices {
            let a = appraisals[i]
            let eligible = usingIndirect ? (a.applicability == .indirect && a.species == .human) : isPrimary(a)
            appraisals[i].counted = eligible && informative.contains(a.contribution)
        }
        let counted = appraisals.filter(\.counted)
        var counts = EvidenceCounts()
        for a in appraisals {
            switch a.contribution {
            case .supports where a.counted: counts.supports += 1
            case .against where a.counted: counts.against += 1
            case .nullResult where a.counted: counts.nullResults += 1
            case .mixed where a.counted: counts.mixed += 1
            case .uninformative: counts.uninformative += 1
            case .preclinical: counts.preclinical += 1
            case .noResults: counts.noResults += 1
            case .notCounted: counts.notApplicable += 1
            default: break
            }
            if a.applicability == .indirect && !a.counted && a.species == .human { counts.indirect += 1 }
        }

        let status: LiteratureStatus
        let s = counts.supports, ag = counts.against, n = counts.nullResults, m = counts.mixed
        var operational: [String] = []
        if s + ag + n + m == 0 {
            let preclinical = appraisals.contains { $0.contribution == .preclinical }
            if preclinical {
                status = .preclinicalOnly
            } else if retrieval.status == .completed {
                status = .noRelevantEvidenceFound
            } else {
                status = .notAssessed
                operational.append("Retrieval was incomplete, so the absence of applicable evidence cannot be concluded.")
            }
        } else if s > 0 && ag + n + m == 0 {
            status = .supports
        } else if ag > 0 && s == 0 {
            status = .against
        } else if s > 0 {
            status = .mixed
        } else {
            status = .inconclusive
        }
        operational.append(contentsOf: partialRetrievalDetails(retrieval))

        let qualifiers = makeQualifiers(claim: claim, endpoint: endpoint, appraisals: appraisals, counted: counted,
                                        usingIndirect: usingIndirect, retrieval: retrieval,
                                        registrations: registrations, coverage: coverage)
        var a = base(claim.id, status, retrieval,
                     headline: headline(status, endpoint: endpoint, counts: counts, counted: counted,
                                        usingIndirect: usingIndirect, retrieval: retrieval))
        a.operationalErrors = operational
        a.counts = counts
        a.appraisals = appraisals.sorted { ($0.counted ? 0 : 1, $0.studyId) < ($1.counted ? 0 : 1, $1.studyId) }
        a.highestCountedDesign = counted.map(\.design).max { $0.rank < $1.rank }
        a.qualifiers = qualifiers
        a.registrations = registrations
        a.coverage = coverage
        a.excludedRecords = excludedRecords
        a.limitations = [
            "Trial results compare the average of a treated group with a control group. They do not predict what any one person will experience.",
            "Study extractions were proposed by an AI assistant and checked mechanically against verbatim source text; a person has not reviewed them yet.",
        ]
        a.track2 = track2(status: status, counted: counted, qualifiers: qualifiers)
        return a
    }

    // MARK: Applicability and contribution

    func appraise(_ s: StudyRecord, claim: ClaimSpec, endpointRef: EndpointRef,
                  endpoint: EndpointDefinition) -> StudyAppraisal {
        var applicability = Applicability.direct
        var notes: [String] = []
        func limit(_ level: Applicability, _ note: String) {
            notes.append(note)
            if level.severity > applicability.severity { applicability = level }
        }

        let iv = s.intervention
        if iv.substanceId != claim.compound.substanceId {
            limit(.notApplicable, "Studied a different compound (\(iv.substanceId.replacingOccurrences(of: "_", with: " "))).")
        }
        if claim.compound.route.isKnown {
            if iv.route == .mixed {
                limit(.indirect, "Pools several routes of administration.")
            } else if iv.route != claim.compound.route {
                limit(.notApplicable, "Route differs: the study gave it \(iv.route.label); the claim is about \(claim.compound.route.label).")
            }
        }
        if claim.compound.formulationIsKnown && iv.formulation != claim.compound.formulation
            && iv.substanceId == claim.compound.substanceId {
            limit(.notApplicable, "Formulation differs (\(iv.formulation.replacingOccurrences(of: "_", with: " "))).")
        }
        if !iv.coInterventions.isEmpty {
            limit(.indirect, "Combined with \(iv.coInterventions.joined(separator: ", ")), so the compound's own effect cannot be separated.")
        }
        let outcome = s.outcome(for: endpoint.id)
        if outcome == nil {
            limit(.notApplicable, "Did not report \(endpoint.label.lowercased()).")
        }
        if s.comparator == .activeComparator {
            limit(.notApplicable, "Compared against another active product, so it cannot test the compound against no treatment.")
        }
        if let pop = claim.population {
            if (pop.sex == .any || pop.sex == .mixed) && (s.population.sex == .female || s.population.sex == .male) {
                limit(.directWithCaveats, "Enrolled only \(s.population.sex == .female ? "women" : "men"); the claim is about \(pop.description.lowercased()).")
            }
            if let cMin = pop.ageMin, let sMax = s.population.ageMax, sMax < cMin {
                limit(.notApplicable, "Participants were younger than the claim's population.")
            }
            if let cMax = pop.ageMax, let sMin = s.population.ageMin, sMin > cMax {
                limit(.notApplicable, "Participants were older than the claim's population.")
            }
            if s.population.healthStatus == "mixed" {
                limit(.directWithCaveats, "Included people with chronic disease as well as healthy volunteers.")
            }
        }
        if let minDays = claim.timeHorizon?.minDays, let d = s.duration?.days, d < minDays {
            limit(.directWithCaveats, "Lasted \(d) days, shorter than the claim's \(minDays)-day horizon.")
        }

        let contribution: StudyContribution
        var effectKind = "none"
        var summary = outcome?.resultSummary ?? "No result for \(endpoint.label.lowercased())."
        if applicability == .notApplicable {
            contribution = .notCounted
        } else if s.species != .human {
            contribution = .preclinical
            summary = "Preclinical (\(s.design.label)): \(summary)"
        } else if s.design == .trialRegistration || !s.resultsAvailable {
            contribution = .noResults
            summary = "Registered study without results: not evidence of an effect."
        } else if let o = outcome {
            if !o.comparison.isBetweenGroup {
                contribution = .uninformative
                effectKind = o.comparison == .withinGroupOnly ? "within_group" : "none"
            } else {
                effectKind = "between_group"
                let favoursClaim = endpointRef.claimedDirection == endpoint.improvementDirection
                switch o.direction {
                case .improved: contribution = favoursClaim ? .supports : .against
                case .worsened: contribution = favoursClaim ? .against : .supports
                case .noSignificantDifference: contribution = o.nullIsInformative ? .against : .nullResult
                case .mixed: contribution = .mixed
                case .unclear: contribution = .uninformative
                }
            }
        } else {
            contribution = .notCounted
        }

        return StudyAppraisal(
            studyId: s.id, citation: s.citation, title: s.title, design: s.design, species: s.species,
            applicability: applicability, applicabilityNotes: notes, contribution: contribution, counted: false,
            findingSummary: summary, effectKind: effectKind, reportedEffect: outcome?.effect,
            sampleSize: s.population.n, durationDays: s.duration?.days,
            industryInvolvement: s.funding.industryInvolvement, fundingStatement: s.funding.statement,
            riskOfBiasStatement: s.riskOfBias.status == "reported_by_source" ? s.riskOfBias.statement : nil,
            identifiers: s.identifiers,
            passages: s.supportingPassages.filter { $0.field.hasPrefix("outcomes") || $0.field == "design" },
            humanReviewed: s.extraction.humanReviewed)
    }

    // MARK: Qualifiers and wording

    func makeQualifiers(claim: ClaimSpec, endpoint: EndpointDefinition, appraisals: [StudyAppraisal],
                        counted: [StudyAppraisal], usingIndirect: Bool, retrieval: RetrievalRecord,
                        registrations: RegistrationSummary?, coverage: Coverage?) -> [Qualifier] {
        var q: [Qualifier] = []
        if retrieval.status == .partial {
            q.append(.init(code: "retrieval_partial",
                           text: "Evidence retrieval was incomplete, so relevant studies may be missing."))
        }
        if usingIndirect {
            q.append(.init(code: "indirect_only",
                           text: "No study tested this exact product type alone; the assessment relies on related products."))
        }
        let supporting = counted.filter { $0.contribution == .supports }
        if !supporting.isEmpty {
            let industry = supporting.filter { $0.industryInvolvement == .yes }.count
            let unknown = supporting.filter { $0.industryInvolvement == .notReported || $0.industryInvolvement == .unclear }.count
            if industry + unknown > 0 {
                q.append(.init(code: "industry_involvement",
                               text: "Industry involvement is reported for \(industry) of \(supporting.count) supporting \(plural(supporting.count, "study", "studies")) and was not reported or unclear for \(unknown)."))
            }
            let trials = supporting.filter { $0.design == .randomizedControlledTrial }
            let small = trials.filter { ($0.sampleSize ?? 0) < 100 }.count
            if small > 0 {
                q.append(.init(code: "small_trials",
                               text: "\(small) of \(trials.count) supporting \(plural(trials.count, "trial", "trials")) enrolled fewer than 100 people or did not report their size."))
            }
        }
        let humanPrimary = counted.filter { !$0.design.isEvidenceSynthesis }
        let womenOnly = humanPrimary.filter { $0.applicabilityNotes.contains { $0.hasPrefix("Enrolled only women") } }.count
        if womenOnly > 0 {
            q.append(.init(code: "population_narrower",
                           text: "\(womenOnly) of \(humanPrimary.count) counted \(plural(humanPrimary.count, "trial", "trials")) enrolled only women, while the claim is about \(claim.population?.description.lowercased() ?? "everyone")."))
        }
        let short = counted.filter { $0.applicabilityNotes.contains { $0.contains("shorter than the claim") } }.count
        if short > 0 {
            q.append(.init(code: "shorter_duration", text: "\(short) counted \(plural(short, "study was", "studies were")) shorter than the claim's time horizon."))
        }
        let bias = counted.compactMap(\.riskOfBiasStatement)
        if !bias.isEmpty {
            q.append(.init(code: "risk_of_bias",
                           text: "Evidence reviews report risk-of-bias concerns: " + bias.joined(separator: " ")))
        }
        let uninformative = appraisals.filter { $0.contribution == .uninformative }
        if !uninformative.isEmpty {
            q.append(.init(code: "no_between_group_result",
                           text: "\(uninformative.count) applicable \(plural(uninformative.count, "study", "studies")) measured \(endpoint.label.lowercased()) but reported no between-group result for it (\(uninformative.map(\.citation).joined(separator: "; ")))."))
        }
        let indirectNotCounted = appraisals.filter { $0.applicability == .indirect && !$0.counted && $0.species == .human }
        if !indirectNotCounted.isEmpty {
            q.append(.init(code: "indirect_not_counted",
                           text: "\(indirectNotCounted.count) \(plural(indirectNotCounted.count, "study", "studies")) of related products (for example multi-ingredient drinks) \(plural(indirectNotCounted.count, "was", "were")) listed but not counted."))
        }
        let preclinical = appraisals.filter { $0.contribution == .preclinical }
        if !preclinical.isEmpty {
            q.append(.init(code: "preclinical_not_counted",
                           text: "\(preclinical.count) animal or laboratory \(plural(preclinical.count, "study was", "studies were")) found; \(plural(preclinical.count, "it is", "they are")) not evidence of an effect in people."))
        }
        if let r = registrations {
            q.append(.init(code: "registrations",
                           text: "\(r.matched) trial \(plural(r.matched, "registration", "registrations")) matched the registry search; \(r.withPostedResults) \(plural(r.withPostedResults, "has", "have")) posted results. Registrations without results are not counted."))
        }
        if let c = coverage {
            q.append(.init(code: "coverage", text: c.note))
        }
        if appraisals.contains(where: { !$0.humanReviewed }) {
            q.append(.init(code: "extraction_unreviewed",
                           text: "Study details were extracted by an AI assistant and checked against verbatim quotes; they have not been reviewed by a person."))
        }
        return q
    }

    func headline(_ status: LiteratureStatus, endpoint: EndpointDefinition, counts: EvidenceCounts,
                  counted: [StudyAppraisal], usingIndirect: Bool, retrieval: RetrievalRecord) -> String {
        let label = endpoint.label.lowercased()
        let others = counted.filter { $0.contribution != .supports }.map(\.citation)
        let basis = usingIndirect ? " (related products only)" : ""
        switch status {
        case .supports:
            return "Supported\(basis): \(counts.supports) controlled \(plural(counts.supports, "study reports", "studies report")) better \(label) than control, and none of the counted studies points elsewhere."
        case .mixed:
            return "Mixed\(basis): \(counts.supports) controlled \(plural(counts.supports, "study reports", "studies report")) better \(label) than control, but \(others.count) \(plural(others.count, "does", "do")) not support it (\(others.joined(separator: "; ")))."
        case .against:
            return "Against\(basis): controlled studies do not show the claimed change in \(label)."
        case .inconclusive:
            return "Inconclusive\(basis): human studies exist, but none shows a clear effect on \(label)."
        case .preclinicalOnly:
            return "Only animal or laboratory studies match this claim; that does not show an effect in people."
        case .noRelevantEvidenceFound:
            let sources = retrieval.searches.map(\.source).joined(separator: ", ")
            return "No applicable study was found in the searched sources (\(sources))."
        case .claimTooVague, .notAssessed:
            return status.label
        }
    }

    // MARK: Track 2 compatibility

    static let track2Rule = """
        Starter Track 2 verdicts are applied literally. supports/mixed -> rct_supported when at least one counted \
        supporting study is a randomized trial or a synthesis of them, else human_uncontrolled. against/inconclusive -> \
        contradicted (starter definition: "Human studies exist and do not support the claim"; an inconclusive status is \
        still not a demonstration that the claim is false). preclinical_only -> animal_only. \
        no_relevant_evidence_found -> no_evidence_found. claim_too_vague -> not_a_factual_claim. not_assessed -> no \
        verdict (operational errors are never exported as no_evidence_found).
        """

    func track2(status: LiteratureStatus, counted: [StudyAppraisal], qualifiers: [Qualifier]) -> Track2Export {
        let supporting = counted.filter { $0.contribution == .supports }
        let verdict: String?
        switch status {
        case .supports, .mixed:
            let controlled = supporting.contains { $0.design == .randomizedControlledTrial || $0.design.isEvidenceSynthesis }
            verdict = controlled ? "rct_supported" : "human_uncontrolled"
        case .against, .inconclusive: verdict = "contradicted"
        case .preclinicalOnly: verdict = "animal_only"
        case .noRelevantEvidenceFound: verdict = "no_evidence_found"
        case .claimTooVague: verdict = "not_a_factual_claim"
        case .notAssessed: verdict = nil
        }
        let cited = counted.flatMap { a in
            a.identifiers.compactMap { id -> String? in
                switch id.kind {
                case "pmid": return "PMID:\(id.value)"
                case "nct": return id.value
                default: return nil
                }
            }
        }
        let qualifierCodes = qualifiers.map(\.code).joined(separator: ",")
        return Track2Export(verdict: verdict, citedIds: cited,
                            note: "status=\(status.rawValue); qualifiers=\(qualifierCodes)",
                            mappingRule: Self.track2Rule)
    }

    // MARK: Builders

    func base(_ claimId: String, _ status: LiteratureStatus, _ retrieval: RetrievalRecord,
              headline: String) -> LiteratureAssessment {
        LiteratureAssessment(
            claimId: claimId, status: status, headline: headline, retrieval: retrieval, operationalErrors: [],
            highestCountedDesign: nil, counts: EvidenceCounts(), appraisals: [], qualifiers: [],
            registrations: nil, coverage: nil, excludedRecords: [], limitations: [],
            track2: Track2Export(verdict: nil, citedIds: [], note: "", mappingRule: Self.track2Rule),
            evidenceBundleVersion: bundle.bundleVersion, analysisVersion: PeptideEvidenceVersion.analysis)
    }

    func notAssessed(claimId: String, retrieval: RetrievalRecord, reason: String,
                     operational: [String]) -> LiteratureAssessment {
        var a = base(claimId, .notAssessed, retrieval, headline: "Not assessed. \(reason)")
        a.operationalErrors = operational
        a.track2 = track2(status: .notAssessed, counted: [], qualifiers: [])
        return a
    }

    /// Retrieval ran but no record has been extracted or reviewed. Zero curated studies says
    /// nothing about the claim, so this is "not assessed", never "no relevant evidence found".
    func notCurated(claimId: String, retrieval: RetrievalRecord, registrations: RegistrationSummary?,
                    coverage: Coverage?) -> LiteratureAssessment {
        let total = retrieval.searches.reduce(0) { $0 + $1.retrievedCount }
        let reason = total > 0
            ? "\(total) \(plural(total, "record was", "records were")) retrieved for this claim but \(plural(total, "has", "have")) not been extracted and reviewed yet."
            : "The searches returned no records and the claim has not been curated, so absence of evidence has not been confirmed."
        var a = notAssessed(claimId: claimId, retrieval: retrieval, reason: reason,
                            operational: partialRetrievalDetails(retrieval))
        if retrieval.status == .partial {
            a.qualifiers.append(.init(code: "retrieval_partial",
                                      text: "Evidence retrieval was incomplete, so relevant studies may be missing."))
        }
        let perSource = retrieval.searches.map { "\($0.source) \($0.retrievedCount)" }.joined(separator: ", ")
        var distinct: [String] = []
        if let c = coverage {
            distinct.append("\(c.retrievedPublications) \(plural(c.retrievedPublications, "publication", "publications"))")
        }
        if let r = registrations {
            distinct.append("\(r.matched) trial \(plural(r.matched, "registration", "registrations"))")
        }
        let deduplicated = distinct.isEmpty ? "" : " After removing duplicates: \(distinct.joined(separator: " and "))."
        a.qualifiers.append(.init(code: "not_curated",
                                  text: "Records retrieved per source: \(perSource).\(deduplicated) None has been extracted or reviewed, so no study result is reported for this claim."))
        a.registrations = registrations
        a.coverage = coverage
        a.limitations = ["Retrieved records are not evidence until they are extracted and reviewed; nothing is concluded from them in either direction."]
        a.track2 = track2(status: .notAssessed, counted: [], qualifiers: a.qualifiers)
        return a
    }

    func partialRetrievalDetails(_ retrieval: RetrievalRecord) -> [String] {
        guard retrieval.status == .partial else { return [] }
        let detail = retrieval.searches.filter { $0.status != "completed" || $0.truncated }
            .map { "\($0.source): \($0.error ?? ($0.truncated ? "results truncated" : $0.status))" }
        return (detail + retrieval.problems).map { "Partial retrieval - \($0)" }
    }
}

func plural(_ n: Int, _ one: String, _ many: String) -> String { n == 1 ? one : many }

extension Applicability {
    var severity: Int {
        switch self {
        case .direct: return 0
        case .directWithCaveats: return 1
        case .indirect: return 2
        case .notApplicable: return 3
        }
    }
}
