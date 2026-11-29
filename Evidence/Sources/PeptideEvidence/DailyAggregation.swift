import Foundation

/// Why a sample was left out of the daily values.
public enum SampleExclusion: String, Codable, Sendable, CaseIterable {
    /// The same sample id appeared more than once (for example a repeated import).
    case duplicateSample = "duplicate_sample"
    /// The unit cannot be converted to the metric's canonical unit.
    case incompatibleUnit = "incompatible_unit"
    /// A quantity where a category was expected, or the reverse.
    case wrongValueKind = "wrong_value_kind"
    /// A sleep category this code does not recognise.
    case unrecognizedCategory = "unrecognized_category"
    /// End before start, or a zero-length sleep interval.
    case invalidInterval = "invalid_interval"
    /// Outside the plausible range (see AnalysisPolicy), or longer than 24 hours of sleep.
    case implausibleValue = "implausible_value"
    /// A photo from a camera setup other than the main one. Photos from different cameras
    /// (front/back, other phone) are never compared.
    case otherCameraSetup = "other_camera_setup"
}

/// One value per calendar day, from exactly one source.
public struct DailyValue: Hashable, Sendable {
    public var day: LocalDate
    public var value: Double
    public var sourceId: String
    public var sampleCount: Int
}

/// Daily values for one metric. Days without data are absent: missing data is
/// never filled with zero or an estimate.
public struct DailySeries: Sendable {
    public var metric: MetricID
    public var unit: String
    public var values: [LocalDate: DailyValue]
    public var excluded: [SampleExclusion: Int]
    public var sourceNames: [String: String]

    public func values(in window: DateWindow) -> [DailyValue] {
        window.days.compactMap { values[$0] }
    }

    public func daysBySource(in windows: [DateWindow]) -> [String: Int] {
        var out: [String: Int] = [:]
        for w in windows { for v in values(in: w) { out[v.sourceId, default: 0] += 1 } }
        return out
    }

    public var excludedByReason: [String: Int] {
        Dictionary(uniqueKeysWithValues: excluded.map { ($0.key.rawValue, $0.value) })
    }
}

/// Converts raw samples into daily values. Rules (also in Evidence/README.md):
///
/// - Day boundaries use the analysis time zone (the request's `timeZoneIdentifier`),
///   with DST handled by the calendar. A sample's own recorded time zone is kept in
///   provenance but does not move it between days.
/// - Sources are never added together. Overlapping devices (iPhone and Watch both
///   counting the same walk) would otherwise double count.
///   - Resting heart rate: per day, the "primary" source (the one with data on the most
///     days) is used; another source fills only days the primary lacks. Value = median.
///   - Steps: per day, the single source with the highest total. A sample spanning
///     midnight is split across days in proportion to time.
///   - Sleep: nights run from `sleepDayBoundaryHour` on day D-1 to the same hour on day D
///     (default noon to noon, attributed to the morning of D). Only asleep categories count
///     (core, deep, REM, unspecified); in-bed and awake time never do. Overlapping asleep
///     intervals within a source are merged before summing. Per night, the primary source is
///     used as for heart rate.
/// - Repeated sample ids are counted once.
public enum DailyAggregator {
    struct Sample {
        let sourceId: String
        let start: Date
        let end: Date
        let value: Double
        let sleep: SleepCategory?
    }

    public static func series(metric: MetricID, observations: [HealthObservation], timeZone: TimeZone,
                              policy: AnalysisPolicy = .default) -> DailySeries {
        var (samples, excluded, names) = normalize(observations, metric: metric, policy: policy)
        let values: [LocalDate: DailyValue]
        switch metric {
        case .restingHeartRate: values = restingHeartRate(samples, timeZone)
        case .stepCount: values = steps(samples, timeZone)
        case .sleepAnalysis: values = sleep(samples, timeZone, boundaryHour: policy.sleepDayBoundaryHour)
        default:
            let (photoValues, otherSetups) = photos(samples, timeZone)
            values = photoValues
            if otherSetups > 0 { excluded[.otherCameraSetup, default: 0] += otherSetups }
        }
        return DailySeries(metric: metric, unit: MetricCatalog.definition(metric).dailyValueUnit,
                           values: values, excluded: excluded, sourceNames: names)
    }

    // MARK: Normalisation

