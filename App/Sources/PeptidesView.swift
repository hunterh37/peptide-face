import SwiftUI

enum PeptideSort: String, CaseIterable, Identifiable {
    case popularity = "Popular"
    case recommended = "For you"
    var id: String { rawValue }
}

struct PeptidesView: View {
    @AppStorage("concern") private var concern = "wrinkles"
    @State private var sort: PeptideSort = .popularity

    private var ranked: [Peptide] {
        switch sort {
        case .popularity: return Peptide.all.sorted { $0.popularity > $1.popularity }
        case .recommended: return Peptide.all.sorted { $0.recommendation(concern: concern) > $1.recommendation(concern: concern) }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(SkinParameter.allCases) { p in
                                VStack(alignment: .leading, spacing: 6) {
                                    EffectArtView(parameter: p).frame(width: 220, height: 96)
                                    Text(p.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                                }
                            }
                        }
                        .padding(.horizontal, 18)
                    }
                    .padding(.bottom, 14)
                    UnderlineTabs(items: PeptideSort.allCases.map { ($0, $0.rawValue) }, selection: $sort)
                        .padding(.horizontal, 18)
                        .padding(.bottom, 4)
                    ForEach(Array(ranked.enumerated()), id: \.element.id) { index, peptide in
                        NavigationLink(value: peptide) { PeptideRow(index: index, peptide: peptide) }
                            .buttonStyle(PressScaleStyle())
                    }
                }
            }
            .animation(.smooth(duration: 0.4), value: sort)
            .sensoryFeedback(.selection, trigger: sort)
            .screenBackground()
            .navigationTitle("Peptides")
            .navigationDestination(for: Peptide.self) { PeptideDetailView(peptide: $0) }
        }
    }
}

private struct PeptideRow: View {
    let index: Int
    let peptide: Peptide

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(index + 1)")
                .font(.footnote).monospacedDigit()
                .foregroundStyle(Color.muted)
                .frame(width: 18, alignment: .leading)
            VStack(alignment: .leading, spacing: 5) {
                Text(peptide.name)
                    .font(.rowName)
                    .foregroundStyle(Color.ink)
                    .multilineTextAlignment(.leading)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        tagAndRoute
                        EvidenceChip(peptideID: peptide.id)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 8) { tagAndRoute }
                        EvidenceChip(peptideID: peptide.id)
                    }
                }
                Text(peptide.goal ?? peptide.summary)
                    .font(.footnote)
                    .foregroundStyle(Color.muted)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
            PeptideGlyphView(id: peptide.id)
                .frame(width: 52, height: 52)
                .alignmentGuide(.firstTextBaseline) { $0[.top] + 18 }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .contentShape(Rectangle())
        .overlay(alignment: .top) { Rectangle().fill(Color.rule).frame(height: 1) }
    }

    @ViewBuilder private var tagAndRoute: some View {
        EvidenceTag(level: peptide.evidenceLevel, text: peptide.evidenceTagText)
        if let route = peptide.route {
            Text(route).font(.caption.weight(.semibold)).foregroundStyle(Color.muted)
                .lineLimit(1)
        }
    }
}

extension Peptide {
    /// Trial-endpoint effects with a nonzero value, in display order.
    var skinEffects: [SkinEffectValue] {
        guard let p = profile else { return [] }
        let all: [(SkinParameter, Double)] = [(.wrinkle, p.wrinkle), (.elasticity, p.elasticity), (.hydration, p.hydration),
                                              (.texture, p.texture), (.evenness, p.evenness)]
        return all.filter { $0.1 > 0 }.map { SkinEffectValue(parameter: $0.0, percent: $0.1) }
    }
}

struct PeptideDetailView: View {
    let peptide: Peptide

    private var facts: [(String, String)] {
        var out: [(String, String)] = []
        if let v = peptide.route { out.append(("Route", v)) }
        if let v = peptide.goal { out.append(("Goal", v)) }
        if let l = peptide.evidenceLabel {
            out.append(("Evidence", l))
        }
        if let v = peptide.dose { out.append(("Typical use", v)) }
        if let v = peptide.timeToAssess { out.append(("Time to assess", v)) }
        if let v = peptide.priority { out.append(("Priority", v)) }
        return out
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    PeptideGlyphView(id: peptide.id).frame(width: 112, height: 112)
                    EvidenceTag(level: peptide.evidenceLevel, text: peptide.evidenceTagText)
                    Text(peptide.name).font(.display).foregroundStyle(Color.ink)
                    Text(peptide.summary).font(.callout).foregroundStyle(Color.muted)
                }
                .padding(.horizontal, 18)
                .padding(.top, 4)

