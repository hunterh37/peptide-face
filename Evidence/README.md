# Evidence: claim checks, Apple Health and evidence-to-observation comparison

This folder is the PeptideFace subsystem that answers three separate questions about a specific peptide claim:

1. **Literature assessment.** What do the retrieved studies establish about this exact claim (compound, formulation, route, endpoint, population, time horizon)?
2. **Measurement compatibility.** Can the person's available observations (check-in photos measured on the phone; Apple Health: resting heart rate, sleep, steps) measure the claim's endpoint at all?
3. **Personal observation.** What changed in the person's own data over the chosen period, described rather than explained?

The three answers are never merged into a score, a "works / doesn't work" label, or a probability.

Everything personal runs on the phone. Only public research retrieval (development time) uses the network.

```
Evidence/
  Package.swift                    Swift package "PeptideEvidence" (iOS 17+/macOS 13+, builds and tests on Linux)
  Sources/PeptideEvidence/         contracts, assessment, aggregation, analysis, local store, import logic
    Facial/                        skin metrics from one check-in photo (portable, tested on Linux)
      Apple/                       ImageIO + Vision photo reader (compiled only on Apple platforms)
    HealthKit/                     HealthKit adapter (compiled only where HealthKit exists)
    Resources/evidence-bundle.json versioned offline evidence bundle (public data, generated)
  Sources/peptide-evidence/        command-line demo / export tool
  Tests/PeptideEvidenceTests/      XCTest suite + synthetic fixtures
  pipeline/                        Python (uv) evidence retrieval, curation checks, bundle builder
  tools/facial_parity.py           checks the facial metrics against docs/validation/critic.py (uv run)
  docs/                            example outputs (JSON)
  HANDOFF.md                       status, verification evidence, remaining native checks
```

App-side files: `App/Sources/HealthStore.swift` (Health import for the existing Check-in screen), `App/Sources/ClaimEvidenceView.swift` (diagnostic screen opened from Peptides › peptide › "Evidence check").

## Quick start

