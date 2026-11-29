# /// script
# requires-python = ">=3.11,<3.14"
# dependencies = ["opencv-python-headless==4.12.0.88", "numpy==2.2.6"]
# ///
"""Parity and calibration checks for the facial measurement core (Evidence/Sources/PeptideEvidence/Facial).

    uv run Evidence/tools/facial_parity.py parity             critic.py metrics vs the Swift CLI on docs/validation images
    uv run Evidence/tools/facial_parity.py sharpness          sharpness values of the validation photos, sharp and blurred
    uv run Evidence/tools/facial_parity.py unit-references    regenerate Tests/.../Fixtures/opencv-reference.json

`parity` runs Hunter's own functions, extracted from docs/validation/critic.py with `ast` (so the check follows
the current file, not a copy), on each subject's "before" and control photos with OpenCV, and compares them with
`peptide-evidence facial-metrics ... critic`. Zones are simple ellipses placed from approximate face boxes read
off each photo (MANUAL): the check is about the formulas, not the zones, which the app builds from Vision
landmarks. Nothing here touches personal data.
"""
from __future__ import annotations

import ast
import json
import math
import subprocess
import sys
import tempfile
from pathlib import Path

import cv2
import numpy as np

EVIDENCE = Path(__file__).resolve().parents[1]
REPO = EVIDENCE.parent
CRITIC = REPO / "docs" / "validation" / "critic.py"
IMAGES = REPO / "docs" / "validation" / "img2"
CLI = EVIDENCE / ".build" / "release" / "peptide-evidence"
SUBJECTS = ["venezuelan", "gambian", "oldman", "grayman", "woman", "man"]
# Face box (x, y, w, h) and eye centres with eye size, read off each "before" photo by eye
# (Haar detection is unreliable on these). Approximate: they only place zones and eye regions.
MANUAL = {
    "venezuelan": ((480, 250, 520, 650), [(645, 465), (900, 440)], (90, 40)),
    "gambian": ((160, 300, 940, 1050), [(335, 590), (850, 570)], (150, 60)),
    "oldman": ((480, 200, 540, 650), [(655, 395), (905, 360)], (100, 30)),
    "grayman": ((150, 250, 550, 700), [(415, 455), (620, 480)], (80, 40)),
    "woman": ((230, 300, 620, 800), [(540, 545), (785, 568)], (90, 40)),
    "man": ((150, 250, 650, 900), [(305, 548), (635, 552)], (120, 45)),
}


def critic_functions() -> dict:
    """band, wmean, hairmask, measures, depth, severity from critic.py, without running its main block."""
    tree = ast.parse(CRITIC.read_text())
    wanted = {"band", "wmean", "hairmask", "measures", "depth", "severity"}
    defs = [n for n in tree.body if isinstance(n, ast.FunctionDef) and n.name in wanted]
    missing = wanted - {d.name for d in defs}
    if missing:
        sys.exit(f"critic.py no longer defines {sorted(missing)}; update this tool")
    ns = {"cv2": cv2, "np": np, "math": math, "HAIR": None}
    exec(compile(ast.Module(body=defs, type_ignores=[]), str(CRITIC), "exec"), ns)
    return ns


def write_ppm(path: Path, rgb: np.ndarray) -> None:
    h, w, _ = rgb.shape
    path.write_bytes(f"P6\n{w} {h}\n255\n".encode() + np.ascontiguousarray(rgb, np.uint8).tobytes())


def write_pfm(path: Path, planes: list[np.ndarray]) -> None:
    h, w = planes[0].shape
    data = np.flipud(np.stack(planes, axis=-1).astype("<f4"))
    path.write_bytes(f"PF\n{w} {h}\n-1.0\n".encode() + data.tobytes())


def read_pfm(path: Path) -> np.ndarray:
    with open(path, "rb") as fh:
        kind = fh.readline().strip()
        w, h = map(int, fh.readline().split())
        scale = float(fh.readline())
        a = np.frombuffer(fh.read(), "<f4" if scale < 0 else ">f4")
    return np.flipud(a.reshape(h, w, 3 if kind == b"PF" else 1))


