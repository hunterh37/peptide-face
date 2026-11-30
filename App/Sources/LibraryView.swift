import SwiftUI
import SwiftData
import PhotosUI

struct LibraryView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \CheckInPhoto.date, order: .reverse) private var photos: [CheckInPhoto]
    @State private var pickerItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var showCompare = false
    @State private var model3D: CGImage?
    @State private var show3D = false
    @State private var simulate: Peptide?
    @State private var appeared = false

    private var featured: [Peptide] {
        Peptide.all.sorted { ($0.evidenceScore ?? 0, $0.popularity) > ($1.evidenceScore ?? 0, $1.popularity) }
    }
    private var latest: UIImage? { photos.first.flatMap { UIImage(data: $0.imageData) } }
    private var first: CheckInPhoto? { photos.last }
    private var weeks: Int {
        guard let f = first?.date, let l = photos.first?.date else { return 0 }
        return Calendar.current.dateComponents([.weekOfYear], from: f, to: l).weekOfYear ?? 0
    }
    private var checkedInThisWeek: Bool {
        photos.first.map { Calendar.current.isDate($0.date, equalTo: .now, toGranularity: .weekOfYear) } ?? false
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    header
                    hero
                    stats
                    simulateRail
                    if photos.count >= 2 { progressCard }
                    if !photos.isEmpty { timelineStrip }
                    promise
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : 12)
            }
            .screenBackground()
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $simulate) { WhatIfView(peptide: $0) }
            .onChange(of: AppNav.shared.whatIf) { _, p in
                if let p { simulate = p; AppNav.shared.whatIf = nil }
            }
            .onAppear { withAnimation(.easeOut(duration: 0.5)) { appeared = true } }
            .onChange(of: pickerItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) { add(data) }
                    pickerItem = nil
                }
            }
            #if os(iOS)
            .fullScreenCover(isPresented: $showCamera) {
                CameraPicker { image in
                    if let data = image.jpegData(compressionQuality: 0.9) { add(data) }
                }.ignoresSafeArea()
            }
            #endif
            .face3D(isPresented: $show3D, image: model3D, peptide: featured.first)
            .sheet(isPresented: $showCompare) { CompareView(photos: photos) }
        }
    }

    // MARK: Sections

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Date.now, format: .dateTime.weekday(.wide).month().day())
                    .font(.caption.weight(.semibold)).tracking(1.2).textCase(.uppercase)
                    .foregroundStyle(Color.muted)
                Text("Your face").font(.display).foregroundStyle(Color.ink)
            }
            Spacer()
            addMenu {
                Image(systemName: "plus")
                    .font(.body.weight(.semibold)).foregroundStyle(Color.paper)
                    .frame(width: 40, height: 40).background(Circle().fill(Color.ink))
            }
        }
        .padding(.top, 12)
    }

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            if let latest {
                Image(uiImage: latest).resizable().scaledToFill()
                    .frame(maxWidth: .infinity).frame(height: 420).clipped()
                    .overlay(ScanOverlay())
                LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 12) {
                    Text(weeks == 0 ? "WEEK 0 BASELINE" : "WEEK \(weeks)")
                        .font(.caption.weight(.bold)).tracking(1.4).foregroundStyle(.white.opacity(0.75))
                    Text(featured.first.map { "\($0.name) on your face, 6 months" } ?? "See your face in 6 months")
                        .font(.screenTitle).foregroundStyle(.white)
                    HStack(spacing: 10) {
                        Button { simulate = featured.first } label: {
                            Label("Simulate \(featured.first?.name ?? "")", systemImage: "sparkles")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(.black)
                                .padding(.horizontal, 16).padding(.vertical, 10)
                                .background(Capsule().fill(.white))
                        }
                        Button { open3D() } label: {
                            Label("3D", systemImage: "cube")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                                .padding(.horizontal, 16).padding(.vertical, 10)
                                .background(Capsule().stroke(.white.opacity(0.6), lineWidth: 1))
                        }
                    }
                }
                .padding(20)
            } else {
                emptyHero
            }
        }
        .frame(height: 420)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .plainHover()
    }

    private var emptyHero: some View {
        ZStack {
            Color.ink
            ScanOverlay().opacity(0.8)
            VStack(spacing: 18) {
                Image(systemName: "faceid").font(.system(size: 64, weight: .thin)).foregroundStyle(Color.paper)
                Text("Add a face photo to start")
                    .font(.screenTitle).foregroundStyle(Color.paper).multilineTextAlignment(.center)
                Text("Stays on this device.").font(.subheadline).foregroundStyle(Color.paper.opacity(0.6))
                addMenu {
                    Text("Add photo").font(.body.weight(.semibold)).foregroundStyle(Color.ink)
                        .padding(.horizontal, 28).padding(.vertical, 14).background(Capsule().fill(Color.paper))
                }
                Button("Try a sample face") { addSample() }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Color.paper.opacity(0.8))
                    .plainHover()
            }
            .padding(24)
        }
    }

    private var stats: some View {
        HStack(spacing: 0) {
            stat("\(photos.count)", "Check-ins")
            Divider().frame(height: 36)
            stat("\(weeks)", "Weeks tracked")
            Divider().frame(height: 36)
            stat(checkedInThisWeek ? "Done" : "Due", "This week",
                 color: checkedInThisWeek ? .evidenceGood : .evidenceWarn)
        }
        .padding(.vertical, 14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.wash))
    }

    private func stat(_ value: String, _ label: String, color: Color = .ink) -> some View {
        VStack(spacing: 4) {
            Text(value).font(.system(size: 26, weight: .black, design: .serif)).foregroundStyle(color)
                .contentTransition(.numericText())
            Text(label.uppercased()).font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(Color.muted)
        }
        .frame(maxWidth: .infinity)
    }

    private var simulateRail: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Simulate a peptide")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(featured.prefix(8), id: \.id) { p in
                        Button { simulate = p } label: { PeptideTile(peptide: p, face: latest) }
                            .plainHover()
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.horizontal, -20)
        }
    }

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                sectionTitle("Week 0 vs now")
                Spacer()
                Button("Compare") { showCompare = true }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
            }
            if let f = first, let l = photos.first {
                CompareSlider(before: UIImage(data: f.imageData), after: UIImage(data: l.imageData),
                              split: .constant(0.5))
                    .overlay { Color.clear.contentShape(Rectangle()).onTapGesture { showCompare = true } }
                    .overlay(alignment: .topLeading) { chip("Week 0").padding(12) }
                    .overlay(alignment: .topTrailing) { chip("Week \(weeks)").padding(12) }
            }
        }
    }

    private var timelineStrip: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Timeline")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(photos.reversed()) { photo in
                        VStack(spacing: 6) {
                            if let img = UIImage(data: photo.imageData) {
                                Image(uiImage: img).resizable().scaledToFill()
                                    .frame(width: 84, height: 112)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            Text(photo.date, format: .dateTime.month(.abbreviated).day())
                                .font(.caption2.weight(.semibold)).foregroundStyle(Color.muted)
                        }
                        .contextMenu {
                            Button("Delete", systemImage: "trash", role: .destructive) { context.delete(photo) }
                        }
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.horizontal, -20)
        }
    }

    private var promise: some View {
        Label("Photos stay on device. Previews are simulations, separate from evidence.", systemImage: "lock")
            .font(.footnote).foregroundStyle(Color.muted)
    }

    // MARK: Helpers

    private func sectionTitle(_ t: String) -> some View {
        Text(t).font(.rowName).foregroundStyle(Color.ink)
    }

    private func chip(_ t: String) -> some View {
        Text(t.uppercased()).font(.caption2.weight(.bold)).tracking(0.8).foregroundStyle(.white)
            .padding(.horizontal, 8).padding(.vertical, 4).background(Capsule().fill(.black.opacity(0.55)))
    }

    private func addMenu<L: View>(@ViewBuilder label: () -> L) -> some View {
        Menu {
            #if os(iOS)
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button("Take photo", systemImage: "camera") { showCamera = true }
            }
            #endif
            PhotosPicker(selection: $pickerItem, matching: .images) {
                Label("Choose photo", systemImage: "photo")
            }
        } label: { label() }
    }

    private func open3D() {
        guard let data = photos.first?.imageData, let cg = Face3DImage.cgImage(data) else { return }
        model3D = cg
        show3D = true
    }

    private func addSample() {
        guard let url = Bundle.main.url(forResource: "sample_face", withExtension: "jpg"),
              let data = try? Data(contentsOf: url) else { return }
        add(data)
    }

    private func add(_ data: Data) {
        withAnimation(.snappy) { context.insert(CheckInPhoto(imageData: data)) }
    }
}

