import SwiftUI

// Proof surfaces: every value below is read from evidence.json (tools/evidence/build_evidence.py).
// Nothing here is typed by hand; a rebuild of the JSON changes every number.

// MARK: Scoreboard

struct ProofScoreboard: View {
    let bundle: EvidenceBundle
    var body: some View {
        let receipts = bundle.allReceipts
        let read = receipts.filter { $0.direction != "unread" }.count
        let bench = bundle.benchmark ?? []
        VStack(alignment: .leading, spacing: 14) {
            Text("Backed by real data").font(.display).foregroundStyle(Color.ink)
            Text("Each peptide claim in this app was run through PubMed, ClinicalTrials.gov and openFDA, "
                 + "then the method was scored on the peptide-evidence-hack gold claims.")
                .font(.subheadline).foregroundStyle(Color.muted)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ProofNumber(value: "\(bundle.totalPapers.formatted())", label: "PubMed papers counted")
                ProofNumber(value: "\(read)", label: "Trial abstracts read for direction")
                ProofNumber(value: "\(bundle.controls.filter(\.pass).count)/\(bundle.controls.count)",
                            label: "Approved-drug controls passed", good: bundle.controls.allSatisfy(\.pass))
                ProofNumber(value: "\(bundle.benchPassed)/\(bench.count)", label: "Gold claims matched")
            }
            HStack(spacing: 6) {
                Image(systemName: "clock.arrow.circlepath")
                Text("Data fetched \(bundle.generatedAt)")
            }
            .font(.caption).foregroundStyle(Color.muted)
        }
        .card()
    }
}

struct ProofNumber: View {
    let value: String; let label: String; var good: Bool? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(.title2, design: .rounded, weight: .black)).monospacedDigit()
                .foregroundStyle(good == true ? Color.evidenceGood : Color.ink)
            Text(label).font(.caption).foregroundStyle(Color.muted).lineLimit(2, reservesSpace: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.wash, in: RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: Chain from claim to face

/// The path one claim takes from text to the rendered preview, with the real value at each step.
struct ProofChain: View {
    let evidence: PeptideEvidence
    var body: some View {
        let c = evidence.claimCheck
        let steps: [(String, String, String)] = [
            ("text.quote", "Claim", evidence.claim),
            ("magnifyingglass", "PubMed search", "\(c.total.formatted()) papers match the compound and skin terms"),
            ("tag", "Study design", "\(c.human_rct) human RCTs · \(c.human) human studies · \(c.animal_only) animal only"),
            ("doc.text.magnifyingglass", "Trials read",
             evidence.receipts.map { r in "\(r.count) abstracts read: \(evidence.positiveRCTs) report a benefit, \(evidence.nullRCTs) report none" }
                ?? "Not read"),
            (evidence.verdict.symbol, "Verdict", verdictLine),
            ("face.smiling", "Your preview", "Rendered at \(Int(evidence.verdict.renderScale * 100))% of the trial effect size"),
        ]
        VStack(alignment: .leading, spacing: 0) {
            Text("From claim to your face").font(.headline).padding(.bottom, 10)
            ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                HStack(alignment: .top, spacing: 12) {
                    VStack(spacing: 0) {
                        ZStack {
                            Circle().fill(Color.wash).frame(width: 30, height: 30)
                            Image(systemName: s.0).font(.caption.weight(.bold)).foregroundStyle(Color.ink)
                        }
                        if i < steps.count - 1 { Rectangle().fill(Color.rule).frame(width: 2).frame(maxHeight: .infinity) }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.1).font(.caption.weight(.bold)).foregroundStyle(Color.muted)
                        Text(s.2).font(.subheadline).foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.bottom, 14)
                }
            }
        }
        .card()
    }

    private var verdictLine: String {
        let v = evidence.verdict.title
        if evidence.countVerdict != evidence.verdict {
            return "\(v). Counts alone said \(evidence.countVerdict.title); the trial text lowered it."
        }
        return v
    }
}

// MARK: Receipts

struct DirectionBadge: View {
    let direction: String
    var body: some View {
        let (t, sym, col): (String, String, Color) = switch direction {
        case "positive": ("Benefit reported", "arrow.up.right", .evidenceGood)
        case "null": ("No effect", "equal", .evidenceWarn)
        default: ("Unclear", "questionmark", .muted)
        }
        Label(t, systemImage: sym).font(.caption2.weight(.bold))
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(col.opacity(0.14), in: Capsule()).foregroundStyle(col)
    }
}

struct ReceiptsCard: View {
    let evidence: PeptideEvidence
    var body: some View {
        if let receipts = evidence.receipts, !receipts.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Trial receipts").font(.headline)
                    Spacer()
                    Text("\(evidence.positiveRCTs) of \(receipts.count) positive").font(.caption.weight(.bold)).monospacedDigit()
                }
                Text("Each human randomized trial behind the verdict, with the conclusion from its abstract. Tap to open on PubMed.")
                    .font(.caption).foregroundStyle(Color.muted)
                ForEach(receipts) { r in
                    Link(destination: r.url) {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                DirectionBadge(direction: r.direction)
                                Spacer()
                                Text("PMID \(r.pmid)").font(.caption2.monospaced()).foregroundStyle(Color.muted)
                            }
                            Text(r.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                                .multilineTextAlignment(.leading)
                            if !r.finding.isEmpty {
                                Text("“\(r.finding)”").font(.caption).italic().foregroundStyle(Color.muted)
                                    .lineLimit(4).multilineTextAlignment(.leading)
                            }
                            Text([r.journal, r.year.map(String.init)].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption2).foregroundStyle(Color.muted)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.wash, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
            }
            .card()
        }
    }
}

