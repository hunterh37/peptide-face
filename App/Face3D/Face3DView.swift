import SwiftUI
import RealityKit
import PhotosUI

/// HumanHD body with the user's face, peptide week scrubber. Shared by iOS and visionOS.
struct Face3DView: View {
    @State var model = Face3DModel()
    var initialImage: CGImage?
    var peptide: Peptide?
    @State private var pickerItem: PhotosPickerItem?
    @State private var spin: Float = 0
    @Environment(\.dismiss) private var dismiss
    #if os(visionOS)
    @Environment(\.openWindow) private var openWindow
    @State private var vialDragging = false
    private let vialHome = SIMD3<Float>(0.2, -0.17, 0.12)
    #endif

    var body: some View {
        VStack(spacing: 12) {
            if model.phase == .ready {
                HStack {
                    Text(model.title).font(.headline)
                    Spacer()
                    Text(model.liveWeeks == 0 ? "Today" : Face3DLiveControls.weeksLabel(model.liveWeeks))
                        .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            ZStack {
                RealityView { content in
                    content.add(model.stage.root)
                    #if os(visionOS)
                    let vial = Self.makeVial()
                    vial.position = vialHome
                    content.add(vial)
                    #endif
                    #if os(iOS)
                    content.camera = .virtual
                    let cam = PerspectiveCamera()
                    cam.camera.fieldOfViewInDegrees = 22
                    cam.name = "cam"
                    content.add(cam)
                    let light = DirectionalLight()
                    light.light.intensity = 2400
                    light.look(at: .zero, from: SIMD3(0.6, 2.4, 1.6), relativeTo: nil)
                    content.add(light)
                    #endif
                } update: { content in
                    let c = model.stage.headCenter
                    #if os(iOS)
                    if let cam = content.entities.first(where: { $0.name == "cam" }) {
                        cam.look(at: c, from: c + SIMD3(0, 0.02, 0.62), relativeTo: nil)
                    }
                    #else
                    // Volume: scale the head into view, centered.
                    model.stage.root.scale = SIMD3(repeating: 1.6)
                    model.stage.root.position = -c * 1.6
                    #endif
                    model.stage.root.orientation = simd_quatf(angle: spin, axis: SIMD3(0, 1, 0))
                    #if os(visionOS)
                    if let vial = content.entities.first(where: { $0.name == "vial" }) {
                        Self.tint(vial, model.vial)
                        vial.isEnabled = model.phase == .ready && model.vial != nil
                    }
                    if model.pulse > 0, !content.entities.contains(where: { $0.name == "pulse\(model.pulse)" }) {
                        content.add(Self.pulse(id: model.pulse))
                    }
                    #endif
                }
                #if os(visionOS)
                .gesture(DragGesture().targetedToEntity(where: .has(InputTargetComponent.self))
                    .onChanged { v in
                        vialDragging = true
                        guard let parent = v.entity.parent else { return }
                        v.entity.position = v.convert(v.location3D, from: .local, to: parent)
                    }
                    .onEnded { v in
                        let e = v.entity
                        let hit = simd_length(e.position) < 0.16
                        if hit, let p = model.vial {
                            var t = e.transform; t.translation = .zero; t.scale = SIMD3(repeating: 0.05)
                            e.move(to: t, relativeTo: e.parent, duration: 0.35, timingFunction: .easeIn)
                            model.apply(p)
                        }
                        Task {
                            try? await Task.sleep(for: .milliseconds(hit ? 450 : 0))
                            var home = e.transform; home.translation = vialHome; home.scale = .one
                            e.transform.scale = hit ? .init(repeating: 0.05) : e.transform.scale
                            e.move(to: home, relativeTo: e.parent, duration: hit ? 0.4 : 0.25, timingFunction: .easeOut)
                            vialDragging = false
                        }
                    })
                .simultaneousGesture(DragGesture().onChanged { if !vialDragging { spin = Float($0.translation.width) / 150 } })
                #else
                .gesture(DragGesture().onChanged { spin = Float($0.translation.width) / 150 })
                #endif
                if case .working(let s) = model.phase {
                    #if os(visionOS)
                    // Volume: no opaque plate at the front face; small, pushed back, see-through.
                    FaceBuildLoader(stage: s, opaque: false).id(0)
                        .frame(width: 320, height: 320)
                        .frame(depth: 0)
                        .offset(z: -200)
                        .allowsHitTesting(false)
                    #else
                    FaceBuildLoader(stage: s).id(0)
                    #endif
                }
                if case .failed(let s) = model.phase { Text(s).padding().background(.thinMaterial, in: .rect(cornerRadius: 12)) }
                if model.phase == .empty { Text("Import a face photo") .foregroundStyle(.secondary) }
            }
            if model.phase == .ready {
                #if os(iOS)
                Menu {
                    ForEach(Peptide.all.filter { $0.profile != nil }) { p in Button(p.name) { model.apply(p) } }
                } label: { Label(model.peptide == nil ? "Choose peptide" : "Change peptide", systemImage: "drop") }
                #endif
                #if os(iOS)
                Face3DReadout(model: model)
                Face3DLiveControls(model: model)
                #endif
            }
            #if os(iOS)
            HStack {
                PhotosPicker(selection: $pickerItem, matching: .images) { Label("Import face", systemImage: "person.crop.square") }
                Toggle("Male body", isOn: $model.male).fixedSize()
            }
            #endif
            Text("Simulated on device. Not a medical prediction.").font(.footnote).foregroundStyle(.secondary)
        }
        .padding()
        .overlay {
            if let b = model.banner {
                VStack(spacing: 4) {
                    Text(b.uppercased()).font(.system(size: 64, weight: .black, design: .serif)).lineLimit(1).minimumScaleFactor(0.4)
                    Text("APPLIED").font(.system(size: 22, weight: .heavy)).tracking(6).foregroundStyle(.green)
                }
                .padding(.horizontal, 40).padding(.vertical, 24)
                #if os(visionOS)
                .glassBackgroundEffect()
                #else
                .background(.ultraThinMaterial, in: .rect(cornerRadius: 24))
                #endif
                .transition(.scale(scale: 0.6).combined(with: .opacity))
                .task(id: model.pulse) {
                    try? await Task.sleep(for: .seconds(1.8))
                    withAnimation(.easeOut(duration: 0.4)) { model.banner = nil }
                }
                .allowsHitTesting(false)
            }
        }
        .animation(.spring(duration: 0.45, bounce: 0.35), value: model.banner)
        #if os(visionOS)
        .ornament(attachmentAnchor: .scene(.bottomFront)) {
            HStack(spacing: 12) {
                Button { openWindow(id: "face3d-panel", value: 1) } label: { Label("Peptides", systemImage: "slider.horizontal.3") }
                PhotosPicker(selection: $pickerItem, matching: .images) { Label("Import face", systemImage: "person.crop.square") }
            }
            .padding(12).glassBackgroundEffect()
        }
        .onChange(of: model.phase) { _, p in if p == .ready { openWindow(id: "face3d-panel", value: 1) } }
        #endif
        #if os(iOS)
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.body.weight(.semibold)).frame(width: 32, height: 32)
                    .background(.thinMaterial, in: .circle)
            }
            .accessibilityLabel("Close").padding(12)
        }
        #endif
        .onAppear {
            Face3DModel.current = model
            #if os(visionOS)
            openWindow(id: "face3d-panel", value: 1)
            #endif
        }
        .task { if let initialImage, model.phase == .empty { await model.load(initialImage, peptide: peptide) } }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self), let cg = Face3DImage.cgImage(data) else { return }
                await model.load(cg, peptide: peptide ?? model.peptide)
            }
        }
    }
}

