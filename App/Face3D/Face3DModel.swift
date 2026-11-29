import Foundation
import CoreGraphics
import Observation

/// State for the 3D preview: imported crop, peptide, week frames from the 2D engine, HumanHD stage.
@MainActor @Observable
final class Face3DModel {
    enum Phase: Equatable { case empty, working(String), ready, failed(String) }
    var phase: Phase = .empty
    var crop: FaceCrop?
    var peptide: Peptide?
    /// Index 0 = today (crop), then Timepoint.standard.
    var frames: [CGImage] = []
    var labels: [String] = []
    var week = 0
    var male = false
    let stage = HumanFaceStage()
    /// Live controls: continuous weeks (0...26) and response strength (0.5...1.5 x profile gain).
    var liveWeeks: Double = 0
    var strength: Double = 1
    /// Bumped when a vial lands on the head; the view plays the absorb pulse.
    var pulse = 0
    /// Peptide loaded in the draggable vial (visionOS).
    var vial: Peptide?
    private var geometry: FaceGeometry?
    private var liveTask: Task<Void, Never>?

    /// Open 3D session, shared by the volume and the visionOS peptide panel.
    static weak var current: Face3DModel?

    var title: String { peptide?.name ?? "No peptide" }

    func load(_ cg: CGImage, peptide: Peptide?) async {
        self.peptide = peptide
        if vial == nil { vial = peptide }
        phase = .working("Finding face")
        let crop = await Task.detached(priority: .userInitiated) { FacePhotoImport.crop(cg) }.value
        guard let crop else { phase = .failed("No face found. Use a front-facing photo."); return }
        self.crop = crop
        phase = .working("Building 3D head")
        let skin = FacePhotoImport.skinTone(for: FacePhotoImport.cheekColor(crop, normalize: false)), tone = skin.tone
        do {
            let ok = try await stage.build(crop: crop, options: .init(male: male, tone: tone, undertone: skin.undertone, hairColor: FacePhotoImport.hairColor(crop), irisColor: FacePhotoImport.irisColor(crop)))
            guard ok else { phase = .failed("Face did not fit the 3D head."); return }
        } catch { phase = .failed("3D build failed: \(error.localizedDescription)"); return }
        phase = .working("Rendering peptide timeline")
        let profile = peptide?.profile
        let made = await Task.detached(priority: .userInitiated) { () -> [CGImage] in
            guard let profile else { return [] }
            FaceCore.solveIterations = 4
            let geo = FaceCore.geometry(for: crop.image)
            return Timepoint.standard.map { FaceCore.render(crop.image, geometry: geo, profile: profile, weeks: $0.weeks) }
        }.value
        geometry = await Task.detached(priority: .utility) { FaceCore.geometry(for: crop.image) }.value
        frames = [crop.image] + made
        labels = ["Today"] + (made.isEmpty ? [] : Timepoint.standard.map(\.label))
        week = 0
        liveWeeks = 0
        phase = .ready
    }

    func select(_ i: Int) async {
        guard frames.indices.contains(i) else { return }
        week = i
        liveWeeks = i == 0 ? 0 : Timepoint.standard[i - 1].weeks
        await stage.show(frames[i], key: i)
    }

    /// Swaps the peptide on the built head and renders it live at the current weeks.
    func apply(_ p: Peptide, weeks: Double? = nil) {
        guard crop != nil else { peptide = p; return }
        peptide = p
        frames = Array(frames.prefix(1)); labels = ["Today"]
        stage.clearLive()
        if let weeks { liveWeeks = weeks } else if liveWeeks == 0 { liveWeeks = 13 }
        pulse += 1
        renderLive(debounce: false)
    }

    /// Renders the face at `liveWeeks` and `strength`; slider moves coalesce.
    func renderLive(debounce: Bool = true) {
        guard let crop, phase == .ready else { return }
        let w = (liveWeeks * 2).rounded() / 2, k = (strength * 10).rounded() / 10
        let key = 1000 + Int(w * 2) * 100 + Int(k * 10)
        guard w > 0, let profile = peptide?.profile else { Task { await stage.show(crop.image, key: 0) }; return }
        liveTask?.cancel()
        nonisolated(unsafe) let geo = geometry
        liveTask = Task {
            if debounce { try? await Task.sleep(for: .milliseconds(120)) }
            guard !Task.isCancelled else { return }
            let img = await Task.detached(priority: .userInitiated) {
                FaceCore.render(crop.image, geometry: geo, profile: profile, weeks: w, gainOverride: profile.gain * k)
            }.value
            guard !Task.isCancelled else { return }
            await stage.show(img, key: key)
        }
    }
}
