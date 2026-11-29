import XCTest
@testable import PeptideEvidence

/// In-memory stand-in for HealthKit, used to test the import logic the iOS adapter feeds.
final class FakeHealthProvider: HealthSampleProvider {
    var store: [MetricID: [HealthSampleRecord]] = [:]
    var deletedSinceLastAnchor: [MetricID: [String]] = [:]
    var failing: Set<MetricID> = []
    /// nil = limited-history status unknown (like iOS < 27).
    var boundaries: [MetricID: Date]? = nil
    /// Runs during `changes(...)`, e.g. to simulate a deletion while an import is in flight.
    var duringChanges: (() -> Void)?
    var anchorCounter = 0
    private(set) var changeCalls: [(MetricID, Data?)] = []

    struct Failure: Error, CustomStringConvertible { var description: String { "HealthKit query failed (test)" } }

    func changes(for metric: MetricID, since anchor: Data?, start: Date) async throws -> HealthSampleChanges {
        changeCalls.append((metric, anchor))
        duringChanges?()
        if failing.contains(metric) { throw Failure() }
        anchorCounter += 1
        // Like HealthKit: limited history is enforced against each sample's END date.
        let boundary = boundaries?[metric]
        let all = (store[metric] ?? []).filter { record in
            record.startDate >= start && (boundary.map { record.endDate >= $0 } ?? true)
        }
        let deleted = deletedSinceLastAnchor[metric] ?? []
        deletedSinceLastAnchor[metric] = []
        // A nil anchor returns everything; otherwise this fake returns all samples again,
        // which the store must absorb idempotently.
        return HealthSampleChanges(added: all, deletedIds: anchor == nil ? [] : deleted,
                                   newAnchor: Data("anchor-\(anchorCounter)".utf8))
    }

    func samples(for metric: MetricID, in interval: DateInterval) async throws -> [HealthSampleRecord] {
        if failing.contains(metric) { throw Failure() }
        return (store[metric] ?? []).filter { interval.contains($0.startDate) }
    }

    func earliestAuthorizedDates(for metrics: [MetricID]) async -> [MetricID: Date]? { boundaries }
}

func rhrRecord(_ id: String, _ iso: String, _ value: Double) -> HealthSampleRecord {
    HealthSampleRecord(uuid: id, typeIdentifier: "HKQuantityTypeIdentifierRestingHeartRate", startDate: date(iso),
                       endDate: date(iso), quantityValue: value, quantityUnit: "count/min",
                       sourceBundleIdentifier: "com.apple.health.TEST", sourceName: "TEST Watch")
}

final class StoreAndImportTests: XCTestCase {
    let now = date("2026-11-29T12:00:00Z")

    func makeStore() -> (ObservationStore, URL) {
        let dir = temporaryDirectory()
        return (ObservationStore(fileURL: dir.appendingPathComponent(ObservationStore.fileName)), dir)
    }

    // MARK: Store

    func testRepeatedImportIsIdempotent() throws {
        let (store, _) = makeStore()
        let obs = dailyRHR(from: day("2026-11-01"), values: [60, 61, 62])
        let first = try store.apply(ObservationBatch(metric: .restingHeartRate, mode: .incremental, added: obs))
        let second = try store.apply(ObservationBatch(metric: .restingHeartRate, mode: .incremental, added: obs))
        XCTAssertEqual(first, ImportSummary(inserted: 3))
        XCTAssertEqual(second, ImportSummary(unchanged: 3))
        XCTAssertEqual(try store.load().observations.count, 3)
    }

