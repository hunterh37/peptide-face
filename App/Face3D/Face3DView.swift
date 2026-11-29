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

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                RealityView { content in
                    content.add(model.stage.root)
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
                }
                .gesture(DragGesture().onChanged { spin = Float($0.translation.width) / 150 })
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
            if model.frames.count > 1 {
                Picker("Week", selection: Binding(get: { model.week }, set: { i in Task { await model.select(i) } })) {
                    ForEach(model.labels.indices, id: \.self) { Text(model.labels[$0]).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            HStack {
                PhotosPicker(selection: $pickerItem, matching: .images) { Label("Import face", systemImage: "person.crop.square") }
                Toggle("Male body", isOn: $model.male).fixedSize()
            }
            Text("Simulated on device. Not a medical prediction.").font(.footnote).foregroundStyle(.secondary)
        }
        .padding()
        #if os(iOS)
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.body.weight(.semibold)).frame(width: 32, height: 32)
                    .background(.thinMaterial, in: .circle)
            }
            .accessibilityLabel("Close").padding(12)
        }
        #endif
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
