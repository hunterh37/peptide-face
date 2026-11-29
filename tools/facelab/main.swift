import Foundation
import CoreGraphics
import CoreImage
import ImageIO
import UniformTypeIdentifiers

// facelab <photo> <outdir> <name> <peptides.json> <peptideId>
// Writes <name>_<pid>_w<weeks>.jpg for standard timepoints, <name>_<pid>_w13_hi.jpg (upper responder, gain 1.6), <name>_mask.png, <name>_zones.png
struct P: Decodable { let id: String; let profile: EffectProfile? }
let a = CommandLine.arguments
guard a.count == 6 else { print("usage: facelab photo outdir name peptides.json id"); exit(2) }
let url = URL(fileURLWithPath: a[1]), out = URL(fileURLWithPath: a[2]), name = a[3], pid = a[5]
let list = try JSONDecoder().decode([P].self, from: Data(contentsOf: URL(fileURLWithPath: a[4])))
let profile = list.first { $0.id == pid }?.profile ?? .none
guard let srcI = CGImageSourceCreateWithURL(url as CFURL, nil),
      let cg = CGImageSourceCreateImageAtIndex(srcI, 0, nil) else { print("bad image"); exit(1) }
func save(_ img: CGImage, _ file: String, png: Bool = false) {
    let dst = CGImageDestinationCreateWithURL(out.appendingPathComponent(file) as CFURL,
        (png ? UTType.png : UTType.jpeg).identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dst, img, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
    CGImageDestinationFinalize(dst)
}
let geo = FaceCore.geometry(for: cg)
print("face:", geo != nil, "W:", geo.map { Int($0.width) } ?? 0)
if let geo {
    let e = CGRect(x: 0, y: 0, width: cg.width, height: cg.height)
    if let m = FaceCore.context.createCGImage(geo.mask, from: e) { save(m, "\(name)_mask.png", png: true) }
    if let z = FaceCore.context.createCGImage(geo.zones, from: e) { save(z, "\(name)_zones.png", png: true) }
    let g: [String: Double] = ["W": geo.width, "h": Double(cg.height), "j1x": geo.jowls.0.x, "j1y": geo.jowls.0.y, "j2x": geo.jowls.1.x, "j2y": geo.jowls.1.y]
    try? JSONSerialization.data(withJSONObject: g).write(to: out.appendingPathComponent("\(name)_geo.json"))
}
for t in Timepoint.standard {
    save(FaceCore.render(cg, geometry: geo, profile: profile, weeks: t.weeks), "\(name)_\(pid)_w\(Int(t.weeks.rounded())).jpg")
}
save(FaceCore.render(cg, geometry: geo, profile: profile, weeks: 13, gainOverride: 1.6), "\(name)_\(pid)_w13_hi.jpg")
