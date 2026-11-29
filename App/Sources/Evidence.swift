import Foundation
import SwiftUI

// Decodes App/Resources/evidence.json, written by tools/evidence/build_evidence.py
// from PubMed, ClinicalTrials.gov, openFDA FAERS and the peptide-evidence-hack dataset.

struct EvidenceBundle: Decodable {
    struct Source: Decodable, Identifiable { var name: String; var what: String; var url: String; var id: String { name } }
    struct Control: Decodable, Identifiable {
        var compound: String; var claim: String; var expected: String; var got: String
        var humanRCTs: Int; var pass: Bool
        var id: String { compound }
    }
    struct Citations: Decodable { var socialOrVideo: Int; var studyOrOther: Int }
    struct Bench: Decodable, Identifiable {
        var id: String; var compound: String; var claim: String; var expected: String; var got: String
        var humanRCTs: Int; var pass: Bool; var source: String?; var rationale: String
    }

    var generatedAt: String
    var dataset: String
    var sources: [Source]
    var controls: [Control]
    var benchmark: [Bench]?
    var communityCitations: Citations
    var peptides: [PeptideEvidence]

    static let shared: EvidenceBundle? = {
        guard let url = Bundle.main.url(forResource: "evidence", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(EvidenceBundle.self, from: data)
    }()

    static func forPeptide(_ id: String) -> PeptideEvidence? { shared?.peptides.first { $0.id == id } }

    var totalPapers: Int { peptides.reduce(0) { $0 + $1.census.total } }
    var totalRCTs: Int { peptides.reduce(0) { $0 + $1.claimCheck.human_rct } }
    var totalTrials: Int { peptides.reduce(0) { $0 + ($1.trials.registered ?? 0) } }
    var allReceipts: [PeptideEvidence.Receipt] { peptides.flatMap { $0.receipts ?? [] } }
    var benchPassed: Int { (benchmark ?? []).filter(\.pass).count }
    var totalFAERS: Int { peptides.reduce(0) { $0 + ($1.safety.faers_reports ?? 0) } }
}

struct PeptideEvidence: Decodable, Identifiable {
    struct Census: Decodable { var total, human, animal_only, rct, trials, reviews, meta_analyses: Int }
    struct ClaimCheck: Decodable {
        var query: String; var total, human_rct, human_trial, human, animal_only, meta_analyses: Int
        var verdict: String
        var countVerdict: String?
    }
    /// One counted human RCT, with the direction its abstract conclusion reports.
    struct Receipt: Decodable, Identifiable {
        var pmid: String; var title: String; var journal: String; var year: Int?
        var direction: String; var onClaim: Bool; var finding: String
        var id: String { pmid }
        var url: URL { URL(string: "https://pubmed.ncbi.nlm.nih.gov/\(pmid)/")! }
    }
    struct Paper: Decodable, Identifiable {
        var pmid: String; var title: String; var journal: String; var year: Int?
        var species: String; var design: String
        var id: String { pmid }
        var url: URL { URL(string: "https://pubmed.ncbi.nlm.nih.gov/\(pmid)/")! }
    }
    struct Concentration: Decodable {
        var n_papers: Int?; var top_author: String?; var top_author_share: Double?
        var distinct_last_authors: Int?; var share_independent_of_top_author: Double?
        var n_groups: Int?; var read: String?
    }
    struct Trial: Decodable, Identifiable {
        var nct: String; var title: String; var status: String; var hasResults: Bool
        var id: String { nct }
        var url: URL { URL(string: "https://clinicaltrials.gov/study/\(nct)")! }
    }
    struct Trials: Decodable {
        var registered: Int?; var completed: Int?; var with_posted_results: Int?
        var total_enrollment_registered: Int?; var skin_registered: Int?
        var examples: [Trial]?; var error: String?
    }
    struct Reaction: Decodable, Identifiable { var term: String?; var count: Int?; var id: String { term ?? "-" } }
    struct Safety: Decodable {
        var faers_reports: Int?; var has_fda_label: Bool?; var top_reactions: [Reaction]?; var drug_queried: String?
    }
    struct Community: Decodable { var humanResearchScore: Int?; var tier: String?; var references: Int? }
    struct Gold: Decodable, Identifiable { var claim: String; var verdict: String; var rationale: String; var id: String { claim } }
    struct Hackathon: Decodable { var statusHypothesis: String?; var notes: String?; var goldClaims: [Gold] }

    var id: String
    var claim: String
    var compoundQuery: String
    var census: Census
    var claimCheck: ClaimCheck
    var keyPapers: [Paper]
    var receipts: [Receipt]?
    var decades: [String: Int]
    var concentration: Concentration
    var trials: Trials
    var safety: Safety
    var community: Community
    var hackathon: Hackathon

    var verdict: Verdict { Verdict(rawValue: claimCheck.verdict) ?? .none }
    var countVerdict: Verdict { Verdict(rawValue: claimCheck.countVerdict ?? claimCheck.verdict) ?? .none }
    var positiveRCTs: Int { (receipts ?? []).filter { $0.onClaim && $0.direction == "positive" }.count }
    var nullRCTs: Int { (receipts ?? []).filter { $0.onClaim && $0.direction == "null" }.count }

    /// 0...100 grade computed only from fetched counts. Shown with its formula in the app.
    var grade: Int {
        let c = claimCheck
        var s = 0.0
        let rcts = receipts == nil ? c.human_rct : positiveRCTs
        s += min(Double(rcts), 10) * 5                 // up to 50 for human RCTs that report a benefit
        s += min(Double(c.meta_analyses), 3) * 5       // up to 15 for systematic reviews / meta-analyses
        s += min(Double(c.human), 40) * 0.5            // up to 20 for any human data on the claim
        s += min(Double(trials.with_posted_results ?? 0), 5) * 2 // up to 10 for posted trial results
        let indep = concentration.share_independent_of_top_author ?? 1
        s += indep * 5                                 // up to 5 for literature independent of one lab
        return Int(min(100, s).rounded())
    }

    var pubmedSearchURL: URL {
        var c = URLComponents(string: "https://pubmed.ncbi.nlm.nih.gov/")!
        c.queryItems = [URLQueryItem(name: "term", value: claimCheck.query)]
        return c.url!
    }
}

enum Verdict: String {
    case rct = "rct_supported", human = "human_uncontrolled", animal = "animal_only"
    case contradicted, none = "no_evidence_found", vague = "not_a_factual_claim"

    var title: String {
        switch self {
        case .rct: "Human RCTs"
        case .human: "Human, uncontrolled"
        case .animal: "Animal or lab only"
        case .contradicted: "Contradicted"
        case .none: "No evidence found"
        case .vague: "Not checkable"
        }
    }
    var rank: Int {
        switch self { case .rct: 4; case .human: 3; case .animal: 2; case .contradicted: 1; case .none, .vague: 0 }
    }
    var color: Color {
        switch self {
        case .rct: .green
        case .human: .yellow
        case .animal: .orange
        case .contradicted, .none, .vague: .red
        }
    }
    /// Multiplier on What-if timeline gain. Weaker evidence renders a weaker preview.
    var renderScale: Double {
        switch self { case .rct: 1.0; case .human: 0.6; case .animal: 0.3; case .contradicted, .none, .vague: 0.15 }
    }
    var symbol: String {
        switch self {
        case .rct: "checkmark.seal.fill"
        case .human: "person.2.fill"
        case .animal: "pawprint.fill"
        case .contradicted: "xmark.seal.fill"
        case .none, .vague: "questionmark.circle.fill"
        }
    }
}
