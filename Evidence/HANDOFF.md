# Handoff: claim evidence, Apple Health, photo measurements, evidence-to-observation comparison

Usage, contracts and rules are in [README.md](README.md). The newest work comes first.

## Branch `feature/facial-measurements` (2026-11-29): skin metrics from check-in photos

Based on `main` at `5d50b19`; checked against `main` at `a33f37c` (2026-11-29): merges without conflicts (`project.yml` auto-merges the display-name change with the HealthKit entitlement), and the merged tree passes every check below. Fetch on the host: `git fetch sandbox-peptide.hack feature/facial-measurements`. Details are in README › "Facial measurements from check-in photos".

### Commits

| Commit | Step |
|---|---|
| `8e152a6` | Restore the HealthKit entitlement removed by accident in `5661d9e` (exactly what it removed; the project file is unchanged) |
| `30b3ce0` | Facial measurement core: gates, standardisation, zones, critic.py metrics, EXIF time and camera; parity tool |
| `04ea7cb` | iPhone photo reader (ImageIO + Vision) |
| `5f39933` | Record store and comparison rules for photo metrics; CLI `facial-demo` |
| `2650e46` | Collagen and facial wrinkles claim: retrieved, not curated; uncurated claims report "not assessed" |
| `40287bb` | Evidence check screen: measure check-in photos, per-photo results, gating by data type |

### What a demo can show

1. **On the phone:** Peptides › Collagen › Evidence check › the wrinkle claim › "Measure my check-in photos". Each photo is measured on the device and listed as measured (with its wrinkle index) or not used (with the reason and how to retake it). With a start date and at least 3 photo days on each side, the personal result compares the two periods; otherwise it says what is missing.
   - Quick setup for a live demo: photos imported from the Library keep their EXIF capture dates. Import 3 or more older selfies taken on different days and 3 or more recent ones, all from the same phone's front camera, and set the start date between them. In-app camera photos are dated when they are taken, so they can only build the period from today onwards.
   - The elasticity claim still shows "cannot be measured" for photos and Health: that is the expected, honest result.
2. **Offline fallback:** `swift run peptide-evidence facial-demo`: SYNTHETIC rendered faces through the whole chain (gates, metrics, camera-setup rule, comparison with the claim).
3. **Parity:** `uv run tools/facial_parity.py parity`: Hunter's critic.py functions and the Swift metrics on the 18 validation photos.

### Verification run here (Linux arm64, Swift 6.0.3)

