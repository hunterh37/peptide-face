import Foundation

/// Translation between the PeptideFace app's existing data and this subsystem's contracts.
/// Everything that depends on not-yet-agreed app storage is isolated here.
public enum AppCatalogAdapter {
    /// PeptideFace `peptides.json` id -> compound identity.
    ///
    /// PROVISIONAL: the app catalogue has no route or formulation fields, so this table
    /// supplies them for the peptides where the catalogue text is unambiguous
    /// ("Hydrolyzed collagen peptides taken orally"). Other peptides map to nil until the
    /// catalogue records substance, formulation and route explicitly; no route is guessed.
    public static let provisionalMappings: [String: CompoundIdentity] = [
        "collagen": CompoundIdentity(substanceId: "collagen_hydrolysate", formulation: "hydrolyzed_collagen_peptides",
                                     route: .oral, productName: nil),
    ]

    public static func compound(forPeptideId id: String) -> CompoundIdentity? { provisionalMappings[id] }

    /// Exposure record id used for a peptide when the provisional ExposureStore holds it.
    public static func exposureId(forPeptideId id: String) -> String { "peptide:\(id)" }
}

/// Builds a ComparisonRequest from locally stored data. Only observations that can fall
/// inside the analysis windows are included.
public enum ComparisonRequestBuilder {
    public static func request(claimId: String, exposure: ExposureRecord?, cache: ObservationCache, asOf: LocalDate,
                               timeZone: TimeZone, windows: AnalysisWindows? = nil,
                               policy: AnalysisPolicy = .default) -> ComparisonRequest {
        let earliestDay: LocalDate?
        if let windows {
            earliestDay = windows.baseline.start
        } else if let start = exposure?.startDate {
            earliestDay = start.adding(days: -policy.baselineDays)
        } else {
            earliestDay = nil
        }
        // One day of margin on each side for samples that cross midnight or the sleep boundary.
        let from = earliestDay?.adding(days: -1).startOfDay(in: timeZone)
        let to = asOf.adding(days: 2).startOfDay(in: timeZone)
        return ComparisonRequest(
            claimId: claimId, exposure: exposure, windows: windows, asOf: asOf,
            timeZoneIdentifier: timeZone.identifier,
            observations: cache.observations(from: from, to: to),
            accessBoundaries: cache.accessBoundaries, policy: policy)
    }

    /// The date range the analysis will read, for a bounded Health reconciliation before comparing.
    public static func reconciliationInterval(exposure: ExposureRecord?, windows: AnalysisWindows?, asOf: LocalDate,
                                              timeZone: TimeZone, policy: AnalysisPolicy = .default) -> DateInterval? {
        let first = windows?.baseline.start ?? exposure?.startDate?.adding(days: -policy.baselineDays)
        guard let first else { return nil }
        return DateInterval(start: first.adding(days: -1).startOfDay(in: timeZone),
                            end: asOf.adding(days: 1).startOfDay(in: timeZone))
    }
}
