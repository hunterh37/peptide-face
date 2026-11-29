import SwiftUI

// Line glyphs for stats and facts. Canvas paths, one stroke weight, ink on paper.

enum StatKind: String {
    case rct, papers, trials, route, goal, evidence, dose, time, priority

    static func forFact(_ label: String) -> StatKind {
        switch label {
        case "Route": return .route
        case "Goal": return .goal
        case "Evidence": return .evidence
        case "Typical use": return .dose
        case "Time to assess": return .time
        default: return .priority
        }
    }
}

enum StatGlyph {
    static func draw(_ k: StatKind, in ctx: GraphicsContext, size s: CGFloat, color: Color, t: Double) {
        let w = max(1.2, s * 0.075)
        let style = StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round)
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
        func stroke(_ p: Path) { ctx.stroke(p, with: .color(color), style: style) }
        func fill(_ p: Path, _ o: Double = 1) { ctx.fill(p, with: .color(color.opacity(o))) }
        let pulse = 0.5 + 0.5 * sin(t * 2.2)

        switch k {
        case .rct:
            // Two arms: split path to treated and control groups.
            stroke(Path { p in
                p.move(to: P(0.14, 0.5)); p.addLine(to: P(0.38, 0.5))
                p.addCurve(to: P(0.66, 0.26), control1: P(0.5, 0.5), control2: P(0.52, 0.26))
                p.move(to: P(0.38, 0.5))
                p.addCurve(to: P(0.66, 0.74), control1: P(0.5, 0.5), control2: P(0.52, 0.74))
            })
            fill(Path(ellipseIn: CGRect(origin: P(0.68, 0.17), size: CGSize(width: s * 0.18, height: s * 0.18))))
            stroke(Path(ellipseIn: CGRect(origin: P(0.68, 0.65), size: CGSize(width: s * 0.18, height: s * 0.18))))
            fill(Path(ellipseIn: CGRect(origin: P(0.08, 0.44), size: CGSize(width: s * 0.12, height: s * 0.12))))
        case .papers:
            for i in 0..<3 {
                let o = CGFloat(i) * 0.08
                let r = CGRect(origin: P(0.2 + o, 0.12 + o), size: CGSize(width: s * 0.46, height: s * 0.6))
                if i == 2 {
                    ctx.fill(Path(roundedRect: r, cornerRadius: s * 0.05), with: .color(.paper))
                    stroke(Path(roundedRect: r, cornerRadius: s * 0.05))
                    for j in 0..<3 {
                        let y = 0.4 + CGFloat(j) * 0.11
                        stroke(Path { p in p.move(to: P(0.46, y)); p.addLine(to: P(j == 2 ? 0.66 : 0.76, y)) })
                    }
                } else {
                    stroke(Path(roundedRect: r, cornerRadius: s * 0.05))
                }
            }
        case .trials:
            // Registry clipboard with check.
            stroke(Path(roundedRect: CGRect(origin: P(0.22, 0.18), size: CGSize(width: s * 0.56, height: s * 0.68)), cornerRadius: s * 0.07))
            fill(Path(roundedRect: CGRect(origin: P(0.38, 0.11), size: CGSize(width: s * 0.24, height: s * 0.13)), cornerRadius: s * 0.04))
            let d = CGFloat(min(1, max(0, (sin(t * 1.4) + 1) * 0.75)))
            stroke(Path { p in
                p.move(to: P(0.36, 0.52)); p.addLine(to: P(0.46, 0.63)); p.addLine(to: P(0.65, 0.4))
            }.trimmedPath(from: 0, to: d))
        case .route:
            // Droplet into a skin line.
            stroke(Path { p in p.move(to: P(0.12, 0.78)); p.addLine(to: P(0.88, 0.78)) })
            let y = CGFloat(0.12 + 0.12 * pulse)
            fill(Path { p in
                p.move(to: P(0.5, y))
                p.addCurve(to: P(0.5, y + 0.44), control1: P(0.28, y + 0.24), control2: P(0.3, y + 0.44))
                p.addCurve(to: P(0.5, y), control1: P(0.7, y + 0.44), control2: P(0.72, y + 0.24))
            })
        case .goal:
            for r: CGFloat in [0.38, 0.24] {
                stroke(Path(ellipseIn: CGRect(origin: P(0.5 - r, 0.5 - r), size: CGSize(width: s * 2 * r, height: s * 2 * r))))
            }
            let r = CGFloat(0.07 + 0.03 * pulse)
            fill(Path(ellipseIn: CGRect(origin: P(0.5 - r, 0.5 - r), size: CGSize(width: s * 2 * r, height: s * 2 * r))))
        case .evidence:
            // Bar stack, rising.
            for i in 0..<3 {
                let h: CGFloat = [0.28, 0.46, 0.64][i]
                let x = 0.18 + CGFloat(i) * 0.24
                fill(Path(roundedRect: CGRect(origin: P(x, 0.82 - h), size: CGSize(width: s * 0.16, height: s * h)), cornerRadius: s * 0.03), i == 2 ? 1 : 0.45)
            }
        case .dose:
            // Dropper.
            stroke(Path(roundedRect: CGRect(origin: P(0.4, 0.3), size: CGSize(width: s * 0.2, height: s * 0.42)), cornerRadius: s * 0.04))
            fill(Path(roundedRect: CGRect(origin: P(0.36, 0.1), size: CGSize(width: s * 0.28, height: s * 0.2)), cornerRadius: s * 0.08))
            stroke(Path { p in p.move(to: P(0.5, 0.72)); p.addLine(to: P(0.5, 0.8)) })
            let r = CGFloat(0.035 + 0.025 * pulse)
            fill(Path(ellipseIn: CGRect(origin: P(0.5 - r, 0.86 - r), size: CGSize(width: s * 2 * r, height: s * 2 * r))))
        case .time:
            stroke(Path(ellipseIn: CGRect(origin: P(0.14, 0.14), size: CGSize(width: s * 0.72, height: s * 0.72))))
            let a = t * 0.9
            stroke(Path { p in
                p.move(to: P(0.5, 0.5)); p.addLine(to: P(0.5 + 0.24 * CGFloat(sin(a)), 0.5 - 0.24 * CGFloat(cos(a))))
                p.move(to: P(0.5, 0.5)); p.addLine(to: P(0.5, 0.33))
            })
        case .priority:
            for i in 0..<3 {
                let y = 0.26 + CGFloat(i) * 0.22
                stroke(Path { p in p.move(to: P(0.2, y)); p.addLine(to: P(i == 0 ? 0.8 : (i == 1 ? 0.62 : 0.44), y)) })
            }
        }
    }
}

