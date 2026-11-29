#!/usr/bin/env python3
"""Build App/Resources/evidence.json from public data.

Uses the pephack clients from github.com/sergeicu/peptide-evidence-hack (MIT,
vendored in ./pephack) against PubMed, ClinicalTrials.gov and openFDA FAERS,
plus the hackathon's local community-wiki and gold-claim files.

For every peptide in App/Resources/peptides.json:
  1. Literature census for the compound (PubMed counts by species and design).
  2. The app's skin claim checked against PubMed with the Track 2 verdict scale
     (rct_supported / human_uncontrolled / animal_only / no_evidence_found).
  3. Human RCTs on the skin claim, fetched with title, journal, year, PMID.
  4. Author concentration of the compound literature (Track 1 metric).
  5. Registered trials on ClinicalTrials.gov and FAERS safety reports (Track 3).
  6. Community-wiki human research score, for contrast with the measured data.

Run:  tools/evidence/.venv/bin/python tools/evidence/build_evidence.py
"""
from __future__ import annotations

import csv
import datetime as dt
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

from pephack import ctgov, openfda, pubmed  # noqa: E402
from pephack.concentration import author_concentration, verdict as conc_verdict  # noqa: E402

ROOT = HERE.parents[1]
OUT = ROOT / "App" / "Resources" / "evidence.json"

SKIN = ('(skin OR wrinkle* OR "skin aging" OR photoaging OR elasticity OR '
        'dermis OR "skin hydration" OR "wound healing")')

# compound query, app claim, FAERS name, community wiki id, hackathon compound name
TARGETS = {
    "collagen": ('"collagen hydrolysate" OR "hydrolyzed collagen" OR "collagen peptides"',
                 "Oral collagen peptides improve skin hydration, elasticity and wrinkles.",
                 "COLLAGEN", None, None),
    "collagen-lmw": ('"low molecular weight collagen"[tiab] OR "collagen tripeptide"[tiab] OR "collagen dipeptide"[tiab]',
                     "Low-molecular-weight collagen peptides improve skin hydration and elasticity.",
                     "COLLAGEN", None, None),
    "ghk-cu": ('GHK-Cu OR "copper tripeptide" OR "copper peptide" OR "glycyl-histidyl-lysine"',
               "GHK-Cu repairs skin and reduces signs of ageing.",
               "GHK-CU", "ghk-cu", "GHK-Cu"),
    "bpc-157": ('BPC-157 OR "BPC 157" OR PL-14736',
                "BPC-157 improves skin repair and appearance.",
                "BPC-157", "bpc-157", "BPC-157"),
    "matrixyl": ('"palmitoyl pentapeptide" OR Matrixyl OR "pal-KTTKS" OR "palmitoyl-KTTKS"',
                 "Palmitoyl pentapeptide-4 reduces wrinkles.",
                 "PALMITOYL PENTAPEPTIDE-4", None, None),
    "matrixyl-3000": ('"palmitoyl tripeptide-1" OR "palmitoyl tetrapeptide-7" OR "Matrixyl 3000" '
                      'OR "palmitoyl oligopeptide"',
                      "Matrixyl 3000 reduces wrinkles and improves firmness.",
                      "PALMITOYL TRIPEPTIDE-1", None, None),
    "argireline": ('argireline OR "acetyl hexapeptide-8" OR "acetyl hexapeptide-3"',
                   "Argireline reduces expression wrinkles.",
                   "ACETYL HEXAPEPTIDE-8", None, None),
    "epitalon": ("epitalon OR epithalon OR epithalamin",
                 "Epitalon reverses skin ageing.",
                 "EPITALON", "epitalon", "Epitalon"),
    "collagen-cream": ('"topical collagen"[tiab] OR "collagen cream"[tiab] OR "collagen creams"[tiab] '
                       'OR "collagen serum"[tiab] OR "collagen-containing cream"[tiab]',
                       "Topical collagen cream rebuilds skin collagen.",
                       "COLLAGEN", None, None),
}

