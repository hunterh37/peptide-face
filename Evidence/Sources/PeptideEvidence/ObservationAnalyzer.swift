import Foundation

/// Describes what changed in one person's data between a baseline and a follow-up
/// window. Descriptive only: no significance test is run, because consecutive days
/// of wearable data are not independent samples, and no probability of benefit is
/// produced. A trial's treatment-versus-placebo difference and this within-person
/// before/after difference are different quantities and are reported separately.
public enum ObservationAnalyzer {
    static let standardLimitations = [
        "This compares two periods of one person's own data. There is no control group, so it cannot show what caused any change.",
        "Daily values come from consumer devices and are estimates, not study instruments.",
        "A change or no change here neither confirms nor refutes the published studies, and steady readings are not evidence that anything is safe.",
    ]

    public static func summarize(series: DailySeries, window: DateWindow, accessBoundary: Date?,
                                 timeZone: TimeZone, policy: AnalysisPolicy) -> WindowSummary {
        let vals = series.values(in: window).map(\.value)
        let inaccessible = accessBoundary.map { boundary in
            window.days.filter { $0.adding(days: 1).startOfDay(in: timeZone) <= boundary }.count
        } ?? 0
        let covered = vals.count
        let coverage = window.dayCount > 0 ? Double(covered) / Double(window.dayCount) : 0
        let meets = series.metric.isFromPhotos
            ? covered >= policy.minPhotoDays
            : covered >= policy.minCoveredDays && coverage >= policy.minCoverageFraction
        return WindowSummary(
            window: window, dayCount: window.dayCount, coveredDays: covered, coverage: coverage,
            inaccessibleDays: inaccessible, unit: series.unit,
            median: vals.isEmpty ? nil : Stats.median(vals), mean: Stats.mean(vals),
            p25: Stats.quantile(vals, 0.25), p75: Stats.quantile(vals, 0.75),
            min: vals.min(), max: vals.max(),
            meetsCoverageRule: meets)
    }

    public static func change(baseline: WindowSummary, followUp: WindowSummary, metric: MetricID,
                              policy: AnalysisPolicy) -> ObservedChange? {
        guard let b = baseline.median, let f = followUp.median else { return nil }
        let absolute = f - b
        let iqr = (baseline.p75 ?? b) - (baseline.p25 ?? b)
        let minDiff = policy.minimumDifference(for: metric)
        let relFloor = policy.minimumRelativeChange(for: metric)
        let threshold = max(minDiff, policy.spreadFactor * iqr, relFloor * abs(b))
        let relative: Double? = b != 0 ? 100 * absolute / abs(b) : nil
        let floorText = relFloor > 0 ? ", \(format(relFloor * 100))% of the baseline median" : ""
        return ObservedChange(
            absolute: absolute, relativePercent: relative,
            relativeNote: b == 0 ? "The baseline median is zero, so a relative change is undefined." : nil,
            unit: baseline.unit,
            observedDirection: absolute > 0 ? "increase" : (absolute < 0 ? "decrease" : "none"),
            threshold: threshold,
            thresholdRule: "A change is called clear when the difference between window medians is at least the largest of \(format(minDiff)) \(baseline.unit)\(floorText) and \(format(policy.spreadFactor)) x the baseline interquartile range (\(format(iqr)) \(baseline.unit)). Engineering default, not a clinical threshold.",
            isClear: absolute != 0 && abs(absolute) >= threshold)
    }

    // MARK: Full personal analysis