def zones_for(shape, box) -> tuple[np.ndarray, np.ndarray, float]:
    """Skin ellipse and wrinkle weight max(forehead/eye band, 0.5 skin) * skin, feathered like FaceCore."""
    h, w = shape[:2]
    x, y, bw, bh = box
    W = float(bw)
    sk = np.zeros((h, w), np.float32)
    cv2.ellipse(sk, (int(x + bw / 2), int(y + bh * 0.55)), (int(bw * 0.42), int(bh * 0.55)), 0, 0, 360, 1.0, -1)
    sk = cv2.GaussianBlur(sk, (0, 0), W * 0.03)
    wz = np.zeros((h, w), np.float32)
    cv2.ellipse(wz, (int(x + bw / 2), int(y + bh * 0.18)), (int(bw * 0.35), int(bh * 0.1)), 0, 0, 360, 1.0, -1)
    cv2.ellipse(wz, (int(x + bw / 2), int(y + bh * 0.5)), (int(bw * 0.45), int(bh * 0.08)), 0, 0, 360, 1.0, -1)
    wz = cv2.GaussianBlur(wz, (0, 0), W * 0.05)
    zr = np.maximum(wz, 0.5 * sk) * sk
    return zr.astype(np.float32), sk.astype(np.float32), W


def build_cli() -> None:
    subprocess.run(["swift", "build", "-c", "release", "--package-path", str(EVIDENCE)], check=True,
                   stdout=subprocess.DEVNULL)


def parity() -> int:
    build_cli()
    ns = critic_functions()
    worst = 0.0
    failures = 0
    rows = []
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        for subject in SUBJECTS:
            for tag in ("before", "bpc-157_w13", "collagen_w26"):
                path = IMAGES / f"{subject}_{tag}.jpg"
                bgr = cv2.imread(str(path))
                box = MANUAL[subject][0]
                zr, sk, W = zones_for(bgr.shape, box)
                z = np.stack([np.zeros_like(sk), sk, zr], axis=-1)  # BGR order, as critic reads zones.png
                lab = cv2.cvtColor(bgr, cv2.COLOR_BGR2LAB).astype(np.float32)
                ns["HAIR"] = None
                ns["HAIR"] = ns["hairmask"](lab, z, W)
                ref = ns["measures"](lab, z, W)
                frac, _ = ns["severity"](lab, z, W)
                ppm, pfm = tmp / "img.ppm", tmp / "zones.pfm"
                write_ppm(ppm, cv2.cvtColor(bgr, cv2.COLOR_BGR2RGB))
                write_pfm(pfm, [zr, sk, np.zeros_like(sk)])
                out = json.loads(subprocess.run([str(CLI), "facial-metrics", str(ppm), str(pfm), str(W), "critic"],
                                                check=True, capture_output=True, text=True).stdout)
                pairs = [("crease", ref["crease"], out["wrinkleIndex"]), ("severity", frac, out["wrinkleAreaFraction"]),
                         ("rough", ref["rough"], out["roughnessIndex"]), ("blotch", ref["blotch"], out["blotchinessIndex"])]
                labp = tmp / "lab.pfm"
                subprocess.run([str(CLI), "facial-lab", str(ppm), str(labp)], check=True)
                mine = read_pfm(labp)
                diff = np.abs(mine - lab)
                lab_share = float((diff.max(axis=-1) > 0).mean())
                row = [path.name, f"W={W:.0f}"]
                for name, a, b in pairs:
                    rel = abs(a - b) / max(abs(a), 1e-3)
                    worst = max(worst, rel)
                    ok = rel <= 0.01
                    failures += 0 if ok else 1
                    row.append(f"{name} {a:.4f}/{b:.4f} ({100 * rel:.2f}%){'' if ok else ' FAIL'}")
                row.append(f"Lab: {100 * lab_share:.2f}% of pixels differ, max {diff.max():.0f}")
                rows.append("  ".join(row))
    print("critic.py (OpenCV) / Swift, relative difference")
    print("\n".join(rows))
    print(f"worst relative difference {100 * worst:.3f}%; {failures} value(s) above 1%")
    return 1 if failures else 0


