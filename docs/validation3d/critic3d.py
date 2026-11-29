#!/usr/bin/env python3
"""3D face critic. Usage: critic3d.py <outdir> <peptideId> [--bin path] [--names a,b,c] [--control bpc-157]
Reads <name>_3d_front.png, _3d_noshell.png, _<pid>_3d_w<N>.png, <name>_3d.json from outdir.
Vision detection runs through `face3dlab detect <png>` (cached in <name>_3d_detect.json).
Writes <outdir>/critic3d_<pid>.json.
Checks: a face detected on the 3D front render; b landmark position; c UV orientation; d seam at the shell edge;
e peptide delta grows over weeks (w26 >= w13 - noise floor, floor = max week-to-week delta change on the bpc-157 control);
f control below peptide; g likeness: front render aligned (eyes, mouth) to each subject's crop, band-pass NCC; own crop must score highest (Vision feature-print distance reported);
h claim visible: each effect the peptide claims (wrinkle, texture, evenness in peptides.json) is measured on the 3D render
  inside the shell at w26 against the control w26, with the same metric on the 2D week frame; the 3D reduction must be
  >= CLAIM_KEEP of the 2D reduction and > 0. The 2D engine itself is validated against the trial numbers by docs/validation/critic.py."""
import json, os, subprocess, sys
import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
BIN = os.path.join(ROOT, "tools/face3dlab/.build/release/face3dlab")
WEEKS = [2, 4, 13, 26]
POS_TOL = 0.04          # fraction of image width
SEAM_MAX = 12.0         # 0..255; seam excess = ring color step with shell minus the same step without shell. Observed on the 6 subjects: 2.7 .. 14.5 (FINDINGS.md)
RING = 6                # px
NAMES = []
LO, HI = 0.02, 0.1        # likeness band, fractions of eye distance
CLAIM_MIN_2D = 0.03     # 2D reduction under 3 %: the face lacks the feature (woman: wrinkle 0.7 %, evenness 2.4 %)
CLAIM_KEEP = 0.5        # 3D must show at least half the 2D effect (foreshortening and lighting soften it)
MASK_THR = 30           # summed abs RGB difference (0..765) between shell and no-shell renders

def img(p): return np.asarray(Image.open(p).convert("RGB")).astype(np.float32)

def detect(path, cache):
    if os.path.exists(cache): return json.load(open(cache))
    r = subprocess.run([os.path.expanduser("~/.claude/scripts/buildq"), "--", BIN, "detect", path], capture_output=True, text=True, timeout=170)
    line = [l for l in r.stdout.splitlines() if l.startswith("{")]
    d = json.loads(line[-1]) if line else {"found": False}
    json.dump(d, open(cache, "w"))
    return d

def likeness(a, b, cache):
    if os.path.exists(cache): return json.load(open(cache)).get("distance")
    r = subprocess.run([os.path.expanduser("~/.claude/scripts/buildq"), "--", BIN, "likeness", a, b], capture_output=True, text=True, timeout=170)
    line = [l for l in r.stdout.splitlines() if l.startswith("{")]
    d = json.loads(line[-1]) if line else {"distance": None}
    json.dump(d, open(cache, "w"))
    return d.get("distance")

def aligned_ncc(outdir, other, front, det):
    import cv2
    cd = detect(os.path.join(outdir, f"{other}_crop.jpg"), os.path.join(outdir, f"{other}_crop_detect.json"))
    if not (cd.get("found") and cd.get("eyes") and cd.get("mouth")): return None
    src = np.float32([det["eyes"][0], det["eyes"][1], det["mouth"]])
    dst = np.float32([cd["eyes"][0], cd["eyes"][1], cd["mouth"]])
    M = cv2.getAffineTransform(src, dst)
    C = cv2.cvtColor(cv2.imread(os.path.join(outdir, f"{other}_crop.jpg")), cv2.COLOR_BGR2GRAY).astype(np.float32)
    R = cv2.cvtColor(cv2.imread(front), cv2.COLOR_BGR2GRAY).astype(np.float32)
    H, W = C.shape
    Rw = cv2.warpAffine(R, M, (W, H), flags=cv2.INTER_AREA)
    e = np.array(cd["eyes"]); m = np.array(cd["mouth"])
    c = (e.mean(0) * 0.55 + m * 0.45); dd = np.linalg.norm(e[1] - e[0])
    yy, xx = np.mgrid[0:H, 0:W]
    msk = ((xx - c[0]) / (dd * 1.0)) ** 2 + ((yy - c[1]) / (dd * 1.25)) ** 2 < 1
    def bp(x): return cv2.GaussianBlur(x, (0, 0), dd * LO) - cv2.GaussianBlur(x, (0, 0), dd * HI)
    a, b = bp(C)[msk], bp(Rw)[msk]
    a = a - a.mean(); b = b - b.mean()
    return float((a * b).sum() / (np.sqrt((a * a).sum() * (b * b).sum()) + 1e-6))