    func testDeletedAndReplacedSamplesAreReconciled() throws {
        let (store, _) = makeStore()
        var obs = dailyRHR(from: day("2026-11-01"), values: [60, 61, 62])
        try store.apply(ObservationBatch(metric: .restingHeartRate, mode: .incremental, added: obs))
        // Anchored delete.
        try store.apply(ObservationBatch(metric: .restingHeartRate, mode: .incremental, added: [],
                                         deletedSampleIds: [obs[0].sampleId]))
        XCTAssertNil(try store.load().observations[obs[0].sampleId])
        // Same sample id with a corrected value: updated, not duplicated.
        obs[1].value = .quantity(value: 59, unit: "count/min")
        let s = try store.apply(ObservationBatch(metric: .restingHeartRate, mode: .incremental, added: [obs[1]]))
        XCTAssertEqual(s.updated, 1)
        XCTAssertEqual(try store.load().observations[obs[1].sampleId]?.value, .quantity(value: 59, unit: "count/min"))
        // A bounded re-read that no longer contains obs[2] removes it even without a delete record.
        let window = DateInterval(start: date("2026-11-01T00:00:00-04:00"), end: date("2026-11-05T00:00:00-05:00"))
        let r = try store.apply(ObservationBatch(metric: .restingHeartRate, mode: .replace(window), added: [obs[1]]))
        XCTAssertEqual(r.deleted, 1)
        XCTAssertEqual(Set(try store.load().observations.keys), [obs[1].sampleId])
    }

    func testReplaceOnlyTouchesItsMetricAndWindow() throws {
        let (store, _) = makeStore()
        let rhr = dailyRHR(from: day("2026-11-01"), values: [60, 61])
        let steps = [quantity("steps", .stepCount, 1000, unit: "count", "2026-11-01T10:00:00-04:00")]
        try store.apply(ObservationBatch(metric: .restingHeartRate, mode: .incremental, added: rhr))
        try store.apply(ObservationBatch(metric: .stepCount, mode: .incremental, added: steps))
        let window = DateInterval(start: date("2026-11-02T00:00:00-05:00"), end: date("2026-11-03T00:00:00-05:00"))
        try store.apply(ObservationBatch(metric: .restingHeartRate, mode: .replace(window), added: []))
        let left = try store.load().observations
        XCTAssertNotNil(left[rhr[0].sampleId], "outside the window")
        XCTAssertNil(left[rhr[1].sampleId], "inside the window and no longer present")
        XCTAssertNotNil(left["steps"], "other metric untouched")
    }

