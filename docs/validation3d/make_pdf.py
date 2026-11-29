#!/usr/bin/env python3
"""Builds PeptideFace-Validation3D.pdf (JPEG renders, target < 20 MB) from critic3d_<pid>.json and the renders here."""
import json, os, subprocess, html
from PIL import Image
D = os.path.dirname(os.path.abspath(__file__))
J = os.path.join(D, "pdfimg"); os.makedirs(J, exist_ok=True)
PIDS = [("ghk-cu", "GHK-Cu"), ("matrixyl", "Matrixyl"), ("argireline", "Argireline"), ("bpc-157", "BPC-157 (control)")]
NAMES = [("venezuelan", "A, female, 94"), ("gambian", "B, female, elderly"), ("oldman", "C, male, elderly"),
         ("grayman", "D, male, 70s"), ("woman", "E, female, 30s"), ("man", "F, male, 30s")]
CHECKS = [("a_face_detected", "a face"), ("b_landmark_position", "b landmarks"), ("c_uv_orientation", "c UV"), ("d_seam", "d seam"),
          ("e_peptide_delta", "e delta"), ("f_control_below_peptide", "f control"), ("g_likeness", "g likeness"), ("h_claim_visible", "h claim")]
reps = {p: json.load(open(f"{D}/critic3d_{p}.json")) for p, _ in PIDS}

def jpg(src, box=(170, 80, 854, 764), size=520):
    out = os.path.join(J, os.path.basename(src).rsplit(".", 1)[0] + ".jpg")
    im = Image.open(os.path.join(D, src)).convert("RGB")
    if im.width == 1024: im = im.crop(box)
    im.resize((size, size), Image.LANCZOS).save(out, quality=82, optimize=True)
    return "pdfimg/" + os.path.basename(out)

def mark(v): return {True: "pass", False: "FAIL", None: "n/a"}[v]
def sub(p, n): return next(s for s in reps[p]["subjects"] if s["subject"] == n)

css = """@page { size: Letter; margin: 0.45in; } body { font: 9pt -apple-system, Helvetica, sans-serif; color: #111; }
h1 { font-size: 22pt; margin: 0 0 6pt; } h2 { font-size: 13pt; margin: 0 0 6pt; border-bottom: 1px solid #111; }
h3 { font-size: 9pt; margin: 6pt 0 3pt; } p { line-height: 1.38; margin: 0 0 6pt; } .page { page-break-after: always; }
.row { display: flex; gap: 4px; } figure { margin: 0; flex: 1; } figure img { width: 100%; display: block; }
figcaption { font-size: 7pt; text-align: center; padding-top: 2px; }
table { border-collapse: collapse; width: 100%; font-size: 7.5pt; margin: 2pt 0 6pt; }
td, th { border: 1px solid #999; padding: 2px 4px; text-align: center; } th:first-child, td:first-child { text-align: left; }
.f { font-weight: bold; } .small { font-size: 7pt; color: #444; }"""
P = []
P.append(f"""<div class="page"><h1>PeptideFace 3D face validation</h1>
<p>The photo crop (App/Face3D/FacePhotoImport.swift) is laid on a HumanHD head as a shell cut from the skin mesh
(App/Face3D/FaceTransfer.swift). Each render here comes from tools/face3dlab, which compiles those same files with
App/Sources/FaceCore.swift, so the images are the app's 3D output on six real photographs. Week frames are the 2D engine's output
for each peptide at 2, 4, 13 and 26 weeks; the 3D shell swaps its texture per week.</p>
<p>Shell edge: opacity = photo matte (feathered hull of the face contour) x per-vertex fade from the mesh cut (0 at the outer boundary loop,
1 at 2.8 cm inside; eye and mouth holes stay opaque) x a forehead skin mask (CIELAB distance to cheek color, removes headwear and hair).
Body skin tone and undertone are fitted to the raw cheek color in CIELAB. Half of the photo is shown as emitted light so the generic head's
shading does not overwrite the person's features. Iris preset from the photo iris color.</p>
<p>Checks (docs/validation3d/critic3d.py): a face detected on the 3D render by Vision; b eyes and mouth within 4 % of image width of the
projected anchors; c eyes above mouth, left-right order kept; d seam: ring color step at the shell edge minus the no-shell step &lt; 12;
e peptide delta over the shell grows, week to week drops within the bpc-157 noise floor; f bpc-157 control delta below the peptide;
g likeness: the front render aligned by eyes and mouth to each subject's crop, band-pass NCC, own crop scores highest of all six
(Vision feature-print distance reported); h claim visible: each effect the peptide claims (wrinkle, texture, evenness) measured on the 3D
render (divided by the shell-off shading) against the control at 26 weeks reaches at least half of the same metric on the 2D frame.
Faces where the 2D frame changes a feature by under 3 % (no wrinkles on a young face) are n/a for that feature.</p>
<h2>Result</h2><table><tr><th>peptide</th>""" + "".join(f"<th>{l}</th>" for _, l in NAMES) + "<th>pass</th></tr>")
for p, pl in PIDS:
    cells = "".join(f'<td class="{"" if sub(p, n)["pass"] else "f"}">{mark(sub(p, n)["pass"])}</td>' for n, _ in NAMES)
    P.append(f"<tr><td>{pl}</td>{cells}<td>{sum(sub(p, n)['pass'] for n, _ in NAMES)}/6</td></tr>")