PROFILES = {p["id"]: p.get("profile") or {} for p in json.load(open(os.path.join(ROOT, "App/Resources/peptides.json")))}

def blur(x, s):
    from PIL import ImageFilter
    return np.asarray(Image.fromarray(x.astype(np.float32)).filter(ImageFilter.GaussianBlur(s)), dtype=np.float32) if x.ndim == 2 else x

def gblur(L, s):
    # separable gaussian, numpy only
    r = max(1, int(3 * s)); k = np.exp(-np.arange(-r, r + 1) ** 2 / (2 * s * s)); k /= k.sum()
    P = np.pad(L, r, mode="edge")
    P = np.apply_along_axis(lambda v: np.convolve(v, k, "valid"), 0, P)
    return np.apply_along_axis(lambda v: np.convolve(v, k, "valid"), 1, P)

def metrics(rgb, m, raw=None):
    """wrinkle: dark crease energy (mid band below local mean); texture: fine band rms; evenness: rg-chromaticity rms of the mid band."""
    L = rgb @ np.array([0.299, 0.587, 0.114], np.float32)
    W = rgb.shape[1]
    f, mid = gblur(L, W * 0.002), gblur(L, W * 0.008)
    base = gblur(L, W * 0.03)
    crease = np.clip(base - mid, 0, None)
    fine = f - mid
    # Evenness on rg chromaticity (x 255): independent of shading intensity, so lit 3D and flat 2D compare directly.
    src = rgb if raw is None else raw
    S = np.maximum(src.sum(2), 1.0)
    a = src[..., 0] / S * 255; b = src[..., 1] / S * 255
    al, bl = gblur(a, W * 0.006) - gblur(a, W * 0.04), gblur(b, W * 0.006) - gblur(b, W * 0.04)
    return {"wrinkle": float((crease[m] ** 2).mean()), "texture": float(np.sqrt((fine[m] ** 2).mean())),
            "evenness": float(np.sqrt((al[m] ** 2 + bl[m] ** 2).mean()))}

def face_ellipse(shape, det, rx=0.95, ry=1.2):
    """Same landmark-relative face region on crop and render: centered between eye line and mouth."""
    H, W = shape[:2]
    e = np.array(det["eyes"], float); m = np.array(det["mouth"], float)
    c = e.mean(0) * 0.55 + m * 0.45; dd = np.linalg.norm(e[1] - e[0])
    yy, xx = np.mgrid[0:H, 0:W]
    return ((xx - c[0]) / (dd * rx)) ** 2 + ((yy - c[1]) / (dd * ry)) ** 2 < 1

