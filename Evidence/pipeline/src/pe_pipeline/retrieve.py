"""Run a claim's searches and write an auditable retrieval snapshot.

A snapshot records exactly what was asked, when, what came back, and what
failed. Retrieval status is reported separately from any scientific
assessment:

    completed  every search succeeded, every record was fetched, nothing truncated
    partial    something succeeded but a search/fetch failed or results were truncated
    failed     no search succeeded

"failed" and "partial" are operational states. They must never be read as
"no evidence exists".
"""
from __future__ import annotations

import datetime as dt
import json
from pathlib import Path
from typing import Any, Callable

from . import SNAPSHOT_DIR, STARTER_COMMIT, __version__
from . import sources

SNAPSHOT_SCHEMA = "pe.retrieval-snapshot/1"
FULLTEXT_DESIGNS = {"Randomized Controlled Trial", "Clinical Trial", "Controlled Clinical Trial",
                    "Meta-Analysis", "Systematic Review"}


def overall_status(results: list[sources.SearchResult], problems: list[dict[str, Any]]) -> str:
    completed = [r for r in results if r.status == "completed"]
    if not completed:
        return "failed"
    if len(completed) < len(results) or problems or any(r.truncated for r in completed):
        return "partial"
    return "completed"


def dedupe_publications(pubmed: dict[str, dict[str, Any]],
                        epmc: dict[str, dict[str, Any]]) -> list[dict[str, Any]]:
    """Collapse records that describe the same publication across databases.

    Keys, in order of trust: PMID, then DOI (case-insensitive), then PMCID.
    Europe PMC usually re-indexes the PubMed record; preprints (source PPR) keep
    their own entry unless they share a DOI with a journal version.
    """
    pubs: list[dict[str, Any]] = []
    by_key: dict[str, dict[str, Any]] = {}

    def keys(pmid: str | None, doi: str | None, pmcid: str | None) -> list[str]:
        out = []
        if pmid:
            out.append(f"pmid:{pmid}")
        if doi:
            out.append(f"doi:{doi.lower()}")
        if pmcid:
            out.append(f"pmcid:{pmcid.upper()}")
        return out

    def attach(entry_keys: list[str], ref: str) -> None:
        existing = next((by_key[k] for k in entry_keys if k in by_key), None)
        if existing is None:
            existing = {"keys": [], "records": []}
            pubs.append(existing)
        existing["records"].append(ref)
        for k in entry_keys:
            if k not in existing["keys"]:
                existing["keys"].append(k)
            by_key[k] = existing

    for pmid, rec in pubmed.items():
        attach(keys(pmid, rec.get("doi") or None, rec.get("pmcid")), f"pubmed:{pmid}")
    for ref, rec in epmc.items():
        attach(keys(rec.get("pmid"), rec.get("doi"), rec.get("pmcid")), f"europepmc:{ref}")
    for p in pubs:
        p["duplicateRecords"] = len(p["records"]) - 1
    return pubs


def link_registrations(pubmed: dict[str, dict[str, Any]],
                       ctgov: dict[str, dict[str, Any]]) -> dict[str, list[str]]:
    """NCT id -> PMIDs whose PubMed record cites that registration."""
    links: dict[str, list[str]] = {}
    for pmid, rec in pubmed.items():
        for nct in rec.get("registryIds", []):
            links.setdefault(nct, []).append(pmid)
    return {nct: sorted(pmids) for nct, pmids in sorted(links.items())}


def retrieve_claim(claim: dict[str, Any], *, now: Callable[[], dt.datetime] | None = None,
                   fetch_fulltext: bool = True) -> dict[str, Any]:
    spec = claim.get("searches")
    if not spec:
        raise ValueError(f"claim {claim['id']} defines no searches")
    clock = now or (lambda: dt.datetime.now(dt.timezone.utc))
    started = clock()
    results: list[sources.SearchResult] = []
    problems: list[dict[str, Any]] = []
    auxiliary: list[dict[str, Any]] = []

    pm = sources.pubmed_search(spec["pubmed"]["query"], spec["pubmed"]["retmax"])
    results.append(pm)
    pubmed_records: dict[str, dict[str, Any]] = {}
    if pm.status == "completed" and pm.ids:
        fetched = sources.pubmed_fetch(pm.ids)
        pubmed_records = fetched.records
        problems.extend({"source": "pubmed", **p} for p in fetched.problems)

    ep, epmc_records = sources.europepmc_search(spec["europepmc"]["query"], spec["europepmc"]["maxResults"])
    results.append(ep)

    ct, ct_records = sources.ctgov_search(spec["clinicaltrials"]["intervention"],
                                          spec["clinicaltrials"]["outcome"],
                                          spec["clinicaltrials"]["maxResults"])
    results.append(ct)

    fulltext: dict[str, dict[str, Any]] = {}
    if fetch_fulltext:
        open_access = {r["pmcid"] for r in epmc_records.values() if r.get("pmcid") and r.get("isOpenAccess")}
        for pmid, rec in sorted(pubmed_records.items()):
            pmcid = rec.get("pmcid")
            if not pmcid or pmcid not in open_access:
                continue
            if not FULLTEXT_DESIGNS.intersection(rec.get("publication_types", [])):
                continue
            got = sources.europepmc_funding_sections(pmcid)
            fulltext[pmcid] = {"pmid": pmid, **got}
            if got["status"] != "completed":
                auxiliary.append({"source": "europepmc-fulltext", "id": pmcid, "error": got["error"]})

    return {
        "schema": SNAPSHOT_SCHEMA,
        "claimId": claim["id"],
        "retrievedAt": started.isoformat(timespec="seconds").replace("+00:00", "Z"),
        "tool": {"name": "pe_pipeline", "version": __version__, "starterCommit": STARTER_COMMIT},
        "status": overall_status(results, problems),
        "searches": [r.to_json() for r in results],
        "problems": problems,
        "auxiliaryProblems": auxiliary,
        "records": {
            "pubmed": pubmed_records,
            "europepmc": epmc_records,
            "clinicaltrials": ct_records,
            "fulltext": fulltext,
        },
        "publications": dedupe_publications(pubmed_records, epmc_records),
        "registryLinks": link_registrations(pubmed_records, ct_records),
    }


def snapshot_path(claim_id: str, directory: Path = SNAPSHOT_DIR) -> Path:
    return directory / f"{claim_id}.json"


def write_snapshot(snapshot: dict[str, Any], directory: Path = SNAPSHOT_DIR) -> Path:
    directory.mkdir(parents=True, exist_ok=True)
    path = snapshot_path(snapshot["claimId"], directory)
    path.write_text(json.dumps(snapshot, indent=1, sort_keys=True, ensure_ascii=False) + "\n")
    return path


def load_snapshot(claim_id: str, directory: Path = SNAPSHOT_DIR) -> dict[str, Any] | None:
    path = snapshot_path(claim_id, directory)
    if not path.exists():
        return None
    return json.loads(path.read_text())