P.append("</table><h3>Per-check detail</h3><table><tr><th>peptide / subject</th>" + "".join(f"<th>{l}</th>" for _, l in CHECKS) + "</tr>")
for p, pl in PIDS:
    for n, _ in NAMES:
        ck = sub(p, n)["checks"]
        P.append(f"<tr><td>{pl} / {n}</td>" + "".join(f'<td class="{"f" if ck.get(k, {}).get("pass") is False else ""}">{mark(ck[k]["pass"]) if k in ck else "-"}</td>' for k, _ in CHECKS) + "</tr>")
P.append("</table></div>")
for n, label in NAMES:
    b = sub("bpc-157", n)["checks"]
    g, d = b["g_likeness"], b["d_seam"]
    P.append(f"""<div class="page"><h2>{n} ({label})</h2><div class="row">
<figure><img src="{jpg(f'{n}_crop.jpg', box=None)}"><figcaption>photo crop</figcaption></figure>
<figure><img src="{jpg(f'{n}_3d_front.png')}"><figcaption>3D front</figcaption></figure>
<figure><img src="{jpg(f'{n}_3d_34.png')}"><figcaption>3D 30 deg</figcaption></figure>
<figure><img src="{jpg(f'{n}_matte.png', box=None)}"><figcaption>shell opacity</figcaption></figure></div>
<p class="small">seam excess {d.get('seam_excess', 0):.1f} (limit 12); likeness NCC own {g['ncc_own']:.3f}, best other {g['ncc_best_other']:.3f} ({g['best_other']});
feature-print distance {g['featureprint_distance']:.3f}.</p>""")
    for p, pl in PIDS[:3]:
        s = sub(p, n); h = s["checks"]["h_claim_visible"]
        cl = "; ".join(f"{k} 3D {v['reduction_3d']*100:.1f} % vs 2D {v['reduction_2d']*100:.1f} % ({mark(v['pass'])})" for k, v in h.items() if isinstance(v, dict))
        P.append(f"<h3>{pl}: {mark(s['pass'])}</h3><div class='row'>" + "".join(
            f"<figure><img src='{jpg(f'{n}_{p}_3d_w{w}.png', size=360)}'><figcaption>{t}</figcaption></figure>"
            for w, t in ((2, "2 weeks"), (4, "1 month"), (13, "3 months"), (26, "6 months"))) + f"</div><p class='small'>claims at 6 months: {cl}</p>")
    P.append("</div>")
P.append("""<div class="page"><h2>Known limits</h2><p>HumanHD hair cards render as stretched slabs with animate: false (HumanHD, not edited here);
the head uses the buzz scalp shell instead, so long hair in the photo is not reproduced. Head geometry is the HumanHD average male or female
at the given age; face shape comes from the photo texture only. Photos with a turned head (woman, about 20 deg) map with stretch on the far cheek.</p></div>""")
src = os.path.join(D, "validation3d_pdf.html")
open(src, "w").write(f"<!doctype html><meta charset=utf-8><style>{css}</style>" + "".join(P))
out = os.path.join(D, "PeptideFace-Validation3D.pdf")
subprocess.run(["/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", "--headless", "--disable-gpu", "--no-pdf-header-footer",
                f"--print-to-pdf={out}", "file://" + src], check=True, capture_output=True, timeout=170)
print(out, os.path.getsize(out) // 1024, "KB")
