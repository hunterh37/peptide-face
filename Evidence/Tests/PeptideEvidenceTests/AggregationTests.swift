import XCTest
@testable import PeptideEvidence

final class AggregationTests: XCTestCase {
    // MARK: Sleep

    func testInBedTimeIsNotAddedToSleepStages() {
        let obs = [
            sleepSample("bed", .inBed, "2026-11-09T23:00:00-05:00", "2026-11-10T07:00:00-05:00"),
            sleepSample("core", .asleepCore, "2026-11-09T23:30:00-05:00", "2026-11-10T02:00:00-05:00"),
            sleepSample("awake", .awake, "2026-11-10T02:00:00-05:00", "2026-11-10T02:30:00-05:00"),
            sleepSample("rem", .asleepREM, "2026-11-10T02:30:00-05:00", "2026-11-10T06:30:00-05:00"),
        ]
        let s = DailyAggregator.series(metric: .sleepAnalysis, observations: obs, timeZone: newYork)
        // 150 min core + 240 min REM; in-bed (480) and awake (30) are excluded.
        XCTAssertEqual(s.values[day("2026-11-10")]?.value, 390)
        XCTAssertEqual(s.values.count, 1)
    }

    func testOverlappingAsleepIntervalsFromOneSourceAreMerged() {
        let obs = [
            sleepSample("unspecified", .asleepUnspecified, "2026-11-09T23:00:00-05:00", "2026-11-10T03:00:00-05:00"),
            sleepSample("deep", .asleepDeep, "2026-11-10T01:00:00-05:00", "2026-11-10T04:00:00-05:00"),
        ]
        let s = DailyAggregator.series(metric: .sleepAnalysis, observations: obs, timeZone: newYork)
        XCTAssertEqual(s.values[day("2026-11-10")]?.value, 300) // 23:00-04:00, not 240 + 180
    }

    func testTwoSleepSourcesAreNotAdded() {
        var obs: [HealthObservation] = []
        // Watch records three nights, the third-party app one overlapping night.
        for d in ["2026-11-10", "2026-11-11", "2026-11-12"] {
            let night = day(d)
            let start = night.adding(days: -1).at(hour: 23, in: newYork)
            obs.append(HealthObservation(sampleId: "w-\(d)", metric: .sleepAnalysis, value: .category("asleep_core"),
                                   start: start, end: start.addingTimeInterval(7 * 3600), source: watchSource,
                                   provenance: Provenance(origin: .syntheticFixture)))
        }
        obs.append(sleepSample("app", .asleepUnspecified, "2026-11-10T22:00:00-05:00", "2026-11-11T07:00:00-05:00",
                               source: thirdPartySource))
        let s = DailyAggregator.series(metric: .sleepAnalysis, observations: obs, timeZone: newYork)
        XCTAssertEqual(s.values[day("2026-11-11")]?.value, 420, "primary source only, never 420 + 540")
        XCTAssertEqual(s.values[day("2026-11-11")]?.sourceId, "test.watch")
    }

    func testSleepIsAttributedToTheMorningItEndsAndNapsToTheNextNight() {
        let obs = [
            sleepSample("night", .asleepCore, "2026-11-09T23:00:00-05:00", "2026-11-10T06:00:00-05:00"),
            sleepSample("nap", .asleepCore, "2026-11-10T15:00:00-05:00", "2026-11-10T15:30:00-05:00"),
        ]
        let s = DailyAggregator.series(metric: .sleepAnalysis, observations: obs, timeZone: newYork)
        XCTAssertEqual(s.values[day("2026-11-10")]?.value, 420)
        XCTAssertEqual(s.values[day("2026-11-11")]?.value, 30)
        XCTAssertNil(s.values[day("2026-11-09")])
    }

    func testMissingNightsStayMissing() {
        let obs = [sleepSample("bed-only", .inBed, "2026-11-09T23:00:00-05:00", "2026-11-10T07:00:00-05:00")]
        let s = DailyAggregator.series(metric: .sleepAnalysis, observations: obs, timeZone: newYork)
        XCTAssertTrue(s.values.isEmpty, "a night with only in-bed time has no sleep value; it is not zero")
    }

    // MARK: Steps

    func testOverlappingStepSourcesAreNotSummed() {
        let obs = [
            quantity("phone", .stepCount, 5000, unit: "count", "2026-11-10T08:00:00-05:00", "2026-11-10T18:00:00-05:00",
                     source: phoneSource),
            quantity("watch", .stepCount, 8000, unit: "count", "2026-11-10T07:00:00-05:00", "2026-11-10T20:00:00-05:00"),
        ]
        let s = DailyAggregator.series(metric: .stepCount, observations: obs, timeZone: newYork)
        XCTAssertEqual(s.values[day("2026-11-10")]?.value, 8000)
        XCTAssertEqual(s.values[day("2026-11-10")]?.sourceId, "test.watch")
    }

    func testStepsSpanningMidnightAreSplitByTime() {
        let obs = [quantity("late", .stepCount, 1200, unit: "count", "2026-11-10T23:30:00-05:00", "2026-11-11T00:30:00-05:00")]
        let s = DailyAggregator.series(metric: .stepCount, observations: obs, timeZone: newYork)
        XCTAssertEqual(s.values[day("2026-11-10")]?.value ?? 0, 600, accuracy: 1e-9)
        XCTAssertEqual(s.values[day("2026-11-11")]?.value ?? 0, 600, accuracy: 1e-9)
    }