    static func normalize(_ observations: [HealthObservation], metric: MetricID,
                          policy: AnalysisPolicy) -> ([Sample], [SampleExclusion: Int], [String: String]) {
        var seen = Set<String>()
        var out: [Sample] = []
        var excluded: [SampleExclusion: Int] = [:]
        var names: [String: String] = [:]
        func drop(_ reason: SampleExclusion) { excluded[reason, default: 0] += 1 }

        for o in observations where o.metric == metric {
            guard seen.insert(o.sampleId).inserted else { drop(.duplicateSample); continue }
            guard o.end >= o.start else { drop(.invalidInterval); continue }
            switch metric {
            case .restingHeartRate:
                guard case let .quantity(raw, unit) = o.value else { drop(.wrongValueKind); continue }
                guard let bpm = UnitNormalizer.perMinute(raw, unit: unit) else { drop(.incompatibleUnit); continue }
                guard bpm.isFinite, bpm >= policy.plausibleRestingHeartRateMin,
                      bpm <= policy.plausibleRestingHeartRateMax else { drop(.implausibleValue); continue }
                out.append(Sample(sourceId: o.source.sourceId, start: o.start, end: o.end, value: bpm, sleep: nil))
            case .stepCount:
                guard case let .quantity(raw, unit) = o.value else { drop(.wrongValueKind); continue }
                guard let count = UnitNormalizer.count(raw, unit: unit) else { drop(.incompatibleUnit); continue }
                guard count.isFinite, count >= 0 else { drop(.implausibleValue); continue }
                out.append(Sample(sourceId: o.source.sourceId, start: o.start, end: o.end, value: count, sleep: nil))
            case .sleepAnalysis:
                guard case let .category(raw) = o.value else { drop(.wrongValueKind); continue }
                guard let category = SleepCategory(rawValue: raw) else { drop(.unrecognizedCategory); continue }
                guard o.end > o.start else { drop(.invalidInterval); continue }
                guard o.end.timeIntervalSince(o.start) <= 24 * 3600 else { drop(.implausibleValue); continue }
                out.append(Sample(sourceId: o.source.sourceId, start: o.start, end: o.end, value: 0, sleep: category))
            default: // photo metrics: one value per photo, in the metric's own unit
                guard case let .quantity(raw, unit) = o.value else { drop(.wrongValueKind); continue }
                guard unit == MetricCatalog.definition(metric).canonicalUnit else { drop(.incompatibleUnit); continue }
                guard raw.isFinite, raw >= 0 else { drop(.implausibleValue); continue }
                out.append(Sample(sourceId: o.source.sourceId, start: o.start, end: o.end, value: raw, sleep: nil))
            }
            names[o.source.sourceId] = o.source.name
        }
        return (out, excluded, names)
    }

    // MARK: Per-metric daily values

    static func restingHeartRate(_ samples: [Sample], _ tz: TimeZone) -> [LocalDate: DailyValue] {
        var perDay: [LocalDate: [String: [Double]]] = [:]
        for s in samples {
            perDay[LocalDate(s.start, in: tz), default: [:]][s.sourceId, default: []].append(s.value)
        }
        let rank = ranking(perDay.mapValues { Set($0.keys) })
        var out: [LocalDate: DailyValue] = [:]
        for (day, bySource) in perDay {
            guard let source = rank.first(where: { bySource[$0] != nil }), let vals = bySource[source] else { continue }
            out[day] = DailyValue(day: day, value: Stats.median(vals), sourceId: source, sampleCount: vals.count)
        }
        return out
    }

    static func steps(_ samples: [Sample], _ tz: TimeZone) -> [LocalDate: DailyValue] {
        var perDay: [LocalDate: [String: (total: Double, count: Int)]] = [:]
        for s in samples {
            for (day, fraction) in allocate(start: s.start, end: s.end, tz) {
                var entry = perDay[day, default: [:]][s.sourceId] ?? (0, 0)
                entry.total += s.value * fraction
                entry.count += 1
                perDay[day, default: [:]][s.sourceId] = entry
            }
        }
        let rank = ranking(perDay.mapValues { Set($0.keys) })
        var out: [LocalDate: DailyValue] = [:]
        for (day, bySource) in perDay {
            // Highest total wins; ties fall back to the overall source ranking.
            let best = bySource.max { a, b in
                if a.value.total != b.value.total { return a.value.total < b.value.total }
                return (rank.firstIndex(of: a.key) ?? .max) > (rank.firstIndex(of: b.key) ?? .max)
            }
            if let best {
                out[day] = DailyValue(day: day, value: best.value.total, sourceId: best.key, sampleCount: best.value.count)
            }
        }
        return out
    }

    static func sleep(_ samples: [Sample], _ tz: TimeZone, boundaryHour: Int) -> [LocalDate: DailyValue] {
        var perNight: [LocalDate: [String: [(Date, Date)]]] = [:]
        for s in samples where s.sleep?.isAsleep == true {
            var night = sleepNight(containing: s.start, boundaryHour: boundaryHour, tz)
            let last = sleepNight(containing: s.end.addingTimeInterval(-0.001), boundaryHour: boundaryHour, tz)
            while night <= last {
                let windowStart = night.adding(days: -1).at(hour: boundaryHour, in: tz)
                let windowEnd = night.at(hour: boundaryHour, in: tz)
                let clippedStart = max(s.start, windowStart)
                let clippedEnd = min(s.end, windowEnd)
                if clippedEnd > clippedStart {
                    perNight[night, default: [:]][s.sourceId, default: []].append((clippedStart, clippedEnd))
                }
                night = night.adding(days: 1)
            }
        }
        let rank = ranking(perNight.mapValues { Set($0.keys) })
        var out: [LocalDate: DailyValue] = [:]
        for (night, bySource) in perNight {
            guard let source = rank.first(where: { bySource[$0] != nil }), let intervals = bySource[source] else { continue }
            let minutes = unionDuration(intervals) / 60
            out[night] = DailyValue(day: night, value: minutes, sourceId: source, sampleCount: intervals.count)
        }
        return out
    }