RCT = "Randomized Controlled Trial[pt]"
CT = '(Clinical Trial[pt] OR "Controlled Clinical Trial"[pt])'
HUM = "Humans[Mesh]"
ANI = "Animals[Mesh]"
# Reviews carry the Humans MeSH tag without new human data, so primary-study counts drop them.
REVIEW = "(Review[pt] OR Editorial[pt] OR Comment[pt])"


def q(*parts: str) -> str:
    return " AND ".join(f"({p})" for p in parts)


def census(term: str) -> dict:
    return {
        "total": pubmed.count(term),
        "human": pubmed.count(q(term, HUM)),
        "animal_only": pubmed.count(f"({term}) AND {ANI} NOT {HUM}"),
        "rct": pubmed.count(q(term, RCT)),
        "trials": pubmed.count(q(term, CT)),
        "reviews": pubmed.count(q(term, "Review[pt]")),
        "meta_analyses": pubmed.count(q(term, '(Meta-Analysis[pt] OR "Systematic Review"[pt])')),
    }


def claim_check(term: str) -> dict:
    t = q(term, SKIN)
    c = {
        "query": t,
        "total": pubmed.count(t),
        "human_rct": pubmed.count(q(t, RCT, HUM)),
        "human_trial": pubmed.count(q(t, CT, HUM)),
        "human": pubmed.count(f"({t}) AND {HUM} NOT {REVIEW}"),
        "animal_only": pubmed.count(f"{t} AND {ANI} NOT {HUM}"),
        "meta_analyses": pubmed.count(q(t, '(Meta-Analysis[pt] OR "Systematic Review"[pt])')),
    }
    if c["human_rct"]:
        c["verdict"] = "rct_supported"
    elif c["human"]:
        c["verdict"] = "human_uncontrolled"
    elif c["animal_only"] or c["total"]:
        c["verdict"] = "animal_only"
    else:
        c["verdict"] = "no_evidence_found"
    return c


# Direction of a trial result, read from the abstract's conclusion. Counting RCTs alone cannot
# tell a positive trial from a null one, so every counted RCT is read before it backs a claim.
import re  # noqa: E402

NULL_RX = re.compile(r"\b(no (statistically )?significant|not (statistically )?significant(ly)?|did not (improve|reduce|differ|show)|"
                     r"no (difference|effect|improvement|benefit)|failed to|was not superior|comparable to placebo|"
                     r"no better than)\b", re.I)
POS_RX = re.compile(r"\b(significant(ly)?|improv\w*|reduc\w*|increas\w*|effective|efficac\w*|benefi\w*|superior)\b", re.I)
SKIN_RX = re.compile(r"skin|wrinkle|photoag|elastic|derm|hydrat|wound|collagen|cutaneous|facial|crow", re.I)
VAGUE_RX = re.compile(r"\b(supports?|overall|wellness|general health|optimi[sz]es?)\b", re.I)


def conclusion(abstract: str) -> str:
    m = re.search(r"(CONCLUSIONS?|INTERPRETATION)[:.]?\s*(.*)", abstract, re.S)
    if m:
        return m.group(2)
    sents = re.split(r"(?<=[.!?])\s+", abstract.strip())
    return " ".join(sents[-2:])


def direction(paper) -> str:
    c = conclusion(paper.abstract or "")
    if not c:
        return "unread"
    if NULL_RX.search(c):
        return "null"
    if POS_RX.search(c):
        return "positive"
    return "unclear"


def receipts(ids: list[str]) -> list[dict]:
    out = []
    for p in pubmed.fetch(ids) if ids else []:
        txt = f"{p.title} {p.abstract}"
        out.append({"pmid": p.pmid, "title": p.title.strip(), "journal": p.journal, "year": p.year,
                    "direction": direction(p), "onClaim": bool(SKIN_RX.search(txt)),
                    "finding": conclusion(p.abstract or "")[:280].strip()})
    out.sort(key=lambda r: -(r["year"] or 0))
    return out


def refine(count_verdict: str, recs: list[dict]) -> str:
    """Count verdict, corrected by what the counted RCTs say."""
    if count_verdict != "rct_supported":
        return count_verdict
    on = [r for r in recs if r["onClaim"]]
    if any(r["direction"] == "positive" for r in on):
        return "rct_supported"
    if on and all(r["direction"] == "null" for r in on):
        return "contradicted"
    return "human_uncontrolled"


