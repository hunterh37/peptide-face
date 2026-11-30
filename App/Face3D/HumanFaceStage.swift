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
    /// Combined opacity mask (crop space) used by the shell material.
    private(set) var opacityImage: CGImage?
    private var cache: [Int: TextureResource] = [:]
    private static var didSetup = false

    struct Options {
        var male = false
        var tone: Float = 0.3
        var undertone: Float = 0.1
        var age: Float = 35
        /// sRGB hair color sampled above the forehead; nil keeps the HumanHD default.
        var hairColor: SIMD3<Float>?
        /// sRGB iris color sampled from the photo; mapped to the nearest HumanHD eye preset.
        var irisColor: SIMD3<Float>?
    }

    /// Builds body + shell. Throws on Metal or mesh failure; returns false when the face did not fit.
    @discardableResult
    func build(crop: FaceCrop, options: Options) async throws -> Bool {
        if !Self.didSetup { Human.setup(.balanced); Self.didSetup = true }
        root.children.removeAll()
        cache.removeAll()
        var spec = HumanSpec()
        spec.shape = options.male ? .averageMale : .averageFemale
        spec.shape.age = options.age
        spec.appearance.skin.tone = options.tone
        spec.appearance.skin.undertone = options.undertone
        if let h = options.hairColor {
            func lin(_ c: Float) -> Float { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            spec.appearance.hairColor = SIMD3(lin(h.x), lin(h.y), lin(h.z))
        }
        if let c = options.irisColor { spec.appearance.eyes = Self.eyeLook(for: c) }
        // Scalp shell only: HumanHD hair cards render as stretched slabs with animate: false (FINDINGS.md item 4).
        spec.hair = .buzz
        let ch = try await Human.make(spec, animate: false, lods: false)
        character = ch
        root.addChild(ch.entity)
        guard let a = FaceTransfer.anchors(ch.body.skeleton),
              let s = FaceTransfer.shell(mesh: ch.mesh, anchors: a, eyesImage: crop.eyes, mouthImage: crop.mouth, cropSize: crop.size)
        else { return false }
        shell = s
        // Opacity = photo matte x shell edge fade, so the photo dissolves into body skin before the mesh cut.
        if let m = FaceTransfer.opacity(s, matte: FacePhotoImport.matte(crop), skin: FacePhotoImport.foreheadSkin(crop), size: crop.size) {
            opacityImage = m
            matte = try await TextureResource(image: m, options: .init(semantic: .raw))
        }
        let e = ModelEntity(mesh: try Self.mesh(s), materials: [try await material(crop.image, key: -1)])
        e.name = "faceShell"
        ch.entity.addChild(e)
        shellEntity = e
        return true
    }

    /// Swaps the shell texture to `image` (a week frame). `key` caches the texture.
    func show(_ image: CGImage, key: Int, sheen: Float = 0) async {
        guard let e = shellEntity, let m = try? await material(image, key: key, sheen: sheen) else { return }
        e.model?.materials = [m]
    }

    /// Drops live-render textures (keys >= 1000) after a peptide change.
    func clearLive() { cache = cache.filter { $0.key < 1000 } }

    /// Head center in root space (camera framing).
    var headCenter: SIMD3<Float> {
        guard let ch = character, let a = FaceTransfer.anchors(ch.body.skeleton) else { return SIMD3(0, 1.6, 0) }
        return (a.eyeL + a.eyeR) * 0.5 + SIMD3(0, -0.03, -0.02)
    }

    private func material(_ image: CGImage, key: Int, sheen: Float = 0) async throws -> any RealityKit.Material {
        let tex: TextureResource
        if let t = cache[key] { tex = t } else {
            tex = try await TextureResource(image: image, options: .init(semantic: .color))
            cache[key] = tex
        }
        var m = PhysicallyBasedMaterial()
        // The photo already carries its own lighting. Part of it is emitted as is so the generic head's shading
        // (eye sockets, nose shadow) does not overwrite the person's features; the rest stays lit to sit in the scene.
        let baked = Self.bakedLight
        m.baseColor = .init(tint: .init(white: CGFloat(1 - baked), alpha: 1), texture: .init(tex))
        m.emissiveColor = .init(texture: .init(tex))
        m.emissiveIntensity = baked * Self.emissiveScale
        // Hydration reads as a dewy sheen: smoother, more specular skin.
        m.roughness = .init(floatLiteral: 0.55 - 0.25 * min(sheen, 1.2))
        m.specular = .init(floatLiteral: 0.35 + 0.3 * min(sheen, 1.2))
        if let matte { m.blending = .transparent(opacity: .init(scale: 1, texture: .init(matte))) }
        m.faceCulling = .back
        return m
    }

    /// HumanHD iris preset from the photo iris color (sRGB): green well above red reads hazel or green,
    /// blue at or above red reads blue or grey, everything else brown.
    static func eyeLook(for c: SIMD3<Float>) -> EyeLook {
        let lum = 0.299 * c.x + 0.587 * c.y + 0.114 * c.z
        let mx = max(c.x, c.y, c.z), mn = min(c.x, c.y, c.z)
        let sat = mx > 0 ? (mx - mn) / mx : 0
        if c.y > c.x * 1.1 && c.y >= c.z { return sat > 0.35 ? .green : .hazel }
        if lum > 0.15 && c.z >= c.x * 0.94 { return sat < 0.08 ? .grey : .blue }
        return lum < 0.12 ? .darkBrown : .brown
    }

    /// Share of the photo shown unlit (0 fully lit ... 1 sticker).
    static var bakedLight: Float = 0.5
    /// Emissive units per unit of baked share, matched to the lit body under the stage environment.
    static var emissiveScale: Float = 1.8

    static func mesh(_ s: FaceShell) throws -> MeshResource {
        var d = MeshDescriptor(name: "faceShell")
        d.positions = .init(s.positions)
        d.normals = .init(s.normals)
        d.textureCoordinates = .init(s.uvs)
        d.primitives = .triangles(s.indices)
        return try MeshResource.generate(from: [d])
    }
}
