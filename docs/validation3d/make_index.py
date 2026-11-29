#!/usr/bin/env python3
"""Builds index.html from critic3d_<pid>.json and the renders in this folder."""
import json, os, html
D = os.path.dirname(os.path.abspath(__file__))
PIDS = ["ghk-cu", "matrixyl", "argireline", "bpc-157"]
reps = {p: json.load(open(f"{D}/critic3d_{p}.json")) for p in PIDS if os.path.exists(f"{D}/critic3d_{p}.json")}
names = sorted({s["subject"] for r in reps.values() for s in r["subjects"]})
def cell(c):
    v = c["pass"]
    return '<td class="%s">%s</td>' % ({True: "p", False: "f", None: "n"}[v], {True: "pass", False: "FAIL", None: "n/a"}[v])
h = ["<!doctype html><meta charset=utf-8><title>3D face validation</title><style>body{font:13px system-ui;background:#111;color:#ddd;margin:16px}",
     "img{width:200px;height:200px;object-fit:cover;vertical-align:top}.row{display:flex;gap:4px;flex-wrap:wrap;margin:6px 0}",
     "table{border-collapse:collapse;margin:6px 0}td,th{border:1px solid #333;padding:3px 8px;text-align:left}.p{color:#6c6}.f{color:#f66}.n{color:#888}",
     "h2{margin-top:28px}small{color:#999}</style><h1>3D face validation</h1>"]
for n in names:
    h.append(f"<h2>{n}</h2><div class=row><img src='{n}_crop.jpg'><img src='{n}_3d_front.png'><img src='{n}_3d_34.png'></div>")
    for p, r in reps.items():
        s = next((x for x in r["subjects"] if x["subject"] == n), None)
        if not s: continue
        h.append(f"<div class=row><small>{p}</small>" + "".join(f"<img src='{n}_{p}_3d_w{w}.png' title='w{w}'>" for w in (2, 4, 13, 26)) + "</div>")
        h.append("<table><tr>" + "".join(f"<th>{html.escape(k)}</th>" for k in s["checks"]) + "<th>overall</th></tr><tr>" +
                 "".join(cell(c) for c in s["checks"].values()) + cell({"pass": s["pass"]}) + "</tr><tr>" +
                 "".join("<td><small>%s</small></td>" % html.escape(", ".join(f"{k}={v:.3g}" for k, v in c.items() if isinstance(v, float))) for c in s["checks"].values()) + "<td></td></tr></table>")
open(f"{D}/index.html", "w").write("".join(h))
print("index.html", len(names), "subjects")