#if os(visionOS)
extension Face3DView {
    /// Glass vial with cap and tinted liquid; draggable.
    static func makeVial() -> Entity {
        let root = Entity(); root.name = "vial"
        var glass = PhysicallyBasedMaterial()
        glass.baseColor = .init(tint: .init(white: 1, alpha: 1)); glass.roughness = 0.05
        glass.blending = .transparent(opacity: 0.25)
        let body = ModelEntity(mesh: .generateCylinder(height: 0.07, radius: 0.014), materials: [glass])
        let liquid = ModelEntity(mesh: .generateCylinder(height: 0.045, radius: 0.012), materials: [UnlitMaterial(color: .systemTeal)])
        liquid.name = "liquid"; liquid.position.y = -0.01
        var capM = PhysicallyBasedMaterial(); capM.baseColor = .init(tint: .darkGray); capM.metallic = 0.8; capM.roughness = 0.3
        let cap = ModelEntity(mesh: .generateCylinder(height: 0.014, radius: 0.0155), materials: [capM])
        cap.position.y = 0.042
        root.addChild(body); root.addChild(liquid); root.addChild(cap)
        root.components.set(InputTargetComponent())
        root.components.set(CollisionComponent(shapes: [.generateBox(size: [0.05, 0.1, 0.05])]))
        root.components.set(HoverEffectComponent())
        return root
    }