    func testRemovingLocalDataLeavesNothingBehind() throws {
        let dir = temporaryDirectory()
        let store = ObservationStore(fileURL: dir.appendingPathComponent(ObservationStore.fileName))
        let exposures = ExposureStore(fileURL: dir.appendingPathComponent(ExposureStore.fileName))
        try store.apply(ObservationBatch(metric: .restingHeartRate, mode: .incremental,
                                         added: dailyRHR(from: day("2026-11-01"), values: [60])))
        try exposures.save(ExposureRecord(id: "peptide:collagen", compound: collagenOral, startDate: day("2026-10-01")))
        try LocalPersonalData.removeAll(in: dir)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.fileURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: exposures.fileURL.path))
        XCTAssertEqual(try store.load().observations.count, 0)
        XCTAssertEqual(try exposures.all().count, 0)
    }

    func testExposureStoreKeepsUnknownsExplicit() throws {
        let dir = temporaryDirectory()
        let exposures = ExposureStore(fileURL: dir.appendingPathComponent(ExposureStore.fileName))
        let record = ExposureRecord(id: "peptide:collagen", compound: collagenOral, startDate: day("2026-10-01"),
                                    endDate: nil, isOngoing: nil, amount: nil)
        try exposures.save(record)
        try exposures.save(record)
        XCTAssertEqual(try exposures.all(), [record])
        let json = String(decoding: try Data(contentsOf: exposures.fileURL), as: UTF8.self)
        XCTAssertFalse(json.contains("\"isOngoing\":false"), "unknown must not become false")
        try exposures.remove(id: record.id)
        XCTAssertTrue(try exposures.all().isEmpty)
    }

    // MARK: Importer (the logic the HealthKit adapter feeds)

    func testFirstImportThenIncrementalUpdates() async throws {
        let (store, _) = makeStore()
        let provider = FakeHealthProvider()
        provider.store[.restingHeartRate] = [rhrRecord("a", "2026-11-20T06:00:00-05:00", 60),
                                             rhrRecord("b", "2026-11-21T06:00:00-05:00", 61)]
        let importer = HealthObservationImporter(provider: provider, store: store, clock: { self.now })
        let first = await importer.refresh()
        XCTAssertEqual(first.outcomes.first { $0.metric == .restingHeartRate }?.summary?.inserted, 2)
        XCTAssertNil(provider.changeCalls.first?.1, "first import has no anchor")

        // Re-running with nothing new changes nothing (idempotent).
        let again = await importer.refresh()
        XCTAssertEqual(again.outcomes.first { $0.metric == .restingHeartRate }?.summary?.unchanged, 2)
        XCTAssertNotNil(provider.changeCalls.last?.1, "later imports use the stored anchor")

        // A sample deleted in Health is removed locally.
        provider.store[.restingHeartRate]!.removeAll { $0.uuid == "a" }
        provider.deletedSinceLastAnchor[.restingHeartRate] = ["a"]
        _ = await importer.refresh()
        XCTAssertEqual(Set(try store.load().observations.keys), ["b"])
    }

    func testOneFailingTypeDoesNotBlockOthersAndKeepsItsData() async throws {
        let (store, _) = makeStore()
        let provider = FakeHealthProvider()
        provider.store[.restingHeartRate] = [rhrRecord("a", "2026-11-20T06:00:00-05:00", 60)]
        let importer = HealthObservationImporter(provider: provider, store: store, clock: { self.now })
        _ = await importer.refresh()
        provider.failing = [.restingHeartRate]
        let report = await importer.refresh()
        let rhr = try XCTUnwrap(report.outcomes.first { $0.metric == .restingHeartRate })
        XCTAssertEqual(rhr.status, .failed)
        XCTAssertEqual(rhr.cachedCount, 1, "earlier data is kept")
        XCTAssertEqual(report.outcomes.first { $0.metric == .stepCount }?.status, .updated)
        XCTAssertTrue(report.userSummary.contains("import failed"))
    }

    func testEmptyResultsAreNoAccessibleDataNotDenied() async {
        let (store, _) = makeStore()
        let importer = HealthObservationImporter(provider: FakeHealthProvider(), store: store, clock: { self.now })
        let report = await importer.refresh()
        XCTAssertTrue(report.outcomes.allSatisfy { $0.availability == .noAccessibleData })
        XCTAssertTrue(report.userSummary.contains("no accessible data"))
        XCTAssertFalse(report.userSummary.lowercased().contains("denied"))
    }

    func testLimitedHistoryBoundaryIsStoredAndStraddlingSamplesSurvive() async throws {
        let (store, _) = makeStore()
        let provider = FakeHealthProvider()
        let boundary = date("2026-11-15T00:00:00-05:00")
        provider.boundaries = [.restingHeartRate: boundary, .sleepAnalysis: boundary]
        provider.store[.restingHeartRate] = [rhrRecord("old", "2026-11-01T06:00:00-04:00", 60),
                                             rhrRecord("new", "2026-11-20T06:00:00-05:00", 61)]
        // A night that starts before the boundary and ends after it is readable (end-date rule).
        provider.store[.sleepAnalysis] = [HealthSampleRecord(
            uuid: "night", typeIdentifier: "HKCategoryTypeIdentifierSleepAnalysis",
            startDate: date("2026-11-14T23:00:00-05:00"), endDate: date("2026-11-15T06:30:00-05:00"),
            categoryValue: 3, sourceBundleIdentifier: "com.apple.health.TEST", sourceName: "TEST Watch")]
        let importer = HealthObservationImporter(provider: provider, store: store, clock: { self.now })
        let report = await importer.refresh()
        XCTAssertEqual(Set(try store.load().observations.keys), ["new", "night"])
        XCTAssertEqual(try store.load().accessBoundaries[MetricID.restingHeartRate.rawValue], boundary)
        XCTAssertTrue(report.userSummary.contains("limited history"))
    }

    func testBoundaryClearsOnlyWhenHealthKitSaysSo() async throws {
        let (store, _) = makeStore()
        let provider = FakeHealthProvider()
        let boundary = date("2026-11-15T00:00:00-05:00")
        provider.boundaries = [.restingHeartRate: boundary]
        let importer = HealthObservationImporter(provider: provider, store: store, metrics: [.restingHeartRate],
                                                 clock: { self.now })
        _ = await importer.refresh()
        // Status unknown (for example iOS < 27): keep the stored boundary.
        provider.boundaries = nil
        _ = await importer.refresh()
        XCTAssertEqual(try store.load().accessBoundaries[MetricID.restingHeartRate.rawValue], boundary)
        // Status known and no longer limited (full access granted later): clear it.
        provider.boundaries = [:]
        let report = await importer.refresh()
        XCTAssertNil(try store.load().accessBoundaries[MetricID.restingHeartRate.rawValue])
        XCTAssertFalse(report.userSummary.contains("limited history"))
    }

    func testDataDeletedDuringAnImportIsNotWrittenBack() async throws {
        let (store, _) = makeStore()
        let provider = FakeHealthProvider()
        provider.store[.restingHeartRate] = [rhrRecord("a", "2026-11-20T06:00:00-05:00", 60)]
        let importer = HealthObservationImporter(provider: provider, store: store, metrics: [.restingHeartRate],
                                                 clock: { self.now })
        _ = await importer.refresh()
        XCTAssertEqual(try store.load().observations.count, 1)
        // The person taps "Delete imported data" while the next import is reading HealthKit.
        provider.duringChanges = { try? store.removeAll() }
        let report = await importer.refresh(fullRead: true)
        XCTAssertEqual(try store.load().observations.count, 0, "deleted data must not come back")
        XCTAssertEqual(report.outcomes.first?.status, .failed)
        XCTAssertTrue(report.userSummary.contains("deleted while this import"))
    }

    func testOneSharedStorePerFile() {
        let url = temporaryDirectory().appendingPathComponent(ObservationStore.fileName)
        XCTAssertTrue(ObservationStore.shared(fileURL: url) === ObservationStore.shared(fileURL: url))
    }

    func testReconcileRemovesSamplesTheAnchorMissed() async throws {
        let (store, _) = makeStore()
        let provider = FakeHealthProvider()
        provider.store[.restingHeartRate] = [rhrRecord("a", "2026-11-20T06:00:00-05:00", 60),
                                             rhrRecord("b", "2026-11-21T06:00:00-05:00", 61)]
        let importer = HealthObservationImporter(provider: provider, store: store, metrics: [.restingHeartRate],
                                                 clock: { self.now })
        _ = await importer.refresh()
        // "a" is deleted, but HealthKit already purged the deleted-object record.
        provider.store[.restingHeartRate]!.removeAll { $0.uuid == "a" }
        _ = await importer.refresh()
        XCTAssertNotNil(try store.load().observations["a"], "an anchored query alone cannot see this deletion")
        _ = await importer.reconcile(window: DateInterval(start: date("2026-11-01T00:00:00Z"), end: now))
        XCTAssertNil(try store.load().observations["a"])
        XCTAssertNotNil(try store.load().observations["b"])
    }

    // MARK: HealthKit-shaped records -> the same contract fixtures use

    func testHealthKitShapedRecordsMapToTheObservationContract() throws {
        struct File: Decodable { var records: [HealthSampleRecord] }
        let file = try PEJSON.decoder().decode(File.self, from: Data(contentsOf: fixtureURL("healthkit-records.synthetic.json")))
        var mapped: [HealthObservation] = []
        var rejected = 0
        for r in file.records {
            guard let metric = MetricCatalog.metric(forHealthKitType: r.typeIdentifier) else { rejected += 1; continue }
            switch HealthSampleMapper.observation(from: r, expected: metric, importedAt: now) {
            case let .success(o): mapped.append(o)
            case .failure: rejected += 1
            }
        }
        XCTAssertEqual(rejected, 1, "HRV is not an implemented metric")
        XCTAssertEqual(mapped.count, 9)
        XCTAssertTrue(mapped.allSatisfy { $0.provenance.origin == .healthKit && $0.provenance.importedAt == now })
        let byId = Dictionary(uniqueKeysWithValues: mapped.map { ($0.sampleId, $0) })
        XCTAssertEqual(byId["11111111-0000-0000-0000-000000000004"]?.value, .category("in_bed"))
        XCTAssertEqual(byId["11111111-0000-0000-0000-000000000008"]?.value, .category("asleep_unspecified"))
        XCTAssertEqual(byId["11111111-0000-0000-0000-000000000009"]?.value, .category("unknown_9"))
        XCTAssertEqual(byId["11111111-0000-0000-0000-000000000001"]?.source.productType, "Watch7,1")
        XCTAssertEqual(byId["11111111-0000-0000-0000-000000000001"]?.provenance.recordedTimeZone, "America/New_York")

        // The mapped observations round-trip through the contract and aggregate correctly.
        let roundTrip = try PEJSON.decoder().decode([HealthObservation].self, from: PEJSON.encoder().encode(mapped))
        XCTAssertEqual(roundTrip, mapped)
        let sleep = DailyAggregator.series(metric: .sleepAnalysis, observations: roundTrip, timeZone: newYork)
        // core 23:20-02:00 (160) + unspecified 01:00-01:30 (inside core) + REM 02:20-06:40 (260); in-bed,
        // awake and the unknown category are excluded.
        XCTAssertEqual(sleep.values[day("2026-11-10")]?.value, 420)
        XCTAssertEqual(sleep.excluded[.unrecognizedCategory], 1)
        let steps = DailyAggregator.series(metric: .stepCount, observations: roundTrip, timeZone: newYork)
        XCTAssertEqual(steps.values[day("2026-11-10")]?.value, 2600, "phone and watch are not added")
    }

    func testMapperRejectsMismatchedTypesAndMissingValues() {
        let r = rhrRecord("x", "2026-11-20T06:00:00-05:00", 60)
        if case .success = HealthSampleMapper.observation(from: r, expected: .stepCount, importedAt: now) {
            XCTFail("a heart-rate record must not become steps")
        }
        var missing = r
        missing.quantityValue = nil
        if case .success = HealthSampleMapper.observation(from: missing, expected: .restingHeartRate, importedAt: now) {
            XCTFail("a record without a value must be rejected")
        }
    }

    // MARK: App adapter

    func testRequestBuilderUsesTheSameContract() throws {
        let (store, _) = makeStore()
        let all = SyntheticDemo.observations(scenario: .clearDecrease)
        for metric in MetricID.allCases {
            try store.apply(ObservationBatch(metric: metric, mode: .incremental, added: all.filter { $0.metric == metric }))
        }
        let exposure = SyntheticDemo.exposure()
        let request = ComparisonRequestBuilder.request(claimId: SyntheticDemo.restingHeartRateClaim.id, exposure: exposure,
                                                       cache: try store.load(), asOf: SyntheticDemo.defaultAsOf,
                                                       timeZone: newYork)
        XCTAssertLessThan(request.observations.count, all.count, "observations outside the windows are left out")
        let engine = ClaimComparisonEngine(bundle: try bundled())
        let viaStore = engine.compare(request).personal
        let direct = engine.compare(SyntheticDemo.request(scenario: .clearDecrease)).personal
        XCTAssertEqual(viaStore.status, direct.status)
        XCTAssertEqual(viaStore.change, direct.change)
        XCTAssertNotNil(ComparisonRequestBuilder.reconciliationInterval(exposure: exposure, windows: nil,
                                                                         asOf: SyntheticDemo.defaultAsOf, timeZone: newYork))
    }

    func testCatalogAdapterDoesNotGuessRoutes() {
        XCTAssertEqual(AppCatalogAdapter.compound(forPeptideId: "collagen")?.route, .oral)
        XCTAssertNil(AppCatalogAdapter.compound(forPeptideId: "ghk-cu"), "no substance or formulation in the catalogue")
        XCTAssertNil(AppCatalogAdapter.compound(forPeptideId: "bpc-157"))
    }

    func testCatalogueRouteMustAgreeWithTheMapping() {
        // Routes as written in peptides.json on main.
        XCTAssertEqual(AppCatalogAdapter.compound(forPeptideId: "collagen", catalogueRoute: "Oral"), collagenOral)
        XCTAssertEqual(AppCatalogAdapter.compound(forPeptideId: "collagen-lmw", catalogueRoute: "Oral"), collagenOral)
        XCTAssertNil(AppCatalogAdapter.compound(forPeptideId: "collagen-cream", catalogueRoute: "Topical"),
                     "oral collagen evidence must not reach a topical cream")
        XCTAssertNil(AppCatalogAdapter.compound(forPeptideId: "collagen", catalogueRoute: "Topical"),
                     "a catalogue route that disagrees with the mapping disables it")
        XCTAssertNil(AppCatalogAdapter.compound(forPeptideId: "collagen", catalogueRoute: "Injectable / oral"))
        XCTAssertNil(AppCatalogAdapter.compound(forPeptideId: "collagen", catalogueRoute: "something new"))
        XCTAssertEqual(AppCatalogAdapter.compound(forPeptideId: "collagen", catalogueRoute: nil), collagenOral)
        XCTAssertEqual(AppCatalogAdapter.route(fromCatalogue: " Oral "), .oral)
        XCTAssertEqual(AppCatalogAdapter.route(fromCatalogue: "Injectable / oral"), .mixed)
        XCTAssertEqual(AppCatalogAdapter.route(fromCatalogue: "Injectable"), .other)
    }

    func testCollagenLMWSeesTheOralCollagenClaim() throws {
        let engine = ClaimComparisonEngine(bundle: try bundled())
        let lmw = try XCTUnwrap(AppCatalogAdapter.compound(forPeptideId: "collagen-lmw", catalogueRoute: "Oral"))
        XCTAssertEqual(engine.bundle.claims(forSubstance: lmw.substanceId).map(\.id),
                       ["collagen-oral-skin-elasticity", "collagen-oral-facial-wrinkles", "collagen-vague-skin-health"])
    }
}