                section("Skin effect") {
                    if peptide.skinEffects.isEmpty {
                        Text("No measured skin change in human trials.")
                            .font(.subheadline).foregroundStyle(Color.muted)
                    } else {
                        PeptideEffectBoard(effects: peptide.skinEffects, weeks: Int(peptide.profile?.refWeeks ?? 12))
                    }
                }
                .padding(.top, 14)

                NavigationLink { WhatIfView(peptide: peptide) } label: {
                    Text("Preview on my face")
                }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.horizontal, 18)
                .padding(.vertical, 20)

                if let e = EvidenceBundle.forPeptide(peptide.id) {
                    section("Measured evidence") {
                        NavigationLink { EvidenceDossierView(peptide: peptide, evidence: e) } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(e.claim).font(.subheadline).foregroundStyle(Color.ink)
                                    .multilineTextAlignment(.leading)
                                HStack {
                                    VerdictBadge(verdict: e.verdict)
                                    Spacer()
                                    Text("Grade \(e.grade)/100").font(.caption.weight(.bold)).monospacedDigit()
                                        .foregroundStyle(Color.ink)
                                }
                                HStack(spacing: 8) {
                                    CountStatTile(kind: .rct, value: e.claimCheck.human_rct, label: "Human RCTs")
                                    CountStatTile(kind: .papers, value: e.census.total, label: "PubMed papers")
                                    CountStatTile(kind: .trials, value: e.trials.registered ?? 0, label: "Trials")
                                }
                                .padding(.top, 2)
                            }
                        }
                        .buttonStyle(PressScaleStyle())
                    }
                }

                if !facts.isEmpty || peptide.caution != nil {
                    section("At a glance") {
                        ForEach(facts.indices, id: \.self) { i in
                            HStack(alignment: .top, spacing: 12) {
                                StatGlyphView(kind: StatKind.forFact(facts[i].0), color: .muted)
                                    .frame(width: 20, height: 20)
                                Text(facts[i].0)
                                    .font(.subheadline)
                                    .foregroundStyle(Color.muted)
                                    .frame(width: 96, alignment: .leading)
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(facts[i].1).font(.subheadline).foregroundStyle(Color.ink)
                                    if facts[i].0 == "Evidence", let score = peptide.evidenceScore {
                                        ScorePips(score: score)
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        if let caution = peptide.caution {
                            Text(caution).font(.footnote).foregroundStyle(Color.muted).padding(.top, 2)
                        }
                        if let s = peptide.source, let url = URL(string: s) {
                            Link("Source", destination: url)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Color.ink)
                                .underline()
                        }
                    }
                }

                section("What studies found") { bullets(peptide.studies) }
                if !peptide.realSideEffectNotes.isEmpty {
                    section("Reported side effects") { bullets(peptide.realSideEffectNotes) }
                }

                section("Evidence check") {
                    NavigationLink { ClaimEvidenceView(peptide: peptide) } label: {
                        HStack {
                            Text("Check a claim").font(.subheadline).foregroundStyle(Color.ink)
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Color.muted)
                        }
                    }
                    .plainHover()
                }

                Text("Informational only. Not medical advice. Previews are simulated edits.")
                    .font(.caption)
                    .foregroundStyle(Color.muted)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 16)
            }
        }
        .screenBackground()
        .navigationBarTitleDisplayMode(.inline)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.caption2.weight(.bold)).tracking(0.8)
                .foregroundStyle(Color.muted)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .overlay(alignment: .top) { Rectangle().fill(Color.rule).frame(height: 1) }
    }

    private func bullets(_ items: [String]) -> some View {
        ForEach(items, id: \.self) { item in
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•").foregroundStyle(Color.muted)
                Text(item).font(.subheadline).foregroundStyle(Color.ink)
            }
        }
    }
}
