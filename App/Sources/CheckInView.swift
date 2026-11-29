import SwiftUI
import SwiftData
import UserNotifications

// Check-in: one card, three taps (skin, sleep, sun), one save. Settings live in a sheet.
// Bottom: inline demo of the weekly scan on an illustrated mock actor.
struct CheckInView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \SurveyEntry.date, order: .reverse) private var entries: [SurveyEntry]
    @AppStorage("concern") private var concern = "wrinkles"
    @AppStorage("reminderOn") private var reminderOn = false
    @AppStorage("reminderWeekday") private var weekday = 2
    @AppStorage("reminderMinutes") private var minutes = 9 * 60
    @State private var skinFeel: Int? = nil
    @State private var sleep = 7.0
    @State private var sun = "Low"
    @State private var note = ""
    @State private var showNote = false
    @State private var showSettings = false
    @State private var saved = false
    @State private var redo = false
    @StateObject private var health = HealthStore()

    private var doneThisWeek: Bool {
        guard let last = entries.first else { return false }
        return Calendar.current.isDate(last.date, equalTo: Date(), toGranularity: .weekOfYear)
    }

    private var streak: Int {
        let cal = Calendar.current
        var count = 0
        var cursor = Date()
        let weeks = Set(entries.map { cal.dateInterval(of: .weekOfYear, for: $0.date)?.start ?? $0.date })
        if !weeks.contains(cal.dateInterval(of: .weekOfYear, for: cursor)?.start ?? cursor) {
            cursor = cal.date(byAdding: .weekOfYear, value: -1, to: cursor) ?? cursor
        }
        while let start = cal.dateInterval(of: .weekOfYear, for: cursor)?.start, weeks.contains(start) {
            count += 1
            cursor = cal.date(byAdding: .weekOfYear, value: -1, to: cursor) ?? cursor
        }
        return count
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    topBar
                    if doneThisWeek && !saved && !redo { doneCard } else { checkInCard }
                    if !entries.isEmpty { historyStrip }
                    MockActorDemo()
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .screenBackground()
            .foregroundStyle(Color.ink)
            .tint(.ink)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showSettings) { settingsSheet.presentationDetents([.medium, .large]) }
            .sensoryFeedback(.success, trigger: saved)
            .sensoryFeedback(.selection, trigger: skinFeel)
            .sensoryFeedback(.selection, trigger: sleep)
            .sensoryFeedback(.selection, trigger: sun)
        }
    }

    // MARK: Top

    private var topBar: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Date(), format: .dateTime.weekday(.wide).month().day())
                    .font(.caption.weight(.semibold)).foregroundStyle(Color.muted)
                Text("Check-in").font(.display)
            }
            Spacer()
            HStack(spacing: 6) {
                Image(systemName: "flame.fill")
                Text("\(streak) wk").monospacedDigit().contentTransition(.numericText())
            }
            .font(.subheadline.weight(.bold))
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Color.wash, in: Capsule())
            Button { showSettings = true } label: {
                Image(systemName: reminderOn ? "bell.fill" : "bell")
                    .font(.subheadline.weight(.bold))
                    .frame(width: 36, height: 36)
                    .background(Color.wash, in: Circle())
            }
            .accessibilityLabel("Reminder and Health settings")
        }
        .padding(.top, 8)
    }

    // MARK: Check-in card

    private var checkInCard: some View {
        VStack(alignment: .leading, spacing: 22) {
            question("How does your skin feel?") {
                HStack(spacing: 8) {
                    ForEach(1...5, id: \.self) { v in
                        let on = skinFeel == v
                        Button { withAnimation(.snappy) { skinFeel = v } } label: {
                            VStack(spacing: 6) {
                                FeelGlyph(level: v).frame(width: 30, height: 30)
                                Text(Self.feelLabel(v)).font(.caption2.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 12)
                            .background(on ? Color.ink : Color.paper, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .foregroundStyle(on ? Color.paper : Color.ink)
                            .scaleEffect(on ? 1.04 : 1)
                        }
                        .plainHover()
                        .accessibilityLabel("Skin \(Self.feelLabel(v))")
                    }
                }
            }
            question("Sleep last night") {
                HStack(spacing: 8) {
                    ForEach([5.0, 6.0, 7.0, 8.0, 9.0], id: \.self) { h in
                        chip(h == 9 ? "9+" : "\(Int(h))h", on: sleep == h) { sleep = h }
                    }
                }
            }
            question("Sun this week") {
                HStack(spacing: 8) {
                    ForEach(["Low", "Medium", "High"], id: \.self) { s in
                        chip(s, on: sun == s) { sun = s }
                    }
                }
            }
            if showNote {
                TextField("Anything new? Products, breakouts, stress", text: $note, axis: .vertical)
                    .lineLimit(1...3)
                    .padding(12)
                    .background(Color.paper, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            HStack(spacing: 10) {
                Button { withAnimation(.snappy) { showNote.toggle() } } label: {
                    Image(systemName: showNote ? "text.badge.minus" : "text.badge.plus")
                        .font(.body.weight(.semibold))
                        .frame(width: 52, height: 52)
                        .background(Color.paper, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .plainHover()
                .accessibilityLabel(showNote ? "Hide note" : "Add note")
                Button(action: save) {
                    HStack {
                        Image(systemName: saved ? "checkmark" : "arrow.right")
                            .contentTransition(.symbolEffect(.replace))
                        Text(saved ? "Saved" : "Save check-in")
                    }
                    .font(.headline)
                    .frame(maxWidth: .infinity).frame(height: 52)
                    .background(skinFeel == nil ? Color.rule : Color.ink, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .foregroundStyle(Color.paper)
                }
                .plainHover()
                .disabled(skinFeel == nil)
            }
        }
        .padding(18)
        .background(Color.wash, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private var doneCard: some View {
        HStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 34))
                .symbolEffect(.bounce, value: doneThisWeek)
            VStack(alignment: .leading, spacing: 2) {
                Text("This week is logged").font(.rowName)
                if let e = entries.first {
                    Text("Skin \(Self.feelLabel(e.skinFeel).lowercased()), \(e.sleepHours, specifier: "%.0f") h sleep, \(e.sunExposure.lowercased()) sun")
                        .font(.footnote).foregroundStyle(Color.muted)
                }
            }
            Spacer()
            Button("Redo") { withAnimation(.snappy) { redo = true; skinFeel = nil } }
                .font(.subheadline.weight(.bold))
        }
        .padding(18)
        .background(Color.wash, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private func save() {
        guard let feel = skinFeel else { return }
        context.insert(SurveyEntry(skinFeel: feel, sleepHours: sleep, sunExposure: sun, note: note))
        note = ""
        withAnimation(.snappy) { saved = true; showNote = false }
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            withAnimation(.smooth) { saved = false; redo = false; skinFeel = nil }
        }
    }

    private func question<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.subheadline.weight(.bold))
            content()
        }
    }

    private func chip(_ text: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy) { action() } } label: {
            Text(text).font(.subheadline.weight(.semibold)).monospacedDigit()
                .frame(maxWidth: .infinity).frame(height: 40)
                .background(on ? Color.ink : Color.paper, in: Capsule())
                .foregroundStyle(on ? Color.paper : Color.ink)
        }
        .plainHover()
    }

    static func feelLabel(_ v: Int) -> String {
        ["Rough", "Dry", "Okay", "Good", "Great"][max(0, min(4, v - 1))]
    }

    // MARK: History

    private var historyStrip: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("HISTORY").font(.caption2.weight(.bold)).tracking(0.6).foregroundStyle(Color.muted)
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(entries.prefix(12)) { e in
                        VStack(alignment: .leading, spacing: 6) {
                            FeelGlyph(level: e.skinFeel).frame(width: 22, height: 22)
                            Text(e.date, format: .dateTime.month(.abbreviated).day())
                                .font(.caption.weight(.bold))
                            Text("\(e.sleepHours, specifier: "%.0f")h · \(e.sunExposure)")
                                .font(.caption2).foregroundStyle(Color.muted)
                        }
                        .padding(12)
                        .frame(width: 92, alignment: .leading)
                        .background(Color.wash, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .contextMenu {
                            Button("Delete", systemImage: "trash", role: .destructive) { context.delete(e) }
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    // MARK: Settings sheet

    private var reminderTime: Binding<Date> {
        Binding(
            get: { Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date() },
            set: {
                let c = Calendar.current.dateComponents([.hour, .minute], from: $0)
                minutes = (c.hour ?? 9) * 60 + (c.minute ?? 0)
                if reminderOn { Reminder.schedule(weekday: weekday, minutes: minutes) }
            })
    }

    private var settingsSheet: some View {
        NavigationStack {
            Form {
                Section("Focus") {
                    Picker("Main concern", selection: $concern) {
                        ForEach(Concern.all, id: \.self) { Text($0.capitalized).tag($0) }
                    }
                }
                Section("Weekly reminder") {
                    Toggle("Remind me", isOn: $reminderOn)
                        .onChange(of: reminderOn) { _, on in
                            if on {
                                Task {
                                    let ok = await Reminder.requestAuthorization()
                                    if ok { Reminder.schedule(weekday: weekday, minutes: minutes) } else { reminderOn = false }
                                }
                            } else { Reminder.cancel() }
                        }
                    Picker("Day", selection: $weekday) {
                        ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) }
                    }
                    .onChange(of: weekday) { _, _ in if reminderOn { Reminder.schedule(weekday: weekday, minutes: minutes) } }
                    DatePicker("Time", selection: reminderTime, displayedComponents: .hourAndMinute)
                }
                Section("Apple Health") {
                    if health.available {
                        Button("Connect Apple Health") { Task { await health.connect() } }
                        if let s = health.summary { Text(s).foregroundStyle(Color.muted) }
                        #if os(visionOS)
                        Text("Reads Health data synced to this Vision Pro from iPhone.").font(.footnote).foregroundStyle(Color.muted)
                        #endif
                    } else {
                        Text("Health data is not available on this device.").foregroundStyle(Color.muted)
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showSettings = false } } }
        }
    }
}

// MARK: Feel glyph (drawn, monochrome)

struct FeelGlyph: View {
    let level: Int
    var body: some View {
        Canvas { ctx, size in
            let r = min(size.width, size.height) / 2 - 1
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                       with: .foreground, lineWidth: 1.6)
            for dx in [-0.35, 0.35] {
                let e = CGPoint(x: c.x + r * dx, y: c.y - r * 0.2)
                ctx.fill(Path(ellipseIn: CGRect(x: e.x - 1.6, y: e.y - 1.6, width: 3.2, height: 3.2)), with: .foreground)
            }
            let curve = CGFloat(level - 3) * 0.14 * r
            var m = Path()
            m.move(to: CGPoint(x: c.x - r * 0.4, y: c.y + r * 0.35))
            m.addQuadCurve(to: CGPoint(x: c.x + r * 0.4, y: c.y + r * 0.35),
                           control: CGPoint(x: c.x, y: c.y + r * 0.35 + curve * 2))
            ctx.stroke(m, with: .foreground, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        }
    }
}

// MARK: Inline demo, illustrated mock actor

struct MockActorDemo: View {
    @State private var week: Double = 0
    @State private var scanning = false
    @State private var autoplay = true
    private let maxWeek = 12.0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("HOW A CHECK-IN WORKS").font(.caption2.weight(.bold)).tracking(0.6).foregroundStyle(Color.muted)
                Spacer()
                Text("Demo").font(.caption2.weight(.bold))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .overlay(Capsule().stroke(Color.rule))
            }
            ZStack(alignment: .bottomLeading) {
                MockActorFace(progress: week / maxWeek)
                    .frame(maxWidth: .infinity).frame(height: 300)
                    .background(
                        LinearGradient(colors: [Color(red: 0.86, green: 0.83, blue: 0.78), Color(red: 0.72, green: 0.69, blue: 0.64)],
                                       startPoint: .top, endPoint: .bottom))
                    .overlay(alignment: .top) { scanLine }
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Week \(Int(week.rounded()))").font(.screenTitle).monospacedDigit()
                        .contentTransition(.numericText(value: week.rounded()))
                    Text("Fine lines \(Int((1 - 0.32 * week / maxWeek) * 100))% of start")
                        .font(.caption.weight(.semibold)).monospacedDigit()
                }
                .foregroundStyle(.white)
                .padding(16)
                .shadow(color: .black.opacity(0.35), radius: 6)
            }
            Slider(value: $week, in: 0...maxWeek, step: 1, onEditingChanged: { if $0 { autoplay = false } })
                .accessibilityLabel("Demo week")
            HStack(spacing: 0) {
                step("camera.viewfinder", "Photo", 0)
                step("hand.tap", "3 taps", 1)
                step("chart.line.downtrend.xyaxis", "Trend", 2)
            }
            Text("Illustrated actor. Your own photos stay on this device.")
                .font(.caption2).foregroundStyle(Color.muted)
        }
        .padding(18)
        .background(Color.wash, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .task {
            scanning = true
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(650))
                guard autoplay else { continue }
                withAnimation(.smooth(duration: 0.5)) { week = week >= maxWeek ? 0 : week + 1 }
            }
        }
    }

    private var scanLine: some View {
        GeometryReader { g in
            LinearGradient(colors: [.clear, .white.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 40)
                .offset(y: scanning ? g.size.height : -40)
                .animation(.linear(duration: 2.2).repeatForever(autoreverses: false), value: scanning)
        }
        .allowsHitTesting(false)
    }

    private func step(_ icon: String, _ label: String, _ i: Int) -> some View {
        let active = Int(week) % 3 == i
        return VStack(spacing: 6) {
            Image(systemName: icon).font(.title3)
                .symbolEffect(.bounce, value: active)
            Text(label).font(.caption.weight(.semibold))
        }
        .frame(maxWidth: .infinity)
        .opacity(active ? 1 : 0.45)
        .animation(.smooth, value: active)
    }
}