Requirements: Swift 5.9+ (Xcode 15+ on macOS, or a Swift toolchain on Linux) and, only for refreshing evidence, Python 3.10+ with [uv](https://docs.astral.sh/uv/).

```bash
cd Evidence
swift test                                  # contracts, assessment, aggregation, import, facial measurement
swift run peptide-evidence demo             # the four offline demonstrations
swift run peptide-evidence assess collagen-oral-skin-elasticity [--json]
swift run peptide-evidence compare Tests/PeptideEvidenceTests/Fixtures/synthetic-rhr-small.request.json [--json]
swift run peptide-evidence track2           # starter-compatible Track 2 JSONL
swift run peptide-evidence validate-bundle
swift run peptide-evidence facial-demo      # SYNTHETIC check-in photos -> wrinkle claim comparison
swift run peptide-evidence facial-synthetic depth=0.8 smile=0.2   # measure one SYNTHETIC face, see the gates
uv run tools/facial_parity.py parity        # critic.py's own functions (OpenCV) vs the Swift metrics

cd pipeline
uv sync                                     # pinned starter clients + pytest
uv run pytest                               # 30 offline tests; 9 more need the abstract text (next line)
uv run pe-pipeline fetch-sources            # NETWORK, once per checkout: abstract text -> .cache/sources/ (not committed)
uv run pe-pipeline check                    # quotes and numbers vs source text; bundle up to date
uv run pe-pipeline retrieve                 # NETWORK: re-run the claim searches (PubMed, Europe PMC, ClinicalTrials.gov)
uv run pe-pipeline build                    # offline: validate curation and rewrite the bundle
```

The iOS app picks the package up automatically: `project.yml` declares it as a local package and the `PeptideFace` target depends on it. After pulling, run `xcodegen generate` (the committed project was regenerated with XcodeGen 2.46.0, the version that reproduces the existing project byte for byte), then build in Xcode.

## Architecture

```
 development time (network, public data only)              on the phone (no network)
 ------------------------------------------------         -------------------------------------------------
 pe-pipeline retrieve  -> data/snapshots/*.json            HealthKit --HealthKitObservationSource--> HealthSampleRecord
   (starter clients: PubMed, Europe PMC, CT.gov)                     --HealthSampleMapper--> HealthObservation
 data/curation/*.json  (structured extractions with                  --HealthObservationImporter--> ObservationStore (protected file)
   verbatim quotes)                                        ExposureStore (provisional) -> ExposureRecord
 pe-pipeline build -> Resources/evidence-bundle.json  ---> ClaimComparisonEngine.compare(ComparisonRequest)
                                                              LiteratureAssessor            -> LiteratureAssessment
                                                              MeasurementCompatibility      -> MeasurementCompatibility
                                                              DailyAggregator + Analyzer    -> PersonalObservationResult
                                                           ClaimEvidenceView / your UI renders the three results
```

Boundaries kept separate:

| Concern | Where | Depends on |
|---|---|---|
| Public evidence retrieval and preparation | `pipeline/` (Python) | network, starter clients |
| Claims and structured evidence records | `evidence-bundle.json`, `EvidenceBundle.swift` | nothing (data) |
| Health data acquisition | `HealthKit/HealthKitObservationSource.swift` | HealthKit |
| Normalisation, import, local storage | `HealthImport.swift`, `LocalStore.swift`, `DailyAggregation.swift` | Foundation only |
| Deterministic comparison logic | `LiteratureAssessor.swift`, `MeasurementCompatibility.swift`, `ObservationAnalyzer.swift`, `ComparisonEngine.swift` | Foundation only; works with fixtures, no HealthKit or UI |
| App storage and presentation adapters | `AppIntegration.swift`, `App/Sources/HealthStore.swift`, `App/Sources/ClaimEvidenceView.swift` | app |

## Contracts (version 1.0.0)

All contracts are `Codable` Swift types (JSON with sorted keys, ISO 8601 dates, calendar days as `"YYYY-MM-DD"`). Every result carries `schemaVersion` (contracts), `analysisVersion` (rules) and `evidenceBundleVersion` (data). Unknown values stay `null`; nothing is guessed. Defined in `Contracts.swift` (inputs) and `Results.swift` (outputs).

### Inputs

| Record | Type | Fields |
|---|---|---|
| Claim | `ClaimSpec` | `id`, `text`, `compound {substanceId, formulation, route, productName?}`, `endpoint {endpointId, claimedDirection}?`, `population {description, sex, ageMin?, ageMax?}?`, `timeHorizon {minDays?, maxDays?, description}?`, `assessable`, `vaguenessReasons`, `isSynthetic` |
| Exposure | `ExposureRecord` | `id`, `compound`, `startDate?`, `endDate?`, `isOngoing?` (true/false/unknown), `amount {value, unit, frequency?}?`, `source` |
| Observation | `HealthObservation` | `sampleId` (HealthKit UUID), `metric` (`resting_heart_rate`, `sleep_analysis`, `step_count`), `value` (`{kind: quantity, value, unit}` or `{kind: category, category}`), `start`, `end`, `source {sourceId, name, deviceName?, deviceModel?, productType?}`, `provenance {origin, importedAt?, recordedTimeZone?, wasUserEntered?}` |
| Comparison request | `ComparisonRequest` | `schemaVersion`, `claimId`, `exposure?`, `windows {baseline, followUp}?`, `asOf`, `timeZoneIdentifier`, `observations`, `accessBoundaries {metric: date}`, `policy?` (partial overrides allowed) |
| Study evidence | `StudyRecord` (in the bundle) | `id`, `citation`, `identifiers [pmid, doi, pmcid, nct]` with URLs, `design`, `species`, `resultsAvailable`, `population {sex, ages, healthStatus, n}`, `intervention {substanceId, formulation, route, product, dose, coInterventions}`, `comparator`, `duration {reportedValue, reportedUnit, days, daysComputedByPipeline}`, `outcomes [{endpointId, measure, method, direction, comparison, nullIsInformative, resultSummary, effect?}]`, `funding`, `riskOfBias`, `limitations`, `supportingPassages [{field, quote, location}]`, `extraction {method, quoteCheck, humanReviewed}` |

Example request: `Tests/PeptideEvidenceTests/Fixtures/synthetic-rhr-small.request.json` (synthetic).

### Output: `ClaimComparisonReport`

```jsonc
{
  "schemaVersion": "1.0.0", "analysisVersion": "1.0.0", "evidenceBundleVersion": "2026-11-29.xxxxxxxx",
  "claim": {"id": "...", "text": "...", "isSynthetic": false, "compound": {...}, "endpointLabel": "Skin elasticity"},
  "literature": {            // 1. LiteratureAssessment
    "status": "mixed",       // supports | against | mixed | inconclusive | preclinical_only |
                             // no_relevant_evidence_found | claim_too_vague | not_assessed
    "headline": "...", "retrieval": {"status": "completed", "retrievedAt": "...", "searches": [...]},
    "operationalErrors": [], "counts": {...}, "appraisals": [ per-study applicability, contribution, sources, quotes ],
    "qualifiers": [{"code": "industry_involvement", "text": "..."}, ...],
    "registrations": {...}, "coverage": {...}, "limitations": [...],
    "track2": {"verdict": "rct_supported", "citedIds": [...], "note": "status=mixed; ...", "mappingRule": "..."}
  },
  "measurement": {           // 2. MeasurementCompatibility
    "status": "not_measurable",  // measurable_direct | measurable_by_proxy_only | no_accessible_data |
                                 // not_measurable | endpoint_not_specified | endpoint_unknown
    "explanation": "...", "metrics": [{"metric": "resting_heart_rate", "role": "unrelated", "availability": "has_data", "usedAsResult": false}]
  },
  "personal": {              // 3. PersonalObservationResult
    "status": "not_comparable",  // observed_in_claimed_direction | observed_opposite_direction |
                                 // no_clear_change | insufficient_data | not_comparable
    "framing": "none",           // before_after_exposure | descriptive_trend | none
    "headline": "...", "windows": {...}, "baseline": {...}, "followUp": {...}, "change": {...},
    "context": [...], "checks": [...], "reasons": [...], "missingInputs": [...], "limitations": [...], "policy": {...}
  },
  "notices": [...]
}
```

Full examples: `docs/example-report.synthetic.json`, `docs/example-literature.collagen.json`.

## Literature assessment rules (`LiteratureAssessor`)

1. **Applicability.** A study is `direct` only if compound, formulation, route and endpoint match and it compares against no treatment (placebo, untreated or pooled controls). Narrower population (for example women only) or shorter duration than the claim gives `direct_with_caveats` (still counted, with a qualifier). Multi-ingredient products and syntheses pooling several routes are `indirect`: listed, and counted only if no direct evidence exists. A different compound, route, formulation, endpoint, or an active comparator makes a study `not_applicable`. Oral collagen findings never transfer to an injectable claim.
2. **Contribution.** Only human results with a between-group comparison for the claim's endpoint are informative. `no_significant_difference` is a **null result**, not a contradiction, unless the source reports adequate power or precision (`nullIsInformative`, which needs its own quote). Within-group or unstated comparisons are `uninformative`. Animal and laboratory studies are `preclinical` and never human evidence. Registrations without results are `no_results` and never evidence.
3. **Status.** `supports` = support and nothing else; `against` = against without support; `mixed` = support plus any null, against or mixed result; `inconclusive` = only null or mixed. Publication counts never decide the status.
4. **Operational state.** Failed or missing retrieval gives `not_assessed` with `operationalErrors`. It never becomes `no_relevant_evidence_found`, which is reported only after a **completed** search. If retrieval was partial and nothing applicable was found, the result is `not_assessed`, because absence cannot be concluded.
5. **Qualifiers** report industry involvement, small trials, women-only populations, shorter durations, risk-of-bias statements made by reviews, trials without between-group results, indirect and preclinical studies not counted, registrations, coverage of the curated sample, and unreviewed extraction.

### Track 2 compatibility (`track2` field, `peptide-evidence track2`)

The starter's six verdicts are applied literally:

| Status | Verdict |
|---|---|
| `supports`, `mixed` | `rct_supported` if a counted supporting study is an RCT or a synthesis of RCTs, else `human_uncontrolled` |
| `against`, `inconclusive` | `contradicted` (starter definition: "Human studies exist and do not support the claim") |
| `preclinical_only` | `animal_only` |
| `no_relevant_evidence_found` | `no_evidence_found` |
| `claim_too_vague` | `not_a_factual_claim` |
| `not_assessed` | no verdict; the line is omitted and the reason is written to stderr |

The richer status always travels in `note`. Unlike `tracks/2_claim_to_source/solution.py`, which writes `no_evidence_found` when the agent raises, an operational error is never exported as a verdict. The starter's gold labels (`data/gold/claims.jsonl`) are all unconfirmed (`confirmed_by: null`) and contain no collagen claim. They are not used anywhere in this code.

## Measurement compatibility (`MeasurementCompatibilityEvaluator`)

The endpoint catalogue (`pipeline/data/endpoints.json`, shipped in the bundle) lists, per endpoint, how studies measure it and which observation types play which role: `direct`, `proxy` or `context`. Everything else is `unrelated`.

- Skin elasticity and skin hydration have no Health metric roles. Studies use skin instruments (Cutometer, Corneometer). With any Health data the result is `not_measurable`, and the personal result is `not_comparable`. That is a successful result, not an error.
- Resting heart rate: `resting_heart_rate` is direct; `step_count` is context.
- Sleep duration: `sleep_analysis` is direct; steps are context.
- A measurable endpoint with no readable data is `no_accessible_data`. HealthKit hides read denials, so this is never reported as "permission denied".

## Personal observation rules (`DailyAggregator`, `ObservationAnalyzer`)

All defaults live in `AnalysisPolicy` and can be overridden per request. **They are engineering choices for a descriptive MVP, not clinically validated thresholds.**

| Rule | Default |
|---|---|
| Windows from a start date | baseline = 28 days before the start; follow-up = last 28 days up to the end date or "as of" date (never before the start) |
| Explicit windows | allowed; must not overlap; baseline must end before the start date, follow-up must not begin before it |
| Coverage | each window needs ≥ 7 days with a value **and** ≥ 50% of its days, else `insufficient_data` |
| Clear change | the difference of window medians is at least `max(minimumDifference, 0.5 × baseline IQR)`. `minimumDifference` is 2 count/min (RHR), 20 min (sleep) and 1,000 steps |
| Relative change | `100 × Δ / baseline median`; `null` with an explanation when the baseline median is 0 |
| Statistics | median, mean, quartiles (linear interpolation, type 7), min, max. No significance test (consecutive days are not independent samples) and no probability of benefit |

Daily values (one per calendar day, missing days stay missing, never zero):

- **Time zone and days.** Days follow the request's `timeZoneIdentifier` (the phone's current zone in the app), with DST handled by the calendar. The sample's recorded zone is kept in provenance only.
- **Resting heart rate.** Per day, the median of the primary source's samples. The primary source is the one with data on the most days; another source fills only days the primary lacks. Values outside 25–220 count/min are excluded as implausible.
- **Steps.** Per day, the total from the **single** source with the highest total. Devices are never added together, because iPhone and Watch count the same walk. Samples spanning midnight are split by time. This approximates Health's source-priority merge and can undercount when devices are used for disjoint parts of a day.
- **Sleep.** The night is `[D-1 12:00, D 12:00)`, attributed to the morning of D. Only asleep categories count (core, deep, REM, unspecified). In-bed and awake time are never added. Overlapping asleep intervals within a source are merged. Sources are chosen per night by primary source.
- **Exclusions are counted.** Duplicate sample ids, incompatible units (for example `mmHg` for heart rate; `count/s` is converted), wrong value kinds, unknown categories and invalid intervals are counted in `excludedSamples`.
- **Identity checks.** A recorded compound, route or formulation that differs from the claim gives `not_comparable`. An unknown route or formulation gives a warning, never a guess. A follow-up shorter than the claim's time horizon gives a warning and a limitation.
- **No exposure date.** The analysis needs explicit windows and is framed as a `descriptive_trend`, "not a response to the compound".