    static func tint(_ vial: Entity, _ p: Peptide?) {
        guard let p, let liquid = vial.findEntity(named: "liquid") as? ModelEntity else { return }
        liquid.model?.materials = [UnlitMaterial(color: UIColor(Face3DVial.color(p)))]
    }

    /// Expanding, fading shell around the head when a vial lands.
    static func pulse(id: Int) -> Entity {
        var m = UnlitMaterial(color: .white); m.blending = .transparent(opacity: 0.35)
        let e = ModelEntity(mesh: .generateSphere(radius: 0.12), materials: [m])
        e.name = "pulse\(id)"; e.scale = .init(repeating: 0.4)
        e.components.set(OpacityComponent(opacity: 0.6))
        var t = e.transform; t.scale = .init(repeating: 1.5)
        e.move(to: t, relativeTo: nil, duration: 0.7, timingFunction: .easeOut)
        Task { @MainActor in
            for i in 1...14 { try? await Task.sleep(for: .milliseconds(50)); e.components.set(OpacityComponent(opacity: 0.6 * (1 - Float(i) / 14))) }
            e.removeFromParent()
        }
        return e
    }
}
#endif

enum Face3DImage {
    /// Decodes with EXIF orientation applied.
    static func cgImage(_ data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: 2000]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }
}

/// Image and peptide handed to the visionOS volumetric "face3d" window.
@MainActor
enum Face3DLaunch {
    static var pending: [UUID: (image: CGImage, peptide: Peptide?)] = [:]
    static var latest: (image: CGImage, peptide: Peptide?)?

    static func stage(_ image: CGImage, peptide: Peptide?) -> UUID {
        let id = UUID()
        pending[id] = (image, peptide)
        latest = (image, peptide)
        return id
    }
}

extension View {
    /// iOS: sheet. visionOS: opens the volumetric face3d window with the image.
    func face3D(isPresented: Binding<Bool>, image: CGImage?, peptide: Peptide?) -> some View {
        modifier(Face3DPresenter(isPresented: isPresented, image: image, peptide: peptide))
    }
}

private struct Face3DPresenter: ViewModifier {
    @Binding var isPresented: Bool
    var image: CGImage?
    var peptide: Peptide?
    #if os(visionOS)
    @Environment(\.openWindow) private var openWindow
    #endif

    func body(content: Content) -> some View {
        #if os(visionOS)
        content.onChange(of: isPresented) { _, show in
            guard show else { return }
            isPresented = false
            if let image { openWindow(id: "face3d", value: Face3DLaunch.stage(image, peptide: peptide)) }
        }
        #else
        content.sheet(isPresented: $isPresented) {
            if let image { Face3DView(initialImage: image, peptide: peptide) }
        }
        #endif
    }
}
