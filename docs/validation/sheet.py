"""sheet.py <indir> <outdir> <peptide> <subject> <dst>: before | 2w | 1m | 3m | 6m face crops at 360px tall"""
import cv2, numpy as np, json, sys
IN, OUT, P, n, dst = sys.argv[1:6]
g = json.load(open(f"{OUT}/{n}_geo.json")); W = g["W"]
im = cv2.imread(f"{IN}/{n}.jpg"); H = im.shape[0]
cx = int((g["j1x"] + g["j2x"]) / 2); cy = int(H - (g["j1y"] + g["j2y"]) / 2 - W * 0.35)
x0, y0 = max(0, int(cx - W * 0.62)), max(0, int(cy - W * 0.75)); x1, y1 = int(cx + W * 0.62), int(cy + W * 0.65)
ims = [im] + [cv2.imread(f"{OUT}/{n}_{P}_{t}.jpg") for t in ("w2", "w4", "w13", "w26")]
c = [cv2.resize(i[y0:y1, x0:x1], None, fx=560 / (y1 - y0), fy=560 / (y1 - y0)) for i in ims]
cv2.imwrite(dst, np.hstack([c[0], c[4]]) if len(sys.argv) > 6 else np.hstack(c))
