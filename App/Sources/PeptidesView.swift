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
            List {
                Picker("Sort", selection: $sort) {
                    ForEach(PeptideSort.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowSeparator(.hidden)

                ForEach(Array(ranked.enumerated()), id: \.element.id) { index, peptide in
                    NavigationLink(value: peptide) {
                        HStack {
                            Text("\(index + 1)").monospacedDigit().foregroundStyle(.secondary).frame(width: 28)
                            VStack(alignment: .leading) {
                                Text(peptide.name)
                                if let route = peptide.route {
                                    Text(route).font(.caption).foregroundStyle(.secondary)
                                }
                                EvidenceChip(peptideID: peptide.id)
                            }
                            Spacer()
                            Text(sort == .popularity ? "\(peptide.popularity)"
                                 : "\(Int(peptide.recommendation(concern: concern)))")
                                .monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle("Peptides")
            .navigationDestination(for: Peptide.self) { PeptideDetailView(peptide: $0) }
        }
    }
}

struct PeptideDetailView: View {
    let peptide: Peptide

    var body: some View {
        List {
            Section("Summary") { Text(peptide.summary) }
            if let e = EvidenceBundle.forPeptide(peptide.id) {
                Section("Measured evidence") {
                    NavigationLink { EvidenceDossierView(peptide: peptide, evidence: e) } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(e.claim).font(.subheadline)
                            HStack {
                                VerdictBadge(verdict: e.verdict)
                                Spacer()
                                Text("Grade \(e.grade)/100").font(.caption.weight(.bold)).monospacedDigit()
                            }
                            Text("\(e.claimCheck.human_rct) human RCTs · \(e.census.total) PubMed papers · \(e.trials.registered ?? 0) registered trials")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if peptide.route != nil {
                Section("Summary card") {
                    row("Route", peptide.route)
                    row("Goal", peptide.goal)
                    row("Evidence", peptide.evidenceLabel.map { l in peptide.evidenceScore.map { "\(l) (\($0)/5)" } ?? l })
                    row("Typical use", peptide.dose)
                    row("Time to assess", peptide.timeToAssess)
                    row("Priority", peptide.priority)
                    if let c = peptide.caution { Text(c).font(.footnote).foregroundStyle(.secondary) }
                    if let s = peptide.source, let url = URL(string: s) { Link("Source", destination: url) }
                }
            }
            Section("Research") {
                ForEach(peptide.studies, id: \.self) { Text($0) }
            }
            Section("Community notes on side effects") {
                ForEach(peptide.sideEffectNotes, id: \.self) { Text($0).foregroundStyle(.secondary) }
                Text("Community notes will appear here in a later version.").foregroundStyle(.secondary)
            }
            Section {
                NavigationLink("What-if preview") { WhatIfView(peptide: peptide) }
                NavigationLink("Evidence check") { ClaimEvidenceView(peptide: peptide) }
            }
            Section {
                Text("Informational only. Not medical advice. Previews are simulated edits.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle(peptide.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func row(_ label: String, _ value: String?) -> some View {
        if let value { LabeledContent(label, value: value) }
    }
}