## Apple Health integration

`HealthKitObservationSource` (iOS) implements `HealthSampleProvider`. `HealthObservationImporter` (portable, tested with a fake provider) drives imports into `ObservationStore`.

- **Optional and read-only.** It requests `toShare: []` and reads only `restingHeartRate`, `stepCount` and `sleepAnalysis`. It checks `HKHealthStore.isHealthDataAvailable()` first, and the literature assessment works without Health.
- **Authorization semantics.** Finishing `requestAuthorization` does not mean anything was granted, and `authorizationStatus(for:)` (write access) is never used to infer read access. `getRequestStatusForAuthorization` only tells whether the sheet would be shown. Empty results are "no accessible data (none recorded, or read access not granted)".
- **Limited history.** Since iOS 27, people can share only a recent window. `earliestAuthorizedSampleDate(for:)` is called behind `#if compiler(>=6.4)` + `#available(iOS 27.0, *)`, so the iOS 18 target still builds with older SDKs.
  - The boundary is stored when HealthKit reports one, cleared when HealthKit reports that a type is no longer limited, and left unchanged when the status is unknown (older systems, or the call fails).
  - Queries are not clamped to the boundary. HealthKit enforces it against each sample's end date, so clamping on start dates would drop samples that straddle it.
  - Analysis days before the boundary are reported as unknown, not missing.
