import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Vision
import RealityKit
import RealCore
import RealMaterials
import RealKit
import HumanCore
import HumanKit

// face3dlab <photo> <outdir> <name> <peptides.json> <peptideId[,id...]> [male|female] [age]
// face3dlab detect <png>
struct P: Decodable { let id: String; let profile: EffectProfile? }

func loadCG(_ path: String) -> CGImage? {
    guard let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(s, 0, nil)
}

func save(_ img: CGImage, _ path: String) {
    let url = URL(fileURLWithPath: path)
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let png = path.hasSuffix(".png")
    let d = CGImageDestinationCreateWithURL(url as CFURL, (png ? UTType.png : UTType.jpeg).identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, img, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
    CGImageDestinationFinalize(d)
}

func detectCommand(_ path: String) {
    guard let cg = loadCG(path) else { print("{\"found\":false}"); return }
    let req = VNDetectFaceLandmarksRequest()
    try? VNImageRequestHandler(cgImage: cg).perform([req])
    guard let f = req.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }), let lm = f.landmarks else {
        print("{\"found\":false}"); return
    }
    let sz = CGSize(width: cg.width, height: cg.height)
    func pts(_ r: VNFaceLandmarkRegion2D?) -> [CGPoint] {
        (r?.pointsInImage(imageSize: sz) ?? []).map { CGPoint(x: $0.x, y: sz.height - $0.y) }
    }
    func mean(_ p: [CGPoint]) -> [Double]? {
        p.isEmpty ? nil : [Double(p.map(\.x).reduce(0, +)) / Double(p.count), Double(p.map(\.y).reduce(0, +)) / Double(p.count)]
    }
    let e1 = mean(pts(lm.leftPupil)) ?? mean(pts(lm.leftEye))
    let e2 = mean(pts(lm.rightPupil)) ?? mean(pts(lm.rightEye))
    let m = mean(pts(lm.outerLips))
    let b = f.boundingBox
    var o: [String: Any] = ["found": true, "width": cg.width, "height": cg.height,
                            "box": [Double(b.minX) * sz.width, (1 - Double(b.maxY)) * sz.height, Double(b.width) * sz.width, Double(b.height) * sz.height]]
    if let e1, let e2 { o["eyes"] = e1[0] <= e2[0] ? [e1, e2] : [e2, e1] }
    if let m { o["mouth"] = m }
    print(String(data: try! JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]), encoding: .utf8)!)
}

struct Cam {
    var eye: SIMD3<Float>, target: SIMD3<Float>, fov: Float
    func project(_ p: SIMD3<Float>, size: Int) -> [Double] {
        let f = simd_normalize(target - eye)
        let r = simd_normalize(simd_cross(f, SIMD3(0, 1, 0)))
        let u = simd_cross(r, f)
        let d = p - eye
        let z = simd_dot(d, f), x = simd_dot(d, r), y = simd_dot(d, u)
        let t = tan(fov * .pi / 360)
        return [Double((x / (z * t) + 1) / 2) * Double(size), Double((1 - y / (z * t)) / 2) * Double(size)]
    }
}

