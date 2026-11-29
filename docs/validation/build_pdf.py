"""Build PeptideFace-Validation.pdf from img/ and metrics.json. Run from docs/validation."""
import json, subprocess, os
M = json.load(open("metrics.json"))
SUBJ = [("venezuelan", "Subject A, female, 94"), ("gambian", "Subject B, female, elderly"),
        ("laughing", "Subject C, male, elderly, expression"), ("woman", "Subject D, female, 30s"),
        ("man", "Subject E, male, 30s")]
TIMES = [("before", "Before"), ("w2", "2 weeks"), ("w4", "1 month"), ("w13", "3 months"), ("w26", "6 months")]
PEP = [("collagen", "Collagen (oral)"), ("ghk-cu", "GHK-Cu (topical)"), ("argireline", "Argireline (topical)"),
       ("matrixyl", "Matrixyl (topical)"), ("bpc-157", "BPC-157 (no facial evidence)")]

def img(n, p, t):
    return f"img/{n}_before.jpg" if t == "before" else f"img/{n}_{p}_{t}.jpg"

def strip(n, p, label):
    cells = "".join(f'<figure><img src="{img(n,p,t)}"><figcaption>{l}</figcaption></figure>' for t, l in TIMES)
    return f'<div class="strip"><h3>{label}</h3><div class="row">{cells}</div></div>'

css = """
@page { size: Letter; margin: 0.45in; }
body { font: 10pt -apple-system, Helvetica, sans-serif; color: #111; }
h1 { font-size: 26pt; margin: 0 0 6pt; } h2 { font-size: 15pt; margin: 0 0 8pt; border-bottom: 1px solid #111; }
h3 { font-size: 10pt; margin: 6pt 0 3pt; } p { line-height: 1.4; margin: 0 0 6pt; }
.page { page-break-after: always; } .row { display: flex; gap: 4px; }
figure { margin: 0; flex: 1; } figure img { width: 100%; height: 175px; object-fit: cover; object-position: center 30%; display: block; }
figcaption { font-size: 8pt; text-align: center; padding-top: 2px; }
.big figure img { height: 430px; } table { border-collapse: collapse; width: 100%; font-size: 9pt; margin: 6pt 0; }
td, th { border: 1px solid #999; padding: 3px 5px; text-align: right; } th:first-child, td:first-child { text-align: left; }
.tight figure img { height: 140px; }
.small { font-size: 8pt; color: #444; }
"""

pages = []
pages.append("""<div class="page"><h1>PeptideFace effect validation</h1>
<p>Engine: App/Sources/FaceCore.swift (Core Image, Apple Vision landmarks). The same file runs in the iOS app and in the
macOS harness tools/facelab, so every image in this report is the app's output on real photographs.</p>
<p>Each peptide has an effect profile in App/Resources/peptides.json: percent change in wrinkle depth, elasticity, hydration,
roughness and tone evenness at a trial endpoint week, taken from published studies (page 2). The timeline follows a saturating
response, E(t) = E_ref (1 - e^(-t/tau)) / (1 - e^(-t_ref/tau)), which equals the trial value at the endpoint week.</p>
<p>Image operations per measured outcome: wrinkle depth removes the dark mid-frequency band (creases) inside Vision-placed zones
(forehead, glabella, crow's feet, under-eye, nasolabial, perioral). Roughness reduces the fine band while keeping 30% of grain.
Evenness pulls local chroma and blotch luminance toward the regional mean. Hydration adds luminance and highlight gain.
Elasticity applies a jowl lift warp of up to 6% of face width. Eyes, brows and lips are masked out.</p>
<p>Calibration: the image metric in docs/validation/metrics.py measures the same bands on the output. A single constant (k = 3.0)
was set so that the measured wrinkle change at 3 months matches the trial value across 5 subjects (page 9). Gain 1 is
therefore the evidence-calibrated view. The "upper responder" column on page 8 uses gain 1.6.</p>
<p class="small">Photos: Subject A Wilfredor, CC BY-SA 3.0; Subject B Ferdinand Reus, CC BY-SA 2.0; Subject C Basile Morin,
CC BY-SA 4.0 (Wikimedia Commons). Subjects D and E Pexels License (photos 3762776, 10194769). Edited derivatives in this report
are shared under the same licenses.</p></div>""")

