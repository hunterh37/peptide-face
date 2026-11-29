"""Build the versioned, offline evidence bundle the app and CLI read.

The build is deterministic: the same claims, endpoints, snapshots and curation
always produce byte-identical output, so `pe-pipeline check` can tell when the
committed bundle is stale. Nothing here performs scientific assessment; the
deterministic assessment runs in Swift (PeptideEvidence.LiteratureAssessor) so
the phone and the CLI apply the same rules.
"""
from __future__ import annotations

import hashlib
import json
from pathlib import Path
from typing import Any

from . import BUNDLE_PATH, CURATION_DIR, DATA_DIR, SNAPSHOT_DIR, STARTER_COMMIT, __version__
from .retrieve import load_snapshot
from .validate import ValidationReport, validate_study

BUNDLE_SCHEMA_VERSION = "1.0.0"
TRIAL_TYPES = {"Randomized Controlled Trial", "Clinical Trial", "Controlled Clinical Trial"}
UNIT_DAYS = {"day": 1, "week": 7, "month": 30}
# Claim-level curation state, shipped in the bundle. "not_started": records were retrieved but
# none has been extracted or reviewed, so the app reports "not assessed" (never "no evidence").
# "curated": extractions exist and the assessment rules apply. Without an explicit value a claim
# is "curated" only if data/curation/<id>.json exists.
CURATION_STATES = ("not_started", "curated")

NOTICE = (
    "Public research summaries prepared for a hackathon prototype. Not medical advice. "
    "Study extractions were proposed by an AI assistant from PubMed abstracts and open-access "
    "funding statements, then checked mechanically: every quote must appear verbatim in the "
    "retrieved source and every reported number must appear in its quote. No human has reviewed "
    "these extractions yet (extraction.humanReviewed=false)."
)


def _load_json(path: Path) -> Any:
    return json.loads(path.read_text())


def _citation(rec: dict[str, Any]) -> str:
    authors = rec.get("authors") or []
    lead = authors[0] if authors else "Anonymous"
    etal = " et al." if len(authors) > 1 else ""
    return f"{lead}{etal} {rec.get('journal', '').strip()}. {rec.get('year') or 'n.d.'}"


def _identifiers(pmid: str, rec: dict[str, Any], registry: list[str]) -> list[dict[str, str]]:
    ids = [{"kind": "pmid", "value": pmid, "url": f"https://pubmed.ncbi.nlm.nih.gov/{pmid}/"}]
    if rec.get("doi"):
        ids.append({"kind": "doi", "value": rec["doi"], "url": f"https://doi.org/{rec['doi']}"})
    if rec.get("pmcid"):
        ids.append({"kind": "pmcid", "value": rec["pmcid"],
                    "url": f"https://europepmc.org/article/PMC/{rec['pmcid']}"})
    for nct in registry:
        ids.append({"kind": "nct", "value": nct, "url": f"https://clinicaltrials.gov/study/{nct}"})
    return ids


def _passages(study: dict[str, Any]) -> list[dict[str, Any]]:
    out = []
    for fieldname, entry in sorted(study.get("evidence", {}).items()):
        for e in (entry if isinstance(entry, list) else [entry]):
            if isinstance(e, str):
                e = {"quote": e}
            out.append({
                "field": fieldname,
                "quote": e["quote"],
                "location": {"kind": e.get("kind", "pubmed_abstract"), "id": e.get("id", study["pmid"])},
            })
    return out