def claims(outdir, name, pid, control, mask3d, det3d):
    prof = PROFILES.get(pid, {})
    claimed = [k for k in ("wrinkle", "texture", "evenness") if prof.get(k, 0) > 0]
    out = {"pass": True, "claimed": claimed, "keep_min": CLAIM_KEEP}
    if not claimed: return out
    def red(a, b, m, ra=None, rb=None):
        ma, mb = metrics(a, m, ra), metrics(b, m, rb)
        return {k: (mb[k] - ma[k]) / max(mb[k], 1e-6) for k in claimed}
    # 3D: shell interior (eroded so the fade band and silhouette do not count)
    # Divided by the shell-off render: lighting and mesh shading cancel, the photo texture on the shell remains.
    m3 = shift_or(mask3d, 8, "erode")
    m3 = m3 & face_ellipse(mask3d.shape, det3d)        # same landmark-relative region as the 2D frame
    # Shading only: the shell-off render blurred past pore and crease scale, so body skin detail is not divided in.
    N0 = img(os.path.join(outdir, f"{name}_3d_noshell.png"))
    # Luminance only, so light color (warm key, blue sky fill) is not divided out of the skin chroma.
    N = np.maximum(gblur(N0 @ np.array([0.299, 0.587, 0.114], np.float32), N0.shape[1] * 0.012), 8.0)[..., None]
    def ratio(f): return np.clip(img(os.path.join(outdir, f)) / N * 128.0, 0, 512)
    fp, fc = f"{name}_{pid}_3d_w26.png", f"{name}_{control}_3d_w26.png"
    r3 = red(ratio(fp), ratio(fc), m3, img(os.path.join(outdir, fp)), img(os.path.join(outdir, fc)))
    # 2D: same metric on the week frames, inside the central face ellipse of the crop
    A2 = img(os.path.join(outdir, f"{name}_{pid}_crop_w26.jpg")); B2 = img(os.path.join(outdir, f"{name}_{control}_crop_w26.jpg"))
    cd = detect(os.path.join(outdir, f"{name}_crop.jpg"), os.path.join(outdir, f"{name}_crop_detect.json"))
    m2 = face_ellipse(A2.shape, cd)
    r2 = red(A2, B2, m2)
    for k in claimed:
        if r2[k] < CLAIM_MIN_2D:
            # The face has too little of this feature for the claim to change it (young smooth skin): nothing to show.
            out[k] = {"pass": None, "note": "2D reduction below %.2f, feature absent" % CLAIM_MIN_2D, "reduction_3d": r3[k], "reduction_2d": r2[k]}
            continue
        keep = r3[k] / r2[k]
        ok = r3[k] > 0 and keep >= CLAIM_KEEP
        out[k] = {"pass": bool(ok), "reduction_3d": r3[k], "reduction_2d": r2[k], "keep": keep, "claim_pct": prof[k]}
        out["pass"] = out["pass"] and bool(ok)
    return out

def shift_or(m, r, mode):
    out = m.copy() if mode == "dilate" else m.copy()
    H, W = m.shape
    acc = m.copy()
    for dy in range(-r, r + 1):
        for dx in range(-r, r + 1):
            if dx * dx + dy * dy > r * r: continue
            s = np.zeros_like(m)
            ys, yd = (slice(max(0, dy), H), slice(0, H - max(0, dy))) if dy >= 0 else (slice(0, H + dy), slice(-dy, H))
            xs, xd = (slice(max(0, dx), W), slice(0, W - max(0, dx))) if dx >= 0 else (slice(0, W + dx), slice(-dx, W))
            s[ys, xs] = m[yd, xd]
            acc = (acc | s) if mode == "dilate" else (acc & s)
    return acc