// MARK: Benchmark

struct BenchmarkCard: View {
    let bench: [EvidenceBundle.Bench]
    @State private var showAll = false
    var body: some View {
        let passed = bench.filter(\.pass).count
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Method tested on the hackathon gold set").font(.headline)
                Spacer()
                Text("\(passed)/\(bench.count)").font(.title3.weight(.black)).monospacedDigit()
            }
            Text("The same code that grades the app's claims was run on the \(bench.count) labelled claims in "
                 + "peptide-evidence-hack, untuned. Misses stay on screen.")
                .font(.caption).foregroundStyle(Color.muted)
            ForEach(showAll ? bench : Array(bench.prefix(5))) { b in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .top) {
                        Image(systemName: b.pass ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(b.pass ? Color.evidenceGood : Color.evidenceWarn)
                        Text(b.claim).font(.subheadline).foregroundStyle(Color.ink)
                    }
                    HStack(spacing: 6) {
                        Text("Gold").font(.caption2).foregroundStyle(Color.muted)
                        VerdictBadge(verdict: Verdict(rawValue: b.expected) ?? .none)
                        Text("Ours").font(.caption2).foregroundStyle(Color.muted)
                        VerdictBadge(verdict: Verdict(rawValue: b.got) ?? .none)
                    }
                    .padding(.leading, 26)
                }
                .padding(.vertical, 4)
            }
            if bench.count > 5 {
                Button(showAll ? "Show fewer" : "Show all \(bench.count) claims") { withAnimation { showAll.toggle() } }
                    .font(.caption.weight(.semibold))
            }
        }
        .card()
    }
}

// MARK: Limits

struct BlindSpotsCard: View {
    private let rows: [(String, String)] = [
        ("Keyword search", "A paper is counted if its title or tags match. Off-topic matches are possible; receipts make them visible."),
        ("Direction from abstracts", "Benefit or no-effect is read from the abstract conclusion by pattern, not by a reviewer."),
        ("English PubMed only", "Russian-language Epitalon and Semax work is under-counted, as the gold set warns."),
        ("No dose matching", "Trials used set doses and forms. Your product may differ."),
        ("FAERS", "A report does not prove cause, and zero reports does not mean safe."),
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Known limits").font(.headline)
            ForEach(rows, id: \.0) { r in
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.0).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                    Text(r.1).font(.caption).foregroundStyle(Color.muted)
                }
            }
        }
        .card()
    }
}

// MARK: Inline strip for the preview screen

struct EvidenceStrip: View {
    let peptide: Peptide; let evidence: PeptideEvidence
    var body: some View {
        NavigationLink { EvidenceDossierView(peptide: peptide, evidence: evidence) } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    VerdictBadge(verdict: evidence.verdict)
                    Spacer()
                    Text("See the data").font(.caption.weight(.bold))
                    Image(systemName: "chevron.right").font(.caption2.weight(.bold))
                }
                .foregroundStyle(Color.ink)
                HStack(spacing: 14) {
                    stat("\(evidence.positiveRCTs)", "trials show benefit")
                    stat("\(evidence.claimCheck.human)", "human studies")
                    stat("\(Int(evidence.verdict.renderScale * 100))%", "preview strength")
                }
            }
            .padding(12)
            .background(evidence.verdict.color.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
    private func stat(_ v: String, _ l: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(v).font(.headline.weight(.black)).monospacedDigit().foregroundStyle(Color.ink)
            Text(l).font(.caption2).foregroundStyle(Color.muted)
        }
    }
}

// MARK: First-run explainer

struct DataPromiseSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let b = EvidenceBundle.shared {
                    ProofScoreboard(bundle: b)
                }
                VStack(alignment: .leading, spacing: 12) {
                    promise("doc.text.magnifyingglass", "Every claim is searched", "PubMed, ClinicalTrials.gov and openFDA, with the exact query shown.")
                    promise("checkmark.seal", "Every trial is read", "A trial counts only if its conclusion reports a benefit.")
                    promise("face.smiling", "Your preview follows the data", "Weak evidence renders a weaker change on your face.")
                    promise("target", "The method is tested", "Scored on the hackathon's labelled claims and approved-drug controls.")
                }
                .card()
                Button { dismiss() } label: {
                    Text("Continue").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 14)
                        .background(Color.ink, in: RoundedRectangle(cornerRadius: 14)).foregroundStyle(Color.paper)
                }
            }
            .padding()
        }
        .background(Color.paper)
    }
    private func promise(_ sym: String, _ t: String, _ d: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: sym).font(.title3).frame(width: 30).foregroundStyle(Color.ink)
            VStack(alignment: .leading, spacing: 2) {
                Text(t).font(.subheadline.weight(.bold)).foregroundStyle(Color.ink)
                Text(d).font(.caption).foregroundStyle(Color.muted)
            }
        }
    }
}
