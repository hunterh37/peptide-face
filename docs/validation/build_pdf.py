"""Build PeptideFace-Validation.pdf from img/ and metrics.json. Run from docs/validation."""
import json, subprocess, os
M = {p: json.load(open(f"critic_{p}.json")) for p in ("collagen", "ghk-cu", "argireline", "matrixyl", "collagen-lmw", "matrixyl-3000", "collagen-cream")}
V = json.load(open("vision.json"))
SUBJ = [("venezuelan", "A, female, 94"), ("gambian", "B, female, elderly"), ("oldman", "C, male, elderly"),
        ("grayman", "D, male, 70s"), ("woman", "E, female, 30s"), ("man", "F, male, 30s")]
TIMES = [("before", "Before"), ("w2", "2 weeks"), ("w4", "1 month"), ("w13", "3 months"), ("w26", "6 months")]
PEP = [("collagen", "Collagen"), ("ghk-cu", "GHK-Cu"), ("argireline", "Argireline"), ("matrixyl", "Matrixyl"), ("collagen-lmw", "Collagen LMW"), ("matrixyl-3000", "Matrixyl 3000"), ("collagen-cream", "Collagen cream")]
def img(n, p, t): return f"img2/{n}_before.jpg" if t == "before" else f"img2/{n}_{p}_{t}.jpg"
def strip(n, p, label):
    cells = "".join(f'<figure><img src="{img(n,p,t)}"><figcaption>{l}</figcaption></figure>' for t, l in TIMES)
    return f'<div class="strip"><h3>{label}</h3><div class="row">{cells}</div></div>'