    static func analyze(claim: ClaimSpec, endpoint: EndpointDefinition?, compatibility: MeasurementCompatibility,
                        request: ComparisonRequest) -> PersonalObservationResult {
        let policy = request.policy ?? .default
        var result = PersonalObservationResult(
            status: .insufficientData, framing: .none, headline: "", metric: nil, basis: nil, windows: nil,
            baseline: nil, followUp: nil, change: nil, context: [], checks: [], reasons: [], missingInputs: [],
            sources: nil, excludedSamples: [:], limitations: standardLimitations, policy: policy)

        func finish(_ status: PersonalObservationStatus, _ headline: String) -> PersonalObservationResult {
            result.status = status
            result.headline = headline
            return result
        }

        guard let timeZone = TimeZone(identifier: request.timeZoneIdentifier) else {
            result.reasons.append("Unknown time zone \(request.timeZoneIdentifier).")
            result.missingInputs.append("A valid time zone identifier")
            return finish(.insufficientData, "Not enough information: the time zone is not recognised.")
        }

        // 1. Can the endpoint be measured at all?
        let metric: MetricID
        switch compatibility.status {
        case .measurableDirect, .measurableByProxyOnly:
            guard let chosen = compatibility.metrics.first(where: \.usedAsResult)?.metric else {
                return finish(.insufficientData, "No usable observation type was selected.")
            }
            metric = chosen
            result.metric = chosen
            result.basis = compatibility.status == .measurableDirect ? .direct : .proxy
            result.checks.append(.init(code: "endpoint_measurable",
                                       outcome: compatibility.status == .measurableDirect ? .passed : .warning,
                                       detail: compatibility.explanation))
            if compatibility.status == .measurableByProxyOnly {
                result.limitations.append("This uses an indirect proxy, not the endpoint the claim names.")
            }
        case .noAccessibleData:
            result.checks.append(.init(code: "endpoint_measurable", outcome: .warning, detail: compatibility.explanation))
            result.reasons.append(compatibility.explanation)
            result.missingInputs.append(contentsOf: compatibility.missingInputs)
            return finish(.insufficientData, "Not enough data: no readable observations of the measured type.")
        case .notMeasurable, .endpointNotSpecified, .endpointUnknown:
            result.checks.append(.init(code: "endpoint_measurable", outcome: .failed, detail: compatibility.explanation))
            result.reasons.append(compatibility.explanation)
            let label = compatibility.endpointLabel?.lowercased() ?? "this claim's outcome"
            return finish(.notComparable, "Cannot be compared: the available observations do not measure \(label). This is an expected result, not an error.")
        }

        // 2. Is the person's exposure the same thing the claim is about?
        if let e = request.exposure {
            let c = claim.compound
            if e.compound.substanceId != c.substanceId {
                result.checks.append(.init(code: "exposure_identity", outcome: .failed,
                                           detail: "Recorded \(e.compound.substanceId); the claim is about \(c.substanceId)."))
                result.reasons.append("The recorded compound is not the one the claim is about.")
                return finish(.notComparable, "Cannot be compared: the recorded compound differs from the claim's compound.")
            }
            if e.compound.route.isKnown && c.route.isKnown && e.compound.route != c.route {
                result.checks.append(.init(code: "exposure_route", outcome: .failed,
                                           detail: "Taken \(e.compound.route.label); the claim is about \(c.route.label)."))
                result.reasons.append("The route differs from the claim's route, so the claim's evidence does not apply.")
                return finish(.notComparable, "Cannot be compared: the route of administration differs from the claim.")
            }
            if e.compound.formulationIsKnown && c.formulationIsKnown && e.compound.formulation != c.formulation {
                result.checks.append(.init(code: "exposure_formulation", outcome: .failed,
                                           detail: "Recorded formulation \(e.compound.formulation); the claim is about \(c.formulation)."))
                result.reasons.append("The formulation differs from the claim's formulation.")
                return finish(.notComparable, "Cannot be compared: the formulation differs from the claim.")
            }
            var unknown: [String] = []
            if !e.compound.route.isKnown { unknown.append("route") }
            if !e.compound.formulationIsKnown { unknown.append("formulation") }
            result.checks.append(.init(code: "exposure_identity", outcome: unknown.isEmpty ? .passed : .warning,
                                       detail: unknown.isEmpty ? "Recorded compound, route and formulation match the claim."
                                           : "Recorded compound matches; \(unknown.joined(separator: " and ")) not recorded."))
        } else {
            result.checks.append(.init(code: "exposure_identity", outcome: .notApplicable,
                                       detail: "No exposure was recorded."))
        }

        // 3. Windows.
        let start = request.exposure?.startDate
        let windows: AnalysisWindows
        if let explicit = request.windows {
            windows = explicit
            result.framing = start == nil ? .descriptiveTrend : .beforeAfterExposure
            guard explicit.baseline.isValid, explicit.followUp.isValid,
                  explicit.baseline.end < explicit.followUp.start else {
                result.reasons.append("The baseline window must end before the follow-up window starts.")
                result.checks.append(.init(code: "timing", outcome: .failed, detail: "Windows overlap or are reversed."))
                return finish(.notComparable, "Cannot be compared: the two windows overlap or are in the wrong order.")
            }
            if explicit.followUp.end > request.asOf {
                result.reasons.append("The follow-up window extends past the analysis date \(request.asOf).")
                result.checks.append(.init(code: "timing", outcome: .failed, detail: "Follow-up ends in the future."))
                return finish(.insufficientData, "Not enough data yet: the follow-up window has not finished.")
            }
            if let start {
                if explicit.baseline.end >= start {
                    result.reasons.append("The baseline window overlaps the period after the reported start date (\(start)).")
                    result.checks.append(.init(code: "timing", outcome: .failed, detail: "Baseline overlaps exposure."))
                    return finish(.notComparable, "Cannot be compared: the baseline includes days after the start date.")
                }
                if explicit.followUp.start < start {
                    result.reasons.append("The follow-up window starts before the reported start date (\(start)).")
                    result.checks.append(.init(code: "timing", outcome: .failed, detail: "Follow-up precedes exposure."))
                    return finish(.notComparable, "Cannot be compared: the follow-up starts before the start date.")
                }
            }
        } else if let start {
            guard start <= request.asOf else {
                result.reasons.append("The reported start date \(start) is after the analysis date \(request.asOf).")
                return finish(.insufficientData, "Not enough data yet: the reported start date is in the future.")
            }
            let end = min(request.exposure?.endDate ?? request.asOf, request.asOf)
            guard end >= start else {
                result.reasons.append("The reported end date is before the start date.")
                result.checks.append(.init(code: "timing", outcome: .failed, detail: "End date before start date."))
                return finish(.notComparable, "Cannot be compared: the exposure dates are inconsistent.")
            }
            windows = AnalysisWindows(
                baseline: DateWindow(start: start.adding(days: -policy.baselineDays), end: start.adding(days: -1)),
                followUp: DateWindow(start: max(start, end.adding(days: -(policy.followUpDays - 1))), end: end))
            result.framing = .beforeAfterExposure
        } else {
            result.missingInputs.append("A start date for the compound, or two date windows to compare")
            result.reasons.append("Without a start date or explicit windows there is no before and after to compare.")
            return finish(.insufficientData, "Not enough information: add a start date or choose two periods to compare.")
        }
        result.windows = windows
        result.checks.append(.init(code: "timing", outcome: .passed,
                                   detail: "Baseline \(windows.baseline); follow-up \(windows.followUp)."))
        if result.framing == .descriptiveTrend {
            result.limitations.append("No start date was recorded, so this is a trend between two periods, not a response to the compound.")
        }

        // 4. Time horizon of the claim versus the observed exposure.
        if let start, let minDays = claim.timeHorizon?.minDays {
            let exposed = start.days(until: windows.followUp.end) + 1
            if exposed < minDays {
                result.checks.append(.init(code: "time_horizon", outcome: .warning,
                                           detail: "Observed \(exposed) days after the start date; the claim is about \(minDays)+ days."))
                result.limitations.append("The observed period (\(exposed) days) is shorter than the claim's time horizon (\(claim.timeHorizon?.description ?? "\(minDays) days")).")
            } else {
                result.checks.append(.init(code: "time_horizon", outcome: .passed,
                                           detail: "Observed \(exposed) days after the start date."))
            }
        }

        // 5. Daily values, units and coverage.
        let series = DailyAggregator.series(metric: metric, observations: request.observations, timeZone: timeZone,
                                            policy: policy)
        result.excludedSamples = series.excludedByReason
        if let bad = series.excluded[.incompatibleUnit], bad > 0 {
            result.checks.append(.init(code: "units", outcome: .warning,
                                       detail: "\(bad) samples had units that cannot be converted to \(MetricCatalog.definition(metric).canonicalUnit) and were excluded."))
        } else {
            result.checks.append(.init(code: "units", outcome: .passed, detail: "All used samples are in convertible units."))
        }
        let boundary = request.accessBoundary(for: metric)
        let baseline = summarize(series: series, window: windows.baseline, accessBoundary: boundary,
                                 timeZone: timeZone, policy: policy)
        let followUp = summarize(series: series, window: windows.followUp, accessBoundary: boundary,
                                 timeZone: timeZone, policy: policy)
        result.baseline = baseline
        result.followUp = followUp
        let used = series.daysBySource(in: [windows.baseline, windows.followUp])
        result.sources = SourceUsage(
            daysBySource: used,
            sourceNames: series.sourceNames.filter { used[$0.key] != nil },
            note: used.count > 1 ? "Daily values come from \(used.count) different sources; device differences can look like changes." : nil)
        if used.count > 1 {
            result.checks.append(.init(code: "sources", outcome: .warning, detail: result.sources?.note ?? ""))
            result.limitations.append("More than one device or app supplied the values.")
        }

        let coverageRule = metric.isFromPhotos
            ? "at least \(policy.minPhotoDays) days with an accepted photo in each window"
            : "at least \(policy.minCoveredDays) days and \(Int(policy.minCoverageFraction * 100))% of each window"
        if !baseline.meetsCoverageRule || !followUp.meetsCoverageRule {
            for (name, w) in [("baseline", baseline), ("follow-up", followUp)] where !w.meetsCoverageRule {
                var reason = "The \(name) window has data on \(w.coveredDays) of \(w.dayCount) days; the rule needs \(coverageRule)."
                if w.inaccessibleDays > 0, let boundary {
                    reason += " \(w.inaccessibleDays) of its days are before \(LocalDate(boundary, in: timeZone)), the earliest date you allowed this app to read; those days are unknown, not missing."
                }
                result.reasons.append(reason)
            }
            if series.values.isEmpty && !series.excluded.isEmpty {
                result.reasons.append("Every sample was excluded (\(series.excludedByReason.map { "\($0.key): \($0.value)" }.sorted().joined(separator: ", "))).")
            }
            result.checks.append(.init(code: "coverage", outcome: .failed, detail: result.reasons.joined(separator: " ")))
            result.missingInputs.append("More days with \(MetricCatalog.definition(metric).label.lowercased()) data in both windows")
            return finish(.insufficientData, "Not enough data: \(MetricCatalog.definition(metric).label.lowercased()) coverage is below the rule (\(coverageRule)).")
        }
        result.checks.append(.init(code: "coverage", outcome: .passed,
                                   detail: "Baseline \(baseline.coveredDays)/\(baseline.dayCount) days, follow-up \(followUp.coveredDays)/\(followUp.dayCount) days."))

        // 5b. Photos: one camera setup, and comparable capture conditions in both windows.
        if metric.isFromPhotos {
            let other = series.excluded[.otherCameraSetup] ?? 0
            let setup = series.sourceNames[used.keys.first ?? ""] ?? "one camera"
            result.checks.append(.init(code: "camera_setup", outcome: other > 0 ? .warning : .passed,
                                       detail: "Photos from one camera setup (\(setup)) are compared." + (other > 0 ? " \(other) photo(s) from other camera setups were left out." : "")))
            result.limitations.append("Photo indices come from ordinary phone photos. Light, distance, focus and expression change them, and they are not the 3D wrinkle or skin measurements used in trials.")
            var drift: [String] = []
            var compared: [String] = []
            for (m, limit) in [(MetricID.photoSkinLightness, policy.maxLightnessShift), (.photoSharpness, policy.maxSharpnessShift)] {
                let s = DailyAggregator.series(metric: m, observations: request.observations, timeZone: timeZone, policy: policy)
                let b = s.values(in: windows.baseline).map(\.value), f = s.values(in: windows.followUp).map(\.value)
                guard !b.isEmpty, !f.isEmpty else { continue }
                let mb = Stats.median(b), mf = Stats.median(f)
                let label = MetricCatalog.definition(m).label.lowercased()
                if m == .photoSkinLightness {
                    compared.append("\(label) \(format(mb)) vs \(format(mf)) L*")
                    if abs(mf - mb) > limit { drift.append("\(label) moved \(signed(mf - mb)) L* (limit \(format(limit)))") }
                } else if mb > 0 {
                    let shift = mf / mb - 1
                    compared.append("\(label) \(String(format: "%.2f", mb)) vs \(String(format: "%.2f", mf))")
                    if abs(shift) > limit { drift.append("\(label) changed \(signed(shift * 100))% (limit \(format(limit * 100))%)") }
                }
            }
            if !drift.isEmpty {
                result.checks.append(.init(code: "capture_conditions", outcome: .failed, detail: drift.joined(separator: "; ")))
                result.reasons.append("The photos in the two periods were taken in different conditions: \(drift.joined(separator: "; ")). A change in the index could come from the light or focus rather than the skin.")
                result.missingInputs.append("Photos taken the same way in both periods (same place, light, distance and camera)")
                return finish(.notComparable, "Cannot be compared: the photos in the two periods were taken in different conditions.")
            }
            result.checks.append(.init(code: "capture_conditions", outcome: compared.isEmpty ? .warning : .passed,
                                       detail: compared.isEmpty ? "Capture conditions were not recorded." : "Similar conditions: \(compared.joined(separator: "; "))."))
        }

        // 6. Describe the change.
        guard let change = change(baseline: baseline, followUp: followUp, metric: metric, policy: policy),
              let claimed = claim.endpoint?.claimedDirection else {
            return finish(.insufficientData, "Not enough data to describe a change.")
        }
        result.change = change
        result.context = contextResults(endpoint: endpoint, request: request, windows: windows, timeZone: timeZone,
                                        policy: policy, exclude: metric)

        let label = MetricCatalog.definition(metric).label.lowercased()
        let amount = "\(signed(change.absolute)) \(change.unit)" + (change.relativePercent.map { " (\(signed($0))%)" } ?? "")
        let framingNote = result.framing == .descriptiveTrend ? " This is a trend, not a response to the compound." : ""
        if !change.isClear {
            return finish(.noClearChange,
                          "No clear change in \(label): median moved \(amount), within the \(format(change.threshold)) \(change.unit) threshold.\(framingNote)")
        }
        let matches = (claimed == .increase && change.absolute > 0) || (claimed == .decrease && change.absolute < 0)
        return finish(matches ? .observedInClaimedDirection : .observedOppositeDirection,
                      "Median \(label) changed \(amount) between the windows, \(matches ? "in" : "opposite to") the direction the claim states. This describes your data; it does not show the compound caused it.\(framingNote)")
    }