| Check | Result |
|---|---|
| `swift test` | 133 XCTest cases, 0 failures (36 of them new for photos: 23 core, 13 comparison and storage) |
| Package in Swift 6 language mode | builds clean |
| `uv run pytest` (pipeline) | 49 passed with the local abstract text; 40 passed and 9 skipped (they need `fetch-sources`) in a fresh clone without it |
| critic.py parity (`tools/facial_parity.py parity`) | all four metrics within 0.5% on the 18 validation photos (worst 0.44% with critic.py round 7 from `a33f37c`; the wrinkle area follows its contrast-normalised threshold) |
| Monotonicity (synthetic, 5 crease depths) | wrinkle index and area rise with every step under the crease-safe mask (critic's per-photo mask fails it) |
| `facial-demo` (SYNTHETIC) | 12 photos: 9 measured, a smiling and a blurred photo rejected with reasons, a back-camera photo excluded; literature "not assessed: 262 records retrieved"; personal result −0.25 (−28.8%), clear, framed as a description not a cause |
| App screen (`ClaimEvidenceView.swift`) | type-checked against SwiftUI/SwiftData/HealthKit stand-ins (an injected error is caught); not built with Xcode |
| Photo reader (`ApplePhotoReader.swift`) | type-checked against ImageIO/Vision/CoreGraphics stand-ins written from Apple's documentation: 0 errors, 0 warnings; 16 deliberately broken copies all fail there. Review fixes applied: landmarks are matched to a face only within a quarter face width, pixel memory is read inside the context's lifetime, and the primary image index is used for HEIF. Later: `CGContext(...bitmapInfo: UInt32)` is deprecated from iOS 27.3; switch to `CGBitmapInfo` once the minimum Xcode has that overload |
| Merged with `main` `a33f37c` (scratch copy) | 133 Swift tests pass; pipeline 49 passed and `check` OK; parity as above; XcodeGen 2.46.0 regenerates the merged project, Info.plist and entitlements byte for byte; the app screen type-checks against the merged sources |
| Fresh clone of the branch | `git clone` of the branch: 133 Swift tests pass, pipeline 40 passed / 9 skipped, `facial-demo` gives the same result |

### Not verified here (needs the Mac)

1. **Build the app.** `main` now depends on the local package `../HumanHD` (Hunter's Mac: `~/Dev/HumanHD`), which is not in the repository. Anyone without that folder cannot build `main` or this branch until it is committed, vendored or made optional. XcodeGen also refuses to generate without it. Then build per `notes/CONTEXT.md` (buildq, one build). First native compile of `ApplePhotoReader.swift` and the new `ClaimEvidenceView.swift` code.
2. **Real photos:** take 3 or more check-in photos with the in-app camera following the on-screen guidance, measure them, and confirm they are accepted; take one smiling, one blurred and one with flash and confirm each is rejected with the right reason. Then check repeatability: 3 photos in a row should give wrinkle indices within a few percent of each other. The gate thresholds are provisional and should be tuned on these photos.
3. **HealthKit in the Simulator:** add a few samples in the Simulator's Health app, then Check-in › Connect Apple Health.
4. **Speed:** measuring takes roughly 0.5–1 s per photo on a recent iPhone (estimate: 0.27 s of analysis on one Linux arm64 core plus decoding and Vision).

### Cut this round (demo deadline)

- Literature curation for the wrinkle claim: it is retrieved and listed, reported as "not assessed", never as "no evidence". Grading it needs study extraction with verified quotes (the elasticity claim's process).
- The export package for a later server analysis (records are already export-ready: pseudonymous id, no images or geometry); consent screen and upload.
- A side-by-side view of the earliest and latest photo (the Library's Compare already exists).
- Reported effect sizes from papers shown as context next to personal changes.

### Field agreements to request

- `CheckInPhoto` has no source field, so an imported photo without EXIF time is dated by when it was added. Either add `source` ("camera" / "library") and `capturedAt`, or keep the camera's metadata when saving (`info[.mediaMetadata]` from `UIImagePickerController` written with `CGImageDestination`). Both are in Hunter's files (`Models.swift`, `LibraryView.swift`, `CameraPicker.swift`).
- `PeptidesView` theme: `Theme.swift` has hand-written project IDs from the reskin; the next `xcodegen generate` replaces them with generated ones (harmless).

---

## Earlier branch `feature/claim-evidence-health`

### What was built

| Part | Where |
|---|---|
| Versioned input/output contracts (claim, exposure, observation, request, study evidence; three-part report) | `Sources/PeptideEvidence/Contracts.swift`, `Results.swift`, `EvidenceBundle.swift` |
| Deterministic literature assessment and starter Track 2 export | `LiteratureAssessor.swift` |
| Measurement compatibility (direct / proxy / context / unrelated) | `MeasurementCompatibility.swift`, endpoint catalogue in `pipeline/data/endpoints.json` |
| Health normalisation: units, sources, sleep intervals, day boundaries, coverage | `DailyAggregation.swift` |
| Personal observation analysis (windows, checks, descriptive change) | `ObservationAnalyzer.swift`, `ComparisonEngine.swift` |
| Health import: anchored, idempotent, reconciles deletions, per-metric errors | `HealthImport.swift`, `LocalStore.swift` |
| HealthKit adapter (read-only; limited-history aware) | `HealthKit/HealthKitObservationSource.swift` |
| App adapters (provisional catalogue mapping, request builder, exposure store) | `AppIntegration.swift`, `LocalStore.swift` |
| CLI with the four demonstrations | `Sources/peptide-evidence/main.swift` |
| Evidence pipeline (starter clients, snapshots, quote-validated curation, deterministic bundle) | `pipeline/` |
| App integration | `App/Sources/HealthStore.swift` (rewritten, same API for CheckInView), `App/Sources/ClaimEvidenceView.swift` (new), one link in `App/Sources/PeptidesView.swift`, `project.yml` (local package, Health usage text), regenerated `PeptideFace.xcodeproj` and `App/Info.plist` |

## Demonstration (offline, `swift run peptide-evidence demo`)

1. **Real claim:** "Taking hydrolyzed collagen peptides by mouth every day for 8 to 12 weeks improves skin elasticity in adults."
   - Status `mixed`. 12 counted studies (9 RCTs, 3 reviews) report better elasticity than control. A 2026 re-analysis of earlier meta-analyses (Grimes et al., PMID 43047302) reports inaccurate data and no evidence of benefit after dose meta-regression.
   - Not counted: 4 trials that measured elasticity reported no between-group result; 3 multi-ingredient products are listed as indirect; 1 mouse study is preclinical; 1 active-comparator trial and 1 mixed oral/topical peptide review are not applicable.
   - Qualifiers: small trials, mostly women, risk-of-bias concerns, 76 registrations with 0 posted results, curated sample of 23 of 95 retrieved records.
   - Track 2 export: `rct_supported` (literal starter definition), note `status=mixed`.
2. **Skin endpoint vs Health data:** measurement `not_measurable` (studies use a Cutometer; no Health type measures skin mechanics), personal `not_comparable`. Heart rate, sleep and steps are listed as unrelated and are never used.
3. **Synthetic claim and data** (fictional "Compound Z", labelled SYNTHETIC everywhere): resting heart rate median 62.1 → 57.1 count/min (−5, −8.1%; clear-change threshold 2), `observed_in_claimed_direction`, framed "describes your data; it does not show the compound caused it". Without a start date it is a `descriptive_trend`; with no underlying change it is `no_clear_change`.
4. **Failure states:**
   - Retrieval failure gives literature `not_assessed` with the operational error and no Track 2 verdict (never `no_evidence_found`).
   - Sparse watch wear gives `insufficient_data` (5/28 follow-up days).
   - The vague claim "Collagen is good for your skin" is `claim_too_vague`.
   - No Health data at all: the literature result is still `mixed`.

## Environment setup performed (Linux aarch64 sandbox)

- Installed Swift 6.0.3 (`sudo apt-get install swiftlang`, Debian trixie) to build and test the package. There is no Xcode or iOS SDK here, and there cannot be.
- Created the Python environment with `uv sync` in `pipeline/` (Python 3.14). The starter is pinned to commit `6db8967`; the lockfile is committed.
- Built XcodeGen 2.46.0 from source (outside the repo) to regenerate the project. With the unchanged `project.yml` it reproduces the committed `project.pbxproj` byte for byte (2.47+ would change `LastUpgradeCheck`), so the project diff contains only this work.
- No secrets or API keys are used. `NCBI_API_KEY` is optional and was not set.

## Verification

Run and passing on this machine:

| Check | Result |
|---|---|
| `swift build` (library + CLI), `swift test` | 90 XCTest cases, 0 failures, 0 compiler warnings |
| Package in Swift 6 language mode (`-swift-version 6`) | builds clean, so it is ready if the app moves to strict concurrency |
| `uv run pytest` (pipeline) | 39 passed with the abstract text present; in a fresh checkout without it, 30 pass and the 9 real-curation tests skip until `fetch-sources` |
| `pe-pipeline check` | 23 studies, 180 quotes and 70 numbers verified verbatim against the retrieval snapshot; committed bundle matches a fresh deterministic build |
| Mutation checks (rule deliberately broken, suite must fail) | 10 of 10 caught: null counted as against; failed retrieval reported as no evidence; step sources summed; in-bed counted as sleep; coverage rule ignored; route mismatch allowed; replace window ignored; deletion guard removed; boundary never cleared; full read ignored |
| Track 2 export | lines validated with the starter's own `VERDICTS` and `id_kind` (0 malformed ids) |
| HealthKit adapter | type-checked against a shim of the HealthKit API transcribed from Apple's documentation (including the iOS 27 branch, forced on) |
| App files (`ClaimEvidenceView.swift`, `HealthStore.swift`, the CheckInView and PeptidesView call sites) | compiled with Swift 6.0.3 (Swift 5 mode) against SwiftUI/HealthKit stand-ins mirroring the iOS 18 SDK. An independent review agent built that harness; the build was re-run after its fixes, and an injected error proves the files really compile there. 0 errors, 0 warnings |
| Independent review of all uncompiled iOS code | no compile errors found. 3 runtime bugs and 8 minor issues were found and fixed. The bugs: the cache was decoded on the main thread; import, reconcile and delete could overlap and deleted data could come back; the limited-history boundary could never clear. The minor issues include: Health access was offered for claims Health cannot measure; the package `Observation` type hid Apple's Observation framework, so it is now `HealthObservation`; recomputes could finish out of order; an end date could fall before the start date |
| Live retrieval | PubMed 95 hits, Europe PMC 100, ClinicalTrials.gov 76; status `completed` (2026-11-29) |

Tests cover:
- mismatched compound, formulation, route and endpoint;
- registrations without results;
- retrieval failure and partial retrieval kept separate from verdicts;
- literature that survives missing observations;
- incompatible metrics giving `not_comparable`;
- missing baseline, sparse coverage, incompatible units, and limited history ("unknown, not missing");
- sleep overlap and in-bed exclusion, multiple sources, midnight, DST and time-zone boundaries;
- idempotent re-import, anchored deletions, replaced samples, and bounded reconciliation of deletions the anchor missed;
- per-metric import failure, and empty results reported as "no accessible data", not "denied";
- reproducible synthetic calculations, zero baseline;
- wording without causal or probability claims;
- the HealthKit-shaped fixture mapped through the same contract the fixtures use;
- the app request builder.

## Not verified here: native checks remaining

None of these could run in this sandbox (no macOS, Xcode, simulator or device). Fixture success is not proof of a live HealthKit import.

1. **Build the app** on a Mac with Xcode per `notes/CONTEXT.md` (`~/.claude/scripts/buildq -- xcodebuild … -derivedDataPath …`, one build): `xcodegen generate`, then `xcodebuild -project PeptideFace.xcodeproj -scheme PeptideFace -destination 'generic/platform=iOS Simulator' build`. First compile of `ClaimEvidenceView.swift` and of the HealthKit adapter against the real SDK.
2. `cd Evidence && swift test` on macOS (compiles the HealthKit adapter natively; tests do not call HealthKit).
3. **Install on an iPhone with Health data**, or use the iOS Simulator after adding a few samples in its Health app. The HealthKit capability is enabled again (README › "HealthKit capability"). On a build without it, "Connect Apple Health" reports that Health could not be connected.
4. **On device**, with a watch that records resting heart rate and sleep:
   1. Grant all three types: tap Check-in › Apple Health › "Connect Apple Health" and check the per-type sample counts. The collagen claim screen deliberately does not offer Health access, because Health data cannot measure skin elasticity.
   2. Deny all: expect "no accessible data", not an error.
   3. Grant one type only.
   4. Cancel the sheet.
   5. Change permissions in Settings › Health and refresh.
   6. Delete a sample in Health and connect again; the count drops (full re-read).
   7. Tap Peptides › Collagen › Evidence check › "Delete imported Health data" and confirm the Health app still has everything. Then delete during a running import and confirm nothing comes back.
5. **iOS 27 limited history:** with Xcode 27 (Swift ≥ 6.4), grant "recent data only" and confirm the boundary appears in the import summary and older baseline days show as "not readable".
6. **Lock-state behaviour:** with `.completeFileProtection`, the cache is unreadable while locked. Imports are foreground only, so this should not occur; confirm nothing breaks if the app resumes before unlock.
7. **Synthetic demo:** Peptides › Collagen › Evidence check › "Synthetic demo" should show the −5 count/min result.

## After the merge to `main` (follow-up branch `fix/evidence-main-followups`)

- **Broken project file.** The rebase of this work onto `main` left merge-conflict markers in `PeptideFace.xcodeproj/project.pbxproj` (commit `7fba399`), so Xcode could not open the project. `76c8fe6` regenerates it from `project.yml` with XcodeGen 2.46.0. The result is exactly both sides: `FaceCore.swift` plus the PeptideEvidence package entries.
- **Public repository.** `3fd7866` stops committing PubMed abstract text (see Caveats).
- **Catalogue alignment.** `collagen-lmw` (oral) now maps to the oral collagen claim. The catalogue's own `route` must agree with a mapping, and `collagen-cream` (topical) maps to nothing.
- **Merging `design/diverge-reskin`.** Keep the "Evidence check" `NavigationLink` in `PeptideDetailView`. For `project.pbxproj`, do not hand-merge: run `xcodegen generate` and commit its output.

## Pre-existing issues found (not caused by this work)

- **HealthKit entitlement.** It was removed in `5661d9e`, so `HealthStore.connect()` could not read Health on `main`. Hunter confirmed the removal was an accident; branch `feature/facial-measurements` restores it (README › "HealthKit capability").
- **Outdated notes.** `notes/HANDOFF.md` says the Xcode project is not committed; it is (since `f1617c7`).
- **No tests or CI.** The repository has no test target or CI, so there was no app baseline to run. The baseline established was that XcodeGen 2.46.0 regenerates the committed project byte for byte.
- **Placeholder data.** `peptides.json` has placeholder "probabilities" and effect strengths (already noted in `notes/HANDOFF.md`). This subsystem does not use them and never produces probabilities.
- **Starter repository** (used read-only):
  - `tracks/2_claim_to_source/solution.py` exports `no_evidence_found` when the agent raises an exception.
  - The baseline in `run.py` is count-only.
  - `PEPHACK_OFFLINE=1` returns the same fixture for every query.
  - All 12 gold labels are unconfirmed.

  None of these is used for reasoning here; the offline mode is refused by the pipeline.

## Caveats on the evidence

- Extractions were proposed by an AI assistant from PubMed abstracts and open-access funding statements. Mechanical checks guarantee that quotes and numbers exist in the sources; they do not guarantee the interpretation is right. Each record has `humanReviewed: false`. A person should review `pipeline/data/curation/collagen-oral-skin-elasticity.json` before the assessment is presented as reviewed.
- The curated set is a documented sample: 23 of 95 PubMed records. Uncurated trial and review records are listed in the bundle's `coverage`. Abstracts often omit funding and risk of bias; these stay "not reported" rather than guessed.
- The GitHub repository is public, although `notes/CONTEXT.md` calls it private. Full PubMed abstracts were therefore removed from the committed snapshot; the text is restored locally with `uv run pe-pipeline fetch-sources`. The abstracts remain in the history of `7543b90`; removing them would mean rewriting shared `main`, which was not done. The bundle and curation keep only short verbatim quotes with citations.
