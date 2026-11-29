import Foundation
import simd
import CoreGraphics
import RealCore
import HumanCore

/// Front-of-head shell cut from the HumanHD skin mesh, with UVs that place the photo crop on it.
/// Pure math (no RealityKit) so the headless critic runs it as is.
struct FaceShell: Sendable {
    var positions: [SIMD3<Float>] = []
    var normals: [SIMD3<Float>] = []
    /// Texture coordinates into the crop, v up (RealityKit convention).
    var uvs: [SIMD2<Float>] = []
    var indices: [UInt32] = []
    /// Reprojection error of the three anchor landmarks, crop px (0 for an exact affine).
    var anchorError: Float = 0
    var triangleCount: Int { indices.count / 3 }
}

/// 2D affine map from model-space (x, y) to crop pixels: p = M * (x, y, 1).
struct Affine2D: Sendable {
    var r0: SIMD3<Float>, r1: SIMD3<Float>
    func apply(_ x: Float, _ y: Float) -> SIMD2<Float> { SIMD2(simd_dot(r0, SIMD3(x, y, 1)), simd_dot(r1, SIMD3(x, y, 1))) }

    /// Exact fit through three point pairs (src model xy -> dst crop px).
    static func fit(_ src: [SIMD2<Float>], _ dst: [SIMD2<Float>]) -> Affine2D? {
        guard src.count == 3, dst.count == 3 else { return nil }
        let A = simd_float3x3(rows: src.map { SIMD3($0.x, $0.y, 1) })
        guard abs(A.determinant) > 1e-9 else { return nil }
        let inv = A.inverse
        let r0 = inv * SIMD3(dst[0].x, dst[1].x, dst[2].x)
        let r1 = inv * SIMD3(dst[0].y, dst[1].y, dst[2].y)
        return Affine2D(r0: r0, r1: r1)
    }
}

enum FaceTransfer {
    /// Model-space anchors on a HumanHD body: character-left eye (+x), character-right eye, mouth center.
    static func anchors(_ skeleton: Skeleton) -> (eyeL: V3, eyeR: V3, mouth: V3)? {
        func head(_ n: String) -> V3? { skeleton[n].map { skeleton.bones[$0].head } }
        guard let l = head("eye.L"), let r = head("eye.R"), let a = head("oris01"), let b = head("oris05") else { return nil }
        return (l, r, (a + b) * 0.5)
    }

    /// Normal offset that lifts the shell off the skin (meters).
    static let lift: Float = 0.0006

    /// Cuts the shell from `mesh` (skin part, face-atlas weight > `minWeight`) and maps it onto `crop`.
    static func shell(mesh: SkinnedMesh, anchors a: (eyeL: V3, eyeR: V3, mouth: V3),
                      eyesImage: (left: CGPoint, right: CGPoint), mouthImage: CGPoint, cropSize: Int,
                      minWeight: Float = 0.02) -> FaceShell? {
        // Character left eye (+x) is on the image right when the subject faces the camera.
        let src = [SIMD2(a.eyeL.x, a.eyeL.y), SIMD2(a.eyeR.x, a.eyeR.y), SIMD2(a.mouth.x, a.mouth.y)]
        let dst = [SIMD2(Float(eyesImage.right.x), Float(eyesImage.right.y)),
                   SIMD2(Float(eyesImage.left.x), Float(eyesImage.left.y)),
                   SIMD2(Float(mouthImage.x), Float(mouthImage.y))]
        guard let M = Affine2D.fit(src, dst) else { return nil }
        let n = Float(cropSize)
        let zCut = min(a.eyeL.z, a.eyeR.z) - 0.075   // drop anything behind the cheekbones
        var out = FaceShell()
        out.anchorError = zip(src, dst).map { simd_distance(M.apply($0.0.x, $0.0.y), $0.1) }.max() ?? 0
        var remap: [UInt32: UInt32] = [:]
        func keep(_ v: Int) -> Bool {
            let p = mesh.positions[v]
            let w = v < mesh.aux.count ? mesh.aux[v].x : 1
            guard w > minWeight, p.z > zCut else { return false }
            let q = M.apply(p.x, p.y)
            return q.x >= 0 && q.y >= 0 && q.x <= n && q.y <= n
        }
        for part in mesh.parts where part.slot == .skin {
            var i = 0
            while i + 2 < part.indices.count {
                let t = (Int(part.indices[i]), Int(part.indices[i + 1]), Int(part.indices[i + 2]))
                i += 3
                guard keep(t.0), keep(t.1), keep(t.2) else { continue }
                for v in [t.0, t.1, t.2] {
                    if let m = remap[UInt32(v)] { out.indices.append(m); continue }
                    let id = UInt32(out.positions.count)
                    remap[UInt32(v)] = id
                    let nrm = v < mesh.normals.count ? mesh.normals[v] : SIMD3(0, 0, 1)
                    out.positions.append(mesh.positions[v] + nrm * lift)
                    out.normals.append(nrm)
                    let q = M.apply(mesh.positions[v].x, mesh.positions[v].y)
                    out.uvs.append(SIMD2(q.x / n, 1 - q.y / n))
                    out.indices.append(id)
                }
            }
        }
        return out.indices.isEmpty ? nil : out
    }
}
