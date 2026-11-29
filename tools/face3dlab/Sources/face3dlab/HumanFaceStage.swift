import Foundation
import CoreGraphics
import RealityKit
import RealCore
import HumanCore
import HumanKit

/// Builds a HumanHD character and lays the user's face crop over its head as a textured shell.
/// Week frames from the 2D engine (FaceCore) swap the shell texture; geometry stays fixed.
@MainActor
final class HumanFaceStage {
    let root = Entity()
    private(set) var character: HumanCharacter?
    private(set) var shellEntity: ModelEntity?
    private(set) var shell: FaceShell?
    private var matte: TextureResource?
    private var cache: [Int: TextureResource] = [:]
    private static var didSetup = false

    struct Options {
        var male = false
        var tone: Float = 0.3
        var age: Float = 35
    }

    /// Builds body + shell. Throws on Metal or mesh failure; returns false when the face did not fit.
    @discardableResult
    func build(crop: FaceCrop, options: Options) async throws -> Bool {
        if !Self.didSetup { Human.setup(.balanced); Self.didSetup = true }
        root.children.removeAll()
        cache.removeAll()
        var spec = HumanSpec()
        spec.shape = options.male ? .averageMale : .averageFemale
        spec.shape.age = options.age   // LAB PATCH: BodyShape.age is years; App/Face3D passes the 0..1 slider value (see FINDINGS.md)
        spec.appearance.skin.tone = options.tone
        spec.hair = .short
        let ch = try await Human.make(spec, animate: false, lods: false)
        character = ch
        root.addChild(ch.entity)
        guard let a = FaceTransfer.anchors(ch.body.skeleton),
              let s = FaceTransfer.shell(mesh: ch.mesh, anchors: a, eyesImage: crop.eyes, mouthImage: crop.mouth, cropSize: crop.size)
        else { return false }
        shell = s
        if let m = FacePhotoImport.matte(crop) { matte = try await TextureResource(image: m, options: .init(semantic: .raw)) }
        let e = ModelEntity(mesh: try Self.mesh(s), materials: [try await material(crop.image, key: -1)])
        e.name = "faceShell"
        ch.entity.addChild(e)
        shellEntity = e
        return true
    }

    /// Swaps the shell texture to `image` (a week frame). `key` caches the texture.
    func show(_ image: CGImage, key: Int) async {
        guard let e = shellEntity, let m = try? await material(image, key: key) else { return }
        e.model?.materials = [m]
    }

    /// Head center in root space (camera framing).
    var headCenter: SIMD3<Float> {
        guard let ch = character, let a = FaceTransfer.anchors(ch.body.skeleton) else { return SIMD3(0, 1.6, 0) }
        return (a.eyeL + a.eyeR) * 0.5 + SIMD3(0, -0.03, -0.02)
    }

    private func material(_ image: CGImage, key: Int) async throws -> any RealityKit.Material {
        let tex: TextureResource
        if let t = cache[key] { tex = t } else {
            tex = try await TextureResource(image: image, options: .init(semantic: .color))
            cache[key] = tex
        }
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(texture: .init(tex))
        m.roughness = 0.55
        m.specular = 0.35
        if let matte { m.blending = .transparent(opacity: .init(scale: 1, texture: .init(matte))) }
        m.faceCulling = .back
        return m
    }

    static func mesh(_ s: FaceShell) throws -> MeshResource {
        var d = MeshDescriptor(name: "faceShell")
        d.positions = .init(s.positions)
        d.normals = .init(s.normals)
        d.textureCoordinates = .init(s.uvs)
        d.primitives = .triangles(s.indices)
        return try MeshResource.generate(from: [d])
    }
}