css = """
@page { size: Letter; margin: 0.45in; }
body { font: 9.5pt -apple-system, Helvetica, sans-serif; color: #111; }
h1 { font-size: 24pt; margin: 0 0 6pt; } h2 { font-size: 14pt; margin: 0 0 8pt; border-bottom: 1px solid #111; }
h3 { font-size: 9.5pt; margin: 5pt 0 3pt; } p { line-height: 1.38; margin: 0 0 6pt; }
.page { page-break-after: always; } .row { display: flex; gap: 4px; }
figure { margin: 0; flex: 1; } figure img { width: 100%; height: 185px; object-fit: cover; object-position: center 35%; display: block; }
figcaption { font-size: 7.5pt; text-align: center; padding-top: 2px; }
.zoom img { width: 100%; display: block; margin-bottom: 6px; }
table { border-collapse: collapse; width: 100%; font-size: 7.5pt; margin: 2pt 0 5pt; }
td, th { border: 1px solid #999; padding: 2px 4px; text-align: right; } th:first-child, td:first-child { text-align: left; }
.small { font-size: 7.5pt; color: #444; }
"""
pages = []
pages.append("""<div class="page"><h1>PeptideFace effect validation</h1>
<p>Engine: App/Sources/FaceCore.swift (Core Image kernels, Apple Vision landmarks). The same file runs in the iOS app and in the macOS
harness tools/facelab, so each image here is the app's output on a real photograph. Display gain 2.5 over the trial endpoints
(App/Resources/peptides.json); the app also offers the evidence-calibrated view (gain 1).</p>
<h3>Pipeline</h3>
<p>Vision face contour and landmarks give a skin mask, gated by cheek color so scarf, hair and background are excluded, with tight holes for
eyes, brows and lips. Zones: forehead, glabella, crow's feet, under-eye, nasolabial, perioral; the nose is protected. Mask-normalized
blurs split skin into fine (pores), mid (wrinkles, spots), deep (folds, hollows) and base bands. Crease weights are computed per band and
blurred so removal has no mottling. Dark creases and their ridges are removed in proportion to the wrinkle outcome, a second pass treats
residual creases at strong settings, blotch chroma is pulled toward regional skin chroma (evenness), under-eye hollows are lifted, local
tone is restored so the face does not brighten or haze, highlight sheen follows hydration, synthetic pore grain replaces removed texture
energy, and a face-weighted lift warp raises the jowls (elasticity). Timeline: E(t) = E_ref (1 - e^(-t/tau)) / (1 - e^(-t_ref/tau)).</p>
<h3>Critic (docs/validation/critic.py)</h3>
<p>Every render is measured against a zero-dose render of the same photo through the same pipeline and JPEG encoder. Scores 0-10, pass at 9.
Wrinkle: visible crease energy (dark mid and deep bands more than 1.5 L* below local mean, in wrinkle zones), 6-month reduction; 10 at the
displayed claim (trial value x progress x gain, capped at 45%). Firmness: vertical displacement of jowl patches by phase correlation,
10 at 1.2% of face width. Texture: roughness band rms reduction, 10 inside 12-55%, penalty above 65% (plastic). Evenness: blotch energy
(mid and deep chroma plus dark spots), 10 at the displayed claim, 15-35%. Realism: grain kept at least 0.8 of control, low-frequency SSIM
at least 0.97, 3D shading outside wrinkle zones at least 0.9, L* shift at most 2.5, no color bleed outside skin. Timeline: every step rises
and 2 weeks stays within 15 points of the response curve's share of the 6-month value. A vision score (page 8) is judged on full frames and 100% crops.</p>
<p class="small">Photos, Wikimedia Commons: A Wilfredor CC BY-SA 3.0; B Ferdinand Reus CC BY-SA 2.0; C Basile Morin CC BY-SA 4.0 (Old man face);
D Dmitry Makeev CC BY-SA 4.0. E, F Pexels License (3762776, 10194769). Edited derivatives shared under the same licenses.</p></div>""")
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
trial values because the smoothing that removes creases also lowers fine-band energy. BPC-157 and Epitalon have no
human facial data and render as no change.</p></div>""")


pages.append('<div class="page"><h2>Collagen timeline</h2>' + "".join(strip(n, "collagen", "Subject " + l) for n, l in SUBJ[:3]) + "</div>")
pages.append('<div class="page"><h2>Collagen timeline</h2>' + "".join(strip(n, "collagen", "Subject " + l) for n, l in SUBJ[3:]) + "</div>")
pages.append('<div class="page"><h2>100% crops, before and 6 months, collagen</h2><div class="zoom">'
             '<h3>Subject A</h3><img src="img2/zoom_venezuelan.jpg"><h3>Subject C</h3><img src="img2/zoom_oldman.jpg"></div></div>')
for grp in (SUBJ[:3], SUBJ[3:]):
    rows = "".join(
        f'<div class="strip"><h3>Subject {l}</h3><div class="row">'
        + f'<figure><img src="{img(n,"collagen","before")}"><figcaption>Before</figcaption></figure>'
        + "".join(f'<figure><img src="img2/{n}_{p}_w26.jpg"><figcaption>{pl}, 6 mo</figcaption></figure>' for p, pl in PEP)
        + "</div></div>" for n, l in grp)
    pages.append(f'<div class="page"><h2>Peptides compared at 6 months</h2>{rows}</div>')
pages.append('<div class="page"><h2>Argireline timeline</h2>' + "".join(strip(n, "argireline", "Subject " + l) for n, l in SUBJ[:3]) + "</div>")

keys = ["wrinkle", "firmness", "texture", "evenness", "realism", "timeline", "score"]
tables = ""
for p, pl in PEP:
    rows = "".join("<tr><td>" + l + "</td>" + "".join(f"<td>{M[p][n]['scores'][k]}</td>" for k in keys)
                   + f"<td>{M[p][n]['series']['w26']['wrinkle']:.0f}%</td><td>{M[p][n]['series']['w26']['lift']:.1f}%</td></tr>" for n, l in SUBJ)
    tables += (f"<h3>{pl}: mean {M[p]['_mean']}</h3><table><tr><th>Subject</th>" + "".join(f"<th>{k}</th>" for k in keys)
               + "<th>crease change</th><th>lift</th></tr>" + rows + "</table>")
vk = ["visible", "realism", "identity", "progression"]
vrows = "".join("<tr><td>" + l + "</td>" + "".join(f"<td>{V['subjects'][n][k]}</td>" for k in vk)
                + f"<td>{sum(V['subjects'][n][k] for k in vk)/4:.1f}</td><td style='text-align:left'>{V['subjects'][n]['note']}</td></tr>" for n, l in SUBJ)
vmean = sum(sum(V['subjects'][n][k] for k in vk) / 4 for n, _ in SUBJ) / len(SUBJ)
VP = V.get("peptides", {})
prow = "".join(f"<tr><td>{pl}</td>" + "".join(f"<td>{min(VP[p][n][k] for n in VP[p])}</td>" for k in vk)
               + f"<td style='text-align:left'>{', '.join(n for n in VP[p] if min(VP[p][n][k] for k in vk) < 9) or '-'}</td></tr>" for p, pl in PEP if p in VP)
ptab = (f"<h3>Vision critic per peptide (min over viewed subjects)</h3><table><tr><th>Peptide</th>{''.join(f'<th>{k}</th>' for k in vk)}<th>below 9</th></tr>{prow}</table>" if VP else "")
pages.append(f"""<div class="page"><h2>Scores</h2>{tables}{ptab}
<h3>Vision critic, collagen 6 months: mean {vmean:.1f}</h3>
<table><tr><th>Subject</th>{''.join(f'<th>{k}</th>' for k in vk)}<th>mean</th><th>note</th></tr>{vrows}</table>
<p>Result: the 9.0 bar is met for subjects A, C and D on both critics. Subjects B (dark skin, scarf over the forehead) and E, F
(30s, few creases) score 7.5 to 8.9; for E and F the wrinkle target is set by the displayed claim, which their skin cannot reach because
little crease energy exists to remove. Open defects: nose tip softens at 100% on A; forehead hair strands over skin are partly removed on C.</p>
<p>Reproduce: tools/facelab/run.sh &lt;facelab binary&gt; &lt;photos dir&gt; &lt;out dir&gt; collagen ghk-cu argireline matrixyl, then
python3 docs/validation/critic.py &lt;photos dir&gt; &lt;out dir&gt; &lt;peptide&gt;.</p></div>""")

html = f"<!doctype html><html><head><meta charset=utf-8><style>{css}</style></head><body>{''.join(pages)}</body></html>"
open("validation.html", "w").write(html)
subprocess.run(["/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", "--headless", "--disable-gpu",
                "--no-pdf-header-footer", f"--print-to-pdf={os.path.abspath('PeptideFace-Validation.pdf')}",
                "file://" + os.path.abspath("validation.html")], check=True, capture_output=True)
print("ok")