final class HistoryWindowTests: XCTestCase {
    func testHistoryCoversTheBaselineBeforeTheEarliestStart() {
        let asOf = day("2026-11-29")
        XCTAssertEqual(HealthObservationImporter.historyDays(coveringStart: nil, asOf: asOf), 120)
        XCTAssertEqual(HealthObservationImporter.historyDays(coveringStart: day("2026-11-01"), asOf: asOf), 120)
        // Started 200 days ago: baseline (28 days) plus 2 days margin must be importable.
        let start = asOf.adding(days: -200)
        XCTAssertEqual(HealthObservationImporter.historyDays(coveringStart: start, asOf: asOf), 230)
        XCTAssertEqual(HealthObservationImporter.historyDays(coveringStart: asOf.adding(days: -2000), asOf: asOf), 730)
    }

    func testAllMetricsAreWrittenInOneImportPass() async throws {
        let dir = temporaryDirectory()
        let store = ObservationStore(fileURL: dir.appendingPathComponent(ObservationStore.fileName))
        let provider = FakeHealthProvider()
        provider.store[.restingHeartRate] = [rhrRecord("a", "2026-11-20T06:00:00-05:00", 60)]
        provider.store[.stepCount] = [HealthSampleRecord(
            uuid: "s", typeIdentifier: "HKQuantityTypeIdentifierStepCount", startDate: date("2026-11-20T08:00:00-05:00"),
            endDate: date("2026-11-20T09:00:00-05:00"), quantityValue: 900, quantityUnit: "count",
            sourceBundleIdentifier: "com.apple.health.TEST", sourceName: "TEST iPhone")]
        let now = date("2026-11-29T12:00:00Z")
        let report = await HealthObservationImporter(provider: provider, store: store, clock: { now }).refresh()
        XCTAssertEqual(report.outcomes.map(\.status), [.updated, .updated, .updated])
        XCTAssertEqual(try store.load().observations.count, 2)
        XCTAssertEqual(try store.load().anchors.count, 3, "one anchor per metric, all from one write")
    }
}

