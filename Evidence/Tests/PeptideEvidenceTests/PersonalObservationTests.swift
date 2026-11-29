import XCTest
@testable import PeptideEvidence

final class PersonalObservationTests: XCTestCase {
    var engine: ClaimComparisonEngine!

    override func setUpWithError() throws {
        engine = ClaimComparisonEngine(bundle: try bundled())
    }

    let fixed = Date(timeIntervalSince1970: 1_795_900_000)

    // MARK: Synthetic numerical comparison

    func testSyntheticDecreaseIsReproducible() throws {
        let first = engine.compare(SyntheticDemo.request(scenario: .clearDecrease), now: fixed)
        let second = engine.compare(SyntheticDemo.request(scenario: .clearDecrease), now: fixed)
        XCTAssertEqual(try PEJSON.encoder().encode(first), try PEJSON.encoder().encode(second))

        let p = first.personal
        XCTAssertEqual(p.status, .observedInClaimedDirection)
        XCTAssertEqual(p.framing, .beforeAfterExposure)
        XCTAssertEqual(p.metric, .restingHeartRate)
        let change = try XCTUnwrap(p.change)
        XCTAssertEqual(change.absolute, -5, accuracy: 0.11)
        XCTAssertEqual(change.relativePercent ?? 0, -8.05, accuracy: 0.2)
        XCTAssertTrue(change.isClear)
        XCTAssertEqual(p.baseline?.coveredDays, 28)
        XCTAssertEqual(p.followUp?.coveredDays, 28)
        XCTAssertEqual(p.windows?.baseline, DateWindow(start: day("2026-09-26"), end: day("2026-10-23")))
        XCTAssertEqual(p.windows?.followUp, DateWindow(start: day("2026-11-01"), end: day("2026-11-28")))
        // Steps are context, never the result.
        XCTAssertEqual(p.context.map(\.metric), [.stepCount])
        XCTAssertTrue(first.notices.first?.hasPrefix("SYNTHETIC") ?? false)
    }

    func testNoUnderlyingChangeIsNoClearChange() {
        XCTAssertEqual(engine.compare(SyntheticDemo.request(scenario: .noChange)).personal.status, .noClearChange)
    }

    func testOppositeDirectionIsReported() {
        var request = SyntheticDemo.request(scenario: .noChange)
        let start = SyntheticDemo.defaultStart
        request.observations = request.observations.filter { $0.metric != .restingHeartRate }
            + dailyRHR(from: start.adding(days: -28), values: Array(repeating: 60, count: 28), idPrefix: "b")
            + dailyRHR(from: SyntheticDemo.defaultAsOf.adding(days: -27), values: Array(repeating: 66, count: 28), idPrefix: "f")
        let p = engine.compare(request).personal
        XCTAssertEqual(p.status, .observedOppositeDirection)
        XCTAssertEqual(p.change?.absolute, 6)
    }

    func testSmallCanonicalFixtureDecodesAndCompares() throws {
        let data = try Data(contentsOf: fixtureURL("synthetic-rhr-small.request.json"))
        let request = try PEJSON.decoder().decode(ComparisonRequest.self, from: data)
        XCTAssertEqual(request.policy?.minCoveredDays, 7)
        XCTAssertEqual(request.policy?.baselineDays, 28, "omitted policy keys take defaults")
        let p = engine.compare(request).personal
        XCTAssertEqual(p.status, .observedInClaimedDirection)
        XCTAssertEqual(p.change?.absolute, -4)
        XCTAssertTrue(p.checks.contains { $0.code == "time_horizon" && $0.outcome == .warning })
    }

    // MARK: Missing data and coverage

    func testSparseFollowUpIsInsufficientData() {
        let p = engine.compare(SyntheticDemo.request(scenario: .sparseFollowUp)).personal
        XCTAssertEqual(p.status, .insufficientData)
        XCTAssertTrue(p.reasons.contains { $0.contains("follow-up window has data on") })
        XCTAssertNil(p.change)
    }

    func testNoStartDateAndNoWindowsIsInsufficientWithMissingInput() {
        var request = SyntheticDemo.request(scenario: .clearDecrease)
        request.exposure = nil
        let p = engine.compare(request).personal
        XCTAssertEqual(p.status, .insufficientData)
        XCTAssertEqual(p.framing, .none)
        XCTAssertFalse(p.missingInputs.isEmpty)
    }