pages.append("""<div class="page"><h2>Evidence table</h2>
<table><tr><th>Peptide</th><th>Wrinkle</th><th>Elasticity</th><th>Hydration</th><th>Roughness</th><th>Evenness</th><th>Endpoint</th><th>tau</th></tr>
<tr><td>Collagen 2.5-10 g/day oral</td><td>-20%</td><td>+7%</td><td>+12%</td><td>-10%</td><td>-6%</td><td>8 wk</td><td>4 wk</td></tr>
<tr><td>GHK-Cu cream</td><td>-15%</td><td>+10%</td><td>+6%</td><td>-15%</td><td>-15%</td><td>12 wk</td><td>6 wk</td></tr>
<tr><td>Argireline 10% cream</td><td>-30%</td><td>0</td><td>0</td><td>-5%</td><td>0</td><td>4 wk</td><td>2 wk</td></tr>
<tr><td>Matrixyl 3 ppm</td><td>-15%</td><td>+5%</td><td>+4%</td><td>-10%</td><td>-4%</td><td>12 wk</td><td>6 wk</td></tr>
<tr><td>BPC-157, Epitalon</td><td>0</td><td>0</td><td>0</td><td>0</td><td>0</td><td>none</td><td></td></tr></table>
<h3>Sources</h3>
<p>Proksch E, et al. Oral intake of specific bioactive collagen peptides reduces skin wrinkles and increases dermal matrix synthesis.
Skin Pharmacol Physiol 2014;27(3):113-119. Eye wrinkle volume about -20% at 8 weeks, effect still present 4 weeks after stopping.</p>
<p>Proksch E, et al. Oral supplementation of specific collagen peptides has beneficial effects on human skin physiology.
Skin Pharmacol Physiol 2014;27(1):47-55. Elasticity gain at 4 and 8 weeks.</p>
<p>de Miranda RB, et al. Effects of hydrolyzed collagen supplementation on skin aging: a systematic review and meta-analysis.
Int J Dermatol 2021;60(12):1449-1461. 19 RCTs, improved hydration, elasticity and wrinkles at about 90 days.</p>
<p>Pickart L, Margolina A. Regenerative and protective actions of the GHK-Cu peptide in the light of the new gene data.
Int J Mol Sci 2018;19(7):1987. Reviews 12-week facial cream trials: laxity, clarity, fine lines.</p>
<p>Blanes-Mira C, et al. A synthetic hexapeptide (Argireline) with antiwrinkle activity. Int J Cosmet Sci 2002;24(5):303-310.
Wrinkle depth reduction up to 30% after 30 days with 10% cream.</p>
<p>Wang Y, et al. The anti-wrinkle efficacy of argireline. Am J Clin Dermatol 2013;14(2):147-153. 4-week split trial.</p>
<p>Robinson LR, et al. Topical palmitoyl pentapeptide provides improvement in photoaged human facial skin.
Int J Cosmet Sci 2005;27(3):155-160. 12-week vehicle-controlled trial, fine lines and wrinkles.</p>
<h3>Limits</h3>
<p>Trials are small, mostly 4 to 12 weeks, several industry funded. The 6-month frame is an extrapolation on the plateau of the
response curve, with no trial data past about 12 weeks for most peptides. Measured outcomes are instrument values (corneometer,
cutometer, profilometry), not photographs; the image mapping is a model. Roughness and evenness in the image change more than the
trial values (page 9) because the smoothing that removes creases also lowers fine-band energy. BPC-157 and Epitalon have no
human facial data and render as no change.</p></div>""")

for n, label in SUBJ:
    pass
# Collagen timeline, all subjects (2 pages)
pages.append('<div class="page"><h2>Collagen timeline</h2>' + "".join(strip(n, "collagen", l) for n, l in SUBJ[:3]) + "</div>")
pages.append('<div class="page"><h2>Collagen timeline</h2>' + "".join(strip(n, "collagen", l) for n, l in SUBJ[3:]) + "</div>")
# Large before/after per old subject
for n, l in SUBJ[:3]:
    pages.append(f'<div class="page"><h2>{l}: before and 6 months, collagen</h2><div class="row big">'
                 f'<figure><img src="{img(n,"collagen","before")}"><figcaption>Before</figcaption></figure>'
                 f'<figure><img src="{img(n,"collagen","w26")}"><figcaption>6 months, calibrated</figcaption></figure></div>'
                 + strip(n, "argireline", "Argireline timeline") + "</div>")
