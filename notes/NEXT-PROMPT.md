Repo ~/Dev/PeptideFace. Read notes/HANDOFF.md, notes/CONTEXT.md, docs/validation3d/FINDINGS.md first.
3D face system: App/Face3D (shared iOS + visionOS), HumanHD at ~/Dev/HumanHD (read-only).
Headless critic: tools/face3dlab (macOS CLI) + docs/validation3d/critic3d.py; last run 20/24 pass.

Goal: every critic check passes on all 6 photos for ghk-cu, matrixyl, argireline + bpc-157 control,
and the 3D head looks like the person in front and 3/4 views.

Do, in order, one fix per iteration, re-run face3dlab + critic3d.py after each:
1. Age fix landed in App/Face3D/HumanFaceStage.swift:34 (spec.shape.age = options.age). Delete the
   LAB PATCH copy in tools/face3dlab, symlink the real file, rebuild, confirm adult body renders.
2. Seam (fails on `man`, excess 14.5 vs 12): fade the shell alpha by per-vertex distance to the shell
   boundary (FaceTransfer.swift) and line the matte feather up with it; match body tone by hue as
   well as luminance (FacePhotoImport.tone/cheekColor -> SkinTone tone + undertone).
3. Black crop padding (FacePhotoImport.crop): fill out-of-image margin with edge-clamped pixels.
4. Monotone check: replace the 2 % tolerance with a check that w26 >= w13 - noise floor measured on
   the bpc-157 control.
5. Add a likeness check: Vision face-print distance between crop and 3D front render, report it.
6. Regenerate docs/validation3d/index.html and the PDF at a size under 20 MB (JPEG renders).
Leave the HumanHD hair-card bug noted in FINDINGS.md, do not edit HumanHD.

Rules: builds only via ~/.claude/scripts/buildq; face3dlab incremental builds only; one iOS and one
visionOS xcodebuild at the end (schemes PeptideFace, PeptideFaceVision, generic simulator
destinations, private -derivedDataPath). No simulators, no screenshots. No git stash/worktree.
Commit when all checks pass. Report the per-peptide pass table and the PDF path.
