import SwiftUI
import UIKit

// Diverge chrome palette: monochrome interface so the face photo carries the color.
private func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
    Color(UIColor { traits in
        let hex = traits.userInterfaceStyle == .dark ? dark : light
        return UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255,
                       green: CGFloat((hex >> 8) & 0xFF) / 255,
                       blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    })
}

extension Color {
    static let ink = dynamic(0x11110F, 0xF3F1EA)
    static let paper = dynamic(0xFFFEFA, 0x141412)
    static let wash = dynamic(0xF2F0EA, 0x1F1E1B)
    static let rule = dynamic(0xD5D1C8, 0x3A3833)
    static let muted = dynamic(0x625F58, 0xA8A49A)
    static let evidenceGood = dynamic(0x2F6B3A, 0x8FC79A)
    static let evidenceWarn = dynamic(0x9A4A12, 0xE3A26F)
}

extension Font {
    // .serif is New York on iOS: the closest system face to Diverge's Playfair Display.
    static let display = Font.system(size: 32, weight: .black, design: .serif)
    static let screenTitle = Font.system(size: 24, weight: .black, design: .serif)
    static let rowName = Font.system(size: 19, weight: .bold, design: .serif)
}

enum EvidenceLevel {
    case trials, small, limited

    var label: String {
        switch self {
        case .trials: return "Trials"
        case .small: return "Small studies"
        case .limited: return "Animal / limited"
        }
    }

    var color: Color {
        switch self {
        case .trials: return .evidenceGood
        case .small: return .muted
        case .limited: return .evidenceWarn
        }
    }
}

extension Peptide {
    // Prefer the curated 1-5 evidenceScore; fall back to the 0-100 evidence field.
    var evidenceLevel: EvidenceLevel {
        if let score = evidenceScore {
            if score >= 3 { return .trials }
            if score == 2 { return .small }
            return .limited
        }
        if evidence >= 55 { return .trials }
        if evidence >= 35 { return .small }
        return .limited
    }

    var evidenceTagText: String {
        evidenceScore.map { "Evidence \($0)/5" } ?? evidenceLevel.label
    }

    /// Side-effect notes without seed placeholders.
    var realSideEffectNotes: [String] {
        sideEffectNotes.filter { !$0.hasPrefix("Placeholder") }
    }
}

struct EvidenceTag: View {
    let level: EvidenceLevel
    var text: String? = nil

    var body: some View {
        Text((text ?? level.label).uppercased())
            .font(.caption2.weight(.bold))
            .tracking(0.6)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .overlay(Capsule().stroke(level.color, lineWidth: 1))
            .foregroundStyle(level.color)
    }
}

struct UnderlineTabs<T: Hashable>: View {
    let items: [(T, String)]
    @Binding var selection: T
    @Namespace private var underline

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { i in
                let value = items[i].0
                let on = value == selection
                Button { withAnimation(.snappy(duration: 0.3)) { selection = value } } label: {
                    Text(items[i].1)
                        .font(.subheadline.weight(on ? .semibold : .regular))
                        .foregroundStyle(on ? Color.ink : Color.muted)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .overlay(alignment: .bottom) {
                            if on {
                                Rectangle().fill(Color.ink).frame(height: 2)
                                    .matchedGeometryEffect(id: "underline", in: underline)
                            }
                        }
                }
                .plainHover()
            }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Color.rule).frame(height: 1) }
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(Color.paper)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Capsule().fill(Color.ink))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

extension View {
    /// Screen ground: paper on iOS, window glass on visionOS.
    @ViewBuilder func screenBackground() -> some View {
        #if os(visionOS)
        self
        #else
        background(Color.paper.ignoresSafeArea())
        #endif
    }

    /// Plain button style with gaze highlight on visionOS.
    @ViewBuilder func plainHover() -> some View {
        #if os(visionOS)
        buttonStyle(.plain).hoverEffect(.highlight)
        #else
        buttonStyle(.plain)
        #endif
    }
}