    static func contextResults(endpoint: EndpointDefinition?, request: ComparisonRequest, windows: AnalysisWindows,
                               timeZone: TimeZone, policy: AnalysisPolicy, exclude: MetricID) -> [ContextMetricResult] {
        guard let endpoint else { return [] }
        return endpoint.metricRoles.compactMap { role -> ContextMetricResult? in
            guard role.role == .context, let m = MetricID(rawValue: role.metricId), m != exclude else { return nil }
            let series = DailyAggregator.series(metric: m, observations: request.observations, timeZone: timeZone, policy: policy)
            guard !series.values.isEmpty else { return nil }
            let boundary = request.accessBoundary(for: m)
            let b = summarize(series: series, window: windows.baseline, accessBoundary: boundary, timeZone: timeZone, policy: policy)
            let f = summarize(series: series, window: windows.followUp, accessBoundary: boundary, timeZone: timeZone, policy: policy)
            let c = (b.meetsCoverageRule && f.meetsCoverageRule) ? change(baseline: b, followUp: f, metric: m, policy: policy) : nil
            return ContextMetricResult(metric: m, rationale: role.rationale, baseline: b, followUp: f, change: c,
                                       note: "Context only: shown to help interpret the result, never used as the result.")
        }
    }

    /// One decimal, rounding half away from zero, so every rendering of a value agrees.
    /// Values below 2 in magnitude (photo indices) get up to two decimals, trailing zeros trimmed.
    static func format(_ x: Double) -> String {
        if abs(x) < 2 {
            let r2 = (x * 100).rounded() / 100
            if r2 != (r2 * 10).rounded() / 10 { return String(format: "%.2f", r2) }
        }
        let r = (x * 10).rounded() / 10
        if r == r.rounded() && abs(r) < 1e9 { return String(Int(r)) }
        return String(format: "%.1f", r)
    }

    static func signed(_ x: Double) -> String { (x > 0 ? "+" : "") + format(x) }
}
