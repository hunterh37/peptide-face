import SwiftUI
import SwiftData
import PeptideEvidence

// Diagnostic screen for the evidence subsystem (Evidence/). It shows the three separate
// results of PeptideEvidence for a peptide's checked claims. The product UI can restyle or
// replace it using the same calls: ClaimComparisonEngine.compare(_:) and assessLiterature(claimId:).
// Check-in photos are measured here, on the device (PhotoMeasurements below).

enum EvidenceEngine {
    static let shared: Result<ClaimComparisonEngine, Error> = Result { try ClaimComparisonEngine.bundled() }
}

struct ClaimEvidenceView: View {
    let peptide: Peptide
    @StateObject private var health = HealthStore()
    @ObservedObject private var photoMeasurements = PhotoMeasurements.shared
    @State private var confirmDelete = false

    var body: some View {
        List {
            switch EvidenceEngine.shared {
            case let .failure(error):
                Text("The evidence bundle could not be loaded: \(String(describing: error))")
                    .foregroundStyle(.red)
            case let .success(engine):
                let compound = AppCatalogAdapter.compound(forPeptideId: peptide.id, catalogueRoute: peptide.route)
                let claims = compound.map { engine.bundle.claims(forSubstance: $0.substanceId) } ?? []
                Section {
                    if claims.isEmpty {
                        Text("No checked claims for \(peptide.name) yet.").foregroundStyle(.secondary)
                    }
                    ForEach(claims) { claim in
                        NavigationLink {
                            ClaimDetailView(engine: engine, claim: claim.spec, peptideId: peptide.id,
                                            exposureCompound: compound, health: health)
                        } label: {
                            Text(claim.text)
                        }
                    }
                } header: {
                    Text("Claims about \(peptide.name)")
                }
                Section {
                    NavigationLink {
                        ClaimDetailView(engine: engine, claim: SyntheticDemo.restingHeartRateClaim, peptideId: nil,
                                        exposureCompound: nil, health: health)
                    } label: {
                        Label("Synthetic demo: fictional Compound Z", systemImage: "flask")
                    }
                } header: {
                    Text("Demonstration")
                } footer: {
                    Text("Invented data that shows how the numerical comparison works. It says nothing about any real compound.")
                }
                Section {
                    Button("Delete this app's copies of my data", role: .destructive) { confirmDelete = true }
                        .disabled(health.isWorking || photoMeasurements.isMeasuring)
                    if let s = health.summary { Text(s).font(.footnote).foregroundStyle(.secondary) }
                    if let s = photoMeasurements.message { Text(s).font(.footnote).foregroundStyle(.secondary) }
                } header: {
                    Text("Your data on this device")
                } footer: {
                    Text("Health samples imported by this app and the measurements of your check-in photos are kept in protected files on this iPhone and never sent anywhere. Deleting them does not change your photos or Apple Health.")
                }
                Section {
                    Text(engine.bundle.notice).font(.footnote).foregroundStyle(.secondary)
                    Text("Evidence bundle \(engine.bundle.bundleVersion), retrieved \(String(engine.bundle.generatedAt.prefix(10)))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Evidence check")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Delete this app's copies of your data?", isPresented: $confirmDelete,
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                health.deleteImportedData()
                photoMeasurements.deleteAll()
            }
        } message: {
            Text("Deletes imported Health data and photo measurements stored by this app on this iPhone. Your photos and Apple Health are not changed.")
        }
    }
}

struct ClaimDetailView: View {
    let engine: ClaimComparisonEngine
    let claim: ClaimSpec
    let peptideId: String?
    /// What the person takes, from the catalogue (route-checked). Recorded in their exposure;
    /// it is not assumed to equal the claim's compound.
    let exposureCompound: CompoundIdentity?
    @ObservedObject var health: HealthStore
    @ObservedObject private var photoMeasurements = PhotoMeasurements.shared
    @Environment(\.modelContext) private var modelContext

    @State private var report: ClaimComparisonReport?
    @State private var generation = 0
    @State private var exposure: ExposureRecord?
    @State private var knowsStart = false
    @State private var startDate = Date()
    @State private var stillTaking = true
    @State private var endDate = Date()
    @State private var message: String?

    /// True when a metric selected by `include` has a direct or proxy role for this claim's
    /// outcome (context-only metrics never measure it).
    private func hasMeasuringRole(_ include: (MetricID) -> Bool) -> Bool {
        report?.measurement.metrics.contains { include($0.metric) && ($0.role == .direct || $0.role == .proxy) } ?? false
    }

