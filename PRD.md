# PeptideFace PRD

Hack track: peptides. Source idea: IDEA.txt. Evidence table: skin_peptides_oral_vs_topical.xlsx (Nov 2026).

## Product
iPhone app (iOS 18, SwiftUI, on-device only). A user imports a face photo, picks a peptide and sees a simulated
before/after timeline (2 weeks, 1 month, 3 months, 6 months) with outcome probabilities. Weekly check-in photos build a
facial time series that tracks real change and, pooled with consent later, tests published peptide claims.

## Users
Adults considering oral or topical peptides for skin who want calibrated expectations before buying.

## Peptide catalog
Data: App/Resources/peptides.json. Each entry carries route, goal, evidence label and score (1-5), typical use, time to
assess, priority, caution and source URL from the evidence table, plus an EffectProfile (trial endpoints that drive the
face engine).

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

Collagen cream plateaus within 1 week and shows sheen and smoother surface only; no wrinkle or lift change, matching the
table note that topical collagen does not rebuild dermal collagen.

## Features
1. Photo: capture or import, weekly reminder, library timeline, before/after compare slider.
2. Peptides: ranked by popularity or recommendation score; detail shows evidence card (route, score, dose, time to
   assess, caution, source link), research, community notes.
3. What-if: FaceCore.swift renders the timeline on device. Two views: evidence-calibrated (gain 1) and display (gain 2.5).
   Probabilities per peptide (likely / unlikely outcome).
4. Routine: peptides as add-ons to SPF and retinoid (table sheet 2), shown in detail copy.
5. Health: optional Apple Health read.

## Face engine validation
Each peptide's renders on 6 real photos are scored by docs/validation/critic.py (wrinkle, firmness, texture, evenness,
realism, timeline) and a vision review (visible, realism, identity, progression). Ship gate: every score >= 9/10.

## Non-goals v1
Backend, account, medical claims, dosing advice.
