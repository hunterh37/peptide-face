# Handoff: claim evidence, Apple Health, evidence-to-observation comparison

Branch `feature/claim-evidence-health`. Usage, contracts and rules are in [README.md](README.md).

## What was built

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
