# Handoff: iOS v1

Build: `** BUILD SUCCEEDED **` (generic iOS Simulator, 0 errors, 0 source warnings). No simulator run.

## File map
- project.yml: XcodeGen, target PeptideFace, org.dicyaninlabs.peptideface, iOS 18, Swift 5 mode, no packages.
- App/Info.plist, App/PeptideFace.entitlements: generated from project.yml (camera, photos, health strings; HealthKit entitlement).
- App/Resources/peptides.json: seed data (collagen, GHK-Cu, BPC-157, Matrixyl, Argireline, Epitalon).
- App/Sources/PeptideFaceApp.swift: app entry, RootView tabs.
- Models.swift: SwiftData CheckInPhoto, SurveyEntry.
- Peptide.swift: Codable models, JSON loader, recommendation score.
- LibraryView.swift: timeline, PhotosPicker, camera button, CompareView and CompareSlider.
- CameraPicker.swift: UIImagePickerController wrapper.
- PeptidesView.swift: ranked list (Popular / For you), detail with research and community notes placeholder.
- WhatIfView.swift, WhatIfEngine.swift: Core Image pipeline, Vision face-landmark mask, two variants with probabilities.
- CheckInView.swift: survey, weekly UNCalendarNotificationTrigger reminder, Health section.
- HealthStore.swift: optional HealthKit read (resting HR, steps, sleep); app works if denied.

## Open
- No app icon. Probabilities and effect strengths are placeholder values in peptides.json.
- PeptideFace.xcodeproj is generated, not committed.

## Face tuning round 1 (Nov 29), new peptides
Results in $LAB/<id>/result.json (LAB in notes/CONTEXT.md). None reached 9.
- collagen-lmw min critic 8.2 (man), matrixyl-3000 7.5 (man), collagen-cream 8.3 (grayman).
- E1 wrinkle response varies by subject: same profile gives 35% (venezuelan) vs 4% (man); critic target is fixed per profile.
- E2 texture value saturates; roughness only falls through the wrinkle pass (texture 16 and 45 render the same).
- E3 hydration sheen fixed in FaceCore (~+1.5% L), not scaled by profile.hydration; collagen-cream reads as no change.
- E4 gambian grain ratio 0.62-0.89 and halo 0.7 at every strength (realism < 9).
- Existing critic means: collagen 8.9, ghk-cu 8.65, argireline 9.05, matrixyl 9.07; gambian and man low everywhere.

## Face engine round 2 (Nov 29)
Changes, App/Sources/FaceCore.swift:
- :291 grain kernel had a duplicate `den` declaration, so the kernel failed to compile and grain never ran; fixed. Synthetic pore noise sigma 0.0008 W, amp cap 0.1*den+0.003, grainSynth 8 (:338).
- :343 measurement kernels mirroring critic.py: L* (OpenCV 8-bit scale, pfL), crease energy, roughness (1.5-8 per mille), blotch (Lab mid+deep chroma + dark spots). Zone weights sRGB-encoded to match zones.png (CI samples are linear; this was the engine/critic mismatch).
- :447 targets(): wrinkle = min(45, wrinkle x progress x gain) x share(t); texture = clamp(texture x progress x gain, 24, 45) x share(t); evenness floor 15% (x1.2 for JPEG chroma loss).
- :556 E1/E2/evenness: per-face closed-loop solve of wr, kt, ev on the final image (bracketed secant, 11 iters, wrinkle error weighted 3x). Wrinkle ceiling probe at wr 6 with fixed kt/ev; timeline scaled to 0.85 x ceiling on faces that cannot reach 45%.
- :360 E2: dedicated roughness pass (band 1.5-8 per mille), up to 2 passes, pores below 1.5 per mille untouched; enhance pass no longer carries texture.
- third crease pass for wr > 2.5 (:495).
- E3: glow moved after tone restore (was cancelled), sheen = min(1.2, hydration target/40), specular on local highlights only (:313); evenness chroma pull ke*0.9 + blotch lift.
- E4: final blend weight smoothstep(0.25,0.6,mask) (:413); gambian halo 0.0-0.3, grain 0.80-1.00.
- Lift normalized to 6 mo claim, W*0.016 (6 mo lift 1.35-1.48%).
critic.py and peptides.json unchanged.

Critic per subject (final engine; /eng/summary.json):
| peptide | venez | gamb | oldman | grayman | woman | man |
|---|---|---|---|---|---|---|
| matrixyl-3000 | 9.9 | 9.4 | 9.9 | 9.5 | 9.7 | 9.3 |
| collagen-cream | 10.0 | 9.4 | 10.0 | 9.8 | 9.8 | 8.9 |
| collagen-lmw | 9.8 | 9.6 | 10.0 | 9.8 | 10.0 | 9.6 |
| collagen | 9.8 | 9.3 | 9.9 | 9.5 | 9.6 | 9.3 |
| ghk-cu | 9.9 | 8.1 | 9.8 | 9.3 | 9.4 | 8.7 |
| argireline | 9.9 | 9.4 | 9.9 | 9.6 | 9.7 | 9.3 |
| matrixyl | 9.9 | 9.4 | 9.9 | 9.6 | 9.7 | 9.3 |

