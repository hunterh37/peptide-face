import SwiftUI
import SwiftData
import PhotosUI

struct WhatIfView: View {
    let peptide: Peptide
    @Query(sort: \CheckInPhoto.date, order: .reverse) private var photos: [CheckInPhoto]
    @State private var pickerItem: PhotosPickerItem?
    @State private var source: UIImage?
    @State private var result: WhatIfResult?
    @State private var working = false
    @State private var timeline: [TimelineFrame] = []
    @State private var frameIndex = 2
    @State private var upper = false
    @State private var split: CGFloat = 0.5
    @State private var showAbout = false
    @State private var make3D = false
    @State private var show3D = false

    private var afterImage: UIImage? {
        if !timeline.isEmpty { return timeline[min(frameIndex, timeline.count - 1)].image }
        return result?.variants.first?.image
    }

    private var afterLabel: String {
        timeline.isEmpty ? "Likely" : timeline[min(frameIndex, timeline.count - 1)].label
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("\(peptide.name) on you")
                    .font(.screenTitle)
                    .foregroundStyle(Color.ink)

                if let e = EvidenceBundle.forPeptide(peptide.id) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            VerdictBadge(verdict: e.verdict)
                            Spacer()
                            Text("Grade \(e.grade)/100").font(.caption.weight(.bold)).monospacedDigit()
                                .foregroundStyle(Color.ink)
                        }
                        Text(e.verdict == .rct
                             ? "Full preview strength: \(e.claimCheck.human_rct) human randomized trials on PubMed."
                             : "No human randomized trial on PubMed. Preview scaled to \(Int(e.verdict.renderScale * 100))% strength.")
                            .font(.caption).foregroundStyle(Color.muted)
                    }
                    .padding(12)
                    .background(e.verdict.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                }

                if source == nil, photos.isEmpty {
                    emptyState
                } else if working && result == nil {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 240)
                } else if let result {
                    CompareSlider(before: result.original, after: afterImage, split: $split)
                        .overlay(alignment: .bottomLeading) { corner("Now") }
                        .overlay(alignment: .bottomTrailing) { corner(afterLabel) }

                    if !timeline.isEmpty {
                        UnderlineTabs(items: timeline.indices.map { ($0, shortLabel(timeline[$0].label, last: $0 == timeline.count - 1)) },
                                      selection: $frameIndex)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(result.variants.enumerated()), id: \.element.id) { i, v in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text("\(v.probability)%")
                                    .font(.headline).monospacedDigit()
                                    .frame(width: 44, alignment: .leading)
                                Text(v.label).font(.subheadline)
                            }
                            .foregroundStyle(i == 0 ? Color.ink : Color.muted)
                        }
                    }

                    if !result.faceFound {
                        Text("No face detected. The edit was applied to the whole image.")
                            .font(.footnote).foregroundStyle(Color.muted)
                    }

                    Toggle("Generate 3D model", isOn: $make3D)
                        .font(.subheadline).tint(.ink)
                    if make3D, source?.cgImage != nil {
                        Button("View in 3D", systemImage: "cube") { show3D = true }
                            .font(.subheadline).foregroundStyle(Color.ink)
                    }

                    Button { showAbout = true } label: {
                        HStack {
                            Text("About this preview")
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote)
                        }
                        .font(.subheadline)
                        .foregroundStyle(Color.muted)
                        .padding(.vertical, 10)
                        .overlay(alignment: .top) { Rectangle().fill(Color.rule).frame(height: 1) }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 24)
        }
        .background(Color.paper)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Text(source == nil ? "Choose photo" : "Change photo")
                }
            }
        }
        .sheet(isPresented: $showAbout) { aboutSheet }
        .sheet(isPresented: $show3D) {
            if let cg = source?.cgImage { Face3DView(initialImage: cg, peptide: peptide) }
        }
        .onAppear {
            if source == nil, let first = photos.first { source = UIImage(data: first.imageData); run() }
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    source = UIImage(data: data)
                    run()
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add a face photo to see a preview.")
                .font(.callout).foregroundStyle(Color.muted)
            PhotosPicker(selection: $pickerItem, matching: .images) { Text("Choose photo") }
                .buttonStyle(PrimaryButtonStyle())
        }
        .padding(.top, 8)
    }

    private var aboutSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Toggle("Evidence-calibrated view", isOn: $upper)
                    .onChange(of: upper) { _, _ in run() }
                Text("Display gain over published trial endpoints. 6 months extrapolates past trial length.")
                    .font(.footnote).foregroundStyle(Color.muted)
                Text("Simulated edit. Probabilities are illustrative model outputs, not a medical prediction.")
                    .font(.footnote).foregroundStyle(Color.muted)
                Spacer()
            }
            .padding(18)
            .background(Color.paper)
            .navigationTitle("About this preview")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { showAbout = false } } }
        }
        .presentationDetents([.medium])
        .tint(.ink)
    }

    private func corner(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.caption2.weight(.bold)).tracking(0.6)
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
            .padding(10)
    }

    private func shortLabel(_ label: String, last: Bool) -> String {
        let s = label.replacingOccurrences(of: " weeks", with: " wk")
            .replacingOccurrences(of: " months", with: " mo")
            .replacingOccurrences(of: " month", with: " mo")
        return last ? s + "*" : s
    }

    private func run() {
        guard let image = source else { return }
        working = true
        let model = peptide.whatIf
        let profile = peptide.profile
        let evidenceScale = EvidenceBundle.forPeptide(peptide.id)?.verdict.renderScale ?? 1.0
        let gain = (upper ? 1.0 : (profile?.gain ?? 1.0)) * evidenceScale
        Task.detached(priority: .userInitiated) {
            let out = WhatIfEngine.run(photo: image, model: model)
            let frames = profile.map { WhatIfEngine.timeline(photo: image, profile: $0, gain: gain).frames } ?? []
            await MainActor.run { result = out; timeline = frames; working = false }
        }
    }
}
