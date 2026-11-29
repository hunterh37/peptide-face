import SwiftUI
import SwiftData

@main
struct PeptideFaceApp: App {
    var body: some Scene {
        WindowGroup { LaunchGate() }
            .modelContainer(for: [CheckInPhoto.self, SurveyEntry.self])
    }
}

struct RootView: View {
    @AppStorage("seenDataPromise") private var seenDataPromise = false
    var body: some View {
        TabView {
            LibraryView().tabItem { Label("Library", systemImage: "photo.on.rectangle") }
            PeptidesView().tabItem { Label("Peptides", systemImage: "list.number") }
            EvidenceView().tabItem { Label("Evidence", systemImage: "checkmark.shield") }
            CheckInView().tabItem { Label("Check-in", systemImage: "checklist") }
        }
        .tint(.ink)
        .sheet(isPresented: Binding(get: { !seenDataPromise }, set: { if !$0 { seenDataPromise = true } })) {
            DataPromiseSheet()
        }
    }
}

// MARK: - Launch

struct LaunchGate: View {
    @State private var showSplash = true
    var body: some View {
        ZStack {
            RootView()
            if showSplash {
                ScanSplashView { withAnimation(.easeInOut(duration: 0.5)) { showSplash = false } }
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
    }
}

/// Launch sequence: ASCII point mesh of a face, scan beam, landmark lock, title decode.
struct ScanSplashView: View {
    var onFinish: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()
    @State private var finished = false

    private static let duration: Double = 3.6
    private static let mesh = FaceMesh.build()
    private static let ramp = Array(" .·:-=+*#%@")
    private static let title = Array("PEPSIMULATION")
    private static let noise = Array("01<>/\\|#%$&*+=-_:;")
    private let bg = Color(red: 0.035, green: 0.035, blue: 0.031)
    private let fg = Color(red: 0.953, green: 0.945, blue: 0.918)
    private let beam = Color(red: 0.56, green: 0.78, blue: 0.60)

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { tl in
            let t = reduceMotion ? Self.duration * 0.8 : tl.date.timeIntervalSince(start)
            ZStack {
                bg.ignoresSafeArea()
                Canvas { ctx, size in draw(ctx: ctx, size: size, t: t) }
                    .ignoresSafeArea()
                VStack(spacing: 10) {
                    Spacer()
                    Text(decodedTitle(t))
                        .font(.system(size: 30, weight: .black, design: .serif))
                        .kerning(4)
                        .foregroundStyle(fg)
                        .opacity(min(1, max(0, (t - 1.6) / 0.3)))
                    readout(t)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(fg.opacity(0.55))
                    progress(t).frame(width: 180, height: 1)
                }
                .padding(.bottom, 64)
            }
            .onChange(of: t >= Self.duration) { _, done in finish(done) }
        }
        .contentShape(Rectangle())
        .onTapGesture { finish(true) }
        .onAppear {
            start = Date()
            if reduceMotion { DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { finish(true) } }
        }
        .accessibilityElement()
        .accessibilityLabel("Pepsimulation")
    }

    private func finish(_ done: Bool) {
        guard done, !finished else { return }
        finished = true
        onFinish()
    }

    private func decodedTitle(_ t: Double) -> String {
        let p = (t - 1.6) / 0.9
        return String(Self.title.enumerated().map { i, c in
            Double(i) / Double(Self.title.count) < p ? c
                : Self.noise[(i * 7 + Int(t * 30)) % Self.noise.count]
        })
    }

    private func readout(_ t: Double) -> Text {
        let lines = ["INIT DEPTH FIELD", "MESH \(Self.mesh.count) PTS", "LANDMARKS 68/68", "SIMULATION READY"]
        let i = min(lines.count - 1, max(0, Int(t / 0.85)))
        return Text(lines[i])
    }

    private func progress(_ t: Double) -> some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Rectangle().fill(fg.opacity(0.15))
                Rectangle().fill(fg).frame(width: g.size.width * min(1, t / Self.duration))
            }
        }
    }

    private func draw(ctx: GraphicsContext, size: CGSize, t: Double) {
        let center = CGPoint(x: size.width / 2, y: size.height * 0.42)
        let scale = min(size.width * 0.42, size.height * 0.28)
        let reveal = min(1, t / 1.2)
        let yaw = sin(t * 0.8) * 0.55
        let pitch = sin(t * 0.5) * 0.08
        let cy = cos(yaw), sy = sin(yaw), cp = cos(pitch), sp = sin(pitch)
        // Beam sweeps top to bottom twice, then rests.
        let beamY = t < 2.6 ? 1.15 - 2.3 * (t.truncatingRemainder(dividingBy: 1.3) / 1.3) : -9
        let light = SIMD3<Double>(-0.4, 0.5, 0.77)

        // Pre-resolve glyphs.
        var glyphs: [[GraphicsContext.ResolvedText]] = []
        for tone in 0..<2 {
            let color = tone == 0 ? fg : beam
            glyphs.append(Self.ramp.map {
                ctx.resolve(Text(String($0)).font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundColor(color))
            })
        }

        for (i, p) in Self.mesh.enumerated() {
            // Points appear in a vertical wipe from the top.
            if (1 - p.pos.y) / 2.2 > reveal { continue }
            let x1 = p.pos.x * cy + p.pos.z * sy
            let z1 = -p.pos.x * sy + p.pos.z * cy
            let y2 = p.pos.y * cp - z1 * sp
            let z2 = p.pos.y * sp + z1 * cp
            if z2 < -0.15 { continue }
            let nx = p.normal.x * cy + p.normal.z * sy
            let nz1 = -p.normal.x * sy + p.normal.z * cy
            let ny = p.normal.y * cp - nz1 * sp
            let nz = p.normal.y * sp + nz1 * cp
            let lit = max(0, nx * light.x + ny * light.y + nz * light.z)
            let depth = (z2 + 0.2) / 1.3
            var level = Int((0.15 + 0.85 * lit * depth) * Double(Self.ramp.count - 1))
            let inBeam = abs(y2 - beamY) < 0.07
            if inBeam { level = Self.ramp.count - 1 }
            let flicker = (i * 31 + Int(t * 20)) % 97 == 0
            if flicker { level = max(1, level - 3) }
            level = max(1, min(Self.ramp.count - 1, level))
            let persp = 1 + z2 * 0.18
            let pt = CGPoint(x: center.x + x1 * scale * persp, y: center.y - y2 * scale * persp)
            ctx.draw(glyphs[inBeam ? 1 : 0][level], at: pt)
        }

        // Beam line.
        if beamY > -2 {
            let y = center.y - beamY * scale
            var line = Path(); line.move(to: CGPoint(x: 0, y: y)); line.addLine(to: CGPoint(x: size.width, y: y))
            ctx.stroke(line, with: .color(beam.opacity(0.5)), lineWidth: 1)
            ctx.fill(Path(CGRect(x: 0, y: y - 24, width: size.width, height: 24)),
                     with: .linearGradient(Gradient(colors: [beam.opacity(0), beam.opacity(0.12)]),
                                           startPoint: CGPoint(x: 0, y: y - 24), endPoint: CGPoint(x: 0, y: y)))
        }

        // Frame brackets.
        let box = CGRect(x: center.x - scale * 1.05, y: center.y - scale * 1.35, width: scale * 2.1, height: scale * 2.6)
        var br = Path(); let l: CGFloat = 18
        for (c, dx, dy) in [(CGPoint(x: box.minX, y: box.minY), 1.0, 1.0), (CGPoint(x: box.maxX, y: box.minY), -1.0, 1.0),
                            (CGPoint(x: box.minX, y: box.maxY), 1.0, -1.0), (CGPoint(x: box.maxX, y: box.maxY), -1.0, -1.0)] {
            br.move(to: CGPoint(x: c.x + l * dx, y: c.y)); br.addLine(to: c); br.addLine(to: CGPoint(x: c.x, y: c.y + l * dy))
        }
        ctx.stroke(br, with: .color(fg.opacity(0.6 * reveal)), lineWidth: 1)

        // Landmark lock after the first sweep.
        if t > 1.3 {
            let a = min(1, (t - 1.3) / 0.4)
            for lm in FaceMesh.landmarks {
                let x1 = lm.x * cy + lm.z * sy
                let z1 = -lm.x * sy + lm.z * cy
                let y2 = lm.y * cp - z1 * sp
                let persp = 1 + (lm.y * sp + z1 * cp) * 0.18
                let pt = CGPoint(x: center.x + x1 * scale * persp, y: center.y - y2 * scale * persp)
                let r = 7 + 10 * (1 - a)
                ctx.stroke(Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)),
                           with: .color(beam.opacity(a)), lineWidth: 1)
                ctx.fill(Path(ellipseIn: CGRect(x: pt.x - 1.5, y: pt.y - 1.5, width: 3, height: 3)), with: .color(beam.opacity(a)))
            }
        }
    }
}

