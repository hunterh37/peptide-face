"""Critic: scores rendered timelines on measured image metrics. usage: critic.py <indir> <outdir> <peptide> [subjects...]
Baseline = zero-dose render (bpc-157 w13) through the same pipeline. Scores 0-10 per metric; pass >= 9.
  wrinkle   visible crease energy (dark mid+deep bands > 1.5 L* in wrinkle zones), 6 mo reduction; 10 at displayed claim (trial x progress x gain, cap 45%)
            Round 3 change: hair texture (stubble, brows, hairline strands) is excluded from the crease mask. Pixels whose local
            fine-band rms exceeds 2x the skin median are hair, not creases; a peptide cannot and should not remove them, so they
            are no longer counted in the denominator. Low-crease stubbled faces (man) were scored against hair energy before.
  firmness  vertical lift of jowl patches by phase correlation, % of face width; 10 at >= 1.2% (only if elasticity > 0)
  texture   roughness (band 1.5-8 per mille of face width) rms reduction on skin; 10 inside 12-55%, falls off below, plastic penalty above 65%
  texture   Round 4 change: roughness skips the hair mask (stubble, brows), same as the wrinkle crease mask.
  evenness  Round 3 change: dark-spot term uses the mid band only. The deep band (W*.016-.045) on dark, strongly lit faces
            is eye-socket, nostril and fold shading; realism requires it kept (shade >= 0.9), so it cannot count as blotch.
  evenness  blotch energy (mid+deep chroma + dark spot luminance) reduction; 10 at displayed claim (15-35%)
  realism   grain kept (fine rms / control) >= 0.80 and low-freq SSIM in face >= 0.97, background unchanged
  realism   Round 4 change: hair kept. In the hair mask (1 - hairmask, inside the face mask) the fine-band L* of the render must
            correlate with the control (weighted Pearson) >= 0.9; realism is scaled by min(1, corr / 0.9). Real stubble, brow and
            hairline texture kept scores ~1.0; smoothed hair or synthetic grain laid over it is uncorrelated with the control and
            lowers the score, so synthetic grain no longer counts as kept texture there (the grain ratio alone could not see it).
            Discs of radius 0.25 W around the jowl lift points are left out: the firmness warp moves hair there by design.
  severity  Round 6 change: replaces mean crease energy (man 3.88 vs venezuelan 3.89 could not separate faces). On the control,
            the area fraction of wrinkle-zone pixels (hair excluded) whose crease depth -(mid + 0.7 deep), bands in face-width
            units (W*.0035/.016/.045), exceeds 4 OpenCV L levels (~1.6 L*). sevN = clip((frac / 0.24)^1.5, 0.35, 1); 0.24 is the
            venezuelan reference (0.25). Threshold 4 separates best (man 0.15, venezuelan 0.25, woman 0.03). Wrinkle and evenness targets are multiplied by sevN: full target on venezuelan-level faces,
            proportionally less on low-crease faces (man, woman), floor 0.35. FaceCore.severity mirrors it.
            Round 7 change: contrast-normalized depth. Threshold 4 x max(1, c / 0.13), c = local L spread (rms of L - base,
            W*.045) / base L. Dark, strongly lit skin (gambian c 0.31) no longer reads as maximum severity (sevN 1.0 -> 0.76);
            venezuelan (c 0.13), man, woman, grayman unchanged within 0.03.
  realism   Round 6 change: pore loss. Fine band (img - blur W*.0035, pore scale) rms on skin outside creases and hair
            (control crease depth < 8, dilated) vs control must be >= 0.85; realism is scaled by min(1, pore / 0.85).
            Whole-skin grain hid flattened cheek and forehead pores on man.
  timeline  wrinkle rises 2w < 1m < 3m <= 6m and 2w stays within 15 points of the response curve share
"""
import cv2, numpy as np, json, sys, math
IN, OUT, PEP = sys.argv[1], sys.argv[2], sys.argv[3]
SUBJ = sys.argv[4:] or ["venezuelan", "gambian", "oldman", "grayman", "woman", "man"]
PROF = {p["id"]: p["profile"] for p in json.load(open(__import__("os").environ.get("PEPTIDES", "App/Resources/peptides.json")))}
P = PROF[PEP]
TAGS = ["w2", "w4", "w13", "w26"]

def lab(p): return cv2.cvtColor(cv2.imread(p), cv2.COLOR_BGR2LAB).astype(np.float32)
def band(x, W):
    b1, b2, b3 = (cv2.GaussianBlur(x, (0, 0), W * s) for s in (.0035, .016, .045))
    return x - b1, b1 - b2, b2 - b3, b3
