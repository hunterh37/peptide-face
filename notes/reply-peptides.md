Peptide import and face tuning status (7 rounds)

Done
- All 7 rows of skin_peptides_oral_vs_topical.xlsx are in App/Resources/peptides.json. New ids: collagen-lmw, matrixyl-3000, collagen-cream. Existing entries got route, evidence label and score, dose, time to assess, priority, caution and source.
- Peptide.swift has the new optional fields. PeptidesView shows an Evidence section and the route under each name.
- PRD.md written. docs/validation/PeptideFace-Validation.pdf rebuilt with all 7 peptides.
- Critic (docs/validation/critic.py) is >= 9 on every subject for all 7 peptides (min 9.2, matrixyl).

Not done: the vision gate (>= 9 on every axis) is not met
Min viewed vision score is 7 on every peptide (notes/reply-round7.md). My own check of the matrixyl-3000 strips agrees with the 7 and does not support a higher score:
- woman: at 6 months the face is lighter and flatter, with less cheek contour. It reads as global brightening, not as a peptide effect.
- man: cheek pores and redness are gone by 3 months and the forehead is smoothed. At 6 months it reads as a beauty filter.

Why the loop stopped
Each round fixed one face and moved the failure to another. The two goals pull against each other on low-change faces. The evidence supports modest effects (3/5 at best, 1/5 for the cream). Young or low-crease skin has little to change, so an evidence-honest render is barely visible (visible 7). Pushing it until it reads at a glance flattens real skin (realism 7). Another round of the same loop is unlikely to reach 9 on both axes.

Decision needed (one of)
A. Keep the evidence-calibrated magnitudes and score "visible" as 9 when a face has little to change, if realism and identity are >= 9. Next work: remove the brightening and pore loss above, which this engine can do.
B. Keep the 9/10 visible gate and allow effects beyond the trial data, labelled in the app as a best-case illustration.
C. Replace the Core Image pass with a generative face-edit model for the new renders. This is a larger change, with no on-device path in v1.

Uncommitted: 228 changed files (FaceCore.swift, critic.py, peptides.json, renders, PDF). build: skipped (facelab harness only, via swiftc).