/// Procedural head: an ellipsoid with nose, brow, eye sockets, lips and a tapered jaw.
enum FaceMesh {
    struct Point { var pos: SIMD3<Double>; var normal: SIMD3<Double> }

    static let landmarks: [SIMD3<Double>] = [
        surface(-0.30, 0.18), surface(0.30, 0.18), surface(0, -0.05), surface(-0.2, -0.42), surface(0.2, -0.42), surface(0, -0.82)
    ]

    static func surface(_ x: Double, _ y: Double) -> SIMD3<Double> {
        let base = sqrt(max(0, 1 - x * x - y * y * 0.8))
        return SIMD3(x * jaw(y), y * 1.1, shape(x, y, base))
    }

    static func jaw(_ y: Double) -> Double { y < 0 ? 0.78 * (1 - 0.32 * min(1, -y)) : 0.78 }

    static func g(_ x: Double, _ y: Double, _ cx: Double, _ cy: Double, _ sx: Double, _ sy: Double) -> Double {
        exp(-(pow((x - cx) / sx, 2) + pow((y - cy) / sy, 2)))
    }

    static func shape(_ x: Double, _ y: Double, _ z: Double) -> Double {
        var d = z * 0.85
        d += 0.28 * g(x, y, 0, -0.02, 0.09, 0.26)            // nose ridge
        d += 0.10 * g(x, y, 0, -0.22, 0.14, 0.08)            // nose tip
        d -= 0.12 * g(abs(x), y, 0.30, 0.17, 0.13, 0.08)     // eye sockets
        d += 0.06 * g(abs(x), y, 0.28, 0.32, 0.22, 0.06)     // brow
        d += 0.05 * g(x, y, 0, -0.40, 0.20, 0.05)            // lips
        d -= 0.04 * g(x, y, 0, -0.46, 0.18, 0.02)            // mouth line
        d += 0.07 * g(abs(x), y, 0.38, -0.12, 0.15, 0.12)    // cheekbones
        return d
    }

    static func build() -> [Point] {
        var pts: [Point] = []
        let rows = 46, cols = 30
        for r in 0...rows {
            let y = 1 - 2 * Double(r) / Double(rows)
            for c in 0...cols {
                let x = -1 + 2 * Double(c) / Double(cols)
                let base = 1 - x * x - y * y * 0.8
                guard base > 0.02 else { continue }
                let p = surface(x, y)
                let e = 0.01
                let px = surface(x + e, y) - p, py = surface(x, y + e) - p
                var n = SIMD3(py.y * px.z - py.z * px.y, py.z * px.x - py.x * px.z, py.x * px.y - py.y * px.x)
                n /= max(1e-6, (n * n).sum().squareRoot())
                if n.z < 0 { n = -n }
                pts.append(Point(pos: p, normal: n))
            }
        }
        return pts
    }
}