    func testWithoutExposureItIsADescriptiveTrend() {
        let p = engine.compare(SyntheticDemo.request(scenario: .clearDecrease, withExposure: false)).personal
        XCTAssertEqual(p.framing, .descriptiveTrend)
        XCTAssertEqual(p.status, .observedInClaimedDirection)
        XCTAssertTrue(p.limitations.contains { $0.contains("not a response to the compound") })
        XCTAssertTrue(p.headline.contains("trend"))
    }

    func testMissingBaselineIsInsufficientData() {
        var request = SyntheticDemo.request(scenario: .clearDecrease)
        let start = SyntheticDemo.defaultStart.startOfDay(in: newYork)
        request.observations.removeAll { $0.metric == .restingHeartRate && $0.start < start }
        let p = engine.compare(request).personal
        XCTAssertEqual(p.status, .insufficientData)
        XCTAssertEqual(p.baseline?.coveredDays, 0)
    }

    func testIncompatibleUnitsAreExcludedAndReported() {
        var request = SyntheticDemo.request(scenario: .clearDecrease)
        request.observations = request.observations.map { o in
            guard o.metric == .restingHeartRate, case let .quantity(v, _) = o.value else { return o }
            var copy = o
            copy.value = .quantity(value: v, unit: "mmHg")
            return copy
        }
        let p = engine.compare(request).personal
        XCTAssertEqual(p.status, .insufficientData)
        XCTAssertGreaterThan(p.excludedSamples["incompatible_unit"] ?? 0, 0)
        XCTAssertTrue(p.checks.contains { $0.code == "units" && $0.outcome == .warning })
    }

    func testLimitedHistoryIsUnknownNotMissing() {
        var request = SyntheticDemo.request(scenario: .clearDecrease)
        // Person allowed reading only from the start date: the baseline predates it.
        let boundary = SyntheticDemo.defaultStart.startOfDay(in: newYork)
        request.observations.removeAll { $0.end < boundary }
        request.accessBoundaries = [MetricID.restingHeartRate.rawValue: boundary]
        let p = engine.compare(request).personal
        XCTAssertEqual(p.status, .insufficientData)
        XCTAssertEqual(p.baseline?.inaccessibleDays, 28)
        XCTAssertTrue(p.reasons.contains { $0.contains("unknown, not missing") })
    }

    func testZeroBaselineHasNoRelativeChange() throws {
        let baseline = WindowSummary(window: DateWindow(start: day("2026-11-01"), end: day("2026-11-07")), dayCount: 7,
                                     coveredDays: 7, coverage: 1, inaccessibleDays: 0, unit: "count", median: 0, mean: 0,
                                     p25: 0, p75: 0, min: 0, max: 0, meetsCoverageRule: true)
        var followUp = baseline
        followUp.median = 3000
        let c = try XCTUnwrap(ObservationAnalyzer.change(baseline: baseline, followUp: followUp, metric: .stepCount,
                                                         policy: .default))
        XCTAssertNil(c.relativePercent)
        XCTAssertNotNil(c.relativeNote)
        XCTAssertEqual(c.absolute, 3000)
        XCTAssertTrue(c.isClear)
    }

    func testClearChangeThresholdUsesBaselineSpread() throws {
        let noisy = WindowSummary(window: DateWindow(start: day("2026-11-01"), end: day("2026-11-07")), dayCount: 7,
                                  coveredDays: 7, coverage: 1, inaccessibleDays: 0, unit: "count/min", median: 60,
                                  mean: 60, p25: 54, p75: 66, min: 50, max: 70, meetsCoverageRule: true)
        var followUp = noisy
        followUp.median = 56
        let c = try XCTUnwrap(ObservationAnalyzer.change(baseline: noisy, followUp: followUp, metric: .restingHeartRate,
                                                         policy: .default))
        XCTAssertEqual(c.threshold, 6) // 0.5 x IQR 12 beats the 2 count/min floor
        XCTAssertFalse(c.isClear)
    }

    // MARK: Not comparable

    func testSkinEndpointIsNotComparableWithHealthData() {
        var request = SyntheticDemo.request(scenario: .clearDecrease)
        request.claimId = "collagen-oral-skin-elasticity"
        request.exposure = ExposureRecord(id: "c", compound: collagenOral, startDate: SyntheticDemo.defaultStart)
        let r = engine.compare(request)
        XCTAssertEqual(r.measurement.status, .notMeasurable)
        XCTAssertTrue(r.measurement.metrics.allSatisfy { $0.role == .unrelated && !$0.usedAsResult })
        XCTAssertEqual(r.personal.status, .notComparable)
        XCTAssertNil(r.personal.change, "heart rate, sleep and steps must not stand in for skin elasticity")
        // The literature result is unaffected.
        XCTAssertEqual(r.literature.status, .mixed)
    }