def classify_gold(g: dict) -> dict:
    """Run the same method on a hackathon gold claim, with no claim-specific tuning."""
    claim, name = g["claim"], g["compound"]
    if VAGUE_RX.search(claim) and not re.search(r"\b(heals?|reduces?|lowers?|increases?|lengthens?|loss|caused?)\b", claim, re.I):
        got, n = "not_a_factual_claim", 0
    else:
        stop = {"humans", "adults", "people", "healthy", "significant", "clinically", "meaningful",
                "naturally", "occurring", "fragment", "protein", "found", "extends", "improves", "which"}
        words = [w for w in re.findall(r"[A-Za-z]{5,}", claim) if w.lower() not in stop
                 and w.lower() not in name.lower()]
        outcome = " OR ".join(f"{w.lower().rstrip('s')}*[tiab]" for w in words[:5])
        term = f'"{name}"[tiab]' + (f" AND ({outcome})" if outcome else "")
        n = pubmed.count(q(term, RCT, HUM))
        human = pubmed.count(f"({term}) AND {HUM} NOT {REVIEW}")
        animal = pubmed.count(f"({term}) AND {ANI} NOT {HUM}")
        if n:
            recs = receipts(pubmed.search(q(term, RCT, HUM), retmax=8))
            for r in recs:
                r["onClaim"] = True
            got = refine("rct_supported", recs)
        elif human:
            got = "human_uncontrolled"
        elif animal:
            got = "animal_only"
        else:
            got = "no_evidence_found"
    return {"id": g["id"], "compound": name, "claim": claim, "expected": g["verdict"], "got": got,
            "humanRCTs": n, "pass": got == g["verdict"], "source": g.get("claim_source"),
            "rationale": g.get("verdict_rationale", "")}


def paper_rows(ids: list[str]) -> list[dict]:
    rows = []
    for p in pubmed.fetch(ids):
        k = p.classify()
        rows.append({"pmid": p.pmid, "title": p.title.strip(), "journal": p.journal,
                     "year": p.year, "species": k["species"], "design": k["design"]})
    rows.sort(key=lambda r: -(r["year"] or 0))
    return rows