private struct PeptideTile: View {
    let peptide: Peptide
    let face: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                Group {
                    if let face {
                        Image(uiImage: face).resizable().scaledToFill()
                            .saturation(0.2).brightness(0.05 * peptide.whatIf.effect.glow)
                    } else {
                        Color.wash
                    }
                }
                .frame(width: 150, height: 150).clipped()
                PeptideGlyphView(id: peptide.id).frame(width: 44, height: 44).padding(8)
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            Text(peptide.name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                .lineLimit(2, reservesSpace: true)
            HStack(spacing: 6) {
                EvidenceTag(level: peptide.evidenceLevel, text: peptide.evidenceTagText)
                if let r = peptide.route { Text(r).font(.caption2).foregroundStyle(Color.muted) }
            }
            Text("\(peptide.whatIf.likelyPct)% likely: \(peptide.whatIf.likelyLabel)")
                .font(.caption).foregroundStyle(Color.muted).lineLimit(2, reservesSpace: true)
        }
        .frame(width: 150)
    }
}

/// Face-scan brackets and grid over the hero image.
private struct ScanOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sweep = false

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                Path { p in
                    let inset: CGFloat = 0.16, l: CGFloat = 22
                    let r = CGRect(x: w * inset, y: h * 0.12, width: w * (1 - 2 * inset), height: h * 0.62)
                    for (c, dx, dy) in [(CGPoint(x: r.minX, y: r.minY), 1.0, 1.0), (CGPoint(x: r.maxX, y: r.minY), -1.0, 1.0),
                                        (CGPoint(x: r.minX, y: r.maxY), 1.0, -1.0), (CGPoint(x: r.maxX, y: r.maxY), -1.0, -1.0)] {
                        p.move(to: CGPoint(x: c.x + l * dx, y: c.y)); p.addLine(to: c); p.addLine(to: CGPoint(x: c.x, y: c.y + l * dy))
                    }
                }
                .stroke(.white.opacity(0.8), lineWidth: 1.5)
                Rectangle()
                    .fill(LinearGradient(colors: [.clear, Color(red: 0.56, green: 0.78, blue: 0.6).opacity(0.35)],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(height: 40)
                    .position(x: w / 2, y: sweep ? h * 0.74 : h * 0.12)
            }
        }
        .allowsHitTesting(false)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true)) { sweep = true }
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