def study_record(study: dict[str, Any], snapshot: dict[str, Any]) -> dict[str, Any]:
    pmid = study["pmid"]
    rec = snapshot["records"]["pubmed"][pmid]
    dur = study.get("duration")
    duration = None
    if dur:
        duration = {
            "reportedValue": dur["value"],
            "reportedUnit": dur["unit"],
            "days": int(round(dur["value"] * UNIT_DAYS[dur["unit"]])),
            "daysComputedByPipeline": dur["unit"] != "day",
        }
    iv = study["intervention"]
    return {
        "id": study["id"],
        "citation": _citation(rec),
        "title": rec.get("title", ""),
        "year": rec.get("year"),
        "journal": rec.get("journal", ""),
        "identifiers": _identifiers(pmid, rec, study.get("registryIds", [])),
        "design": study["design"],
        "species": study["species"],
        "blinding": study.get("blinding"),
        "resultsAvailable": study.get("resultsAvailable", True),
        "population": {
            "description": study["population"].get("description", ""),
            "sex": study["population"].get("sex", "not_reported"),
            "ageMin": study["population"].get("ageMin"),
            "ageMax": study["population"].get("ageMax"),
            "healthStatus": study["population"].get("healthStatus", "not_reported"),
            "n": study["population"].get("n"),
        },
        "intervention": {
            "substanceId": iv["substanceId"],
            "formulation": iv["formulation"],
            "route": iv["route"],
            "productName": iv.get("productName"),
            "dose": iv.get("dose"),
            "coInterventions": iv.get("coInterventions", []),
        },
        "comparator": study["comparator"],
        "duration": duration,
        "outcomes": [
            {
                "endpointId": o["endpointId"],
                "measure": o.get("measure", ""),
                "method": o.get("method"),
                "direction": o["direction"],
                "comparison": o["comparison"],
                "nullIsInformative": bool(o.get("nullIsInformative", False)),
                "resultSummary": o.get("resultSummary", ""),
                "effect": o.get("effect"),
                "subgroup": o.get("subgroup"),
            }
            for o in study["outcomes"]
        ],
        "funding": {
            "industryInvolvement": study.get("funding", {}).get("industryInvolvement", "not_reported"),
            "statement": study.get("funding", {}).get("statement"),
        },
        "riskOfBias": {
            "status": study.get("riskOfBias", {}).get("status", "not_assessed"),
            "statement": study.get("riskOfBias", {}).get("statement"),
        },
        "limitations": [
            {"text": t["text"], "origin": t.get("origin", "pipeline")} for t in study.get("limitations", [])
        ],
        "supportingPassages": _passages(study),
        "extraction": {
            "method": "assistant_proposed_from_abstract",
            "quoteCheck": "passed",
            "humanReviewed": False,
            "reviewedBy": None,
        },
    }


def _retrieval_summary(snapshot: dict[str, Any] | None) -> dict[str, Any]:
    if snapshot is None:
        return {"status": "not_performed", "retrievedAt": None, "searches": [], "problems": []}
    problems = [f"{p.get('source', '')}: {p.get('kind', '')}: {p.get('error', '')}" for p in snapshot["problems"]]
    return {
        "status": snapshot["status"],
        "retrievedAt": snapshot["retrievedAt"],
        "searches": [
            {
                "source": s["source"],
                "parameters": {k: str(v) for k, v in s["parameters"].items()},
                "status": s["status"],
                "hitCount": s["hitCount"],
                "retrievedCount": s["retrievedCount"],
                "truncated": s["truncated"],
                "error": s["error"],
            }
            for s in snapshot["searches"]
        ],
        "problems": problems,
    }


SYNTHESIS_TYPES = {"Meta-Analysis", "Systematic Review"}


def _coverage(snapshot: dict[str, Any], curated: set[str], excluded: set[str],
              curation_state: str = "curated") -> dict[str, Any]:
    pubmed = snapshot["records"]["pubmed"]
    trials = sorted(p for p, r in pubmed.items() if TRIAL_TYPES & set(r.get("publication_types", [])))
    syntheses = sorted(p for p, r in pubmed.items() if SYNTHESIS_TYPES & set(r.get("publication_types", [])))
    uncurated = [f"PMID:{p}" for p in trials if p not in curated and p not in excluded]
    uncurated_syn = [f"PMID:{p}" for p in syntheses if p not in curated and p not in excluded]
    epmc_only: dict[str, int] = {}
    for pub in snapshot["publications"]:
        if all(r.startswith("europepmc:") for r in pub["records"]):
            src = pub["records"][0].split(":")[1]
            epmc_only[src] = epmc_only.get(src, 0) + 1
    note = (
        f"{len(curated)} of {len(pubmed)} retrieved PubMed records were extracted in detail. "
        f"{len(uncurated)} trial records and {len(uncurated_syn)} reviews were retrieved but not "
        "extracted. The assessment covers the extracted studies only: a documented sample of the "
        "literature, not a full systematic review. Europe PMC records not indexed in PubMed "
        "(patents, agricultural records, preprints) were not extracted."
    )
    if curation_state == "not_started":
        note = (
            f"Curation has not started: none of the {len(pubmed)} retrieved PubMed records "
            f"({len(uncurated)} trial records and {len(uncurated_syn)} reviews among them) or the "
            "Europe PMC-only records has been extracted or reviewed, so no study result is reported "
            "for this claim yet."
        )
    return {
        "retrievedPublications": len(snapshot["publications"]),
        "pubmedRecords": len(pubmed),
        "humanTrialRecords": len(trials),
        "curatedStudies": len(curated),
        "screenedOut": len(excluded),
        "uncuratedTrialRecords": uncurated,
        "uncuratedSynthesisRecords": uncurated_syn,
        "europePmcOnlyRecordsBySource": dict(sorted(epmc_only.items())),
        "note": note,
    }