def wmean(a, m): return float((a * m).sum() / (m.sum() + 1e-6))
def measures(img, z, W, g=None):
    zr, sk = z[..., 2], z[..., 1]
    f, m, d, b = band(img[..., 0], W)
    hm = HAIR if HAIR is not None else 1.0
    crease = wmean(np.clip(-m - 1.5, 0, None) + 0.7 * np.clip(-d - 1.5, 0, None), zr * hm)   # visible creases: > 1.5 L* below local mean
    tex = math.sqrt(wmean(f ** 2, sk))                                         # raw grain (incl. synthetic pores)
    fl = cv2.GaussianBlur(img[..., 0], (0, 0), max(1.0, W * .0015)) - cv2.GaussianBlur(img[..., 0], (0, 0), W * .008)
    rough = math.sqrt(wmean(fl ** 2, sk * hm))                                    # roughness: fine lines and bumps, above pore scale
    skh = sk
    chroma = sum(wmean(band(img[..., c], W)[1] ** 2 + band(img[..., c], W)[2] ** 2, skh) for c in (1, 2))
    spots = wmean(np.clip(-m - 3, 0, None), skh)                              # pigment spots: mid band only (deep = 3D shading)
    shade = math.sqrt(wmean(d ** 2, sk * (1 - np.clip(zr / 0.5 - 1, 0, 1))))   # 3D shading outside wrinkle zones
    out_ring = ((sk > 0.01) & (sk < 0.3)).astype(np.float32)                   # just outside skin: bleed shows here
    if g is not None:                                                          # skip the lift region below the jowls
        out_ring[int(g["h"] - max(g["j1y"], g["j2y"]) - g["W"] * 0.15):, :] = 0
    return dict(crease=crease, tex=tex, rough=rough, blotch=math.sqrt(chroma) + spots, low=b, L=wmean(img[..., 0], sk),
                shade=shade, ring=[wmean(img[..., i], out_ring) for i in range(3)])
def lift(a, b, g):
    W = g["W"]; r = int(W * 0.12); out = []
    for k in ("1", "2"):
        x, y = int(g[f"j{k}x"]), int(g["h"] - g[f"j{k}y"] - W * 0.05)
        pa, pb = a[y - r:y + r, x - r:x + r, 0], b[y - r:y + r, x - r:x + r, 0]
        if pa.shape != (2 * r, 2 * r) or pb.shape != pa.shape: continue
        win = cv2.createHanningWindow(pa.shape[::-1], cv2.CV_32F)
        (dx, dy), _ = cv2.phaseCorrelate(pa, pb, win)
        out.append(-dy / W * 100)
    return float(np.mean(out)) if out else 0.0
def ssim(a, b, m):
    C1, C2 = 6.5, 58.5
    mu_a, mu_b = cv2.GaussianBlur(a, (0, 0), 3), cv2.GaussianBlur(b, (0, 0), 3)
    va = cv2.GaussianBlur(a * a, (0, 0), 3) - mu_a ** 2; vb = cv2.GaussianBlur(b * b, (0, 0), 3) - mu_b ** 2
    cov = cv2.GaussianBlur(a * b, (0, 0), 3) - mu_a * mu_b
    s = ((2 * mu_a * mu_b + C1) * (2 * cov + C2)) / ((mu_a ** 2 + mu_b ** 2 + C1) * (va + vb + C2))
    return wmean(s, m)
def clip10(x): return max(0.0, min(10.0, x))

HAIR = None
def hairmask(img, z, W):
    f = band(img[..., 0], W)[0]
    rms = np.sqrt(cv2.GaussianBlur(f * f, (0, 0), W * 0.01))
    med = np.median(rms[z[..., 1] > 0.5]) if (z[..., 1] > 0.5).any() else rms.mean()
    return 1.0 - np.clip((rms / (med + 1e-6) - 2.0) / 0.5, 0, 1)

def depth(img, W):
    f, m, d, b = band(img[..., 0], W); return -m - 0.7 * d
def severity(img, z, W):
    zr = z[..., 2] * HAIR
    b3 = band(img[..., 0], W)[3]; hp = img[..., 0] - b3
    c = np.sqrt(cv2.GaussianBlur(hp * hp, (0, 0), W * .045)) / np.maximum(b3, 20)   # round 7: local contrast (spread / L)
    frac = float((zr * (depth(img, W) > 4 * np.maximum(1, c / 0.13))).sum() / (zr.sum() + 1e-6))
    return frac, min(1.0, max(0.35, (frac / 0.24) ** 1.5))
def poremask(img, z, W):
    cr = cv2.dilate((depth(img, W) > 8).astype(np.uint8), np.ones((5, 5), np.uint8)).astype(np.float32)
    return (z[..., 1] > 0.5) * HAIR * (1 - cr)
def pore(img, PM, W):
    return math.sqrt(wmean(band(img[..., 0], W)[0] ** 2, PM))

def hcorr(a, b, z, W, g):
    w = (1 - HAIR) * (z[..., 1] > 0.01)
    yy, xx = np.mgrid[:w.shape[0], :w.shape[1]]
    for k in "12":
        w = w * (((xx - g[f"j{k}x"]) ** 2 + (yy - (g["h"] - g[f"j{k}y"] - W * 0.05)) ** 2) >= (W * 0.25) ** 2)
    fa, fb = band(a[..., 0], W)[0], band(b[..., 0], W)[0]
    return float((w * fa * fb).sum() / math.sqrt((w * fa * fa).sum() * (w * fb * fb).sum() + 1e-9))

