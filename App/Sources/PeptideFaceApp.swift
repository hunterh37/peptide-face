import SwiftUI
import SwiftData

@main
struct PeptideFaceApp: App {
    var body: some Scene {
        WindowGroup { RootView() }
            .modelContainer(for: [CheckInPhoto.self, SurveyEntry.self])
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            LibraryView().tabItem { Label("Library", systemImage: "photo.on.rectangle") }
            PeptidesView().tabItem { Label("Peptides", systemImage: "list.number") }
            EvidenceView().tabItem { Label("Evidence", systemImage: "checkmark.shield") }
            CheckInView().tabItem { Label("Check-in", systemImage: "checklist") }
        }
        .tint(.ink)
    }
}