# Peptide comparison at 3 months + upper responder
rows = "".join(
    f'<div class="strip"><h3>{l}</h3><div class="row">' +
    "".join(f'<figure><img src="{img(n,"collagen","before") if p=="before" else (f"img/{n}_{p}_w13.jpg")}"><figcaption>{pl}</figcaption></figure>'
            for p, pl in [("before", "Before")] + [(p, pl.split(" (")[0]) for p, pl in PEP]) + "</div></div>"
    for n, l in SUBJ[:3])
pages.append(f'<div class="page"><h2>Peptides compared at 3 months</h2>{rows}</div>')
hi = "".join(
    f'<div class="strip"><h3>{l}</h3><div class="row">'
    f'<figure><img src="{img(n,"collagen","before")}"><figcaption>Before</figcaption></figure>'
    f'<figure><img src="img/{n}_collagen_w13.jpg"><figcaption>3 mo, calibrated</figcaption></figure>'
    f'<figure><img src="img/{n}_collagen_w13_hi.jpg"><figcaption>3 mo, upper responder</figcaption></figure>'
    f'<figure><img src="img/{n}_ghk-cu_w13.jpg"><figcaption>GHK-Cu 3 mo</figcaption></figure>'
    f'<figure><img src="img/{n}_ghk-cu_w13_hi.jpg"><figcaption>GHK-Cu upper</figcaption></figure></div></div>'
    for n, l in SUBJ)
pages.append(f'<div class="page tight"><h2>Calibrated vs upper responder</h2>{hi}</div>')

# Validation table
def vrow(p, pl):
    t = M[p]["target_w13"]
    cells = [f"<td>{pl}</td><td>{t['wrinkle']}</td>"]
    vals = [M[p][n]["w13"]["wrinkle"] for n, _ in SUBJ]
    cells += [f"<td>{v}</td>" for v in vals]
    mean = sum(vals) / len(vals)
    cells.append(f"<td><b>{mean:.1f}</b></td>")
    tx = sum(M[p][n]["w13"]["texture"] for n, _ in SUBJ) / 5
    ev = sum(M[p][n]["w13"]["evenness"] for n, _ in SUBJ) / 5
    cells.append(f"<td>{t['texture']} / {tx:.1f}</td><td>{t['evenness']} / {ev:.1f}</td>")
    return "<tr>" + "".join(cells) + "</tr>"
head = "<tr><th>Peptide</th><th>Trial wrinkle %</th>" + "".join(f"<th>{l.split(',')[0][-1]}</th>" for _, l in SUBJ) + \
       "<th>Image mean</th><th>Roughness trial / image</th><th>Evenness trial / image</th></tr>"
tl = "".join(
    "<tr><td>" + pl + "</td>" + "".join(f"<td>{M[p]['venezuelan'][t]['wrinkle']}</td>" for t in ['w2', 'w4', 'w13', 'w26']) + "</tr>"
    for p, pl in PEP)
pages.append(f"""<div class="page"><h2>Measured change in the rendered images</h2>
<p>Percent reduction of the crease band (dark mid-frequency luminance in wrinkle zones) at 3 months, gain 1, versus the
trial value projected to 13 weeks. Baseline is the zero-dose render (BPC-157) through the same pipeline and JPEG encoder,
which removes encoder loss from the comparison. Subjects A to E as on page 1.</p>
<table>{head}{''.join(vrow(p, pl) for p, pl in PEP)}</table>
<h3>Subject A, crease band change by timepoint (%)</h3>
<table><tr><th>Peptide</th><th>2 wk</th><th>1 mo</th><th>3 mo</th><th>6 mo</th></tr>{tl}</table>
<p>Reproduce: swiftc App/Sources/FaceCore.swift tools/facelab/main.swift -o facelab (through buildq), run facelab per
subject and peptide, then python3 docs/validation/metrics.py &lt;in&gt; &lt;out&gt;.</p></div>""")

html = f"<!doctype html><html><head><meta charset=utf-8><style>{css}</style></head><body>{''.join(pages)}</body></html>"
open("validation.html", "w").write(html)
subprocess.run(["/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", "--headless", "--disable-gpu",
                "--no-pdf-header-footer", f"--print-to-pdf={os.path.abspath('PeptideFace-Validation.pdf')}",
                "file://" + os.path.abspath("validation.html")], check=True, capture_output=True)
print("ok")
