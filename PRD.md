# PeptideFace PRD

Hack track: peptides. Source idea: IDEA.txt. Concept: docs/CONCEPT.md. Evidence table: skin_peptides_oral_vs_topical.xlsx
(Nov 2026). Evidence dataset: github.com/sergeicu/peptide-evidence-hack.

## Product

iPhone app, iOS 18+, SwiftUI, SwiftData, on device only. Bundle org.dicyaninlabs.peptideface. XcodeGen (project.yml),
targets PeptideFace (iOS) and PeptideFaceVision (visionOS, 3D face). A user imports a face photo, picks a peptide and
sees a simulated timeline (2 weeks, 1 month, 3 months, 6 months) with outcome probabilities. Weekly check-in photos
build a facial time series that tracks real change and, pooled with consent later, tests published peptide claims.

## Goals

1. Show a trial-sized effect on the user's own face before purchase.
2. Report evidence for each claim in plain terms, separate from the preview.
3. Measure real change from weekly photos against the prediction.

Success metrics (hackathon): demo runs end to end on device; critic minimum >= 9/10 per peptide on 6 photos; timeline
renders in under 10 s on device. Post-hack: 4-week check-in retention, share of users with 8+ check-ins.

## Users

Adults considering oral or topical peptides for skin who want calibrated expectations before buying. Secondary:
researchers and the hackathon judges evaluating peptide claims.

## User stories

| As a | I want to | So that |
|---|---|---|
| buyer | preview a peptide on my photo | I know what a realistic result looks like |
| buyer | see evidence score, dose and time to assess | I know how long to try it and what is known |
| buyer | see the unlikely outcome and its probability | I am not sold on the best case |
| user | take a weekly photo with a reminder | I can see whether anything changed |
| user | compare week 0 to now with a slider | the change is visible or its absence is clear |
| user | import Apple Health data | I can check claims that Health can measure |
| user | keep photos on the phone | my face is not uploaded |

## Peptide catalog

Data: App/Resources/peptides.json (model App/Sources/Peptide.swift). Each entry: id, name, popularity, evidence, tags,
summary, studies, sideEffectNotes, whatIf (labels, probabilities), profile (EffectProfile), route, goal, evidenceLabel,
evidenceScore, dose, timeToAssess, priority, caution, source.

| id | Name | Route | Evidence (1-5) | Assess | Visual effect |
|---|---|---|---|---|---|
| collagen | Hydrolyzed collagen | Oral | 3 | 8-12+ wk | hydration, elasticity, fine lines |
| collagen-lmw | Low-molecular-weight collagen peptides (Pro-Hyp, Gly-Pro) | Oral | 3 | 8-12+ wk | hydration, elasticity |
| ghk-cu | GHK-Cu (Copper Tripeptide-1) | Topical | 3 | 8-12+ wk | repair, firmness, tone |
| matrixyl-3000 | Matrixyl 3000 (Pal-Tripeptide-1 + Pal-Tetrapeptide-7) | Topical | 3 | 8-12+ wk | fine lines, firmness |
| matrixyl | Matrixyl (Palmitoyl Pentapeptide-4) | Topical | 3 | 8-12+ wk | wrinkles |
| argireline | Argireline (Acetyl Hexapeptide-8) | Topical | 2 | 4-12 wk | expression lines |
| collagen-cream | Collagen cream | Topical | 1 | immediate | surface hydration only |
| bpc-157, epitalon | experimental | Injectable / oral | 1 | n/a | zero-dose control |

Collagen cream: evenness 0, tau 2 wk, plateau by 3 months, sheen and smoother surface only; topical collagen does not
rebuild dermal collagen.

## Features

### F1 Onboarding
Launch gate and scan splash (PeptideFaceApp.swift), data promise sheet once (DataPromiseSheet, ProofViews.swift), photo
import or capture (CameraPicker.swift), short survey (SurveyEntry: skin feel 1-5, sleep hours, sun exposure, note).

### F2 Library
LibraryView.swift. Grid and timeline of CheckInPhoto (SwiftData, external storage), before/after compare slider.

### F3 Peptides
PeptidesView.swift. Sort by popularity or recommendation score (survey + photo). Detail: evidence card (route, score,
dose, time to assess, caution, source link), studies, community side-effect notes, routine note (peptides as add-ons to
SPF and retinoid, table sheet 2), entry to What-if and Evidence check.

### F4 What-if
WhatIfView.swift, WhatIfEngine.swift, FaceCore.swift. Vision face geometry, then FaceCore.render per timepoint, run
concurrently, 4 solve iterations per frame. Two views: evidence-calibrated (gain 1) and display (gain 2.5, labeled).
Likely and unlikely outcome with percentages from peptides.json. No face found: message and retry.

### F5 Evidence
EvidenceView.swift and ProofViews.swift read App/Resources/evidence.json (EvidenceBundle: sources, skin terms, controls,
benchmarks; per peptide census, claim checks, receipts, papers, trials, safety, community, gold claims). Claim screen
ClaimEvidenceView.swift uses the PeptideEvidence package (Evidence/) and answers three questions separately: literature
assessment, measurement compatibility, personal observation. Never merged into one score.

### F6 Check-in
CheckInView.swift. Weekly photo, survey, reminder notification. HealthStore.swift reads resting heart rate, sleep, steps
(read only, optional).

### F7 3D face (in progress)
App/Face3D, shared iOS and visionOS. Vision crop to 512 px, landmarks, matte; FaceTransfer maps the photo onto a HumanHD
head shell; week frames from FaceCore swap the texture. Open items: docs/validation3d/FINDINGS.md, notes/NEXT-PROMPT.md.

## Face engine

Input: photo up to 1000 px, face geometry. Per peptide EffectProfile drives wrinkle depth, roughness, firmness/lift,
evenness, sheen with onset tau and plateau. Severity of baseline creases scales targets so young faces change less.
Pore restore keeps skin grain. Output: 4 frames.

Validation: docs/validation/critic.py scores 6 real photos per peptide on wrinkle, firmness, texture, evenness, realism,
timeline against a bpc-157 control; a vision review scores visible, realism, identity, progression. Ship gate: every
score >= 9/10. Status (round 6): critic minimum 9.3 to 9.8 on all peptides; vision gate not yet met (gambian plastic,
woman low visibility). Report: docs/validation/PeptideFace-Validation.pdf.

## Privacy and safety

All photos, survey and Health data stay on device (SwiftData). No account, no backend, no analytics in v1. Health access
is read only and optional. Info.plist: NSCameraUsageDescription, NSPhotoLibraryUsageDescription,
NSHealthShareUsageDescription. Every preview is labeled a concept visualization, not a medical prediction. No dosing
advice, no medical claims. Injectable peptides appear only as controls with caution text.

## Non-functional

Timeline render < 10 s on a recent iPhone. App works offline. Evidence bundle is versioned and shipped in the app.
Accessibility: Dynamic Type, VoiceOver labels on images and probabilities.

## Non-goals v1

Backend, accounts, data licensing, medical claims, dosing advice, Android, social feed.

## Roadmap

| Phase | Scope |
|---|---|
| Hackathon | F1-F6, catalog above, critic gate, concept PDF, demo |
| v1.1 | Vision gate >= 9 on all subjects, 3D face on iOS and visionOS, guided capture lighting check |
| v1.2 | Personal probability update from check-ins, measured vs predicted chart |
| Later | Opt-in pooled data with backend and consent, partner data licensing |

## Open questions

Which health metrics selfies measure reliably. Which peptides to add next. Best UX for probabilities next to images.
Check-in count needed before personal data moves probabilities.