final class WideningHistoryTests: XCTestCase {
    func testAnEarlierStartTriggersAFullReRead() async throws {
        let dir = temporaryDirectory()
        let store = ObservationStore(fileURL: dir.appendingPathComponent(ObservationStore.fileName))
        let provider = FakeHealthProvider()
        let now = date("2026-11-29T12:00:00Z")
        provider.store[.restingHeartRate] = [rhrRecord("recent", "2026-11-20T06:00:00-05:00", 60),
                                             rhrRecord("old", "2026-05-01T06:00:00-04:00", 64)]
        _ = await HealthObservationImporter(provider: provider, store: store, historyDays: 120,
                                            metrics: [.restingHeartRate], clock: { now }).refresh()
        XCTAssertEqual(Set(try store.load().observations.keys), ["recent"])
        // Same window again: anchored, incremental.
        _ = await HealthObservationImporter(provider: provider, store: store, historyDays: 120,
                                            metrics: [.restingHeartRate], clock: { now }).refresh()
        XCTAssertNotNil(provider.changeCalls.last?.1)
        // Someone enters an older start date: the window widens and must be re-read in full.
        _ = await HealthObservationImporter(provider: provider, store: store, historyDays: 230,
                                            metrics: [.restingHeartRate], clock: { now }).refresh()
        XCTAssertNil(provider.changeCalls.last?.1, "a wider window cannot be filled from an anchor")
        XCTAssertEqual(Set(try store.load().observations.keys), ["recent", "old"])
    }

