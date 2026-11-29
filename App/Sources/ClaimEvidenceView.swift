import SwiftUI
import PeptideEvidence

// Diagnostic screen for the evidence subsystem (Evidence/). It shows the three separate
// results of PeptideEvidence for a peptide's checked claims. The product UI can restyle or
// replace it using the same calls: ClaimComparisonEngine.compare(_:) and assessLiterature(claimId:).

enum EvidenceEngine {
    static let shared: Result<ClaimComparisonEngine, Error> = Result { try ClaimComparisonEngine.bundled() }
}

struct ClaimEvidenceView: View {
    let peptide: Peptide
    @StateObject private var health = HealthStore()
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
                    Button("Delete imported Health data", role: .destructive) { confirmDelete = true }
                        .disabled(health.isWorking)
                    if let s = health.summary { Text(s).font(.footnote).foregroundStyle(.secondary) }
                } header: {
                    Text("Your data on this device")
                } footer: {
                    Text("Health samples imported by this app are kept in a protected file on this iPhone and never sent anywhere. Deleting them does not remove anything from Apple Health.")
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
        .confirmationDialog("Delete the Health data this app imported?", isPresented: $confirmDelete,
                            titleVisibility: .visible) {
            Button("Delete imported data", role: .destructive) { health.deleteImportedData() }
        } message: {
            Text("Only this app's copy is deleted. Nothing is removed from Apple Health.")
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

    @State private var report: ClaimComparisonReport?
    @State private var generation = 0
    @State private var exposure: ExposureRecord?
    @State private var knowsStart = false
    @State private var startDate = Date()
    @State private var stillTaking = true
    @State private var endDate = Date()
    @State private var message: String?

    /// Ask for start dates or Health access only when Health data can measure this claim.
    private var healthCanMeasure: Bool {
        report?.measurement.metrics.contains { $0.role == .direct || $0.role == .proxy } ?? false
    }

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
                ProgressView()
            }
            if !claim.isSynthetic, peptideId != nil, report != nil {
                if healthCanMeasure {
                    exposureSection
                    healthSection
                } else {
                    Section {
                        Text("Apple Health data cannot measure this claim's outcome, so this screen does not ask for your start date or for Health access.")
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
            Text("Stored only on this device. Route and formulation come from the app's catalogue (\((exposureCompound ?? claim.compound).route.label)). After changing dates, refresh from Apple Health to include the matching days.")
        }
        .onChange(of: startDate) { _, newStart in
            if endDate < newStart { endDate = newStart }
        }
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
                request = ComparisonRequestBuilder.request(claimId: claimId, exposure: exposure, cache: cache,
                                                           asOf: LocalDate(Date(), in: tz), timeZone: tz)
            }
            return engine.compare(request)
        }.value
        if mine == generation { report = result }
    }

    private func refreshHealth() async {
        await health.connect()
        await recompute()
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
        case .notMeasurable: return "Cannot be measured with Apple Health data"
        case .endpointNotSpecified: return "The claim names no measurable outcome"
        case .endpointUnknown: return "Unknown outcome"
        }
    }

    private func format(_ x: Double) -> String { String(format: "%.1f", x) }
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
