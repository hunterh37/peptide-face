import SwiftUI
import SwiftData
import PhotosUI

struct LibraryView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \CheckInPhoto.date, order: .reverse) private var photos: [CheckInPhoto]
    @State private var pickerItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var showCompare = false
    @State private var make3D = false
    @State private var model3D: CGImage?
    @State private var show3D = false

    var body: some View {
        NavigationStack {
            Group {
                if photos.isEmpty {
                    ContentUnavailableView("No photos", systemImage: "person.crop.square",
                                           description: Text("Add a photo with the buttons above."))
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 20) {
                            ForEach(photos) { photo in
                                TimelineRow(photo: photo) { context.delete(photo) }
                            }
                        }
                        .padding()
                    }
                }
            }
            .navigationTitle("Library")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if photos.count >= 2 {
                        Button("Compare", systemImage: "slider.horizontal.below.rectangle") { showCompare = true }
                    }
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button("Camera", systemImage: "camera") { showCamera = true }
                    }
                    Toggle("Generate 3D model", isOn: $make3D).labelsHidden()
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Label("Add photo", systemImage: "photo.badge.plus")
                    }
                }
            }
            .onChange(of: pickerItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) { add(data); if make3D, let cg = Face3DImage.cgImage(data) { model3D = cg; show3D = true } }
                    pickerItem = nil
                }
            }
            .fullScreenCover(isPresented: $showCamera) {
                CameraPicker { image in
                    if let data = image.jpegData(compressionQuality: 0.9) { add(data) }
                }.ignoresSafeArea()
            }
            .sheet(isPresented: $show3D) {
                if let model3D { Face3DView(initialImage: model3D, peptide: Peptide.all.first) }
            }
            .sheet(isPresented: $showCompare) { CompareView(photos: photos) }
        }
    }

    private func add(_ data: Data) {
        context.insert(CheckInPhoto(imageData: data))
    }
}

struct TimelineRow: View {
    let photo: CheckInPhoto
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let image = UIImage(data: photo.imageData) {
                Image(uiImage: image)
                    .resizable().scaledToFill()
                    .frame(height: 260).frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            HStack {
                Text(photo.date, format: .dateTime.year().month().day())
                Spacer()
                Button("Delete", systemImage: "trash", role: .destructive, action: onDelete)
                    .labelStyle(.iconOnly)
            }
            .font(.subheadline)
        }
    }
}

struct CompareView: View {
    let photos: [CheckInPhoto]
    @Environment(\.dismiss) private var dismiss
    @State private var beforeIndex = 0
    @State private var afterIndex = 0
    @State private var split: CGFloat = 0.5

    private var chronological: [CheckInPhoto] { photos.sorted { $0.date < $1.date } }

    var body: some View {
        NavigationStack {
            let list = chronological
            VStack(spacing: 16) {
                if list.count >= 2 {
                    HStack {
                        picker("Before", selection: $beforeIndex, list: list)
                        picker("After", selection: $afterIndex, list: list)
                    }
                    CompareSlider(before: UIImage(data: list[min(beforeIndex, list.count - 1)].imageData),
                                  after: UIImage(data: list[min(afterIndex, list.count - 1)].imageData),
                                  split: $split)
                }
                Spacer()
            }
            .padding()
            .navigationTitle("Compare")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .onAppear { afterIndex = max(0, list.count - 1) }
        }
    }

    private func picker(_ title: String, selection: Binding<Int>, list: [CheckInPhoto]) -> some View {
        Picker(title, selection: selection) {
            ForEach(list.indices, id: \.self) { i in
                Text(list[i].date, format: .dateTime.month().day().year()).tag(i)
            }
        }
        .pickerStyle(.menu)
        .frame(maxWidth: .infinity)
    }
}

struct CompareSlider: View {
    let before: UIImage?
    let after: UIImage?
    @Binding var split: CGFloat

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                layer(after, size: geo.size)
                layer(before, size: geo.size)
                    .mask(alignment: .leading) { Rectangle().frame(width: w * split) }
                Rectangle().fill(.white).frame(width: 3)
                    .overlay(Circle().fill(.white).frame(width: 32, height: 32)
                        .overlay(Image(systemName: "arrow.left.and.right").foregroundStyle(.black)))
                    .offset(x: w * split - 1.5)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                split = min(1, max(0, v.location.x / w))
            })
        }
        .aspectRatio(3.0 / 4.0, contentMode: .fit)
    }

    @ViewBuilder
    private func layer(_ image: UIImage?, size: CGSize) -> some View {
        if let image {
            Image(uiImage: image).resizable().scaledToFill()
                .frame(width: size.width, height: size.height).clipped()
        } else {
            Color.gray.frame(width: size.width, height: size.height)
        }
    }
}