    /// Photo metrics. The main camera setup (the one with photos on the most days) is the only
    /// one used; photos from other setups are counted as excluded. Day value = median of that
    /// day's photos, so several photos at one check-in reduce noise without counting extra days.
    static func photos(_ samples: [Sample], _ tz: TimeZone) -> ([LocalDate: DailyValue], Int) {
        var perDay: [LocalDate: [String: [Double]]] = [:]
        for s in samples { perDay[LocalDate(s.start, in: tz), default: [:]][s.sourceId, default: []].append(s.value) }
        guard let main = ranking(perDay.mapValues { Set($0.keys) }).first else { return ([:], 0) }
        var out: [LocalDate: DailyValue] = [:]
        for (day, bySetup) in perDay {
            if let vals = bySetup[main] {
                out[day] = DailyValue(day: day, value: Stats.median(vals), sourceId: main, sampleCount: vals.count)
            }
        }
        return (out, samples.filter { $0.sourceId != main }.count)
    }

    // MARK: Helpers

    /// Sources ordered by the number of days they have data (most first), then by id.
    static func ranking(_ sourcesByDay: [LocalDate: Set<String>]) -> [String] {
        var days: [String: Int] = [:]
        for sources in sourcesByDay.values { for s in sources { days[s, default: 0] += 1 } }
        return days.keys.sorted { (-days[$0]!, $0) < (-days[$1]!, $1) }
    }

    /// The night (attributed to the morning it ends) that contains instant `t`.
    static func sleepNight(containing t: Date, boundaryHour: Int, _ tz: TimeZone) -> LocalDate {
        let local = LocalDate(t, in: tz)
        return t >= local.at(hour: boundaryHour, in: tz) ? local.adding(days: 1) : local
    }

    /// Splits [start, end) across calendar days in proportion to time.
    static func allocate(start: Date, end: Date, _ tz: TimeZone) -> [(LocalDate, Double)] {
        let first = LocalDate(start, in: tz)
        let duration = end.timeIntervalSince(start)
        guard duration > 0 else { return [(first, 1)] }
        var out: [(LocalDate, Double)] = []
        var day = first
        for _ in 0..<400 {
            let dayStart = day.startOfDay(in: tz)
            let dayEnd = day.adding(days: 1).startOfDay(in: tz)
            let overlap = min(end, dayEnd).timeIntervalSince(max(start, dayStart))
            if overlap > 0 { out.append((day, overlap / duration)) }
            if dayEnd >= end { break }
            day = day.adding(days: 1)
        }
        return out
    }

    /// Total length covered by possibly overlapping intervals.
    static func unionDuration(_ intervals: [(Date, Date)]) -> TimeInterval {
        let sorted = intervals.sorted { $0.0 < $1.0 }
        guard var current = sorted.first else { return 0 }
        var total: TimeInterval = 0
        for interval in sorted.dropFirst() {
            if interval.0 <= current.1 {
                current.1 = max(current.1, interval.1)
            } else {
                total += current.1.timeIntervalSince(current.0)
                current = interval
            }
        }
        return total + current.1.timeIntervalSince(current.0)
    }
}

/// Unit conversion to canonical units. Unknown units are rejected, never guessed.
public enum UnitNormalizer {
    public static func perMinute(_ value: Double, unit: String) -> Double? {
        switch unit.lowercased().replacingOccurrences(of: " ", with: "") {
        case "count/min", "bpm", "beats/min", "/min", "1/min", "count/minute": return value
        case "count/s", "count/sec", "hz", "/s", "1/s": return value * 60
        default: return nil
        }
    }

    public static func count(_ value: Double, unit: String) -> Double? {
        switch unit.lowercased().replacingOccurrences(of: " ", with: "") {
        case "count", "steps", "step": return value
        default: return nil
        }
    }
}

/// Descriptive statistics. Quantiles use linear interpolation between order
/// statistics (Hyndman-Fan type 7, the default in R and NumPy).
public enum Stats {
    public static func quantile(_ values: [Double], _ q: Double) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let h = Double(sorted.count - 1) * q
        let lo = Int(h.rounded(.down))
        let hi = min(lo + 1, sorted.count - 1)
        return sorted[lo] + (h - Double(lo)) * (sorted[hi] - sorted[lo])
    }

    public static func median(_ values: [Double]) -> Double { quantile(values, 0.5) ?? .nan }

    public static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
}