report = {}
for n in SUBJ:
    g = json.load(open(f"{OUT}/{n}_geo.json")); W = g["W"]
    z = cv2.imread(f"{OUT}/{n}_zones.png").astype(np.float32) / 255
    ctrl = lab(f"{OUT}/{n}_bpc-157_w13.jpg"); HAIR = None; HAIR = hairmask(ctrl, z, W); c = measures(ctrl, z, W, g)
    series = {}
    frac, sevN = severity(ctrl, z, W); PM = poremask(ctrl, z, W); pc = pore(ctrl, PM, W)
    for t in TAGS:
        im = lab(f"{OUT}/{n}_{PEP}_{t}.jpg"); m = measures(im, z, W, g)
        series[t] = dict(wrinkle=100 * (1 - m["crease"] / c["crease"]), texture=100 * (1 - m["rough"] / c["rough"]),
                         evenness=100 * (1 - m["blotch"] / c["blotch"]), lift=lift(ctrl, im, g),
                         grain=m["tex"] / c["tex"], ssim=ssim(c["low"], m["low"], z[..., 1]),
                         bg=float(np.abs(im - ctrl)[z[..., 1] < 0.02].mean()),
                         hair=hcorr(ctrl, im, z, W, g), tone=m["L"] - c["L"], pore=pore(im, PM, W) / pc, shade=m["shade"] / c["shade"], halo=sum(abs(m["ring"][i] - c["ring"][i]) for i in range(3)))
    s6 = series["w26"]
    prog6 = (1 - math.exp(-26 / P["tauWeeks"])) / (1 - math.exp(-P["refWeeks"] / P["tauWeeks"]))
    tw = min(45, P["wrinkle"] * prog6 * P["gain"]) * sevN; te = min(35, max(15, P["evenness"] * prog6 * P["gain"])) * sevN
    sc = dict(wrinkle=clip10(s6["wrinkle"] / tw * 10) if P["wrinkle"] > 0 else 10,
              evenness=clip10(s6["evenness"] / te * 10) if P["evenness"] > 0 else 10,
              firmness=clip10(s6["lift"] / 1.2 * 10) if P["elasticity"] > 0 else 10)
    t6 = s6["texture"]
    sc["texture"] = (10 if 12 <= t6 <= 55 else clip10(t6 / 1.2) if t6 < 12 else clip10(10 - (t6 - 55) / 2)) if P["texture"] > 0 else 10
    # realism: grain kept, structure kept, no tone wash (L* shift <= 2.5), 3D shading kept >= 0.9, no bleed outside skin (sum |dLab| <= 2.5)
    sc["realism"] = clip10(10 * min(1, s6["grain"] / 0.80) * min(1, (s6["ssim"] - 0.90) / 0.07) * min(1, s6["shade"] / 0.9) * min(1, s6["hair"] / 0.9) * min(1, s6["pore"] / 0.85)
                           - max(0, s6["bg"] - 1.5) - max(0, abs(s6["tone"]) - 2.5) - max(0, s6["halo"] - 2.5))
    mono = all(series[a]["wrinkle"] < series[b]["wrinkle"] + 0.5 for a, b in zip(TAGS, TAGS[1:]))
    p2 = (1 - math.exp(-2 / P["tauWeeks"])) / (1 - math.exp(-26 / P["tauWeeks"]))   # model share of 6 mo reached at 2 wk
    early = series["w2"]["wrinkle"] < min(0.95, p2 + 0.15) * s6["wrinkle"] + 1
    sc["timeline"] = 10 if mono and early else 6 if mono else 2
    sc["score"] = round(sum(sc.values()) / len(sc), 2)
    report[n] = dict(severity=round(frac, 3), sevN=round(sevN, 2), targets=dict(wrinkle=round(tw, 1), evenness=round(te, 1)), scores={k: round(v, 1) for k, v in sc.items()},
                     series={t: {k: round(v, 2) for k, v in d.items()} for t, d in series.items()})
mean = round(sum(r["scores"]["score"] for r in report.values()) / len(report), 2)
report["_mean"] = mean
json.dump(report, open(f"{OUT}/critic_{PEP}.json", "w"), indent=1)
for n in SUBJ:
    r = report[n]; s6 = r["series"]["w26"]
    print(f"{n:11s} {r['scores']}  6mo: wr {s6['wrinkle']:.0f}% tx {s6['texture']:.0f}% ev {s6['evenness']:.0f}% lift {s6['lift']:.2f}% grain {s6['grain']:.2f} ssim {s6['ssim']:.3f} tone {s6['tone']:.1f} shade {s6['shade']:.2f} halo {s6['halo']:.1f} hair {s6['hair']:.2f} pore {s6['pore']:.2f} sev {r['sevN']}")
print(PEP, "MEAN", mean)
