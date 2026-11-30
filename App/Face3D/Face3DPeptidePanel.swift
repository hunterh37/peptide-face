import SwiftUI

/// Weeks and strength sliders that re-render the 3D face live.
struct Face3DLiveControls: View {
    @Bindable var model: Face3DModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            row("Time", value: model.liveWeeks == 0 ? "Today" : "\(Self.weeksLabel(model.liveWeeks))")
            Slider(value: $model.liveWeeks, in: 0...26, step: 0.5)
                .onChange(of: model.liveWeeks) { model.renderLive() }
            row("Response", value: String(format: "%.0f%%", model.strength * 100))
            Slider(value: $model.strength, in: 0.5...1.5, step: 0.1)
                .onChange(of: model.strength) { model.renderLive() }
        }
        .disabled(model.phase != .ready || model.peptide == nil)
    }

    private func row(_ t: String, value: String) -> some View {
        HStack {
            Text(t.uppercased()).font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.callout.monospacedDigit().weight(.semibold))
        }
    }

    static func weeksLabel(_ w: Double) -> String {
        w < 4.3 ? String(format: w == w.rounded() ? "%.0f wk" : "%.1f wk", w) : String(format: "%.1f mo", w / 4.33)
    }
}

/// Vertical peptide list beside the 3D volume. Tap loads the vial; Apply renders it on the head.
struct Face3DPeptidePanel: View {
    private var hub = Face3DHub.shared
    private var model: Face3DModel? { hub.model }
    private let peptides = Peptide.all.filter { $0.profile != nil }
        .sorted { ($0.evidenceScore ?? 0, $0.popularity) > ($1.evidenceScore ?? 0, $1.popularity) }

    var body: some View {
        if let model {
            content(model)
        } else {
            VStack(spacing: 12) {
                Image(systemName: "cube.transparent").font(.system(size: 54))
                Text("Open 3D from Home").font(.title.bold())
            }.foregroundStyle(.secondary).padding()
        }
    }

    private func content(_ model: Face3DModel) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("ON FACE").font(.caption.weight(.bold)).tracking(1.6).foregroundStyle(.secondary)
                Text(model.title).font(.system(size: 40, weight: .black, design: .serif))
                    .contentTransition(.opacity).animation(.snappy, value: model.title)
                    .lineLimit(1).minimumScaleFactor(0.5)
            }
            Face3DReadout(model: model)
            Face3DLiveControls(model: model).controlSize(.large)
            Text("Drag the vial onto the face, or tap Apply.").font(.footnote).foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(peptides) { p in row(p, model: model) }
                }
            }
            Text("Simulated on device. Not a medical prediction.").font(.caption2).foregroundStyle(.secondary)
        }
        .padding(24)
    }

    private func row(_ p: Peptide, model: Face3DModel) -> some View {
        let loaded = model.vial?.id == p.id, on = model.peptide?.id == p.id
        return HStack(spacing: 12) {
            Capsule().fill(Face3DVial.color(p)).frame(width: 10, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(p.name).font(.headline)
                Text([p.evidenceLabel, p.timeToAssess].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if on {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Button("Apply") { model.apply(p) }.buttonStyle(.bordered).controlSize(.small)
                    .disabled(model.phase != .ready)
            }
        }
        .padding(12)
        .background(.regularMaterial.opacity(loaded ? 1 : 0.4), in: .rect(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(loaded ? Color.primary.opacity(0.5) : .clear, lineWidth: 1))
        .contentShape(.rect(cornerRadius: 16))
        .hoverEffect()
        .onTapGesture { model.vial = p }
        .accessibilityLabel("\(p.name), \(loaded ? "in vial" : "tap to load vial")")
    }
}

/// Large live numbers for the effect at the current slider values.
struct Face3DReadout: View {
    var model: Face3DModel
    var body: some View {
        let items = model.readout
        if !items.isEmpty {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 12) {
                ForEach(items, id: \.0) { name, v in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(String(format: "%+.0f%%", v)).font(.system(size: 34, weight: .heavy).monospacedDigit())
                            .contentTransition(.numericText(value: v))
                            .foregroundStyle(v == 0 ? Color.secondary : Color.green)
                        Text(name.uppercased()).font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(.secondary)
                    }
                }
            }
            .animation(.snappy, value: model.liveWeeks)
            .animation(.snappy, value: model.strength)
            .padding(16)
            .background(.thinMaterial, in: .rect(cornerRadius: 20))
        }
    }
}

enum Face3DVial {
    /// Stable liquid color per peptide.
    static func color(_ p: Peptide) -> Color {
        let h = p.id.unicodeScalars.reduce(UInt32(7)) { $0 &* 31 &+ $1.value }
        return Color(hue: Double(h % 360) / 360, saturation: 0.45, brightness: 0.9)
    }
}
