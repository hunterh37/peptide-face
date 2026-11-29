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
    /// Per-vertex edge fade: 0 on the cut boundary, 1 at `fade` meters or more inside it.
    var edge: [Float] = []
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
        guard !out.indices.isEmpty else { return nil }
        out.edge = edgeFade(out, fade: fade)
        return out
    }

    /// Edge fade width (meters): the shell goes from transparent at its cut to opaque this far inside.
    static let fade: Float = 0.028

    /// Distance from each vertex to the nearest boundary vertex (edge used by one triangle), smoothstepped over `fade`.
    static func edgeFade(_ s: FaceShell, fade: Float) -> [Float] {
        var count: [UInt64: Int] = [:]
        func key(_ a: UInt32, _ b: UInt32) -> UInt64 { UInt64(min(a, b)) << 32 | UInt64(max(a, b)) }
        for t in stride(from: 0, to: s.indices.count, by: 3) {
            let i = s.indices[t], j = s.indices[t + 1], k = s.indices[t + 2]
            for e in [key(i, j), key(j, k), key(k, i)] { count[e, default: 0] += 1 }
        }
        // Boundary edges form loops: the outer cut plus inner holes (eyes, mouth). Only the longest loop fades;
        // the holes sit under the eyeballs and lips and must stay opaque.
        var adj: [UInt32: [UInt32]] = [:]
        for (e, c) in count where c == 1 {
            let a = UInt32(e >> 32), b = UInt32(e & 0xffff_ffff)
            adj[a, default: []].append(b); adj[b, default: []].append(a)
        }
        var seen = Set<UInt32>(), outer: [UInt32] = []
        for v in adj.keys where !seen.contains(v) {
            var comp: [UInt32] = [], stack = [v]
            seen.insert(v)
            while let x = stack.popLast() {
                comp.append(x)
                for y in adj[x] ?? [] where !seen.contains(y) { seen.insert(y); stack.append(y) }
            }
            if comp.count > outer.count { outer = comp }
        }
        let border = outer.map { s.positions[Int($0)] }
        guard !border.isEmpty else { return [Float](repeating: 1, count: s.positions.count) }
        return s.positions.map { p in
            var d = Float.greatestFiniteMagnitude
            for b in border { d = min(d, simd_distance_squared(p, b)) }
            let t = min(1, sqrt(d) / fade)
            return t * t * (3 - 2 * t)
        }
    }

    /// Opacity texture in crop space (white = opaque): the shell rasterized by UV with its edge fade, times `matte`.
    /// Pixels no triangle covers are 0, so the photo never shows past the mesh cut.
    static func opacity(_ s: FaceShell, matte: CGImage?, skin: [Float]? = nil, size n: Int) -> CGImage? {
        var acc = [Float](repeating: 0, count: n * n)
        let N = Float(n)
        for t in stride(from: 0, to: s.indices.count, by: 3) {
            let id = [Int(s.indices[t]), Int(s.indices[t + 1]), Int(s.indices[t + 2])]
            let p = id.map { SIMD2(s.uvs[$0].x * N, (1 - s.uvs[$0].y) * N) }
            let w = id.map { s.edge.isEmpty ? 1 : s.edge[$0] }
            let den = (p[1].y - p[2].y) * (p[0].x - p[2].x) + (p[2].x - p[1].x) * (p[0].y - p[2].y)
            guard abs(den) > 1e-6 else { continue }
            let x0 = max(0, Int(floor(min(p[0].x, p[1].x, p[2].x)))), x1 = min(n - 1, Int(ceil(max(p[0].x, p[1].x, p[2].x))))
            let y0 = max(0, Int(floor(min(p[0].y, p[1].y, p[2].y)))), y1 = min(n - 1, Int(ceil(max(p[0].y, p[1].y, p[2].y))))
            guard x0 <= x1, y0 <= y1 else { continue }
            for y in y0...y1 {
                for x in x0...x1 {
                    let q = SIMD2(Float(x) + 0.5, Float(y) + 0.5)
                    let a = ((p[1].y - p[2].y) * (q.x - p[2].x) + (p[2].x - p[1].x) * (q.y - p[2].y)) / den
                    let b = ((p[2].y - p[0].y) * (q.x - p[2].x) + (p[0].x - p[2].x) * (q.y - p[2].y)) / den
                    let c = 1 - a - b
                    let e: Float = -0.02
                    guard a >= e, b >= e, c >= e else { continue }
                    let v = max(0, a) * w[0] + max(0, b) * w[1] + max(0, c) * w[2]
                    acc[y * n + x] = max(acc[y * n + x], v)
                }
            }
        }
        var mt = [UInt8](repeating: 255, count: n * n)
        if let matte, let ctx = CGContext(data: &mt, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) {
            ctx.draw(matte, in: CGRect(x: 0, y: 0, width: n, height: n))
        }
        var out = [UInt8](repeating: 0, count: n * n)
        for i in 0..<(n * n) { out[i] = UInt8(max(0, min(255, acc[i] * Float(mt[i]) * (skin.map { $0[i] } ?? 1)))) }
        guard let prov = CGDataProvider(data: Data(out) as CFData) else { return nil }
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: prov, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }
}