/// Vector actor face. Lines and spots fade with progress (0 start, 1 week 12).
struct MockActorFace: View {
    let progress: Double

    var body: some View {
        Canvas { ctx, size in
            let w = size.height * 0.52
            let c = CGPoint(x: size.width / 2, y: size.height * 0.52)
            let skin = Color(red: 0.88, green: 0.70, blue: 0.58)
            let shade = Color(red: 0.62, green: 0.42, blue: 0.32)
            // neck, shoulders
            ctx.fill(Path(roundedRect: CGRect(x: c.x - w * 0.22, y: c.y + w * 0.45, width: w * 0.44, height: w * 0.5), cornerRadius: 10), with: .color(skin))
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - w * 1.1, y: c.y + w * 0.82, width: w * 2.2, height: w * 0.9)), with: .color(Color(red: 0.2, green: 0.2, blue: 0.22)))
            // head
            let head = CGRect(x: c.x - w * 0.42, y: c.y - w * 0.62, width: w * 0.84, height: w * 1.18)
            ctx.fill(Path(ellipseIn: head), with: .color(skin))
            // hair
            var hair = Path()
            hair.move(to: CGPoint(x: head.minX - 2, y: c.y - w * 0.05))
            hair.addQuadCurve(to: CGPoint(x: head.maxX + 2, y: c.y - w * 0.05), control: CGPoint(x: c.x, y: head.minY - w * 0.45))
            hair.addQuadCurve(to: CGPoint(x: head.minX - 2, y: c.y - w * 0.05), control: CGPoint(x: c.x, y: head.minY + w * 0.12))
            ctx.fill(hair, with: .color(Color(red: 0.24, green: 0.17, blue: 0.13)))
            // eyes, brows, nose, mouth
            for s in [-1.0, 1.0] {
                let e = CGPoint(x: c.x + s * w * 0.16, y: c.y + w * 0.02)
                ctx.fill(Path(ellipseIn: CGRect(x: e.x - 6, y: e.y - 3.5, width: 12, height: 7)), with: .color(.white))
                ctx.fill(Path(ellipseIn: CGRect(x: e.x - 3, y: e.y - 3, width: 6, height: 6)), with: .color(Color(red: 0.25, green: 0.18, blue: 0.12)))
                var b = Path()
                b.move(to: CGPoint(x: e.x - 10, y: e.y - 11)); b.addQuadCurve(to: CGPoint(x: e.x + 10, y: e.y - 12), control: CGPoint(x: e.x, y: e.y - 17))
                ctx.stroke(b, with: .color(Color(red: 0.24, green: 0.17, blue: 0.13)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
            var nose = Path()
            nose.move(to: CGPoint(x: c.x, y: c.y + w * 0.06)); nose.addQuadCurve(to: CGPoint(x: c.x - 5, y: c.y + w * 0.22), control: CGPoint(x: c.x + 4, y: c.y + w * 0.18))
            ctx.stroke(nose, with: .color(shade.opacity(0.6)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            var mouth = Path()
            mouth.move(to: CGPoint(x: c.x - w * 0.1, y: c.y + w * 0.32)); mouth.addQuadCurve(to: CGPoint(x: c.x + w * 0.1, y: c.y + w * 0.32), control: CGPoint(x: c.x, y: c.y + w * 0.37))
            ctx.stroke(mouth, with: .color(Color(red: 0.6, green: 0.3, blue: 0.28)), style: StrokeStyle(lineWidth: 3, lineCap: .round))

            // age marks, fading with progress
            let a = 0.75 * (1 - 0.7 * progress)
            let line = StrokeStyle(lineWidth: 1.2, lineCap: .round)
            for i in 0..<3 {
                let y = c.y - w * (0.24 + Double(i) * 0.06)
                var f = Path()
                f.move(to: CGPoint(x: c.x - w * 0.2, y: y)); f.addQuadCurve(to: CGPoint(x: c.x + w * 0.2, y: y), control: CGPoint(x: c.x, y: y - 4))
                ctx.stroke(f, with: .color(shade.opacity(a)), style: line)
            }
            for s in [-1.0, 1.0] {
                for i in 0..<3 {
                    var cf = Path()
                    let x = c.x + s * w * 0.3
                    let y = c.y + Double(i - 1) * 5
                    cf.move(to: CGPoint(x: x, y: y)); cf.addLine(to: CGPoint(x: x + s * 9, y: y + Double(i - 1) * 3))
                    ctx.stroke(cf, with: .color(shade.opacity(a)), style: line)
                }
                var nl = Path()
                nl.move(to: CGPoint(x: c.x + s * w * 0.09, y: c.y + w * 0.2)); nl.addQuadCurve(to: CGPoint(x: c.x + s * w * 0.15, y: c.y + w * 0.36), control: CGPoint(x: c.x + s * w * 0.17, y: c.y + w * 0.26))
                ctx.stroke(nl, with: .color(shade.opacity(a)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            }
            for p in [(0.22, 0.12), (-0.25, -0.15), (0.18, -0.3), (-0.12, 0.2)] {
                let s = CGPoint(x: c.x + w * p.0, y: c.y + w * p.1)
                ctx.fill(Path(ellipseIn: CGRect(x: s.x - 2.5, y: s.y - 2.5, width: 5, height: 5)), with: .color(shade.opacity(a * 0.6)))
            }
            // landmark dots
            for p in [(-0.16, 0.02), (0.16, 0.02), (0.0, 0.2), (0.0, 0.33), (-0.32, 0.1), (0.32, 0.1)] {
                let d = CGPoint(x: c.x + w * p.0, y: c.y + w * p.1)
                ctx.fill(Path(ellipseIn: CGRect(x: d.x - 2, y: d.y - 2, width: 4, height: 4)), with: .color(.white.opacity(0.9)))
            }
            // framing brackets
            let fr = head.insetBy(dx: -14, dy: -10)
            let L: CGFloat = 18
            var br = Path()
            for (x, y, sx, sy) in [(fr.minX, fr.minY, 1.0, 1.0), (fr.maxX, fr.minY, -1.0, 1.0), (fr.minX, fr.maxY, 1.0, -1.0), (fr.maxX, fr.maxY, -1.0, -1.0)] {
                br.move(to: CGPoint(x: x, y: y + sy * L)); br.addLine(to: CGPoint(x: x, y: y)); br.addLine(to: CGPoint(x: x + sx * L, y: y))
            }
            ctx.stroke(br, with: .color(.white), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
        .accessibilityLabel("Illustrated demo face, lines fading over weeks")
    }
}

enum Reminder {
    private static let id = "weekly-checkin"

    static func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func schedule(weekday: Int, minutes: Int) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        let content = UNMutableNotificationContent()
        content.title = "Weekly check-in"
        content.body = "Take this week's photo and answer the survey."
        content.sound = .default
        var comps = DateComponents()
        comps.weekday = weekday
        comps.hour = minutes / 60
        comps.minute = minutes % 60
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    static func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
    }
}