- **Import and reconciliation.** Imports are foreground only (no background delivery) and anchored (`HKAnchoredObjectQueryDescriptor`, batches of 2,000) per metric.
  - The history window is bounded: 120 days by default, widened by `historyDays(coveringStart:asOf:)` to cover a 28-day baseline before the earliest recorded start date, and capped at 2 years.
  - Imports are idempotent by sample UUID, apply deletions from `deletedObjects`, and replace the history window when no anchor exists.
  - If the window widens (an older start date was entered, or more history was granted), the next import re-reads the whole window. Anchors only report changes, never older samples.
  - **Changed permissions.** HealthKit never reports that read access was withdrawn; the data just stops being visible. User-initiated refreshes therefore call `refresh(fullRead: true)`, which re-reads the window and replaces the metric's cache. The cache then mirrors what is currently readable, so withdrawn or deleted samples disappear and samples older than the window are pruned.
  - Because HealthKit discards deleted-object records after a while, `reconcile(window:)` re-reads the analysis interval and replaces it (`[start, end)`). The diagnostic screen runs it before comparing.
  - Errors are per metric: one failing type never blocks the others, and failures keep earlier data. All successful metrics are written in one protected write.
  - **Concurrency.** `ObservationStore.appDefault()` returns one shared instance per file, so its lock covers every caller in the app. Deleting the copy bumps a generation number; an import that was already reading Health then writes nothing, so deleted data cannot come back. `HealthStore` also refuses overlapping operations and disables its buttons while working.
  - About 31,000 samples (four months of phone and watch steps, sleep, heart rate) is roughly a 10 MB cache file, saved in 0.27 s and loaded in 0.15 s (Linux, release build).