    func testDayBoundariesUseTheAnalysisTimeZone() {
        // 03:30 UTC on 2 Nov is the evening of 1 Nov in Los Angeles.
        let obs = [quantity("x", .stepCount, 100, unit: "count", "2026-11-02T03:30:00Z")]
        XCTAssertNotNil(DailyAggregator.series(metric: .stepCount, observations: obs, timeZone: losAngeles)
            .values[day("2026-11-01")])
        XCTAssertNotNil(DailyAggregator.series(metric: .stepCount, observations: obs,
                                               timeZone: TimeZone(identifier: "UTC")!).values[day("2026-11-02")])
    }

    func testDaylightSavingDayHasTwentyFiveHours() {
        // US clocks fall back on 1 Nov 2026: a sample covering the whole local day stays on that day.
        let start = day("2026-11-01").startOfDay(in: newYork)
        let end = day("2026-11-02").startOfDay(in: newYork)
        XCTAssertEqual(end.timeIntervalSince(start), 25 * 3600)
        let obs = [HealthObservation(sampleId: "dst", metric: .stepCount, value: .quantity(value: 2500, unit: "count"),
                               start: start, end: end, source: watchSource, provenance: Provenance(origin: .syntheticFixture))]
        let s = DailyAggregator.series(metric: .stepCount, observations: obs, timeZone: newYork)
        XCTAssertEqual(s.values.count, 1)
        XCTAssertEqual(s.values[day("2026-11-01")]?.value ?? 0, 2500, accuracy: 1e-9)
    }

    // MARK: Heart rate, units, duplicates

    func testRestingHeartRateUsesOnePrimarySourcePerDay() {
        let watch = dailyRHR(from: day("2026-11-01"), values: [60, 61, 62])
        let other = dailyRHR(from: day("2026-11-01"), values: [70], source: phoneSource)
        let s = DailyAggregator.series(metric: .restingHeartRate, observations: watch + other, timeZone: newYork)
        XCTAssertEqual(s.values[day("2026-11-01")]?.value, 60)
        XCTAssertEqual(s.values[day("2026-11-01")]?.sourceId, "test.watch")
    }

    func testUnitsAreConvertedOrExcludedNeverGuessed() {
        let obs = [
            quantity("bpm", .restingHeartRate, 60, unit: "bpm", "2026-11-01T06:00:00-04:00"),
            quantity("hz", .restingHeartRate, 1, unit: "count/s", "2026-11-02T06:00:00-05:00"),
            quantity("mmhg", .restingHeartRate, 120, unit: "mmHg", "2026-11-03T06:00:00-05:00"),
            quantity("absurd", .restingHeartRate, 900, unit: "count/min", "2026-11-04T06:00:00-05:00"),
        ]
        let s = DailyAggregator.series(metric: .restingHeartRate, observations: obs, timeZone: newYork)
        XCTAssertEqual(s.values[day("2026-11-01")]?.value, 60)
        XCTAssertEqual(s.values[day("2026-11-02")]?.value, 60)
        XCTAssertNil(s.values[day("2026-11-03")])
        XCTAssertNil(s.values[day("2026-11-04")])
        XCTAssertEqual(s.excluded[.incompatibleUnit], 1)
        XCTAssertEqual(s.excluded[.implausibleValue], 1)
    }

    func testRepeatedSampleIdsCountOnce() {
        let one = quantity("same", .stepCount, 1000, unit: "count", "2026-11-10T08:00:00-05:00", "2026-11-10T09:00:00-05:00")
        let s = DailyAggregator.series(metric: .stepCount, observations: [one, one, one], timeZone: newYork)
        XCTAssertEqual(s.values[day("2026-11-10")]?.value, 1000)
        XCTAssertEqual(s.excluded[.duplicateSample], 2)
    }

    func testUnknownSleepCategoryIsExcludedAndCounted() {
        let obs = [HealthObservation(sampleId: "u", metric: .sleepAnalysis, value: .category("unknown_9"),
                               start: date("2026-11-10T01:00:00-05:00"), end: date("2026-11-10T02:00:00-05:00"),
                               source: watchSource, provenance: Provenance(origin: .healthKit))]
        let s = DailyAggregator.series(metric: .sleepAnalysis, observations: obs, timeZone: newYork)
        XCTAssertTrue(s.values.isEmpty)
        XCTAssertEqual(s.excluded[.unrecognizedCategory], 1)
    }

    // MARK: Dates and statistics

    func testLocalDateArithmetic() {
        XCTAssertEqual(day("2026-03-01").adding(days: -1), day("2026-02-28"))
        XCTAssertEqual(day("2028-03-01").adding(days: -1), day("2028-02-29"))
        XCTAssertEqual(day("2026-01-01").days(until: day("2026-12-31")), 364)
        XCTAssertNil(LocalDate("2026-02-30"))
        XCTAssertNil(LocalDate("26-1-1"))
        XCTAssertEqual(LocalDate(ordinal: 0), day("1970-01-01"))
        XCTAssertEqual(DateWindow(start: day("2026-11-01"), end: day("2026-11-28")).dayCount, 28)
    }

    func testQuantilesAreLinearInterpolation() {
        XCTAssertEqual(Stats.quantile([1, 2, 3, 4], 0.5), 2.5)
        XCTAssertEqual(Stats.quantile([1, 2, 3, 4], 0.25), 1.75)
        XCTAssertEqual(Stats.median([5]), 5)
        XCTAssertNil(Stats.quantile([], 0.5))
    }
}
