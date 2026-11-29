import SwiftUI
import SwiftData
import PhotosUI

struct WhatIfView: View {
    let peptide: Peptide
    @Query(sort: \CheckInPhoto.date, order: .reverse) private var photos: [CheckInPhoto]
    @State private var pickerItem: PhotosPickerItem?
    @State private var source: UIImage?
    @State private var result: WhatIfResult?
    @State private var working = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Label("Choose photo", systemImage: "photo")
                }
                if source == nil, photos.isEmpty {
                    Text("Choose a face photo or add one in the Library tab.").foregroundStyle(.secondary)
                }
                if working { ProgressView() }
                if let result {
                    if !result.faceFound {
                        Text("No face detected. The edit was applied to the whole image.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    tile("Original", image: result.original, pct: nil)
                    ForEach(result.variants) { v in tile(v.label, image: v.image, pct: v.probability) }
                    Text("Simulated edit. Probabilities are illustrative model outputs, not a medical prediction.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding()
        }
        .navigationTitle("What-if")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if source == nil, let first = photos.first { source = UIImage(data: first.imageData); run() }
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    source = UIImage(data: data)
                    run()
                }
            }
        }
    }

    private func tile(_ title: String, image: UIImage, pct: Int?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                if let pct { Text("\(pct)%").font(.headline).monospacedDigit() }
            }
            Image(uiImage: image).resizable().scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }

    private func run() {
        guard let image = source else { return }
        working = true
        result = nil
        let model = peptide.whatIf
        Task.detached(priority: .userInitiated) {
            let out = WhatIfEngine.run(photo: image, model: model)
            await MainActor.run { result = out; working = false }
        }
    }
}
