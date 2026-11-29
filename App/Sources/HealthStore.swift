import Foundation
import PeptideEvidence

/// Optional, read-only Apple Health access. Imports resting heart rate, sleep and steps into
/// the PeptideEvidence on-device copy (protected file, never uploaded). The app works fully
/// without it. Used by CheckInView ("Connect Apple Health") and ClaimEvidenceView.
@MainActor
final class HealthStore: ObservableObject {
    @Published var summary: String?
    @Published private(set) var isWorking = false
    @Published private(set) var lastImport: HealthImportReport?

    let available = HealthKitObservationSource.isHealthDataAvailable
    private let source = HealthKitObservationSource()

    /// User-initiated connect or refresh. Shows the read-only permission sheet when needed,
    /// then re-reads the bounded history window in full so the local copy mirrors what
    /// HealthKit currently allows (HealthKit never reports withdrawn read access; data just
    /// stops being visible). Finishing the permission request does not mean access was
    /// granted, so empty results are reported as "no accessible data", never "denied".
    func connect() async {
        guard !isWorking else { return }
        guard available else {
            summary = "Health data is not available on this device."
            return
        }
        isWorking = true
        defer { isWorking = false }
        do {
            try await source.requestReadAuthorization()
        } catch {
            summary = "Apple Health could not be connected: \(error.localizedDescription)"
            return
        }
        do {
            let today = LocalDate(Date(), in: .current)
            // Cover a baseline before the earliest start date the person has saved.
            let earliestStart = (try? ExposureStore.appDefault().all())?.compactMap(\.startDate).min()
            let importer = HealthObservationImporter(
                provider: source, store: try ObservationStore.appDefault(),
                historyDays: HealthObservationImporter.historyDays(coveringStart: earliestStart, asOf: today))
            let report = await importer.refresh(fullRead: true)
            lastImport = report
            summary = report.userSummary
        } catch {
            summary = "Could not open the on-device Health copy: \(error.localizedDescription)"
        }
    }

    /// Deletes this app's imported copy. Nothing is deleted from Apple Health. An import
    /// still running elsewhere in the app writes nothing afterwards (ObservationStore.generation).
    func deleteImportedData() {
        guard !isWorking else { return }
        do {
            try ObservationStore.appDefault().removeAll()
            lastImport = nil
            summary = "Imported Health data deleted from this app. Apple Health itself is unchanged."
        } catch {
            summary = "Could not delete the imported data: \(error.localizedDescription)"
        }
    }
}
