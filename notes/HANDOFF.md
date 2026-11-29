# Handoff: 3D face system (Nov 29)
Shared code App/Face3D (iOS + visionOS):
- FacePhotoImport.swift: Vision crop 512px square, eyes/mouth/nose, outline, matte(), cheekColor(), tone().
- FaceTransfer.swift: Affine2D (3-point exact), FaceTransfer.anchors(skeleton) (eye.L/eye.R/oris01+oris05),
  shell(mesh:...) cuts front skin triangles (aux.x>0.02, z>eyes-0.075), uv = crop px/size, v up.
- HumanFaceStage.swift: Human.make(spec, animate:false, lods:false) + ModelEntity "faceShell" child, PBR, matte opacity.
- Face3DModel.swift / Face3DView.swift: import -> crop -> build -> FaceCore.render week frames -> texture swap.
HumanHD: ~/Dev/HumanHD (local SPM, iOS/visionOS/macOS 26). Offscreen render example: Sources/humanhd/Render.swift.

## Face engine round 5 (Nov 29)
Cap sweep (man, gambian, woman; matrixyl-3000/collagen/ghk-cu/collagen-cream), critic min of the 3:
- A PF_W 1.2 H 0.6 T 0.45 E 0.35 (foreign defaults): man wr 10%, min 7.1.
- B W 2.6 H 2.0 T 0.8 E 0.7: man wr 12%, min 7.5.
- C W 4 H 2 T 0.95 E 4: man wr 15%, min 8.5. Env caps were not the limiter: wCap = min(maxWrinkle, max(0.6, (c0-1)*0.3)) held man near 15%.
Changes, App/Sources/FaceCore.swift (other session's code kept): :351-355 defaults maxWrinkle 4.0, maxTexture 0.95, maxEvenness 4.0, maxSheen 2.0 (pre-cap values); :646 wCap factor 0.3 -> 0.9 (pre-cap was max(2.0,(c0-1)*0.9) capped 4).

Critic per subject ($LAB/r5full, docs/validation/critic_<id>.json, renders in docs/validation/img2/):
| peptide | venezuelan | gambian | oldman | grayman | woman | man | min |
|---|---|---|---|---|---|---|---|
| collagen | 9.6 | 9.3 | 9.9 | 9.4 | 9.1 | 9.2 | 9.1 |
| collagen-lmw | 10.0 | 9.6 | 10.0 | 9.8 | 9.5 | 9.4 | 9.4 |
| ghk-cu | 9.9 | 9.4 | 10.0 | 9.6 | 9.3 | 9.2 | 9.2 |
| matrixyl | 9.7 | 9.4 | 10.0 | 9.5 | 9.6 | 9.2 | 9.2 |
| matrixyl-3000 | 9.7 | 9.3 | 9.9 | 9.5 | 9.5 | 9.2 | 9.2 |
| argireline | 10.0 | 9.4 | 9.9 | 9.5 | 9.2 | 9.1 | 9.1 |
| collagen-cream | 9.9 | 10.0 | 9.8 | 9.8 | 8.5 | 10.0 | 8.5 |
collagen-cream woman 8.5: evenness 7% of target 15 and wrinkle 2w too early (timeline 6). Man wrinkle 21-24% of 45% target, still 9.1-9.4.

Viewed vision at 6 mo (before|6m grids, man/gambian/venezuelan/woman), visible/realism/identity/progression:
- 6 actives: man 9/7/9/9, gambian 8/8/9/8, venezuelan 9/9/9/9, woman 6/9/10/6.
- collagen-cream: man 8/7/9/8, gambian 7/8/10/7, venezuelan 7/9/10/7, woman 6/9/10/6.
- Man 6 mo reads airbrushed: forehead and cheek pores flattened, nose shine. Critic realism 10 misses it (grain 0.90, ssim 1.000). Gambian forehead/cheek creases flattened, slightly plastic.
Open: man realism (pore band lost at wCap ~2.6+), woman visible 6 (young face, little to change), cream woman evenness. Visual gate >= 9 not met.

## Face engine round 6 (Nov 29)
critic.py: severity = area fraction of wrinkle-zone pixels (hair excluded) with crease depth -(mid+0.7 deep) > 4 OpenCV L;
sevN = clip((frac/0.24)^1.5, 0.35, 1) (venezuelan 1.0, gambian 1.0, grayman ~1.0, man 0.52, woman 0.35). Wrinkle and evenness targets x sevN.
Realism adds pore term: fine band (W*.0035) rms on skin outside creases/hair vs control >= 0.85.
FaceCore.swift: severity() + pfCreaseA mirror the critic; creaseEnergy excludes hair; wrinkle target x sev x1.1 (ceiling 0.95 rmax);
roughness target x max(0.5, sev), floor 14%; wCap max(.., 3.2*sev); pore restore sigma W*.0035, poreKeep 1.0; sheen x (0.3+0.7 sev);
evenness aim 1.4x; solver reopens a bracket closed on a noisy probe.
peptides.json collagen-cream: evenness 0 (moisturizer, evidence 1/5), tau 2 wk, ref 4 wk (same ~12% wrinkle claim, plateau by 3 mo).
Critic min per peptide ($LAB/r6): collagen 9.3, collagen-lmw 9.7, ghk-cu 9.4, matrixyl 9.4, matrixyl-3000 9.3, argireline 9.5, cream 9.8.
Sub-9 axes: gambian wrinkle 6.5-8.6 (29% of 45, rmax-limited), grayman wrinkle 7.8-8.8. Man 9.8-10, woman 9.9-10 (timeline fixed).
Viewed 6 mo (vis/real/id/prog): man 9/8/9/9 (cheeks still smooth), woman 7/9/10/8, gambian 9/7/9/8 (plastic),
venezuelan 10/8/9/9 (spots wiped); cream: venezuelan 7/9/10/8, others 7/9/10/8. Gate >= 9 not met.
Open: gambian crease removal reads plastic yet critic wants more; consider lowering gambian sev via contrast-normalized depth.

## Face engine round 7 (Nov 29)
critic.py + FaceCore pfCreaseA: severity threshold 4 x max(1, c/0.13), c = local L spread (rms L-base, W*.045) / base L.
sevN: gambian 1.0 -> 0.76, venezuelan 1.0, man 0.49, woman 0.35, grayman ~1.0 (unchanged within 0.03).
FaceCore: glow chroma pull 1.0 -> 0.6, spot lift 1.0 -> 0.4; pore restore sigma W*(.0035 + .0008(1-sev)); sheen factor max(1, 0.3+0.7 sev).
Critic min per peptide ($LAB/r7): collagen 9.5 (gambian wrinkle 7.7), collagen-lmw 9.6 (woman evenness 7.8), ghk-cu 9.7,
matrixyl 9.2 (woman texture 5.5, solver noise), matrixyl-3000 9.3 (woman texture 5.6), argireline 9.7, cream 9.8.
Viewed (vision.json "peptides"): min 7 on every peptide. collagen: venezuelan realism 7 (spots still wiped; removal comes from
the wrinkle mid-band pass, not evenness). Others: woman visible 7 (sheen/lift not perceptible), man realism 8 (cheeks smooth at 100%),
cream visible 7. Gate >= 9 not met.
Open: exclude pigment spots (chroma-dark, round blobs) from the wrinkle mid-band pass; woman needs under-eye smoothing pass; man cheek detail.

## 3D face round 2 (Nov 29)
All critic3d checks a-h pass on 6 photos x ghk-cu, matrixyl, argireline, bpc-157 (24/24). See docs/validation3d/FINDINGS.md "Round 2".
PDF docs/validation3d/PeptideFace-Validation3D.pdf. Lab: docs/validation3d/run_all.sh (subjects' sex/age inside).
Open: HumanHD hair cards (buzz used); turned-head photos stretch on far cheek; iris preset heuristic.

## Effect art (Nov 29)
App/Sources/EffectArt.swift: Canvas vector art, no UIKit. SkinArt (wrinkle, elasticity, hydration, texture, evenness; before/after panels,
4.6 s loop, reduce-motion static), PeptideGlyph (9 ids, real residue letters), EffectArtView, PeptideGlyphView, PeptideEffectBoard.
Amount per row = trial % / SkinParameter.fullScale. Used in PeptidesView (measure strip, row glyph, detail "Skin effect"), LibraryView tile.
Harness: buildq -- swiftc -O App/Sources/EffectArt.swift tools/artlab/main.swift -o <bin>; <bin> App/Resources/peptides.json <outdir>.
Sheets in docs/art/ (params, glyphs, boards). Viewed 2 passes: pass 1 layer fills broken (Path.addLines subpaths), lattice heavy, helix
clumped; pass 2 clean. iOS target not built after wiring.

## Round 8 (realism)
FaceCore.render: post-solve blend toward source, realism PF_R=0.45 (collagen on man read airbrushed: spots, pores, stubble wiped). midKeep pass PF_M default 0. Critic scores not rerun.