- **Local protection.** Data is stored in `Application Support/PeptideEvidence/{observations,exposures}.json`, written atomically with `.completeFileProtection` and excluded from backups. Nothing is logged or sent. `LocalPersonalData.removeAll()` and the screen's "Delete imported Health data" remove the app's copies only; Apple Health is untouched.
- **Not implemented:** HRV. No current claim needs it. If added, keep the SDNN definition and its milliseconds unit.

### HealthKit capability

The app target has the HealthKit capability again. Commit `5661d9e` ("Drop HealthKit entitlement for dev install") removed it by accident (Hunter confirmed this on 2026-11-29). The restore puts back exactly what that commit removed, in `project.yml`:

```yaml
    entitlements:
      path: App/PeptideFace.entitlements
      properties:
        com.apple.developer.healthkit: true
        com.apple.developer.healthkit.access: []
```

`App/PeptideFace.entitlements` is the file XcodeGen 2.46.0 generates from that, identical to the version before `5661d9e`. The empty `healthkit.access` list is the default Xcode adds: it requests no clinical records. The project file does not change, because the entitlements path was already set.

- `NSHealthShareUsageDescription` is set. Do not add `healthkit` to `UIRequiredDeviceCapabilities`: Health is optional.
- Apple lists HealthKit as available to free and paid developer accounts. If a device install fails on this capability, fix the team in Xcode's Signing & Capabilities rather than removing the entitlement again.
- Without the capability (for example on a build from before the restore), the permission request fails and the app shows "Apple Health could not be connected…". Literature checks, the synthetic demo and all tests work either way.