def years(papers) -> dict[str, int]:
    out: dict[str, int] = {}
    for p in papers:
        if p.year:
            b = str(p.year // 5 * 5)
            out[b] = out.get(b, 0) + 1
    return dict(sorted(out.items()))


def load_csv(path: Path) -> list[dict]:
    with path.open() as fh:
        return list(csv.DictReader(fh))


def main() -> None:
    peptides = json.loads((ROOT / "App/Resources/peptides.json").read_text())
    wiki = {r["id"]: r for r in load_csv(HERE / "data/community/compounds.csv")}
    hack = {r["name"]: r for r in load_csv(HERE / "data/compounds.csv")}
    gold = [json.loads(l) for l in (HERE / "data/gold/claims.jsonl").read_text().splitlines() if l.strip()]
    sources = load_csv(HERE / "data/community/sources.csv")

    entries = []
    for p in peptides:
        pid = p["id"]
        if pid not in TARGETS:
            continue
        term, claim, faers_name, wiki_id, hack_name = TARGETS[pid]
        print(f"[{pid}] pubmed", flush=True)
        cen = census(term)
        chk = claim_check(term)

        rct_ids = pubmed.search(q(chk["query"], RCT, HUM), retmax=12)
        key_ids = rct_ids or pubmed.search(q(chk["query"], HUM), retmax=6) \
            or pubmed.search(chk["query"], retmax=6)
        key_papers = paper_rows(key_ids)
        recs = receipts(rct_ids)
        chk["countVerdict"] = chk["verdict"]
        chk["verdict"] = refine(chk["verdict"], recs)

        lit_ids = pubmed.search(term, retmax=300)
        lit = pubmed.fetch(lit_ids) if lit_ids else []
        conc = author_concentration(lit) if lit else {"n_papers": 0}
        conc.pop("caveats", None)
        conc["read"] = conc_verdict(conc)

        print(f"[{pid}] ctgov + faers", flush=True)
        try:
            studies = ctgov.search(term.replace('"', ""), max_results=300)
            ct = ctgov.summarise(studies)
            ct.pop("by_status", None)
            skin_trials = [s for s in studies if any(
                w in json.dumps(s).lower() for w in ("skin", "wrinkle", "photoag", "dermal", "elastic"))]
            ct["skin_registered"] = len(skin_trials)
            ct["examples"] = [{
                "nct": s["protocolSection"]["identificationModule"]["nctId"],
                "title": s["protocolSection"]["identificationModule"].get("briefTitle", ""),
                "status": s["protocolSection"].get("statusModule", {}).get("overallStatus", ""),
                "hasResults": bool(s.get("hasResults")),
            } for s in skin_trials[:5]]
        except Exception as e:  # noqa: BLE001
            ct = {"error": str(e)}
        try:
            fa = openfda.summarise(faers_name)
            fa["top_reactions"] = [{"term": r.get("term"), "count": r.get("count")}
                                   for r in fa.get("top_reactions", [])[:6]]
        except Exception as e:  # noqa: BLE001
            fa = {"error": str(e), "faers_reports": 0, "has_fda_label": False}

        w = wiki.get(wiki_id or "", {})
        entries.append({
            "id": pid,
            "claim": claim,
            "compoundQuery": term,
            "census": cen,
            "claimCheck": chk,
            "keyPapers": key_papers,
            "receipts": recs,
            "decades": years(lit),
            "concentration": {k: conc.get(k) for k in (
                "n_papers", "top_author", "top_author_share", "distinct_last_authors",
                "share_independent_of_top_author", "n_groups", "read")},
            "trials": ct,
            "safety": fa,
            "community": {
                "humanResearchScore": int(w["human_research_score"]) if w.get("human_research_score") else None,
                "tier": w.get("tier"),
                "references": int(w["n_references"]) if w.get("n_references") else None,
            },
            "hackathon": {
                "statusHypothesis": hack.get(hack_name or "", {}).get("status_hypothesis"),
                "notes": hack.get(hack_name or "", {}).get("notes"),
                "goldClaims": [{"claim": g["claim"], "verdict": g["verdict"],
                                "rationale": g["verdict_rationale"]}
                               for g in gold if g["compound"] == hack_name],
            },
        })

    # Controls: the pipeline must call approved drugs rct_supported, else it is broken.
    controls = []
    for g in gold:
        if g.get("claim_source") != "control":
            continue
        n = pubmed.count(q(g["compound"], RCT, HUM))
        got = "rct_supported" if n else "no_evidence_found"
        controls.append({"compound": g["compound"], "claim": g["claim"], "expected": g["verdict"],
                         "got": got, "humanRCTs": n, "pass": got == g["verdict"]})

    print("[benchmark] gold claims", flush=True)
    bench = [classify_gold(g) for g in gold]

    social = sum(int(s["times_cited"]) for s in sources if s["kind"] in ("video", "social"))
    study = sum(int(s["times_cited"]) for s in sources if s["kind"] not in ("video", "social"))

    out = {
        "generatedAt": dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%MZ"),
        "dataset": "github.com/sergeicu/peptide-evidence-hack",
        "sources": [
            {"name": "PubMed", "what": "~37M papers, MeSH species and design tags", "url": "https://pubmed.ncbi.nlm.nih.gov"},
            {"name": "ClinicalTrials.gov", "what": "Registered human trials and posted results", "url": "https://clinicaltrials.gov"},
            {"name": "openFDA FAERS", "what": "US adverse event reports and drug labels", "url": "https://open.fda.gov"},
            {"name": "Community wiki", "what": "48 peptides rated by the California Peptide Club wiki", "url": "https://californiapeptide.club/wiki"},
        ],
        "skinTerms": SKIN,
        "controls": controls,
        "benchmark": bench,
        "communityCitations": {"socialOrVideo": social, "studyOrOther": study},
        "peptides": entries,
    }
    OUT.write_text(json.dumps(out, indent=1, ensure_ascii=False))
    print(f"wrote {OUT} ({len(entries)} peptides, controls {sum(c['pass'] for c in controls)}/{len(controls)})")


if __name__ == "__main__":
    main()