struct StatGlyphView: View {
    let kind: StatKind
    var color: Color = .ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if reduceMotion {
                canvas(0.6)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { tl in canvas(tl.date.timeIntervalSinceReferenceDate) }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func canvas(_ t: Double) -> some View {
        Canvas { ctx, size in StatGlyph.draw(kind, in: ctx, size: min(size.width, size.height), color: color, t: t) }
    }
}

/// Number that counts up from zero when it appears.
struct CountUpText: View, Animatable {
    var value: Double
    var animatableData: Double { get { value } set { value = newValue } }
    var body: some View { Text("\(Int(value.rounded()))").contentTransition(.numericText()) }
}

struct CountStatTile: View {
    let kind: StatKind
    let value: Int
    let label: String
    @State private var shown = 0.0

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            StatGlyphView(kind: kind).frame(width: 26, height: 26)
            CountUpText(value: shown)
                .font(.title2.weight(.semibold)).monospacedDigit()
                .foregroundStyle(Color.ink)
            Text(label.uppercased())
                .font(.system(size: 9, weight: .bold)).tracking(0.7)
                .foregroundStyle(Color.muted)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.wash, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onAppear { withAnimation(.smooth(duration: 0.9)) { shown = Double(value) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(value) \(label)")
    }
}

/// Five pips filled to score.
struct ScorePips: View {
    let score: Int
    @State private var shown = 0

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<5, id: \.self) { i in
                Capsule().fill(i < shown ? Color.ink : Color.rule).frame(width: 14, height: 5)
            }
        }
        .onAppear {
            for i in 0...min(5, score) {
                withAnimation(.snappy.delay(Double(i) * 0.08)) { shown = i }
            }
        }
        .accessibilityLabel("\(score) of 5")
    }
}

/// Press feedback for list rows and cards.
struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.snappy(duration: 0.18), value: configuration.isPressed)
    }
}