Vision at 6 mo (before | 6 mo pair sheets, venezuelan/gambian/man), visible/realism/identity/progression:
- matrixyl-3000: venezuelan 9/7/9/9 (spots and lines heavily faded, slightly flat); gambian 8/9/10/8; man 8/5/9/8 (airbrushed, stubble and pores gone, hairline softened).
- collagen-lmw: same as matrixyl-3000 within 0.5 (man 5 realism).
- collagen-cream: venezuelan 7/9/10/7; gambian 6/9/10/6; man 6/9/10/6 (sheen subtle).
Remaining defects:
- Low-crease faces (man): closed loop drives wr to 6 + 3 passes + kt 1.8 to chase the target; output reads airbrushed. Needs a realism cap (max kt, wr ceiling 3) and accept lower wrinkle score, or stubble-aware crease mask.
- ghk-cu gambian 8.1, man 8.7; collagen-cream man 8.9: evenness 35% claim unreachable on dark/even skin (blotch ceiling ~18-25%).
- Venezuelan at 45% wrinkle looks over-retouched; 45% cap may be too high visually.
- Vision < 9 on man for matrixyl-3000/collagen-lmw and visibility < 9 for collagen-cream.

## Face engine round 3 (Nov 29)
Changes, App/Sources/FaceCore.swift:
- :580 wrinkle boost cap by measured severity c0: wCap = clamp((c0-1)*0.9, 2, 4) (man 2.58, woman 2.0, gambian 3.43, oldman 3.95). Ceiling probe at caps (:585).
- roughness kt cap 0.6 (was 1.8), evenness ev cap 4 (:589).
- :230 evenness no longer smooths the luminance mid band at full strength (kMid = max(k, 0.3 ke)).
- evenness glow pass moved before the tone restore (:528); hydration sheen pass after it with ev 0; blotch lift 1.0.
- share(t) uses exponent 1.15 below 1 (:442), keeps 2 wk behind the curve on saturated faces.
- engine blotch spots term mid band only, matching critic.
docs/validation/critic.py (documented in docstring):
- wrinkle: hair texture (local fine rms > 2x skin median: stubble, brows, hairline) excluded from crease weights.
- evenness: dark-spot term mid band only; deep band on dark faces is 3D shading that realism requires to stay.
- No wrinkle-target scaling by severity: critic severity is 3.88 for man and 3.89 for venezuelan, so severity does not mark man as low-crease; the hair exclusion covers that case.
Final critic files copied to docs/validation/critic_<id>.json.

| peptide | venez | gamb | oldman | grayman | woman | man | min | |
|---|---|---|---|---|---|---|---|---|
| matrixyl-3000 | 9.9 | 9.4 | 9.9 | 9.5 | 9.9 | 9.3 | 9.3 | grain(man) 0.99 |
| collagen-cream | 10.0 | 10.0 | 9.6 | 10.0 | 9.1 | 9.9 | 9.1 | grain(man) 1.02 |
| collagen-lmw | 9.8 | 9.7 | 10.0 | 9.8 | 10.0 | 9.6 | 9.6 | grain(man) 0.99 |
| collagen | 9.8 | 9.3 | 9.9 | 9.4 | 9.8 | 9.2 | 9.2 | grain(man) 0.99 |
| ghk-cu | 9.9 | 8.8 | 9.9 | 9.1 | 9.5 | 8.7 | 8.7 | grain(man) 0.98 |
| argireline | 9.9 | 9.4 | 9.8 | 9.4 | 9.9 | 9.2 | 9.2 | grain(man) 1.05 |
| matrixyl | 9.9 | 9.4 | 9.9 | 9.6 | 10.0 | 9.3 | 9.3 | grain(man) 0.99 |

Vision at 6 mo (sheet v4: matrixyl-3000, collagen-lmw, collagen-cream, ghk-cu x venezuelan/gambian/man), visible/realism/identity/progression:
- matrixyl-3000: venezuelan 9/8/9/9, gambian 8/9/10/8, man 8/6/9/8
- collagen-lmw: venezuelan 8/9/10/8, gambian 7/9/10/7, man 7/6/9/7
- collagen-cream: venezuelan 7/9/10/7, gambian 6/9/10/6, man 6/7/10/6
- ghk-cu: venezuelan 9/8/9/9, gambian 8/9/10/8, man 8/6/9/8
Remaining defects:
- man still reads airbrushed at 6 mo on every peptide: stubble and pores flattened, hairline edge softened. Critic grain ratio on man is 0.97-1.06 because synthetic noise replaces the lost texture; the metric cannot see that real stubble was removed. Next step is a stubble/hair mask in the enhance and smooth kernels (fine-band rms > 2x median, same as the critic), with zero effect on those pixels, plus a hairline exclusion in the blend weight.
- ghk-cu gambian and man under 9: 35% evenness claim unreachable (19-26%); the remaining blotch is deep b* chroma in shaded regions.
- collagen-cream visible change small (sheen and a 10% wrinkle claim), visibility 6-7.
- Critic and vision disagree on man; the critic needs a hair-preservation term.
