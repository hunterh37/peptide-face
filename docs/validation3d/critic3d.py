#!/usr/bin/env python3
"""3D face critic. Usage: critic3d.py <outdir> <peptideId> [--bin path] [--names a,b,c] [--control bpc-157]
Reads <name>_3d_front.png, _3d_noshell.png, _<pid>_3d_w<N>.png, <name>_3d.json from outdir.
Vision detection runs through `face3dlab detect <png>` (cached in <name>_3d_detect.json).
Writes <outdir>/critic3d_<pid>.json."""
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
MASK_THR = 30           # summed abs RGB difference (0..765) between shell and no-shell renders

def img(p): return np.asarray(Image.open(p).convert("RGB")).astype(np.float32)

def detect(path, cache):
    if os.path.exists(cache): return json.load(open(cache))
    r = subprocess.run([os.path.expanduser("~/.claude/scripts/buildq"), "--", BIN, "detect", path], capture_output=True, text=True, timeout=170)
    line = [l for l in r.stdout.splitlines() if l.startswith("{")]
    d = json.loads(line[-1]) if line else {"found": False}
    json.dump(d, open(cache, "w"))
    return d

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
        mono = ok and all(dp[i + 1] >= dp[i] * 0.98 - 1e-3 for i in range(3))
        ck["e_peptide_delta"] = {"pass": bool(ok and dp[-1] > 0 and mono), "w26": dp[-1], "monotone": bool(mono), "by_week": dp}
        dc = deltas(control)
        okc = all(v is not None for v in dc)
        ck["f_control_below_peptide"] = {"pass": bool(okc and ok and dc[-1] < dp[-1]), "control_w26": dc[-1], "peptide_w26": dp[-1], "control_by_week": dc}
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
    names = opts["--names"].split(",") if "--names" in opts else sorted({f.split("_3d.json")[0] for f in os.listdir(outdir) if f.endswith("_3d.json")})
    subs = [subject(outdir, n, pid, control) for n in names]
    rep = {"peptide": pid, "control": control, "subjects": subs, "all_pass": all(s["pass"] for s in subs)}
    json.dump(rep, open(os.path.join(outdir, f"critic3d_{pid}.json"), "w"), indent=1)
    for s in subs:
        print(pid, s["subject"], "PASS" if s["pass"] else "FAIL", {k: v["pass"] for k, v in s["checks"].items()})

if __name__ == "__main__": main()