def _registrations(snapshot: dict[str, Any], studies: list[dict[str, Any]]) -> dict[str, Any]:
    ct = snapshot["records"]["clinicaltrials"]
    linked = []
    for s in studies:
        for nct in s.get("registryIds", []):
            linked.append({"nctId": nct, "studyId": s["id"],
                           "postedResultsOnRegistry": bool(ct.get(nct, {}).get("hasResults", False)),
                           "foundByRegistrySearch": nct in ct})
    possibly = []
    for nct, r in sorted(ct.items()):
        names = " ".join((i.get("name") or "") for i in r.get("interventions", [])).lower()
        types = {i.get("type") for i in r.get("interventions", [])}
        if "collagen" in names and "DIETARY_SUPPLEMENT" in types:
            possibly.append({"nctId": nct, "title": r.get("title"), "overallStatus": r.get("overallStatus"),
                             "hasResults": r.get("hasResults", False)})
    return {
        "matched": len(ct),
        "withPostedResults": sum(1 for r in ct.values() if r.get("hasResults")),
        "linkedToCuratedStudies": sorted(linked, key=lambda x: x["nctId"]),
        "possiblyRelevant": possibly,
        "note": ("Registrations are listed to show what was studied, not what was found. A registration "
                 "without posted or published results is never counted as evidence."),
    }


def _curation_state(claim: dict[str, Any], has_file: bool, curation: dict[str, Any],
                    report: ValidationReport) -> str:
    """The claim's curation state; contradictions between claims.json and data/curation/ are errors."""
    cid = claim["id"]
    state = claim.get("curation") or ("curated" if has_file else "not_started")
    if state not in CURATION_STATES:
        report.error(f"claim {cid}", f"unknown curation state {state!r} (expected one of {', '.join(CURATION_STATES)})")
    elif state == "not_started" and (curation.get("studies") or curation.get("excluded")):
        report.error(f"claim {cid}", f"curation is 'not_started' but data/curation/{cid}.json has extractions or "
                                     "exclusions; set \"curation\": \"curated\"")
    elif state == "curated" and not has_file:
        # Zero studies would read as "no relevant evidence found" after a completed search.
        report.error(f"claim {cid}", f"curation is 'curated' but data/curation/{cid}.json does not exist")
    return state


def canonical(obj: Any) -> str:
    return json.dumps(obj, sort_keys=True, ensure_ascii=False, separators=(",", ":"))