## Facial measurements from check-in photos (`Facial/`)

The main personal data for skin claims. Each check-in photo is measured on the phone; the result is a set of indices with a capture time, not a picture.

**Pipeline for one photo** (`FacialAnalyzer.analyze`, deterministic):

1. Read (`ApplePhotoReader`): decode upright at full resolution, convert to sRGB (iPhone photos are Display P3), read EXIF/TIFF capture time, offset, camera, lens and flash. GPS is never read. Vision finds faces, landmarks and head pose.
2. Gates, each with a reason and how to fix it (`FacialQualityCode`): one face (smaller background faces ignored), landmarks found, face at least 600 px wide, face inside the frame, head roll ≤ 15°, yaw ≤ 12°, pitch ≤ 15°, eyes open, mouth closed, not smiling, no flash, highlight and shadow clipping ≤ 5%, cheek lighting imbalance ≤ 25%, sharpness ≥ 0.22, skin coverage ≥ 60%. The thresholds are PROVISIONAL engineering values; the skin lightness floor is low (L* 12) so dark skin in ordinary light is never rejected for its tone.
3. Standardise: rotate so the eyes are level, scale the face box to 600 px (area downsampling plus a Gaussian pre-filter), crop with a margin wider than every blur.
4. Zones, mirroring `FaceCore.geometry(for:)` (Hunter's What-if engine): skin outline with eyes, lips and brows removed, colour gate from the cheeks, wrinkle zones (forehead, glabella, crow's feet, under-eye, nasolabial, perioral; nose removed).
5. Metrics, defined as in `docs/validation/critic.py` (OpenCV 8-bit Lab units; band blurs are fractions of face width W):

| Metric (`MetricID`) | Definition | Use |
|---|---|---|
| `facial_wrinkle_index` | critic `crease`: how far the mid (W·0.0035–0.016) and deep (W·0.016–0.045) lightness bands fall more than 1.5 levels below the local mean; wrinkle zones count fully, other skin half | proxy for wrinkle endpoints |
| `facial_wrinkle_area` | critic `severity` (round 7): share of wrinkle-zone area with crease depth −(mid + 0.7·deep) > 4 × max(1, c/0.13) levels, c = local lightness spread / base lightness | context |
| `facial_roughness_index` | critic `rough`: rms of the W·0.0015–0.008 band on hair-free skin | proxy for roughness endpoints |
| `facial_blotchiness_index` | critic `blotch`: √(mid + deep band energy of a and b) + dark-spot term | proxy for tone evenness |
| `photo_skin_lightness`, `photo_sharpness` | mean skin L*; fine-to-mid detail around the eyes | capture conditions only |

