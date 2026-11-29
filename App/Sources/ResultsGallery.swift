import SwiftUI

/// One user-submitted result photo. Shown only when every verification field is present.
struct ResultPhoto: Codable, Identifiable, Hashable {
    var id: String
    var peptideId: String
    var week: Int                 // weeks since start; 0 = baseline
    var imageURL: URL
    var baselineURL: URL?
    var product: String?
    var dose: String?
    var verification: Verification

    struct Verification: Codable, Hashable {
        var consent: Bool         // signed release on file
        var provenance: String    // e.g. "in-app capture, EXIF intact"
        var protocolProof: String // e.g. "purchase receipt + lot number"
        var reviewer: String
        var reviewedAt: String    // YYYY-MM-DD
    }

    var isVerified: Bool {
        verification.consent
            && !verification.provenance.isEmpty
            && !verification.protocolProof.isEmpty
            && !verification.reviewer.isEmpty
            && !verification.reviewedAt.isEmpty
    }

    /// Loads App/Resources/results_gallery.json. Unverified rows are dropped.
    static let all: [ResultPhoto] = {
        guard let url = Bundle.main.url(forResource: "results_gallery", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([ResultPhoto].self, from: data) else { return [] }
        return list.filter(\.isVerified)
    }()

    static func forPeptide(_ id: String) -> [ResultPhoto] {
        all.filter { $0.peptideId == id }.sorted { $0.week < $1.week }
    }
}

/// Collapsible gallery at the bottom of the peptide preview.
struct ResultsGallerySection: View {
    let peptide: Peptide
    /// Week of the timeline frame selected above; nil shows every week.
    var focusWeek: Int?
    @State private var expanded = false
    @State private var filterWeek: Int?
    @State private var selected: ResultPhoto?

    private var items: [ResultPhoto] { ResultPhoto.forPeptide(peptide.id) }
    private var weeks: [Int] { Array(Set(items.map(\.week))).sorted() }
    private var shown: [ResultPhoto] {
        guard let w = filterWeek else { return items }
        return items.filter { $0.week == w }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.snappy) { expanded.toggle() }
            } label: {
                HStack {
                    Text("Verified results")
                    Text("\(items.count)").monospacedDigit().foregroundStyle(Color.muted)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.footnote)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.ink)
                .padding(.vertical, 10)
                .overlay(alignment: .top) { Rectangle().fill(Color.rule).frame(height: 1) }
                .contentShape(Rectangle())
            }
            .plainHover()
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")

            if expanded {
                if items.isEmpty {
                    Text("No verified photos for \(peptide.name) yet.")
                        .font(.footnote).foregroundStyle(Color.muted)
                } else {
                    if weeks.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                chip("All", active: filterWeek == nil) { filterWeek = nil }
                                ForEach(weeks, id: \.self) { w in
                                    chip(Self.weekLabel(w), active: filterWeek == w) { filterWeek = w }
                                }
                            }
                        }
                    }
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6),
                                        GridItem(.flexible(), spacing: 6)], spacing: 6) {
                        ForEach(shown) { p in
                            Button { selected = p } label: { tile(p) }.plainHover()
                        }
                    }
                }
            }
        }
        .onAppear { filterWeek = nearest(focusWeek) }
        .onChange(of: focusWeek) { _, w in filterWeek = nearest(w) }
        .sheet(item: $selected) { ResultPhotoDetail(photo: $0, peptide: peptide) }
    }

    private func nearest(_ w: Int?) -> Int? {
        guard let w, !weeks.isEmpty else { return nil }
        return weeks.min { abs($0 - w) < abs($1 - w) }
    }

    private func chip(_ text: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10).padding(.vertical, 6)
                .foregroundStyle(active ? Color.paper : Color.ink)
                .background(active ? Color.ink : Color.wash, in: Capsule())
        }
        .plainHover()
    }

    private func tile(_ p: ResultPhoto) -> some View {
        AsyncImage(url: p.imageURL) { phase in
            if let img = phase.image { img.resizable().scaledToFill() } else { Color.wash }
        }
        .aspectRatio(3/4, contentMode: .fit)
        .clipped()
        .overlay(alignment: .bottomLeading) {
            Text(Self.weekLabel(p.week).uppercased())
                .font(.caption2.weight(.bold)).foregroundStyle(.white)
                .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                .padding(6)
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    static func weekLabel(_ w: Int) -> String {
        switch w {
        case 0: "Start"
        case ..<4: "\(w) wk"
        default: w % 4 == 0 ? "\(w / 4) mo" : "\(w) wk"
        }
    }
}

struct ResultPhotoDetail: View {
    let photo: ResultPhoto
    let peptide: Peptide
    @Environment(\.dismiss) private var dismiss
    @State private var split: CGFloat = 0.5

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let base = photo.baselineURL {
                        HStack(spacing: 6) {
                            remote(base, label: "Start")
                            remote(photo.imageURL, label: ResultsGallerySection.weekLabel(photo.week))
                        }
                    } else {
                        remote(photo.imageURL, label: ResultsGallerySection.weekLabel(photo.week))
                    }
                    row("Peptide", peptide.name)
                    if let p = photo.product { row("Product", p) }
                    if let d = photo.dose { row("Dose", d) }
                    row("Source", photo.verification.provenance)
                    row("Protocol proof", photo.verification.protocolProof)
                    row("Reviewed", "\(photo.verification.reviewer), \(photo.verification.reviewedAt)")
                }
                .padding(18)
            }
            .screenBackground()
            .navigationTitle("Verified result")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
        .tint(.ink)
    }

    private func remote(_ url: URL, label: String) -> some View {
        AsyncImage(url: url) { phase in
            if let img = phase.image { img.resizable().scaledToFit() } else { Color.wash.aspectRatio(3/4, contentMode: .fit) }
        }
        .overlay(alignment: .bottomLeading) {
            Text(label.uppercased()).font(.caption2.weight(.bold)).foregroundStyle(.white)
                .shadow(color: .black.opacity(0.5), radius: 2, y: 1).padding(8)
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(k).font(.caption).foregroundStyle(Color.muted)
            Text(v).font(.subheadline).foregroundStyle(Color.ink)
        }
    }
}