def build_bundle(*, write: bool, bundle_version: str | None = None,
                 data_dir: Path = DATA_DIR, snapshot_dir: Path = SNAPSHOT_DIR,
                 curation_dir: Path = CURATION_DIR, out_path: Path = BUNDLE_PATH
                 ) -> tuple[dict[str, Any], ValidationReport]:
    report = ValidationReport()
    claims_doc = _load_json(data_dir / "claims.json")
    endpoints_doc = _load_json(data_dir / "endpoints.json")
    endpoint_ids = {e["id"] for e in endpoints_doc["endpoints"]}

    bundle_claims: list[dict[str, Any]] = []
    bundle_studies: dict[str, dict[str, Any]] = {}
    pmid_owner: dict[str, str] = {}
    retrieved_dates: list[str] = []

    for claim in claims_doc["claims"]:
        cid = claim["id"]
        if claim.get("endpoint") and claim["endpoint"]["endpointId"] not in endpoint_ids:
            report.error(f"claim {cid}", f"unknown endpoint {claim['endpoint']['endpointId']}")
        snapshot = load_snapshot(cid, snapshot_dir) if claim.get("searches") else None
        if claim.get("assessable") and claim.get("searches") and snapshot is None:
            report.warn(f"claim {cid}", "no retrieval snapshot; the app will report 'not assessed'")
        if snapshot:
            retrieved_dates.append(snapshot["retrievedAt"])
        curation_path = curation_dir / f"{cid}.json"
        curation = _load_json(curation_path) if curation_path.exists() else {"studies": [], "excluded": []}
        curation_state = _curation_state(claim, curation_path.exists(), curation, report)
        if curation_state == "not_started" and claim.get("assessable") and snapshot is not None:
            report.warn(f"claim {cid}", f"curation not started ({len(snapshot['records']['pubmed'])} PubMed "
                                        "records retrieved, none extracted); the app will report 'not assessed'")
        study_ids: list[str] = []
        for study in curation.get("studies", []):
            if snapshot is None:
                report.error(f"study {study.get('id')}", "curation exists but the claim has no snapshot")
                continue
            before = len([i for i in report.issues if i.severity == "error"])
            validate_study(study, snapshot, report)
            if len([i for i in report.issues if i.severity == "error"]) > before:
                continue  # never ship an extraction that failed validation
            owner = pmid_owner.get(study["pmid"])
            if owner and owner != study["id"]:
                report.error(f"study {study['id']}", f"PMID {study['pmid']} already belongs to study {owner} "
                                                     "(one publication, one study record)")
                continue
            pmid_owner[study["pmid"]] = study["id"]
            for o in study["outcomes"]:
                if o["endpointId"] not in endpoint_ids:
                    report.error(f"study {study['id']}", f"unknown endpoint {o['endpointId']}")
            bundle_studies[study["id"]] = study_record(study, snapshot)
            study_ids.append(study["id"])
        excluded = [{"id": f"PMID:{x['pmid']}", "reason": x["reason"]} for x in curation.get("excluded", [])]
        entry: dict[str, Any] = {
            "id": cid,
            "text": claim["text"],
            "compound": claim["compound"],
            "endpoint": claim.get("endpoint"),
            "population": claim.get("population"),
            "timeHorizon": claim.get("timeHorizon"),
            "assessable": bool(claim.get("assessable")),
            "vaguenessReasons": claim.get("vaguenessReasons", []),
            "isSynthetic": bool(claim.get("isSynthetic")),
            "curation": curation_state,
            "retrieval": _retrieval_summary(snapshot),
            "studyIds": study_ids,
            "excludedRecords": excluded,
            "coverage": None,
            "registrations": None,
        }
        if snapshot:
            curated_pmids = {s["pmid"] for s in curation.get("studies", [])}
            entry["coverage"] = _coverage(snapshot, curated_pmids, {x["pmid"] for x in curation.get("excluded", [])},
                                          curation_state)
            entry["registrations"] = _registrations(snapshot, curation.get("studies", []))
        bundle_claims.append(entry)

    generated_at = max(retrieved_dates) if retrieved_dates else "1970-01-01T00:00:00Z"
    bundle: dict[str, Any] = {
        "schemaVersion": BUNDLE_SCHEMA_VERSION,
        "generatedAt": generated_at,
        "generator": {"name": "pe_pipeline", "version": __version__, "starterCommit": STARTER_COMMIT},
        "notice": NOTICE,
        "endpoints": endpoints_doc["endpoints"],
        "claims": bundle_claims,
        "studies": [bundle_studies[k] for k in sorted(bundle_studies)],
    }
    digest = hashlib.sha256(canonical(bundle).encode()).hexdigest()
    bundle["contentHash"] = f"sha256:{digest}"
    bundle["bundleVersion"] = bundle_version or f"{generated_at[:10]}.{digest[:8]}"
    text = json.dumps(bundle, indent=1, sort_keys=True, ensure_ascii=False) + "\n"

    if write:
        if report.ok:
            out_path.parent.mkdir(parents=True, exist_ok=True)
            out_path.write_text(text)
    else:
        if not report.ok:
            pass  # a staleness verdict needs a fully validated rebuild; the errors above come first
        elif out_path.exists():
            committed = _load_json(out_path)
            if committed.get("contentHash") != bundle["contentHash"]:
                report.error("bundle", f"{out_path.name} is stale (content hash differs); run `pe-pipeline build`")
        else:
            report.warn("bundle", f"{out_path} does not exist yet; run `pe-pipeline build`")
    return bundle, report
