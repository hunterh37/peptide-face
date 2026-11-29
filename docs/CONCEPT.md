# PeptideFace concept

Hackathon track: peptides. Source idea: IDEA.txt. Slide version: docs/concept.html, docs/PeptideFace-Concept.pdf.
Product spec: PRD.md.

## Pitch

PeptideFace is an iPhone app that shows how a face may change on a given peptide before the user buys it. The user
imports a face photo, picks a peptide and sees a simulated timeline (2 weeks, 1 month, 3 months, 6 months) sized to what
published trials report, with the likely and unlikely outcome and their probabilities. Weekly check-in photos then
measure what happened on the user's own face. Pooled with consent, those time series test published peptide claims.

## Problem

Skin peptides (oral collagen, GHK-Cu, Matrixyl, Argireline) and experimental injectables (BPC-157, Epitalon) are sold on
social video with before/after images that overstate effects. Trial effect sizes are small (roughly 5 to 20 percent
change in wrinkle depth, elasticity or hydration over 8 to 12 weeks), and topical collagen does not rebuild dermal
collagen at all. Buyers have no way to see what a trial-sized effect looks like on their own face, and no way to check
afterwards whether anything changed.

## Solution

1. Calibrated preview. The face engine (App/Sources/FaceCore.swift) edits the user's photo on device. Each peptide has an
   EffectProfile built from trial endpoints (wrinkle, firmness, texture, evenness, sheen, onset tau, plateau). The default
   view is evidence-calibrated at gain 1; a display view at gain 2.5 makes small effects visible and is labeled as such.
2. Evidence first. Every peptide carries an evidence score (1 to 5), route, dose, time to assess, caution and source.
   The Evidence tab and the claim check (Evidence/ package) report what studies establish for the exact claim, whether
   the user's data can measure it, and what changed in the user's data, as three separate answers with no merged score.
3. Personal measurement. Weekly photos land in a library with timeline and compare slider. Apple Health (resting heart
   rate, sleep, steps) is optional context.
4. Controls. BPC-157 and Epitalon render as zero-dose controls: no skin evidence, no visual change.

## Core loop

Onboard (photo, short survey, optional Apple Health) leads to Explore (peptides ranked by popularity or recommendation),
then Preview (what-if timeline and probabilities), Research (studies, evidence card, community side-effect notes) and
Track (weekly check-ins). Check-in data feeds back into Preview: measured change against predicted change updates the
outcome probabilities.

## Screens

| Tab | Content | Code |
|---|---|---|
| Library | Check-in photos, timeline, before/after compare | LibraryView.swift |
| Peptides | Ranked list, detail with evidence card, what-if | PeptidesView.swift, WhatIfView.swift |
| Evidence | Claim verdicts, receipts, benchmarks, blind spots | EvidenceView.swift, ProofViews.swift, ClaimEvidenceView.swift |
| Check-in | Weekly photo, survey, Health import | CheckInView.swift, HealthStore.swift |
| 3D (in progress) | Photo mapped onto a HumanHD head, iOS and visionOS | App/Face3D/ |

## Demo script (3 minutes)

1. Launch, data promise sheet: photos stay on the phone.
2. Import a face photo. Peptides tab sorted by recommendation.
3. Open GHK-Cu. Evidence card: topical, score 3/5, assess at 8 to 12 weeks.
4. What-if: scrub 2 weeks to 6 months in the calibrated view, then the display view. Likely 9x percent vs unlikely.
5. Open collagen cream: surface sheen only, plateau in 1 week. Open BPC-157: no change (control).
6. Evidence tab: oral collagen elasticity claim, studies census, what Health data can and cannot measure.
7. Check-in: take a weekly photo; Library shows the timeline against the prediction.

## Why it wins the track

The app uses the peptide evidence dataset (github.com/sergeicu/peptide-evidence-hack) as the source for both the visual
effect size and the claim verdicts, so the preview and the evidence screen cannot disagree. It turns a passive dataset
into a loop that generates new observational data per user. All personal processing runs on device.

## Validation done

The face engine is scored on 6 real photos per peptide by docs/validation/critic.py (wrinkle, firmness, texture,
evenness, realism, timeline). Round 6 critic minimum per peptide: collagen 9.3, collagen-lmw 9.7, GHK-Cu 9.4, Matrixyl
9.4, Matrixyl 3000 9.3, Argireline 9.5, collagen cream 9.8. The vision review (visible, realism, identity, progression)
has not yet met the 9/10 gate on every subject; gambian renders read plastic at 6 months. Report:
docs/validation/PeptideFace-Validation.pdf. 3D lab: 20 of 24 runs pass (docs/validation3d/FINDINGS.md).

## Data strategy

Photos produce per-user time series of texture, lines and firmness. These are compared with effects reported in papers
and with Apple Health metrics. Later, anonymized opt-in aggregates could be licensed to health companies (for example
Function Health). That needs explicit consent, a backend and a privacy review, none of which exist in v1.

## Risks

| Risk | Mitigation |
|---|---|
| Preview read as a medical prediction | Calibrated default, "concept visualization" label, no dosing advice |
| Selfie lighting swamps small effects | Guided capture, same-time reminders, control-calibrated noise floor |
| Edits change identity or look airbrushed | Pore restore, identity and realism checks in the critic gate |
| Injectable peptides imply endorsement | Shown as controls with caution text, no visual effect |
| Data licensing erodes trust | Not in v1; opt-in only, separate consent |

## Open questions

Which health metrics can iPhone selfies measure reliably. Which peptides to add after the current catalog. Best UX for
showing probabilities next to images. How many check-ins are needed before personal data should move the probabilities.
