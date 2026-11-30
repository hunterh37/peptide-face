import SwiftUI
import SwiftData
#if DEBUG
import DicyaninStageDirector
#endif

/// visionOS entry. Same tabs, data and flows as the iPhone app (LaunchGate -> RootView),
/// plus a volumetric window for the 3D face.
@main
struct PeptideFaceVisionApp: App {
    var body: some Scene {
        WindowGroup(id: "main") {
            LaunchGate().seedDemoPhotos()
            #if DEBUG
                .director(VisionRoutes.register)
            #endif
        }
        .modelContainer(for: [CheckInPhoto.self, SurveyEntry.self])
        .defaultSize(width: 720, height: 940)

        WindowGroup(id: "face3d", for: UUID.self) { $id in
            let launch = id.flatMap { Face3DLaunch.pending[$0] } ?? Face3DLaunch.latest
            Face3DView(initialImage: launch?.image, peptide: launch?.peptide)
        }
        .windowStyle(.volumetric)
        .defaultSize(width: 0.6, height: 0.6, depth: 0.6, in: .meters)

        WindowGroup(id: "face3d-panel", for: Int.self) { _ in
            Face3DPeptidePanel()
        }
        .defaultSize(width: 460, height: 900)
        .defaultWindowPlacement { _, context in
            if let w = context.windows.first(where: { $0.id == "face3d" }) { return WindowPlacement(.trailing(w)) }
            return WindowPlacement()
        }
    }
}
