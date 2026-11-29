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