**One deliberate deviation from critic.py.** critic computes its hair mask once on the control render and reuses it for every time point. Computed per photo, the same test also hides deep creases, so a crease that becomes shallower can raise the index: on synthetic faces the critic-masked index fell from 0.91 to 0.68 as creases deepened. The two wrinkle metrics therefore use a crease-safe mask (critic's test only where the fine band dominates the mid band, times a darkness gate that removes hair edges, nostrils and deep shadow). It reproduces critic's values where critic is well behaved (0.26 vs 0.24, 0.71 vs 0.77) and stays monotonic beyond. Roughness keeps critic's mask.

**Verification.** `tools/facial_parity.py parity` runs critic.py's own functions (extracted with `ast`, so it follows the current file) with OpenCV on all 18 validation photos (6 subjects × before, control, collagen w26) and compares them with the Swift CLI: every metric agrees within 0.5% (worst 0.44%, critic.py round 7 and the re-rendered photos on `main` `a33f37c`). Per-pixel 8-bit Lab differs by at most 2 levels (OpenCV uses interpolated tables). Unit tests check the OpenCV kernel, borders and Lab values, rasterised areas, that each metric rises with what it claims to measure and not the others, stability under 9° roll and 1.5× scale, every gate, and EXIF parsing. Speed: about 0.27 s per photo on one Linux arm64 core in release mode, before decoding and Vision.

**What photos cannot measure.** Elasticity, firmness, hydration and dermal density need contact instruments (Cutometer, corneometer, ultrasound). The elasticity claim stays "cannot be measured" with photos.

**Capture time and camera.** Capture time is EXIF DateTimeOriginal with its offset (`exif_original`). Photos taken with the in-app camera are re-encoded by `UIImage.jpegData` and carry no EXIF time; they use `CheckInPhoto.date`, the moment the app saved them (`app_record_date`, labelled in the UI). An imported photo whose file lost its metadata cannot yet be told apart from an in-app photo (see field agreements below). The camera setup (make, model, lens, 35 mm focal length) becomes a hashed key; photos are compared only within the main setup.

**Comparison rules** (photo metrics, `ObservationAnalyzer`): day value = median of that day's accepted photos from the main camera setup (several photos at one check-in reduce noise but count as one day); each period needs at least 3 such days; a change is clear only if it exceeds 10% of the baseline median and half the baseline interquartile range; periods whose photos differ by more than 6 L* in skin lightness or 25% in sharpness are "not comparable" rather than compared. Literature effect sizes are not placed next to personal changes, and What-if predictions are never shown beside measured values.

**Storage** (`FacialMeasurementStore`): `Application Support/PeptideEvidence/facial-measurements.json`, one record per photo (scores, gate results, capture time and source, camera setup, algorithm and app version, a random participant id kept in `participant.json`), complete file protection, excluded from backup. Re-measuring replaces a record; records of deleted photos are removed; `LocalPersonalData.removeAll()` deletes both files. No image, landmark coordinates or other face geometry is stored, and there is no network code. A later server upload would need consent and its own review.

## Connecting your storage and UI

- **Literature only:** `try ClaimComparisonEngine.bundled().assessLiterature(claimId:)`. Bundle claims for a substance come from `engine.bundle.claims(forSubstance:)`.
- **Full report:** build a `ComparisonRequest` (`ComparisonRequestBuilder.request(claimId:exposure:cache:asOf:timeZone:)` builds it from the local stores), then call `engine.compare(request)`. It is pure and fast enough for a background `Task`.
- **Health:** use `HealthStore` (app) or `HealthObservationImporter(provider: HealthKitObservationSource(), store: try ObservationStore.appDefault())`.
- **Rendering:** each of the three results has its own `status`, `headline`, `reasons`/`qualifiers`/`limitations`. `ReportRenderer` produces plain text. `ClaimEvidenceView` is a reference rendering, not product design.
  - It asks for a start date or Health access only when `measurement.metrics` contains a `direct` or `proxy` role. For the collagen skin claim it asks for neither: requesting Health data that cannot measure the claim would be unnecessary collection, and App Review expects Health requests to match the feature.
  - "Delete imported Health data" is always available under "Your data on this device".
  - All cache reading and comparison runs off the main thread, and only the newest computation updates the screen.

### Storage fields that still need team agreement

The app does not yet store which peptide a person takes or since when. Until it does, `ExposureStore` (a protected JSON file owned by this subsystem) holds `ExposureRecord`s. `AppCatalogAdapter` isolates the mapping. Fields to agree:

| Needed field | Current source | Proposed home |
|---|---|---|
| Compound selection per person | none (`Peptide` is navigation only) | team model, e.g. `PeptideUse` in SwiftData |
| `startDate`, `endDate` / `isOngoing` (day precision, unknown allowed) | `ExposureStore` (provisional) | same model |
| `amount`, `unit`, `frequency` (optional) | not collected | same model |
| `substanceId`, `formulation` per catalogue entry | `AppCatalogAdapter.provisionalMappings` (`collagen`, `collagen-lmw`) | add to `peptides.json` (`Peptide`) |
| `route` per catalogue entry | now in `peptides.json` (`"route": "Oral"`, `"Topical"`, …) | done. `compound(forPeptideId:catalogueRoute:)` refuses a mapping whose catalogue route disagrees or names several routes, so topical `collagen-cream` never receives oral collagen evidence |
| Survey answers (`SurveyEntry.sleepHours`, `skinFeel`) | SwiftData | not used by this analysis; could later become `manual_entry` proxy observations |
| Stored analysis results | not stored (recomputed on demand) | only if the UI needs history; store `ClaimComparisonReport` JSON with its versions |

## Evidence preparation (`pipeline/`)

- **Abstract text is not committed.** The repository is public and abstracts can carry publisher copyright. Each snapshot keeps identifiers, titles, MeSH terms, publication types, registry links, funding and conflict-of-interest statements, and a SHA-256 of every abstract.
  - The text itself lives in `.cache/sources/`, which is gitignored. `retrieve` writes it, and `fetch-sources` restores it in a fresh checkout and reports any abstract that changed since retrieval.
  - Without it, `check`/`build` fail with an actionable error, and the real-curation tests are skipped rather than passed.
  - Earlier commits (`7543b90`) still contain the full abstracts; removing them would mean rewriting shared history.
- **Search.** `pe-pipeline retrieve` runs each claim's own searches (compound plus endpoint, not just the compound name), using the starter's clients pinned to commit `6db8967`: PubMed esearch/efetch, Europe PMC, and ClinicalTrials.gov (`query.intr` + `query.outc`). It captures DOIs, PMCIDs, registry links, grants, conflict-of-interest statements, retractions, and open-access funding sections. Snapshots record exact parameters, hit counts, truncation and per-source status (`completed` / `partial` / `failed`). Failures are recorded, never turned into empty results. The starter's offline mode (one fixture for every query) is refused.
- **Dedup and registrations.** PubMed and Europe PMC records are collapsed by PMID/DOI/PMCID, and trial registrations are linked to publications by PubMed DataBank and NCT ids in abstracts. Registrations without results are listed, never counted.
- **Curation.** `data/curation/<claim>.json` holds structured extractions **proposed by an AI assistant**. `pe-pipeline check` mechanically requires the following; it rejects fabricated quotes, wrong sample sizes, wrong effect sizes and unretrieved citations (tests prove each):
  - every quote appears verbatim in the retrieved source;
  - every reported number (n, ages, duration, dose, effect, CI) appears in its quote;
  - every cited PMID was retrieved by that claim's search;
  - industry involvement and risk-of-bias statements are quoted.

  Values computed by code (days from weeks) are labelled as computed. No person has reviewed these extractions yet (`humanReviewed: false`).
- **Build.** `pe-pipeline build` is deterministic: same inputs produce the same bytes. The version is `<retrieval date>.<content hash>`, and `check` fails when the committed bundle is stale.
- **Adding a claim:**
  1. Add it to `data/claims.json` with its searches and `"curation": "not_started"`.
  2. Run `retrieve`, then `screen`/`show` to read the records. Built now, the claim reports literature "not assessed: N records retrieved, not yet extracted and reviewed", never "no relevant evidence found".
  3. Add extractions with quotes to `data/curation/<id>.json` and set `"curation": "curated"` (the build refuses a claim marked not started that already has extractions).
  4. Run `check`, then `build`, then commit the snapshot, curation and bundle. `.cache/` is never committed.
- **Current claims:** `collagen-oral-skin-elasticity` (curated, 23 studies), `collagen-oral-facial-wrinkles` (retrieved 2026-11-29: PubMed 85, Europe PMC 94, ClinicalTrials.gov 83; 102 publications after deduplication; not yet curated), `collagen-vague-skin-health` (too vague, no retrieval). Photo endpoints: `skin_wrinkles`, `skin_roughness` and `skin_tone_unevenness` (expressed as unevenness so that lower is better for both the endpoint and its blotchiness proxy; the analyzer compares the claim's direction with the raw change).

## Privacy summary

- Personal data (observations, photo measurements, exposure dates) never leaves the device. There is no backend, analytics, or LLM call on personal data, and none of it is written to logs or crash metadata.
- Research retrieval sends only public search terms.
- Fixtures and demos are synthetic and labelled as such.
- The cache is protected, excluded from backups, and deletable from the app. Photos are measured on the phone; only indices are stored, never the image or face geometry.

*Informational only. Not medical advice.*
