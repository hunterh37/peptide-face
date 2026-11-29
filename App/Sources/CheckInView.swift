import SwiftUI
import SwiftData
import UserNotifications

struct CheckInView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \SurveyEntry.date, order: .reverse) private var entries: [SurveyEntry]
    @AppStorage("concern") private var concern = "wrinkles"
    @AppStorage("reminderOn") private var reminderOn = false
    @AppStorage("reminderWeekday") private var weekday = 2
    @AppStorage("reminderMinutes") private var minutes = 9 * 60
    @State private var skinFeel = 3
    @State private var sleep = 7.0
    @State private var sun = "Low"
    @State private var note = ""
    @StateObject private var health = HealthStore()

    private var reminderTime: Binding<Date> {
        Binding(
            get: { Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date() },
            set: {
                let c = Calendar.current.dateComponents([.hour, .minute], from: $0)
                minutes = (c.hour ?? 9) * 60 + (c.minute ?? 0)
                if reminderOn { Reminder.schedule(weekday: weekday, minutes: minutes) }
            })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Survey") {
                    Picker("Main concern", selection: $concern) {
                        ForEach(Concern.all, id: \.self) { Text($0.capitalized).tag($0) }
                    }
                    Stepper("Skin feel \(skinFeel) of 5", value: $skinFeel, in: 1...5)
                    Stepper("Sleep \(sleep, specifier: "%.1f") h", value: $sleep, in: 0...12, step: 0.5)
                    Picker("Sun exposure", selection: $sun) {
                        ForEach(["Low", "Medium", "High"], id: \.self) { Text($0) }
                    }
                    TextField("Note", text: $note)
                    Button("Save check-in") {
                        context.insert(SurveyEntry(skinFeel: skinFeel, sleepHours: sleep, sunExposure: sun, note: note))
                        note = ""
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
                        if let s = health.summary { Text(s).foregroundStyle(.secondary) }
                    } else {
                        Text("Health data is not available on this device.").foregroundStyle(.secondary)
                    }
                }
                if !entries.isEmpty {
                    Section("History") {
                        ForEach(entries) { e in
                            VStack(alignment: .leading) {
                                Text(e.date, format: .dateTime.year().month().day())
                                Text("Skin \(e.skinFeel)/5, sleep \(e.sleepHours, specifier: "%.1f") h, sun \(e.sunExposure)")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .onDelete { idx in idx.forEach { context.delete(entries[$0]) } }
                    }
                }
            }
            .navigationTitle("Check-in")
        }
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
