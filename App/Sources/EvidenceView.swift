import SwiftUI

// Evidence tab: every number on screen comes from evidence.json, which is fetched from
// PubMed, ClinicalTrials.gov and openFDA by tools/evidence/build_evidence.py.

struct EvidenceView: View {
    private let bundle = EvidenceBundle.shared

    private var ranked: [(Peptide, PeptideEvidence)] {
        Peptide.all.compactMap { p in EvidenceBundle.forPeptide(p.id).map { (p, $0) } }
            .sorted { ($0.1.verdict.rank, $0.1.grade) > ($1.1.verdict.rank, $1.1.grade) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if let bundle {
                    VStack(alignment: .leading, spacing: 20) {
                        ProofScoreboard(bundle: bundle)
                        DataProofHeader(bundle: bundle)
                        PipelineCard()
                        SectionTitle("Claim verdicts", detail: "Each app claim checked against PubMed")
                        VStack(spacing: 10) {
                            ForEach(ranked, id: \.0.id) { p, e in
                                NavigationLink { EvidenceDossierView(peptide: p, evidence: e) } label: {
                                    VerdictRow(peptide: p, evidence: e)
                                }
                                .plainHover()
                            }
                        }
                        ControlsCard(controls: bundle.controls)
                        if let bench = bundle.benchmark, !bench.isEmpty { BenchmarkCard(bench: bench) }
                        HypeVsDataCard(bundle: bundle, rows: ranked.map(\.1))
                        SourcesCard(bundle: bundle)
                        BlindSpotsCard()
                    }
                    .padding()
                } else {
                    ContentUnavailableView("evidence.json missing", systemImage: "doc.questionmark",
                                           description: Text("Run tools/evidence/build_evidence.py"))
                }
            }
            .screenBackground()
            .navigationTitle("Evidence")
        }
    }
}

// MARK: Header

struct DataProofHeader: View {
    let bundle: EvidenceBundle
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Backed by public research data", systemImage: "checkmark.shield.fill")
                .font(.headline).foregroundStyle(.green)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                StatTile(value: bundle.totalPapers, label: "PubMed papers counted", symbol: "doc.text.magnifyingglass")
                StatTile(value: bundle.totalRCTs, label: "Human RCTs on skin claims", symbol: "checkmark.seal")
                StatTile(value: bundle.totalTrials, label: "Registered trials", symbol: "list.clipboard")
                StatTile(value: bundle.totalFAERS, label: "FDA adverse event reports", symbol: "exclamationmark.triangle")
            }
            Text("Fetched \(bundle.generatedAt) from PubMed, ClinicalTrials.gov, openFDA and \(bundle.dataset).")
                .font(.caption).foregroundStyle(.secondary)
        }
        .card()
    }
}

struct StatTile: View {
    let value: Int; let label: String; let symbol: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: symbol).foregroundStyle(.secondary)
            Text(value, format: .number).font(.system(.title, design: .rounded, weight: .bold)).monospacedDigit()
                .contentTransition(.numericText())
            Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: Method

struct PipelineCard: View {
    private let steps: [(String, String, String)] = [
        ("text.quote", "Claim", "The skin claim the app makes for each peptide"),
        ("magnifyingglass", "PubMed query", "Compound terms AND skin terms, run live"),
        ("tag", "MeSH tags", "Humans vs Animals, RCT vs other designs"),
        ("doc.text.magnifyingglass", "Read the trials", "Each RCT conclusion read: benefit, no effect or unclear"),
        ("checkmark.seal", "Verdict", "Hackathon Track 2 scale, strongest level found"),
        ("face.smiling", "Preview", "What-if strength follows the verdict"),
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("How a claim is checked").font(.headline)
            ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                HStack(alignment: .top, spacing: 12) {
                    ZStack {
                        Circle().fill(Color.accentColor.opacity(0.15)).frame(width: 32, height: 32)
                        Image(systemName: s.0).font(.footnote.weight(.semibold)).foregroundStyle(Color.accentColor)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(i + 1). \(s.1)").font(.subheadline.weight(.semibold))
                        Text(s.2).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .card()
    }
}

// MARK: Verdict list

struct VerdictBadge: View {
    let verdict: Verdict
    var large = false
    var body: some View {
        Label(verdict.title, systemImage: verdict.symbol)
            .font(large ? .subheadline.weight(.semibold) : .caption.weight(.semibold))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, large ? 12 : 8).padding(.vertical, large ? 6 : 4)
            .background(verdict.color.opacity(0.18), in: Capsule())
            .foregroundStyle(verdict.color == .yellow ? Color.orange : verdict.color)
    }
}

struct GradeBar: View {
    let grade: Int; let color: Color
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color(.systemFill))
                Capsule().fill(color).frame(width: g.size.width * CGFloat(grade) / 100)
            }
        }
        .frame(height: 6)
    }
}