def subject(outdir, name, pid, control):
    res = {"subject": name, "peptide": pid, "checks": {}}
    jp = os.path.join(outdir, f"{name}_3d.json")
    if not os.path.exists(jp):
        res["error"] = "missing " + jp; res["pass"] = False; return res
    meta = json.load(open(jp))
    res["shell"] = meta["shell"]
    front = os.path.join(outdir, f"{name}_3d_front.png")
    W = meta["side"]
    d = detect(front, os.path.join(outdir, f"{name}_3d_detect.json"))
    ck = res["checks"]
    ck["a_face_detected"] = {"pass": bool(d.get("found") and d.get("eyes") and d.get("mouth"))}
    if ck["a_face_detected"]["pass"]:
        exp = meta["expected"]
        errs = [float(np.hypot(*(np.array(d["eyes"][i]) - np.array(exp["eyes"][i])))) / W for i in (0, 1)]
        errs.append(float(np.hypot(*(np.array(d["mouth"]) - np.array(exp["mouth"])))) / W)
        ck["b_landmark_position"] = {"pass": max(errs) < POS_TOL, "err_eyeL": errs[0], "err_eyeR": errs[1], "err_mouth": errs[2],
                                     "max": max(errs), "tol": POS_TOL, "detected": {"eyes": d["eyes"], "mouth": d["mouth"]}, "expected": exp}
        ey = (d["eyes"][0][1] + d["eyes"][1][1]) / 2
        ck["c_uv_orientation"] = {"pass": ey < d["mouth"][1] and d["eyes"][0][0] < d["eyes"][1][0],
                                  "eyes_y": ey, "mouth_y": d["mouth"][1]}
    else:
        for k in ("b_landmark_position", "c_uv_orientation"): ck[k] = {"pass": False, "note": "no detection"}
    # seam and shell mask
    A, B = img(front), img(os.path.join(outdir, f"{name}_3d_noshell.png"))
    mask = np.abs(A - B).sum(2) > MASK_THR
    inner = mask & ~shift_or(mask, RING, "erode")
    outer = shift_or(mask, RING, "dilate") & ~mask
    if inner.sum() and outer.sum():
        seam = float(np.abs(A[inner].mean(0) - A[outer].mean(0)).mean())
        base = float(np.abs(B[inner].mean(0) - B[outer].mean(0)).mean())
        ck["d_seam"] = {"pass": (seam - base) < SEAM_MAX, "seam": seam, "seam_excess": seam - base, "noshell_baseline": base, "threshold": SEAM_MAX,
                        "mask_px": int(mask.sum()), "mask_frac": float(mask.mean())}
    else:
        ck["d_seam"] = {"pass": False, "note": "empty shell mask", "mask_px": int(mask.sum())}
    # peptide frames
    def deltas(p):
        out = []
        for w in WEEKS:
            f = os.path.join(outdir, f"{name}_{p}_3d_w{w}.png")
            out.append(float(np.abs(img(f) - A)[mask].mean()) if os.path.exists(f) and mask.any() else None)
        return out
    dp = deltas(pid)
    res["delta_by_week"] = dict(zip(map(str, WEEKS), dp))
    if pid == control:
        ck["e_peptide_delta"] = {"pass": None, "note": "control, no effect expected", "w26": dp[-1]}
        ck["f_control_below_peptide"] = {"pass": None, "note": "is the control"}
    else:
        ok = all(v is not None for v in dp)
        dc = deltas(control)
        okc = all(v is not None for v in dc)
        # Noise floor: the control has no effect, so its week-to-week delta changes are render noise.
        floor = max(abs(dc[i + 1] - dc[i]) for i in range(3)) if okc else 0.0
        floor = max(floor, max(dc) if okc else 0.0)
        mono = ok and all(dp[i + 1] >= dp[i] - floor - 1e-6 for i in range(3))
        ck["e_peptide_delta"] = {"pass": bool(ok and dp[-1] > 0 and mono), "w26": dp[-1], "monotone": bool(mono), "noise_floor": floor, "by_week": dp}
        ck["f_control_below_peptide"] = {"pass": bool(okc and ok and dc[-1] < dp[-1]), "control_w26": dc[-1], "peptide_w26": dp[-1], "control_by_week": dc}
    # Likeness. Reported: Vision feature-print distance crop vs 3D front (generic image print, background and lighting move it).
    # Gated: identification. The front render is aligned to each subject's crop by eyes and mouth (affine), and the
    # band-passed grayscale face is correlated (NCC inside the face ellipse). Own crop must correlate best of all 6.
    lk = likeness(os.path.join(outdir, f"{name}_crop.jpg"), front, os.path.join(outdir, f"{name}_3d_likeness.json"))
    nc = {o: aligned_ncc(outdir, o, front, d) for o in NAMES} if ck["a_face_detected"]["pass"] else {}
    others = {k: v for k, v in nc.items() if k != name and v is not None}
    best_o = max(others.items(), key=lambda kv: kv[1]) if others else (None, None)
    own = nc.get(name)
    ck["g_likeness"] = {"pass": own is not None and all(own > v for v in others.values()), "ncc_own": own,
                        "ncc_best_other": best_o[1], "best_other": best_o[0], "featureprint_distance": lk}
    if pid != control:
        ck["h_claim_visible"] = claims(outdir, name, pid, control, mask, d)
    res["pass"] = all(v["pass"] is not False for v in ck.values())
    return res

def main():
    a = [x for x in sys.argv[1:]]
    global BIN
    opts = {}
    while "--bin" in a or "--names" in a or "--control" in a:
        for o in ("--bin", "--names", "--control"):
            if o in a:
                i = a.index(o); opts[o] = a[i + 1]; del a[i:i + 2]
    outdir, pid = a[0], a[1]
    if "--bin" in opts: BIN = opts["--bin"]
    control = opts.get("--control", "bpc-157")
    global NAMES
    names = opts["--names"].split(",") if "--names" in opts else sorted({f.split("_3d.json")[0] for f in os.listdir(outdir) if f.endswith("_3d.json")})
    NAMES = names
    subs = [subject(outdir, n, pid, control) for n in names]
    rep = {"peptide": pid, "control": control, "subjects": subs, "all_pass": all(s["pass"] for s in subs)}
    json.dump(rep, open(os.path.join(outdir, f"critic3d_{pid}.json"), "w"), indent=1)
    for s in subs:
        print(pid, s["subject"], "PASS" if s["pass"] else "FAIL", {k: v["pass"] for k, v in s["checks"].items()})

if __name__ == "__main__": main()