    func testCacheFilesFromBeforeAFieldExistedStillLoad() throws {
        let json = #"{"schemaVersion":"1.0.0","observations":{},"anchors":{},"lastRefresh":{},"accessBoundaries":{}}"#
        let cache = try PEJSON.cacheDecoder().decode(ObservationCache.self, from: Data(json.utf8))
        XCTAssertTrue(cache.importedFrom.isEmpty)
    }
}

final class PermissionChangeTests: XCTestCase {
    func testFullReadMirrorsWithdrawnAccess() async throws {
        let dir = temporaryDirectory()
        let store = ObservationStore(fileURL: dir.appendingPathComponent(ObservationStore.fileName))
        let provider = FakeHealthProvider()
        let now = date("2026-11-29T12:00:00Z")
        provider.store[.restingHeartRate] = [rhrRecord("a", "2026-11-20T06:00:00-05:00", 60)]
        let importer = HealthObservationImporter(provider: provider, store: store, metrics: [.restingHeartRate],
                                                 clock: { now })
        _ = await importer.refresh()
        XCTAssertEqual(try store.load().observations.count, 1)
        // Read access withdrawn in Settings: HealthKit now returns nothing and reports no deletions.
        provider.store[.restingHeartRate] = []
        _ = await importer.refresh()
        XCTAssertEqual(try store.load().observations.count, 1, "an anchored refresh cannot see a withdrawal")
        let report = await importer.refresh(fullRead: true)
        XCTAssertEqual(try store.load().observations.count, 0)
        XCTAssertEqual(report.outcomes.first?.availability, .noAccessibleData)
        XCTAssertTrue(report.userSummary.contains("no accessible data"))
    }
}