    /// Ask for a start date only when some data (Health or photos) can measure this claim.
    private var canMeasure: Bool { hasMeasuringRole { _ in true } }
    /// Ask for Health access only when an Apple Health type can measure it.
    private var healthCanMeasure: Bool { hasMeasuringRole { MetricID.healthKitMetrics.contains($0) } }
    /// Offer photo measurement only when a photo metric can measure it.
    private var photosCanMeasure: Bool { hasMeasuringRole { $0.isFromPhotos } }

    var body: some View {
        List {
            Section {
                Text(claim.text)
                if claim.isSynthetic {
                    Label("SYNTHETIC: fictional compound and invented observations", systemImage: "flask")
                        .foregroundStyle(.orange)
                }
            }
            if let report {
                literature(report.literature)
                measurement(report.measurement)
                personal(report.personal)
            } else {
                ScanLineLoader(label: "Reading evidence")
            }
            if !claim.isSynthetic, peptideId != nil, report != nil {
                if canMeasure {
                    exposureSection
                    if healthCanMeasure { healthSection }
                    if photosCanMeasure { photoSection }
                } else {
                    Section {
                        Text("Neither Apple Health data nor check-in photos can measure this claim's outcome, so this screen does not ask for your start date, Health access or photos.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                ForEach(report?.notices ?? [], id: \.self) { Text($0).font(.footnote) }
                if let report {
                    Text("Contracts \(report.schemaVersion) · analysis \(report.analysisVersion) · evidence \(report.evidenceBundleVersion)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Evidence check")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            loadExposure()
            if !claim.isSynthetic { photoMeasurements.load(existingPhotoIds: libraryPhotoIds()) }
            await recompute()
        }
    }

    // MARK: Sections

    private func literature(_ a: LiteratureAssessment) -> some View {
        Section {
            Text(a.status.label).font(.headline)
            Text(a.headline)
            ForEach(a.operationalErrors, id: \.self) { Text($0).font(.footnote).foregroundStyle(.red) }
            if !a.qualifiers.isEmpty {
                DisclosureGroup("What limits this evidence (\(a.qualifiers.count))") {
                    ForEach(a.qualifiers, id: \.code) { Text($0.text).font(.footnote) }
                }
            }
            if !a.appraisals.isEmpty {
                DisclosureGroup("Studies (\(a.appraisals.count))") {
                    ForEach(a.appraisals) { StudyRow(appraisal: $0) }
                }
            }
            if let date = a.retrieval.retrievedAt {
                Text("Searched \(a.retrieval.searches.map(\.source).joined(separator: ", ")) on \(String(date.prefix(10))) (\(a.retrieval.status.rawValue)).")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            Text("1. What the studies found")
        }
    }

    private func measurement(_ m: MeasurementCompatibility) -> some View {
        Section {
            Text(measurementLabel(m.status)).font(.headline)
            Text(m.explanation)
            ForEach(m.metrics, id: \.metric) { x in
                HStack {
                    Text(x.metricLabel)
                    Spacer()
                    Text(x.usedAsResult ? "used" : x.role.rawValue).foregroundStyle(.secondary)
                }
                .font(.footnote)
            }
        } header: {
            Text("2. Can your data measure this?")
        }
    }

    private func personal(_ p: PersonalObservationResult) -> some View {
        Section {
            Text(p.status.label).font(.headline)
            Text(p.headline)
            if let w = p.windows {
                Text("Before: \(w.baseline.description)\nAfter: \(w.followUp.description)").font(.footnote)
            }
            if let b = p.baseline, let f = p.followUp, let bm = b.median, let fm = f.median {
                Text("Median \(format(bm)) → \(format(fm)) \(b.unit) (\(b.coveredDays)/\(b.dayCount) and \(f.coveredDays)/\(f.dayCount) days with data)")
                    .font(.footnote)
            }
            ForEach(p.reasons, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
            DisclosureGroup("Limits of this comparison") {
                ForEach(p.limitations, id: \.self) { Text($0).font(.footnote) }
            }
        } header: {
            Text("3. What changed in your data")
        } footer: {
            Text("A description of your own data, not a test of whether the compound works.")
        }
    }

    private var exposureSection: some View {
        Section {
            Toggle("I know when I started", isOn: $knowsStart)
            if knowsStart {
                DatePicker("Started", selection: $startDate, in: ...Date(), displayedComponents: .date)
                Toggle("Still taking it", isOn: $stillTaking)
                if !stillTaking {
                    DatePicker("Stopped", selection: $endDate, in: startDate...max(startDate, Date()),
                               displayedComponents: .date)
                }
            }
            Button("Save on this device") { saveExposure() }
            if exposure != nil {
                Button("Remove my dates", role: .destructive) { removeExposure() }
            }
        } header: {
            Text("Your use")
        } footer: {
            Text(exposureFooter)
        }
        .onChange(of: startDate) { _, newStart in
            if endDate < newStart { endDate = newStart }
        }
    }

    private var exposureFooter: String {
        let route = (exposureCompound ?? claim.compound).route.label
        let refresh = healthCanMeasure ? " After changing dates, refresh from Apple Health to include the matching days." : ""
        return "Stored only on this device. Route and formulation come from the app's catalogue (\(route)).\(refresh)"
    }

    private var healthSection: some View {
        Section {
            if health.available {
                Button(health.isWorking ? "Refreshing…" : "Refresh from Apple Health") {
                    Task { await refreshHealth() }
                }
                .disabled(health.isWorking)
            } else {
                Text("Apple Health is not available on this device.").foregroundStyle(.secondary)
            }
            if let s = health.summary { Text(s).font(.footnote) }
        } header: {
            Text("Apple Health (optional, read-only)")
        } footer: {
            Text("Reads resting heart rate, sleep and steps. Imported samples stay in a protected file on this device and are never sent anywhere.")
        }
    }

    private var photoSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text("How to take a check-in photo").font(.subheadline)
                Text("Front camera at arm's length, held at eye height. Same place and soft, even light, for example facing a window. No flash. Neutral face with your mouth closed, glasses off and hair away from your face. Use the same setup every time.")
                    .font(.footnote)
            }
            Button(photoMeasurements.isMeasuring ? "Measuring…" : "Measure my check-in photos") {
                Task { await measurePhotos() }
            }
            .disabled(photoMeasurements.isMeasuring)
            if let progress = photoMeasurements.progress {
                Text(progress).font(.footnote).foregroundStyle(.secondary)
            }
            if let status = photoMeasurements.message {
                Text(status).font(.footnote).foregroundStyle(.secondary)
            }
            if !photoMeasurements.records.isEmpty {
                Text("\(photoMeasurements.usableCount) of \(photoMeasurements.records.count) photos usable; the comparison needs at least \(AnalysisPolicy.default.minPhotoDays) days with a usable photo in each period.")
                    .font(.footnote)
                ForEach(photoMeasurements.records) { PhotoMeasurementRow(record: $0) }
            }
        } header: {
            Text("Your check-in photos")
        } footer: {
            Text(photoFooter)
        }
    }

    private var photoFooter: String {
        let health = healthCanMeasure ? "" : " Apple Health data cannot measure this outcome, so this screen does not ask for Health access."
        return "Photos in the Library tab are measured on this iPhone; photos and measurements are never sent anywhere. Only photos from the camera you used on the most days are compared.\(health)"
    }

    // MARK: Actions

    /// Builds the request and runs the comparison off the main thread. Only the newest
    /// computation may update the screen.
    private func recompute() async {
        generation += 1
        let mine = generation
        let engine = self.engine
        let claimId = claim.id
        let synthetic = claim.isSynthetic
        let exposure = self.exposure
        let tz = TimeZone.current
        let result = await Task.detached(priority: .userInitiated) { () -> ClaimComparisonReport in
            let request: ComparisonRequest
            if synthetic {
                request = SyntheticDemo.request(scenario: .clearDecrease)
            } else {
                let cache = (try? ObservationStore.appDefault().load()) ?? ObservationCache()
                // Measurements of accepted check-in photos (none for rejected photos).
                let photoObservations = (try? FacialMeasurementStore.appDefault().observations()) ?? []
                request = ComparisonRequestBuilder.request(claimId: claimId, exposure: exposure, cache: cache,
                                                           asOf: LocalDate(Date(), in: tz), timeZone: tz,
                                                           additional: photoObservations)
            }
            return engine.compare(request)
        }.value
        if mine == generation { report = result }
    }

    private func refreshHealth() async {
        await health.connect()
        await recompute()
    }

    private func measurePhotos() async {
        await photoMeasurements.measure(in: modelContext)
        await recompute()
    }

    /// Ids of the photos in the check-in library, or nil when they cannot be read.
    private func libraryPhotoIds() -> Set<String>? {
        guard let photos = try? modelContext.fetch(FetchDescriptor<CheckInPhoto>()) else { return nil }
        return Set(photos.map { $0.id.uuidString })
    }

    private func loadExposure() {
        guard let peptideId else { return }
        exposure = try? ExposureStore.appDefault().record(id: AppCatalogAdapter.exposureId(forPeptideId: peptideId))
        if let start = exposure?.startDate {
            knowsStart = true
            startDate = start.startOfDay(in: .current)
            stillTaking = exposure?.isOngoing ?? true
            if let end = exposure?.endDate { endDate = end.startOfDay(in: .current) }
        }
    }

    private func saveExposure() {
        guard let peptideId, let compound = exposureCompound else { return }
        let tz = TimeZone.current
        let record = ExposureRecord(
            id: AppCatalogAdapter.exposureId(forPeptideId: peptideId), compound: compound,
            startDate: knowsStart ? LocalDate(startDate, in: tz) : nil,
            endDate: knowsStart && !stillTaking ? LocalDate(max(endDate, startDate), in: tz) : nil,
            isOngoing: knowsStart ? stillTaking : nil, amount: nil, source: "user_reported")
        do {
            try ExposureStore.appDefault().save(record)
            exposure = record
            message = "Saved on this device."
        } catch {
            message = "Could not save: \(error.localizedDescription)"
        }
        Task { await recompute() }
    }

    private func removeExposure() {
        guard let peptideId else { return }
        do {
            try ExposureStore.appDefault().remove(id: AppCatalogAdapter.exposureId(forPeptideId: peptideId))
            exposure = nil
            knowsStart = false
            message = "Your dates were removed from this device."
        } catch {
            message = "Could not remove your dates: \(error.localizedDescription)"
        }
        Task { await recompute() }
    }

    private func measurementLabel(_ s: MeasurementStatus) -> String {
        switch s {
        case .measurableDirect: return "Measurable with your data"
        case .measurableByProxyOnly: return "Only an indirect proxy is available"
        case .noAccessibleData: return "No accessible data"
        case .notMeasurable: return "Cannot be measured with Apple Health data or photos"
        case .endpointNotSpecified: return "The claim names no measurable outcome"
        case .endpointUnknown: return "Unknown outcome"
        }
    }

    private func format(_ x: Double) -> String { String(format: "%.1f", x) }
}

/// One measured check-in photo: when it was taken, then its wrinkle index or why it is not used.
struct PhotoMeasurementRow: View {
    let record: FacialMeasurementRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(captureText).font(.subheadline)
            if record.accepted, let metrics = record.metrics {
                Text("Measured · wrinkle index \(String(format: "%.2f", metrics.wrinkleIndex))").font(.footnote)
            } else {
                Text("Not used: \(reasons)").font(.footnote)
                if let first = record.issues.first {
                    Text(first.code.guidance).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Text(record.camera.description).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    private var captureText: String {
        let date = record.capture.date.formatted(date: .abbreviated, time: .shortened)
        return record.capture.source == .appRecordDate ? "\(date) (time added to the app)" : date
    }

    private var reasons: String {
        record.issues.isEmpty ? "it could not be measured" : record.issues.map(\.code.title).joined(separator: "; ")
    }
}

/// Measures check-in photos on this iPhone, one at a time and off the main thread, and keeps
/// the results for the Evidence screens. One shared instance, so a run keeps going (and cannot
/// start twice) when the person leaves the screen, and deleting the data stops a running pass
/// from writing anything afterwards. Measurements stay on the device and are never logged.
@MainActor
final class PhotoMeasurements: ObservableObject {
    static let shared = PhotoMeasurements()

    /// Newest capture first.
    @Published private(set) var records: [FacialMeasurementRecord] = []
    @Published private(set) var isMeasuring = false
    /// "Measuring 3 of 12…" while a pass runs.
    @Published private(set) var progress: String?
    @Published private(set) var message: String?
    /// Changed by `deleteAll()`; a pass that sees a new value stops without writing.
    private var generation = 0

    private init() {}

    var usableCount: Int { records.filter(\.accepted).count }

    /// Reloads the list. Given the library's photo ids, first drops the measurements of
    /// photos that were deleted, so they no longer count in the comparison.
    func load(existingPhotoIds: Set<String>?) {
        do {
            let store = try FacialMeasurementStore.appDefault()
            if let ids = existingPhotoIds { try store.reconcile(existingPhotoIds: ids) }
            records = try store.records().reversed()
        } catch {
            message = "Could not read the photo measurements: \(error.localizedDescription)"
        }
    }

    /// Measures every library photo without a current measurement, newest first.
    func measure(in context: ModelContext) async {
        guard !isMeasuring else { return }
        isMeasuring = true
        message = nil
        defer {
            isMeasuring = false
            progress = nil
        }
        let run = generation
        let timeZone = TimeZone.current
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        do {
            let store = try FacialMeasurementStore.appDefault()
            // Ids only: holding the model objects would keep every image loaded for the whole pass.
            let ids = try context.fetch(FetchDescriptor<CheckInPhoto>())
                .sorted { $0.date > $1.date }
                .map { $0.id.uuidString }
            try store.reconcile(existingPhotoIds: Set(ids))
            records = try store.records().reversed()
            guard !ids.isEmpty else {
                message = "No check-in photos yet. Add them in the Library tab."
                return
            }
            let pending = try store.photosNeedingMeasurement(ids)
            guard !pending.isEmpty else {
                message = "All \(ids.count) photos are already measured."
                return
            }
            let participantId = try store.participantId()
            var measured = 0
            for (index, photoId) in pending.enumerated() {
                guard generation == run else { return }
                progress = "Measuring \(index + 1) of \(pending.count)…"
                // Look the photo up again: it may have been deleted while the previous one was measured.
                guard let photo = try Self.imageAndDate(of: photoId, in: context) else { continue }
                let data = photo.data
                let added = photo.date
                let record = await Task.detached(priority: .userInitiated) {
                    Self.measureOne(data, photoId: photoId, participantId: participantId, appRecordDate: added,
                                    timeZone: timeZone, appVersion: appVersion)
                }.value
                // The data was deleted while this photo was measured: write nothing.
                guard generation == run else { return }
                try store.upsert([record])
                records = try store.records().reversed()
                measured += 1
            }
            message = "Measured \(measured) photo\(measured == 1 ? "" : "s") on this iPhone."
        } catch {
            message = "Could not measure the photos: \(error.localizedDescription)"
        }
    }

    /// Deletes every photo measurement and the participant id. The photos themselves are kept.
    func deleteAll() {
        generation += 1
        do {
            try FacialMeasurementStore.appDefault().removeAll()
            records = []
            message = "Photo measurements deleted from this app. Your photos are unchanged."
        } catch {
            message = "Could not delete the photo measurements: \(error.localizedDescription)"
        }
    }

    /// The stored image and record date of one library photo, or nil when it no longer exists.
    private static func imageAndDate(of photoId: String, in context: ModelContext) throws -> (data: Data, date: Date)? {
        guard let photo = try context.fetch(FetchDescriptor<CheckInPhoto>()).first(where: { $0.id.uuidString == photoId })
        else { return nil }
        return (photo.imageData, photo.date)
    }

    /// Runs off the main actor (about a second per photo). A photo that cannot be decoded or
    /// analysed is stored as unreadable, so one bad file never stops the pass.
    nonisolated private static func measureOne(_ data: Data, photoId: String, participantId: String,
                                               appRecordDate: Date, timeZone: TimeZone,
                                               appVersion: String?) -> FacialMeasurementRecord {
        do {
            let result = try ApplePhotoReader.analyze(data)
            return FacialMeasurementRecord.make(photoId: photoId, participantId: participantId,
                                                analysis: result.analysis, metadata: result.metadata,
                                                appRecordDate: appRecordDate, timeZone: timeZone,
                                                appVersion: appVersion)
        } catch {
            return FacialMeasurementRecord.unreadable(photoId: photoId, participantId: participantId,
                                                      appRecordDate: appRecordDate, timeZone: timeZone,
                                                      appVersion: appVersion)
        }
    }
}

struct StudyRow: View {
    let appraisal: StudyAppraisal

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(appraisal.citation).font(.subheadline)
                Spacer()
                Text(appraisal.counted ? appraisal.contribution.rawValue : "not counted")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("\(appraisal.design.label)\(appraisal.sampleSize.map { ", n=\($0)" } ?? "")")
                .font(.caption).foregroundStyle(.secondary)
            Text(appraisal.findingSummary).font(.footnote)
            ForEach(appraisal.applicabilityNotes, id: \.self) { Text("• \($0)").font(.caption) }
            if let link = appraisal.identifiers.first, let url = URL(string: link.url) {
                Link("\(link.kind.uppercased()) \(link.value)", destination: url)
                    .font(.caption)
                    .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 2)
    }
}
