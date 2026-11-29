import Foundation

/// Clearly labelled synthetic data for demonstrations and tests.
///
/// "Compound Z" does not exist. Its claim and observations are invented, deterministic
/// (no randomness), and marked synthetic in the claim text, the source names and every
/// observation's provenance. They demonstrate the numerical comparison and imply nothing
/// about any real peptide.
public enum SyntheticDemo {
    public static let compoundZ = CompoundIdentity(substanceId: "synthetic_compound_z",
                                                   formulation: "synthetic_capsule", route: .oral,
                                                   productName: "Compound Z (fictional)")

    public static let restingHeartRateClaim = ClaimSpec(
        id: "synthetic-demo-rhr",
        text: "SYNTHETIC DEMO CLAIM: \"Compound Z lowers resting heart rate within 4 weeks.\" Compound Z is fictional; this claim exists only to exercise the numerical comparison.",
        compound: compoundZ,
        endpoint: EndpointRef(endpointId: "resting_heart_rate", claimedDirection: .decrease),
        population: nil,
        timeHorizon: TimeHorizon(minDays: 28, maxDays: nil, description: "4 weeks"),
        assessable: true, vaguenessReasons: [], isSynthetic: true)

    public static let claims: [ClaimSpec] = [restingHeartRateClaim]

    public enum Scenario: String, CaseIterable, Sendable {
        /// Resting heart rate about 5 count/min lower in follow-up; activity and sleep unchanged.
        case clearDecrease = "clear_decrease"
        /// Same as clearDecrease but the watch was barely worn during follow-up.
        case sparseFollowUp = "sparse_follow_up"
        /// Resting heart rate unchanged.
        case noChange = "no_change"
    }

    public static let defaultAsOf = LocalDate(year: 2026, month: 11, day: 28)
    public static let defaultStart = LocalDate(year: 2026, month: 10, day: 24)
    public static let defaultTimeZone = "America/New_York"

    static let watch = ObservationSource(sourceId: "synthetic.fixture.watch", name: "SYNTHETIC Watch",
                                         deviceName: "Synthetic Watch", deviceModel: "Watch", productType: "Synthetic1,1")
    static let phone = ObservationSource(sourceId: "synthetic.fixture.phone", name: "SYNTHETIC iPhone",
                                         deviceName: "Synthetic iPhone", deviceModel: "iPhone", productType: "Synthetic2,1")

    /// Synthetic resting heart rate, steps (two overlapping sources) and sleep (in-bed plus stages).
    public static func observations(scenario: Scenario, start: LocalDate = defaultStart, asOf: LocalDate = defaultAsOf,
                                    timeZoneIdentifier: String = defaultTimeZone) -> [HealthObservation] {
        let tz = TimeZone(identifier: timeZoneIdentifier)!
        let provenance = Provenance(origin: .syntheticFixture, importedAt: nil, recordedTimeZone: timeZoneIdentifier,
                                    wasUserEntered: false)
        var out: [HealthObservation] = []
        let first = start.adding(days: -40)
        var day = first
        var i = 0
        while day <= asOf {
            let after = day >= start
            let wiggle = 1.5 * sin(Double(i) * 1.7)
            let wornToday = !(scenario == .sparseFollowUp && after && i % 6 != 0)
            func at(_ minutes: Int) -> Date { day.startOfDay(in: tz).addingTimeInterval(Double(minutes) * 60) }
            func obs(_ id: String, _ metric: MetricID, _ value: ObservationValue, _ s: Date, _ e: Date,
                     _ source: ObservationSource) -> HealthObservation {
                HealthObservation(sampleId: "synthetic-\(id)-\(day)", metric: metric, value: value, start: s, end: e,
                            source: source, provenance: provenance)
            }
            if wornToday {
                let rhr = 62 + wiggle - ((scenario != .noChange && after) ? 5 : 0)
                out.append(obs("rhr", .restingHeartRate, .quantity(value: (rhr * 10).rounded() / 10, unit: "count/min"),
                               at(6 * 60), at(6 * 60 + 1), watch))
                // Watch steps: two blocks. Phone steps: overlapping, lower total (phone left on a desk).
                out.append(obs("steps-watch-am", .stepCount, .quantity(value: 4200 + 300 * wiggle, unit: "count"),
                               at(8 * 60), at(12 * 60), watch))
                out.append(obs("steps-watch-pm", .stepCount, .quantity(value: 3800, unit: "count"),
                               at(13 * 60), at(19 * 60), watch))
                // Sleep for the night ending this morning: in bed 23:00-07:00, stages inside it.
                let bed = at(-60)
                out.append(obs("inbed-watch", .sleepAnalysis, .category(SleepCategory.inBed.rawValue),
                               bed, at(7 * 60), watch))
                out.append(obs("core1", .sleepAnalysis, .category(SleepCategory.asleepCore.rawValue),
                               at(-40), at(60), watch))
                out.append(obs("deep", .sleepAnalysis, .category(SleepCategory.asleepDeep.rawValue),
                               at(60), at(150), watch))
                out.append(obs("awake", .sleepAnalysis, .category(SleepCategory.awake.rawValue),
                               at(150), at(165), watch))
                out.append(obs("rem", .sleepAnalysis, .category(SleepCategory.asleepREM.rawValue),
                               at(165), at(260), watch))
                out.append(obs("core2", .sleepAnalysis, .category(SleepCategory.asleepCore.rawValue),
                               at(260), at(400), watch))
            }
            out.append(obs("steps-phone", .stepCount, .quantity(value: 5100, unit: "count"),
                           at(8 * 60), at(18 * 60), phone))
            out.append(obs("inbed-phone", .sleepAnalysis, .category(SleepCategory.inBed.rawValue),
                           at(-75), at(7 * 60), phone))
            day = day.adding(days: 1)
            i += 1
        }
        return out
    }

    public static func exposure(start: LocalDate = defaultStart) -> ExposureRecord {
        ExposureRecord(id: "synthetic-exposure-z", compound: compoundZ, startDate: start, endDate: nil,
                       isOngoing: true, amount: ReportedAmount(value: 1, unit: "capsule", frequency: "daily"),
                       source: "synthetic_fixture")
    }

    /// A complete synthetic request for the resting heart rate demo claim.
    public static func request(scenario: Scenario, withExposure: Bool = true) -> ComparisonRequest {
        let windows: AnalysisWindows? = withExposure ? nil : AnalysisWindows(
            baseline: DateWindow(start: defaultStart.adding(days: -28), end: defaultStart.adding(days: -1)),
            followUp: DateWindow(start: defaultAsOf.adding(days: -27), end: defaultAsOf))
        return ComparisonRequest(claimId: restingHeartRateClaim.id, exposure: withExposure ? exposure() : nil,
                                 windows: windows, asOf: defaultAsOf, timeZoneIdentifier: defaultTimeZone,
                                 observations: observations(scenario: scenario))
    }
}