def sharpness() -> int:
    """Sharpness (fine/mid band energy around the eyes) at the standard face width, sharp and blurred."""
    print("subject           sigma 0    0.75     1.5     2.5   (blur in standardised pixels, W = 600)")
    for subject in SUBJECTS:
        bgr = cv2.imread(str(IMAGES / f"{subject}_before.jpg"))
        box, eyes, (ew, eh) = MANUAL[subject]
        s = 600.0 / box[2]
        img = cv2.resize(bgr, None, fx=s, fy=s, interpolation=cv2.INTER_AREA if s < 1 else cv2.INTER_LINEAR)
        mask = np.zeros(img.shape[:2], np.float32)
        for ex, ey in eyes:  # eye region grown x1.45, as the app's eye mask
            cv2.ellipse(mask, (int(ex * s), int(ey * s)), (int(ew * s * 0.725), int(eh * s * 0.725)), 0, 0, 360, 1.0, -1)
        vals = []
        for sigma in (0, 0.75, 1.5, 2.5):
            im = img if sigma == 0 else cv2.GaussianBlur(img, (0, 0), sigma)
            L = cv2.cvtColor(im, cv2.COLOR_BGR2LAB)[..., 0].astype(np.float32)
            b1, b2 = (cv2.GaussianBlur(L, (0, 0), 600 * k) for k in (0.0035, 0.016))
            f, m = L - b1, b1 - b2
            vals.append(math.sqrt((f * f * mask).sum() / ((m * m * mask).sum() + 1e-6)))
        print(f"{subject:12s} " + " ".join(f"{v:7.3f}" for v in vals))
    return 0


def unit_references() -> int:
    out = {"_comment": "Reference values from OpenCV " + cv2.__version__ + ". Regenerate with: "
                       "uv run Evidence/tools/facial_parity.py unit-references"}
    out["kernels"] = {str(s): [float(v) for v in cv2.getGaussianKernel(int(round(s * 8 + 1)) | 1, s, cv2.CV_32F).ravel()]
                      for s in (0.7, 1.0, 2.1)}
    h, w = 7, 9
    x = np.array([[(xx * 7 + yy * 3) % 11 for xx in range(w)] for yy in range(h)], np.float32)
    out["blur"] = {"width": w, "height": h, "input": x.ravel().tolist(),
                   "sigma": {str(s): [float(v) for v in cv2.GaussianBlur(x, (0, 0), s).ravel()] for s in (1.3, 6.0)}}
    cols = [(0, 0, 0), (255, 255, 255), (222, 178, 155), (120, 80, 60), (95, 110, 130), (178, 92, 92), (10, 200, 30),
            (1, 2, 3), (250, 10, 240), (128, 128, 128)]
    lab = cv2.cvtColor(np.array([[c[::-1] for c in cols]], np.uint8), cv2.COLOR_BGR2LAB)[0]
    out["lab8"] = [{"rgb": list(c), "lab": [int(v) for v in p]} for c, p in zip(cols, lab)]
    dest = EVIDENCE / "Tests" / "PeptideEvidenceTests" / "Fixtures" / "opencv-reference.json"
    dest.write_text(json.dumps(out, indent=1) + "\n")
    print(f"wrote {dest}")
    return 0


if __name__ == "__main__":
    commands = {"parity": parity, "sharpness": sharpness, "unit-references": unit_references}
    if len(sys.argv) != 2 or sys.argv[1] not in commands:
        sys.exit(__doc__)
    sys.exit(commands[sys.argv[1]]())
