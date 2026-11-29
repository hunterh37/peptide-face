import Foundation

/// Translation between the PeptideFace app's existing data and this subsystem's contracts.
/// Everything that depends on not-yet-agreed app storage is isolated here.
public enum AppCatalogAdapter {
    /// PeptideFace `peptides.json` id -> compound identity.
    ///
    /// PROVISIONAL: the catalogue now records `route` but not substance or formulation, so
    /// this table supplies them where the catalogue is unambiguous. `collagen-lmw` (low-
    /// molecular-weight collagen peptides) is a hydrolyzed collagen peptide product, like
    /// several curated trials (for example Kim 2018, Kim 2022, Seong 2024). Everything else,
    /// including topical `collagen-cream`, maps to nil: oral evidence never transfers.
    public static let provisionalMappings: [String: CompoundIdentity] = [
        "collagen": CompoundIdentity(substanceId: "collagen_hydrolysate", formulation: "hydrolyzed_collagen_peptides",
                                     route: .oral, productName: nil),
        "collagen-lmw": CompoundIdentity(substanceId: "collagen_hydrolysate",
                                         formulation: "hydrolyzed_collagen_peptides", route: .oral, productName: nil),
    ]

    public static func compound(forPeptideId id: String) -> CompoundIdentity? { provisionalMappings[id] }

    /// The mapping, checked against the catalogue's own route text (`peptides.json` "route",
    /// for example "Oral", "Topical", "Injectable / oral"). Returns nil when that route
    /// disagrees with the mapping or names several routes, so a catalogue edit can never
    /// make evidence cross routes. A missing catalogue route falls back to the mapping.
    public static func compound(forPeptideId id: String, catalogueRoute: String?) -> CompoundIdentity? {
        guard let mapped = provisionalMappings[id] else { return nil }
        guard let catalogueRoute else { return mapped }
        return route(fromCatalogue: catalogueRoute) == mapped.route ? mapped : nil
    }

    /// Catalogue route text -> Route. Several routes ("Injectable / oral") -> .mixed; unknown -> nil.
    public static func route(fromCatalogue text: String) -> Route? {
        let parts = text.lowercased().split(whereSeparator: { "/,;&".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !parts.isEmpty else { return nil }
        if parts.count > 1 { return .mixed }
        switch parts[0] {
        case "oral", "by mouth": return .oral
        case "topical": return .topical
        case "intravenous", "iv": return .intravenous
        case "subcutaneous", "subcutaneous injection": return .subcutaneousInjection
        case "intramuscular", "intramuscular injection": return .intramuscularInjection
        case "injectable", "injection": return .other // route of injection not specified
        default: return nil
        }
    }

    /// Exposure record id used for a peptide when the provisional ExposureStore holds it.
    public static func exposureId(forPeptideId id: String) -> String { "peptide:\(id)" }
}

/// Builds a ComparisonRequest from locally stored data. Only observations that can fall
/// inside the analysis windows are included.
public enum ComparisonRequestBuilder {
    /// - Parameter additional: observations from other on-device sources (photo measurements),
    ///   filtered to the same date range.
    public static func request(claimId: String, exposure: ExposureRecord?, cache: ObservationCache, asOf: LocalDate,
                               timeZone: TimeZone, windows: AnalysisWindows? = nil,
                               policy: AnalysisPolicy = .default,
                               additional: [HealthObservation] = []) -> ComparisonRequest {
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
            observations: cache.observations(from: from, to: to)
                + additional.filter { o in (from.map { o.end >= $0 } ?? true) && o.start < to },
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
