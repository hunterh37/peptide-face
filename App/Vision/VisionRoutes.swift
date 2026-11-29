#if DEBUG
import SwiftUI
import DicyaninStageDirector

/// StageDirector routes for /vision-screenshot and /vision-record-demo.
/// -Route home | peptides | evidence | checkin | whatif [-P.id ghk-cu] | face3d [-P.id ghk-cu]
enum VisionRoutes {
    @MainActor static func register(_ b: RouteBook) {
        func prep() async {
            UserDefaults.standard.set(true, forKey: "seenDataPromise")
            try? await Task.sleep(for: .seconds(4.2))   // splash
        }
        func peptide(_ take: Take) -> Peptide? {
            let id = take.param("id") ?? "ghk-cu"
            return Peptide.all.first { $0.id == id } ?? Peptide.all.first
        }
        for (i, name) in ["home", "peptides", "evidence", "checkin"].enumerated() {
            b.route(name, "\(name) tab", duration: 8) { take in
                await prep()
                AppNav.shared.tab = i
                await take.ready()
                await take.wait(5)
                take.done()
            }
        }
        b.route("whatif", "What-if for a peptide", duration: 10) { take in
            await prep()
            AppNav.shared.tab = 0
            AppNav.shared.whatIf = peptide(take)
            await take.ready()
            await take.wait(7)
            take.done()
        }
        b.route("face3d", "3D face volume on the sample face", duration: 14) { take in
            await prep()
            guard let url = Bundle.main.url(forResource: "sample_face", withExtension: "jpg"),
                  let data = try? Data(contentsOf: url), let cg = Face3DImage.cgImage(data) else { return }
            _ = Face3DLaunch.stage(cg, peptide: peptide(take))
            take.openWindow("face3d")
            await take.wait(4)
            await take.ready()
            await take.wait(8)
            take.done()
        }
    }
}
#endif