    func testLiteratureSurvivesMissingObservations() {
        let r = engine.compare(ComparisonRequest(claimId: "collagen-oral-skin-elasticity", asOf: day("2026-11-28"),
                                                 timeZoneIdentifier: "America/New_York", observations: []))
        XCTAssertEqual(r.literature.status, .mixed)
        XCTAssertEqual(r.measurement.status, .notMeasurable)
        XCTAssertEqual(r.personal.status, .notComparable)
    }

    func testMeasurableEndpointWithoutDataIsNoAccessibleData() {
        let m = engine.measurementCompatibility(claimId: SyntheticDemo.restingHeartRateClaim.id, metricsWithData: [.stepCount])
        XCTAssertEqual(m.status, .noAccessibleData)
        XCTAssertFalse(m.explanation.lowercased().contains("denied"))
        XCTAssertTrue(m.explanation.contains("cannot tell"))
    }

    func testRouteMismatchIsNotComparable() {
        var request = SyntheticDemo.request(scenario: .clearDecrease)
        request.exposure?.compound.route = .subcutaneousInjection
        let p = engine.compare(request).personal
        XCTAssertEqual(p.status, .notComparable)
        XCTAssertTrue(p.checks.contains { $0.code == "exposure_route" && $0.outcome == .failed })
    }

    func testCompoundMismatchIsNotComparable() {
        var request = SyntheticDemo.request(scenario: .clearDecrease)
        request.exposure?.compound = collagenOral
        XCTAssertEqual(engine.compare(request).personal.status, .notComparable)
    }

    func testUnknownRouteIsAWarningNotAGuess() {
        var request = SyntheticDemo.request(scenario: .clearDecrease)
        request.exposure?.compound.route = .unspecified
        let p = engine.compare(request).personal
        XCTAssertEqual(p.status, .observedInClaimedDirection)
        XCTAssertTrue(p.checks.contains { $0.code == "exposure_identity" && $0.outcome == .warning })
    }

    func testBaselineOverlappingExposureIsNotComparable() {
        var request = SyntheticDemo.request(scenario: .clearDecrease)
        let start = SyntheticDemo.defaultStart
        request.windows = AnalysisWindows(baseline: DateWindow(start: start.adding(days: -10), end: start.adding(days: 3)),
                                          followUp: DateWindow(start: start.adding(days: 10), end: start.adding(days: 30)))
        XCTAssertEqual(engine.compare(request).personal.status, .notComparable)
    }

    func testOverlappingWindowsAreNotComparable() {
        var request = SyntheticDemo.request(scenario: .clearDecrease, withExposure: false)
        request.windows = AnalysisWindows(baseline: DateWindow(start: day("2026-10-01"), end: day("2026-10-20")),
                                          followUp: DateWindow(start: day("2026-10-15"), end: day("2026-10-30")))
        XCTAssertEqual(engine.compare(request).personal.status, .notComparable)
    }

    func testFutureStartDateIsInsufficient() {
        var request = SyntheticDemo.request(scenario: .clearDecrease)
        request.exposure?.startDate = day("2026-12-25")
        XCTAssertEqual(engine.compare(request).personal.status, .insufficientData)
    }

    // MARK: Wording

    func testResultsMakeNoCausalOrProbabilityClaims() throws {
        let reports = [
            engine.compare(SyntheticDemo.request(scenario: .clearDecrease)),
            engine.compare(SyntheticDemo.request(scenario: .noChange)),
            engine.compare(SyntheticDemo.request(scenario: .sparseFollowUp)),
        ]
        for r in reports {
            let text = String(decoding: try PEJSON.encoder().encode(r), as: UTF8.self).lowercased()
            for banned in ["probability", "% chance", "likely to work", "proves that", "safe to take", "it works",
                           "caused by the compound", "the compound worked"] {
                XCTAssertFalse(text.contains(banned), "found \"\(banned)\"")
            }
            XCTAssertTrue(r.personal.limitations.contains { $0.contains("cannot show what caused") })
            XCTAssertTrue(r.personal.limitations.contains { $0.contains("not evidence that anything is safe") })
        }
        let decrease = reports[0].personal.headline
        XCTAssertTrue(decrease.contains("does not show the compound caused it"))
    }
}
