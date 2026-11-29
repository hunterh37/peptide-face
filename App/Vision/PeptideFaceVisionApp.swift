import SwiftUI

@main
struct PeptideFaceVisionApp: App {
    @State private var selection: Peptide?

    var body: some Scene {
        WindowGroup {
            PickerWindow(selection: $selection)
        }
        WindowGroup(id: "face3d") {
            Face3DView(peptide: selection)
        }
        .windowStyle(.volumetric)
        .defaultSize(width: 0.6, height: 0.6, depth: 0.6, in: .meters)
    }
}

private struct PickerWindow: View {
    @Binding var selection: Peptide?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        NavigationStack {
            List(Peptide.all, selection: $selection) { p in
                Text(p.name).tag(p)
            }
            .navigationTitle("PeptideFace")
            .toolbar {
                Button("Import face") { openWindow(id: "face3d") }
                    .disabled(selection == nil)
            }
        }
    }
}
