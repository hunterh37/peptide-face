import AppKit
import SwiftUI

// Renders EffectArt contact sheets for the vision critic.
// Build: buildq -- swiftc -O App/Sources/EffectArt.swift tools/artlab/main.swift -o <bin>
// Run:   <bin> App/Resources/peptides.json <outdir>

let args = CommandLine.arguments
guard args.count >= 3 else { fatalError("usage: artlab <peptides.json> <outdir>") }
let outDir = args[2]
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
let raw = try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: args[1]))) as! [[String: Any]]

struct Item {
    let id: String
    let name: String
    let weeks: Int
    let effects: [SkinEffectValue]
}

let items: [Item] = raw.map { d in
    let p = d["profile"] as? [String: Any] ?? [:]
    let effects = SkinParameter.allCases.compactMap { k -> SkinEffectValue? in
        let v = (p[k.rawValue] as? NSNumber)?.doubleValue ?? 0
        return v > 0 ? SkinEffectValue(parameter: k, percent: v) : nil
    }
    return Item(id: d["id"] as! String, name: d["name"] as! String, weeks: (p["refWeeks"] as? NSNumber)?.intValue ?? 12, effects: effects)
}

@MainActor func save(_ view: some View, _ name: String) {
    let r = ImageRenderer(content: view)
    r.scale = 2
    guard let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else { fatalError("render failed: \(name)") }
    let path = "\(outDir)/\(name).png"
    try! png.write(to: URL(fileURLWithPath: path))
    print(path)
}

let clocks: [(Double, String)] = [(0.3, "start"), (1.6, "mid"), (3.0, "end")]

@MainActor func parameterSheet(_ pal: ArtPalette) -> some View {
    VStack(alignment: .leading, spacing: 18) {
        ForEach(SkinParameter.allCases) { p in
            VStack(alignment: .leading, spacing: 6) {
                Text(p.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(pal.ink)
                HStack(spacing: 20) {
                    ForEach(clocks, id: \.0) { c in
                        EffectArtView(parameter: p, palette: pal, clock: c.0).frame(width: 300, height: 124)
                    }
                }
            }
        }
    }
    .padding(24)
    .background(pal.paper)
}

@MainActor func glyphSheet(_ pal: ArtPalette, clock: Double) -> some View {
    VStack(alignment: .leading, spacing: 20) {
        ForEach(0..<3, id: \.self) { row in
            HStack(alignment: .top, spacing: 20) {
                ForEach(items[(row * 3)..<min(items.count, row * 3 + 3)], id: \.id) { it in
                    VStack(alignment: .leading, spacing: 6) {
                        PeptideGlyphView(id: it.id, palette: pal, clock: clock).frame(width: 200, height: 200)
                        HStack(spacing: 8) {
                            PeptideGlyphView(id: it.id, palette: pal, clock: clock).frame(width: 44, height: 44)
                            Text(it.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(pal.ink).frame(width: 148, alignment: .leading)
                        }
                    }
                }
            }
        }
    }
    .padding(24)
    .background(pal.paper)
}

@MainActor func boardSheet(_ pal: ArtPalette, _ slice: ArraySlice<Item>) -> some View {
    HStack(alignment: .top, spacing: 28) {
        ForEach(Array(slice), id: \.id) { it in
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    PeptideGlyphView(id: it.id, palette: pal, clock: 3.0).frame(width: 64, height: 64)
                    Text(it.name).font(.system(size: 17, weight: .black, design: .serif)).foregroundStyle(pal.ink)
                }
                if it.effects.isEmpty {
                    Text("No measured skin change in human trials.").font(.system(size: 13)).foregroundStyle(pal.muted)
                } else {
                    PeptideEffectBoard(effects: it.effects, weeks: it.weeks, palette: pal, clock: 3.0)
                }
            }
            .frame(width: 330, alignment: .leading)
        }
    }
    .padding(24)
    .background(pal.paper)
}

MainActor.assumeIsolated {
    save(parameterSheet(.light), "params_light")
    save(parameterSheet(.dark), "params_dark")
    save(glyphSheet(.light, clock: 0.4), "glyphs_light")
    save(glyphSheet(.dark, clock: 1.3), "glyphs_dark")
    var start = 0
    var page = 1
    while start < items.count {
        save(boardSheet(.light, items[start..<min(items.count, start + 3)]), "boards_\(page)")
        start += 3
        page += 1
    }
}
