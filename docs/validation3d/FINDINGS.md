# 3D face lab findings

## Round 2 (Nov 29): edge, tone, likeness, claim checks
Result: 24 of 24 subject/peptide runs pass checks a-h. PDF docs/validation3d/PeptideFace-Validation3D.pdf (1.9 MB, JPEG renders),
index.html, run with docs/validation3d/run_all.sh then critic3d.py <dir> <pid>, make_pdf.py, make_index.py.

| peptide | venezuelan | gambian | oldman | grayman | woman | man | pass |
|---|---|---|---|---|---|---|---|
| GHK-Cu | pass | pass | pass | pass | pass | pass | 6/6 |
| Matrixyl | pass | pass | pass | pass | pass | pass | 6/6 |
| Argireline | pass | pass | pass | pass | pass | pass | 6/6 |
| BPC-157 control | pass | pass | pass | pass | pass | pass | 6/6 |

Changes:
- HumanFaceStage.swift: age in years (lab copy deleted, symlink restored). Shell opacity = FaceTransfer.opacity(shell, matte, foreheadSkin).
  Material emits 50 % of the photo (bakedLight 0.5, emissiveScale 1.8) so the generic head shading does not overwrite features.
  Hair .buzz (scalp shell; cards broken, item 4). Iris preset from FacePhotoImport.irisColor (eyeLook(for:)).
- FaceTransfer.swift: per-vertex edge fade over 2.8 cm from the outer boundary loop only (eye and mouth holes were boundary
  edges and faded the eyes and lips out in the first try); opacity() rasterizes the shell by UV into a crop-space alpha.
- FacePhotoImport.swift: matte rings were drawn inner-first then painted over by the larger ring (no feather at all); fixed,
  feather 0.09. Forehead lift 0.55 -> 0.42. foreheadSkin(): CIELAB distance to cheek color above the brows, blurred and remapped
  inward (removes gambian scarf, hair). Crop margin edge-clamped instead of black. skinTone(for:) fits tone and undertone in
  CIELAB to 0.82 x the raw (not exposure-normalized) cheek color; 0.82 = measured lit-body vs shell brightness ratio.
- critic3d.py: e monotone uses the bpc-157 noise floor; g likeness (aligned band-pass NCC rank 1 of 6, feature-print distance
  reported); h claim visible (3D reduction >= 0.5 x 2D, same landmark ellipse, 3D divided by blurred shell-off luminance,
  evenness on rg chromaticity; n/a under 3 % 2D change). Seam excess now -10 .. 4 (was 2.7 .. 14.5).

## Round 1

Lab: tools/face3dlab (release build 612 s cold behind the queue, 8 s incremental). Outputs in docs/validation3d.
Critic: critic3d.py. Result: 20 of 24 subject/peptide runs pass; all 4 failures are check (d) seam on subject `man`
(seam excess 14.5 against threshold 12). Checks a, b, c, e, f pass on all 6 subjects for all 4 peptides.

## 1. Age passed as slider value (wrong scale): App/Face3D/HumanFaceStage.swift:34
`spec.shape.age = BodyShape.ageValue(years: options.age)`. `BodyShape.age` is in years (HumanCore/Body/BodyShape.swift:9,
"Years, 1 ... 90"; `ageValue(years:)` returns the 0..1 MakeHuman slider value, 0.58 for 35). The body is built at 0.58 years:
a baby (head center y 0.50 m, chest 0.12 m under the chin). First render of `woman` confirmed it.
Proposed change:
```swift
spec.shape.age = options.age
```
The lab uses a local copy tools/face3dlab/Sources/face3dlab/HumanFaceStage.swift with that single line changed (marked LAB PATCH).
The other three Face3D files are symlinks. Delete the local copy and restore the symlink once App/Face3D is fixed.

## 2. Visible seam at the shell boundary (check d)
Cause: the matte feather (FacePhotoImport.matte, 0.06 of hull) is computed in crop space, but the shell mesh boundary comes from
the face-atlas weight and the z cut (FaceTransfer.shell), not from the matte. Where the mesh ends before the matte reaches 0
(cheek and jaw in 3/4 view, forehead band), opacity is still 1 and the edge is a hard step between photo skin and body skin.
Measured step (ring color difference, shell minus no-shell baseline, 0..255): gambian 10.6, grayman -2.9, man 14.5, oldman 10.1,
venezuelan 3.7, woman 2.7. `man` fails at 12.
Proposed change in FaceTransfer.shell: emit a per-vertex edge weight (0 on vertices whose triangle neighbor was dropped, 1 inside)
and feed it as vertex alpha into HumanFaceStage.material (`m.blending = .transparent(opacity:)` multiplied by vertex color alpha),
or compute UVs so the matte reaches 0 at the mesh boundary (scale uv about the mesh centroid so the matte hull sits inside the mesh cut).
Second cause: body skin tone comes from luminance only (`FacePhotoImport.tone`), so hue differs (photo skin is yellower/greyer than
HumanHD skin). Proposed: after `tone`, multiply the shell texture toward the body albedo near the matte edge, or tint the body skin
base color to cheekColor.

## 3. Photo crop pads with black (FacePhotoImport.crop)
When the padded square leaves the source image (woman.jpg right and bottom), the crop is filled with black. The matte hides it for
`woman`, but week frames (FaceCore) process the black region too. Proposed: fill the padding by edge clamp, or shrink pad.

## 4. Hair renders as broken slabs (HumanHD, not Face3D)
`spec.hair = .short` with `animate: false` produces stretched hair cards in the offscreen render (see *_3d_front.png). Hair is not
part of any check. Candidate causes: hair chains not stepped (no `HumanSkinning.run` after `ch.animate`), or hair needs `animate: true`.
Left alone (HumanHD is read-only here).

## Not failures
- UV orientation correct: detected eyes above mouth and image-left eye is character eye.R on all 6 subjects.
- Landmark error 0.3 to 1.3 % of image width (limit 4 %). anchorError 0.0001 to 0.0005 px.
- 3/4 view (30 deg yaw) shows the shell wrapping correctly; the right cheek cut is the seam in item 2.
- Monotone check uses a 2 % relative tolerance: argireline saturates by week 13 (tau 2), oldman w26 is 0.3 % below w13 from render noise.
- Seam threshold calibration: excess 2.7 to 14.5 on 6 subjects, threshold 12 chosen so the visibly worst seam (man) fails.
  Mask is the pixel difference of the shell render vs a shell-disabled render; ring width 6 px.