struct VerdictRow: View {
    let peptide: Peptide; let evidence: PeptideEvidence
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(peptide.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
            Text(evidence.claim).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            HStack {
                VerdictBadge(verdict: evidence.verdict)
                Spacer()
                Text("\(evidence.claimCheck.human_rct) RCT · \(evidence.claimCheck.human) human · \(evidence.claimCheck.animal_only) animal")
                    .font(.caption2).monospacedDigit().foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                GradeBar(grade: evidence.grade, color: evidence.verdict.color)
                Text("\(evidence.grade)").font(.caption.weight(.bold)).monospacedDigit().frame(width: 28, alignment: .trailing)
            }
        }
        .card()
    }
}

// MARK: Controls, hype, sources

struct ControlsCard: View {
    let controls: [EvidenceBundle.Control]
    var body: some View {
        let passed = controls.filter(\.pass).count
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Pipeline check on approved drugs").font(.headline)
                Spacer()
                Text("\(passed)/\(controls.count)").font(.headline).monospacedDigit()
                    .foregroundStyle(passed == controls.count ? .green : .red)
            }
            Text("Approved drugs must come back as RCT-supported. A miss means the pipeline is broken.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(controls) { c in
                HStack {
                    Image(systemName: c.pass ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(c.pass ? .green : .red)
                    Text(c.compound).font(.subheadline)
                    Spacer()
                    Text("\(c.humanRCTs) RCTs").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
        .card()
    }
}

struct HypeVsDataCard: View {
    let bundle: EvidenceBundle; let rows: [PeptideEvidence]
    var body: some View {
        let c = bundle.communityCitations
        let total = max(c.socialOrVideo + c.studyOrOther, 1)
        VStack(alignment: .leading, spacing: 12) {
            Text("Online hype vs measured data").font(.headline)
            Text("Citations in the community peptide wiki").font(.caption).foregroundStyle(.secondary)
            GeometryReader { g in
                HStack(spacing: 2) {
                    Rectangle().fill(.orange).frame(width: g.size.width * CGFloat(c.socialOrVideo) / CGFloat(total))
                    Rectangle().fill(.green)
                }
                .clipShape(Capsule())
            }
            .frame(height: 12)
            HStack {
                Label("\(c.socialOrVideo) videos and posts", systemImage: "play.rectangle").foregroundStyle(.orange)
                Spacer()
                Label("\(c.studyOrOther) other", systemImage: "doc.text").foregroundStyle(.green)
            }
            .font(.caption)
            ForEach(rows.filter { $0.community.humanResearchScore != nil }) { e in
                HStack {
                    Text(Peptide.all.first { $0.id == e.id }?.name ?? e.id).font(.caption).lineLimit(1)
                    Spacer()
                    Text("Wiki \(e.community.humanResearchScore ?? 0)/10").font(.caption2).foregroundStyle(.secondary)
                    Text("PubMed \(e.census.human) human, \(e.census.rct) RCT").font(.caption2).monospacedDigit()
                }
            }
        }
        .card()
    }
}

struct SourcesCard: View {
    let bundle: EvidenceBundle
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Data sources").font(.headline)
            ForEach(bundle.sources) { s in
                if let url = URL(string: s.url) {
                    Link(destination: url) {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(s.name).font(.subheadline.weight(.semibold))
                                Text(s.what).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "arrow.up.right.square")
                        }
                    }
                }
            }
            if let url = URL(string: "https://\(bundle.dataset)") {
                Link("Method and dataset: \(bundle.dataset)", destination: url).font(.caption)
            }
            Text("FAERS counts are reports, not proven side effects. Zero reports for an unapproved compound means no reporting pathway, not proven safety.")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .card()
    }
}

// MARK: Dossier