@MainActor
func run(_ a: [String]) async throws {
    let photo = a[1], outdir = a[2], name = a[3], pids = a[5].split(separator: ",").map(String.init)
    let male = a.count > 6 && a[6] == "male"
    let age = a.count > 7 ? Float(a[7]) ?? 35 : 35
    let list = try JSONDecoder().decode([P].self, from: Data(contentsOf: URL(fileURLWithPath: a[4])))
    func out(_ s: String) -> String { outdir + "/" + s }
    guard let src = loadCG(photo), let crop = FacePhotoImport.crop(src) else { print("no face"); exit(1) }
    save(crop.image, out("\(name)_crop.jpg"))
    let skin = FacePhotoImport.skinTone(for: FacePhotoImport.cheekColor(crop, normalize: false)), tone = skin.tone
    let stage = HumanFaceStage()
    let ok = try await stage.build(crop: crop, options: .init(male: male, tone: tone, undertone: skin.undertone, age: age, hairColor: FacePhotoImport.hairColor(crop), irisColor: FacePhotoImport.irisColor(crop)))
    guard ok, let shell = stage.shell, let ch = stage.character else { print("shell failed"); exit(1) }
    HumanSkinning.run([ch], dt: 0, wait: true)
    if let m = stage.opacityImage { save(m, out("\(name)_matte.png")) }

    let env = try RealEnvironment(SunSky.afternoon, skybox: false)
    let preview = try RealPreview(environment: env)
    let root = Entity(); root.addChild(stage.root); env.illuminate(root); preview.add(root)
    let side = 1024, fov: Float = 22, dist: Float = 0.6
    let c = stage.headCenter
    let front = Cam(eye: c + SIMD3(0, 0, dist), target: c, fov: fov)
    let yaw = Float(30) * .pi / 180
    let three4 = Cam(eye: c + SIMD3(sin(yaw), 0, cos(yaw)) * dist, target: c, fov: fov)
    func shoot(_ cam: Cam, _ file: String) async throws {
        preview.look(from: cam.eye, at: cam.target, fov: cam.fov)
        guard let img = try await preview.render(width: side, height: side, frames: 6) else { throw NSError(domain: "render", code: 1) }
        save(img, out(file))
    }
    try await shoot(front, "\(name)_3d_front.png")
    try await shoot(three4, "\(name)_3d_34.png")
    stage.shellEntity?.isEnabled = false
    try await shoot(front, "\(name)_3d_noshell.png")
    stage.shellEntity?.isEnabled = true

    let geo = FaceCore.geometry(for: crop.image)
    var weekFiles: [String: [String]] = [:]
    for (pi, pid) in pids.enumerated() {
        let profile = list.first { $0.id == pid }?.profile ?? .none
        for t in Timepoint.standard {
            let w = Int(t.weeks.rounded())
            let frame = FaceCore.render(crop.image, geometry: geo, profile: profile, weeks: t.weeks)
            save(frame, out("\(name)_\(pid)_crop_w\(w).jpg"))
            await stage.show(frame, key: w * 100 + pi)
            let f = "\(name)_\(pid)_3d_w\(w).png"
            try await shoot(front, f)
            weekFiles[pid, default: []].append(f)
        }
    }
    guard let an = FaceTransfer.anchors(ch.body.skeleton) else { exit(1) }
    let j: [String: Any] = [
        "name": name, "tone": tone, "undertone": skin.undertone, "male": male, "age": age,
        "shell": ["anchorError": shell.anchorError, "triangleCount": shell.triangleCount, "vertexCount": shell.positions.count],
        "bodyVertexCount": ch.mesh.vertexCount, "side": side,
        "camera": ["fov": fov, "dist": dist, "center": [c.x, c.y, c.z]],
        // expected positions on the front render: image-left eye is character eye.R
        "expected": ["eyes": [front.project(an.eyeR, size: side), front.project(an.eyeL, size: side)],
                     "mouth": front.project(an.mouth, size: side)],
        "peptides": pids, "weekFiles": weekFiles,
    ]
    try JSONSerialization.data(withJSONObject: j, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: out("\(name)_3d.json")))
    print(name, "ok", "anchorErr", shell.anchorError, "tris", shell.triangleCount)
}

/// Vision feature-print distance between the face regions of two images (each cropped to the inner 84 % of its detected face box, so background and hair do not count).
func likenessCommand(_ a: String, _ b: String) {
    func facePrint(_ path: String) -> VNFeaturePrintObservation? {
        guard let cg = loadCG(path) else { return nil }
        let req = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: cg).perform([req])
        var img = cg
        if let f = req.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }) {
            let W = CGFloat(cg.width), H = CGFloat(cg.height), bb = f.boundingBox
            let r = CGRect(x: bb.minX * W, y: (1 - bb.maxY) * H, width: bb.width * W, height: bb.height * H).insetBy(dx: bb.width * W * 0.08, dy: bb.height * H * 0.08)
            if let c = cg.cropping(to: r.intersection(CGRect(x: 0, y: 0, width: W, height: H))) { img = c }
        }
        let fp = VNGenerateImageFeaturePrintRequest()
        try? VNImageRequestHandler(cgImage: img).perform([fp])
        return fp.results?.first
    }
    guard let x = facePrint(a), let y = facePrint(b) else { print("{\"distance\":null}"); return }
    var d: Float = 0
    try? x.computeDistance(&d, to: y)
    print("{\"distance\":\(d)}")
}

let args = CommandLine.arguments
if args.count >= 3, args[1] == "detect" { detectCommand(args[2]); exit(0) }
if args.count >= 4, args[1] == "likeness" { likenessCommand(args[2], args[3]); exit(0) }
guard args.count >= 6 else { print("usage: face3dlab photo outdir name peptides.json id[,id] [male] [age] | detect png"); exit(2) }
try await run(args)
exit(0)
