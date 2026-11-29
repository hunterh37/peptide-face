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

    func load(_ cg: CGImage, peptide: Peptide?) async {
        self.peptide = peptide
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
        frames = [crop.image] + made
        labels = ["Today"] + (made.isEmpty ? [] : Timepoint.standard.map(\.label))
        week = 0
        phase = .ready
    }

    func select(_ i: Int) async {
        guard frames.indices.contains(i) else { return }
        week = i
        await stage.show(frames[i], key: i)
    }
}