struct EvidenceDossierView: View {
    let peptide: Peptide; let evidence: PeptideEvidence

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Claim").font(.caption).foregroundStyle(.secondary)
                    Text(evidence.claim).font(.title3.weight(.semibold))
                    VerdictBadge(verdict: evidence.verdict, large: true)
                    HStack(spacing: 8) {
                        GradeBar(grade: evidence.grade, color: evidence.verdict.color)
                        Text("Grade \(evidence.grade)/100").font(.caption.weight(.bold)).monospacedDigit()
                    }
                    Link(destination: evidence.pubmedSearchURL) {
                        Label("Run this PubMed search", systemImage: "magnifyingglass")
                    }
                    .font(.caption)
                }
                .card()

                ProofChain(evidence: evidence)
                ReceiptsCard(evidence: evidence)
                EvidencePyramid(evidence: evidence)

                if (evidence.receipts ?? []).isEmpty, !evidence.keyPapers.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(evidence.claimCheck.human_rct > 0 ? "Human randomized trials" : "Closest studies found")
                            .font(.headline)
                        ForEach(evidence.keyPapers) { PaperRow(paper: $0) }
                    }
                    .card()
                }

                ConcentrationCard(c: evidence.concentration)
                TrialsCard(t: evidence.trials)
                SafetyCard(s: evidence.safety)

                if !evidence.hackathon.goldClaims.isEmpty || evidence.community.humanResearchScore != nil {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Hackathon dataset").font(.headline)
                        if let s = evidence.community.humanResearchScore {
                            LabeledContent("Community wiki human research guess", value: "\(s)/10")
                            LabeledContent("Measured human papers", value: "\(evidence.census.human)")
                        }
                        ForEach(evidence.hackathon.goldClaims) { g in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(g.claim).font(.subheadline)
                                VerdictBadge(verdict: Verdict(rawValue: g.verdict) ?? .none)
                                Text(g.rationale).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .font(.subheadline)
                    .card()
                }

                GradeFormulaCard(evidence: evidence)
            }
            .padding()
        }
        .screenBackground()
        .navigationTitle(peptide.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct EvidencePyramid: View {
    let evidence: PeptideEvidence
    var body: some View {
        let c = evidence.claimCheck
        let levels: [(String, Int, Color)] = [
            ("Meta-analyses", c.meta_analyses, .green),
            ("Human RCTs", c.human_rct, .green),
            ("Human trials", c.human_trial, .mint),
            ("Any human study", c.human, .yellow),
            ("Animal or lab only", c.animal_only, .orange),
        ]
        let maxV = max(levels.map(\.1).max() ?? 1, 1)
        VStack(alignment: .leading, spacing: 10) {
            Text("Evidence on the skin claim").font(.headline)
            ForEach(levels, id: \.0) { l in
                HStack(spacing: 10) {
                    Text(l.0).font(.caption).frame(width: 118, alignment: .leading)
                    GeometryReader { g in
                        RoundedRectangle(cornerRadius: 4).fill(l.2.gradient)
                            .frame(width: max(2, g.size.width * CGFloat(l.1) / CGFloat(maxV)))
                    }
                    .frame(height: 14)
                    Text("\(l.1)").font(.caption.weight(.semibold)).monospacedDigit().frame(width: 40, alignment: .trailing)
                }
            }
            Divider()
            Text("All \(evidence.census.total) papers on this compound: \(evidence.census.human) human, \(evidence.census.animal_only) animal only, \(evidence.census.rct) RCTs, \(evidence.census.reviews) reviews.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .card()
    }
}

struct PaperRow: View {
    let paper: PeptideEvidence.Paper
    var body: some View {
        Link(destination: paper.url) {
            VStack(alignment: .leading, spacing: 4) {
                Text(paper.title).font(.subheadline).multilineTextAlignment(.leading).lineLimit(3)
                HStack(spacing: 6) {
                    Text(paper.journal).lineLimit(1)
                    if let y = paper.year { Text("· \(String(y))") }
                    Spacer()
                    Text("PMID \(paper.pmid)").monospacedDigit()
                }
                .font(.caption2).foregroundStyle(.secondary)
                Text(paper.design).font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.12), in: Capsule())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .tint(.primary)
    }
}

struct ConcentrationCard: View {
    let c: PeptideEvidence.Concentration
    var body: some View {
        let share = c.top_author_share ?? 0
        VStack(alignment: .leading, spacing: 10) {
            Text("Who wrote the research").font(.headline)
            HStack(alignment: .center, spacing: 16) {
                ZStack {
                    Circle().stroke(Color(.systemFill), lineWidth: 10)
                    Circle().trim(from: 0, to: share).stroke(share >= 0.5 ? .red : share >= 0.25 ? .orange : .green,
                                                               style: StrokeStyle(lineWidth: 10, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(Int(share * 100))%").font(.headline).monospacedDigit()
                }
                .frame(width: 72, height: 72)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Share of \(c.n_papers ?? 0) papers with the most frequent author").font(.caption)
                    if let a = c.top_author, !a.isEmpty { Text(a).font(.caption.weight(.semibold)) }
                    Text("\(c.distinct_last_authors ?? 0) distinct senior authors").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let r = c.read { Text(r).font(.caption).foregroundStyle(.secondary) }
        }
        .card()
    }
}

struct TrialsCard: View {
    let t: PeptideEvidence.Trials
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("ClinicalTrials.gov").font(.headline)
            HStack {
                MiniStat(value: t.registered ?? 0, label: "registered")
                MiniStat(value: t.completed ?? 0, label: "completed")
                MiniStat(value: t.with_posted_results ?? 0, label: "with results")
                MiniStat(value: t.skin_registered ?? 0, label: "skin related")
            }
            ForEach(t.examples ?? []) { tr in
                Link(destination: tr.url) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tr.title).font(.caption).lineLimit(2).multilineTextAlignment(.leading)
                        Text("\(tr.nct) · \(tr.status.capitalized)\(tr.hasResults ? " · results posted" : "")")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .tint(.primary)
            }
            Text("A registered trial is not a result.").font(.caption2).foregroundStyle(.secondary)
        }
        .card()
    }
}

struct SafetyCard: View {
    let s: PeptideEvidence.Safety
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("FDA adverse event reports").font(.headline)
            HStack {
                MiniStat(value: s.faers_reports ?? 0, label: "FAERS reports")
                VStack(alignment: .leading) {
                    Text(s.has_fda_label == true ? "Yes" : "No").font(.title3.weight(.bold))
                    Text("FDA drug label").font(.caption2).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(s.top_reactions ?? []) { r in
                HStack { Text(r.term?.capitalized ?? "").font(.caption); Spacer(); Text("\(r.count ?? 0)").font(.caption).monospacedDigit() }
            }
            Text((s.faers_reports ?? 0) == 0
                 ? "No reports. For an unapproved compound this means no reporting pathway, not proven safety."
                 : "Reports are not proof the compound caused the event.")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .card()
    }
}

struct GradeFormulaCard: View {
    let evidence: PeptideEvidence
    var body: some View {
        let c = evidence.claimCheck
        VStack(alignment: .leading, spacing: 6) {
            Text("How the grade is computed").font(.headline)
            formula("Human RCTs × 5, max 50", min(c.human_rct, 10) * 5)
            formula("Meta-analyses × 5, max 15", min(c.meta_analyses, 3) * 5)
            formula("Human studies × 0.5, max 20", Int(min(Double(c.human), 40) * 0.5))
            formula("Trials with posted results × 2, max 10", min(evidence.trials.with_posted_results ?? 0, 5) * 2)
            formula("Independence from top author × 5", Int(((evidence.concentration.share_independent_of_top_author ?? 1) * 5).rounded()))
        }
        .card()
    }
    private func formula(_ t: String, _ v: Int) -> some View {
        HStack { Text(t).font(.caption); Spacer(); Text("+\(v)").font(.caption).monospacedDigit() }
    }
}

struct MiniStat: View {
    let value: Int; let label: String
    var body: some View {
        VStack(alignment: .leading) {
            Text(value, format: .number).font(.title3.weight(.bold)).monospacedDigit()
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SectionTitle: View {
    let title: String; let detail: String
    init(_ title: String, detail: String) { self.title = title; self.detail = detail }
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.title3.weight(.bold))
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Compact badge used on the Peptides list, detail and What-if screens.
struct EvidenceChip: View {
    let peptideID: String
    var body: some View {
        if let e = EvidenceBundle.forPeptide(peptideID) {
            HStack(spacing: 6) {
                VerdictBadge(verdict: e.verdict)
                Text("\(e.claimCheck.human_rct) RCT").font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                    .lineLimit(1).fixedSize()
            }
        }
    }
}

extension View {
    func card() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}
