"""Failure-preserving wrappers around the hackathon starter's clients (pephack).

What is reused from the starter (pinned commit, see pyproject.toml):
  - pephack.http.get: caching, polite throttling, retries, ApiError on failure
  - pephack.pubmed: esearch/count, efetch XML parsing, MeSH species/design classify()
  - pephack.europepmc: cursor-paged search and hit counts
  - pephack.ctgov.BASE (the v2 API); the starter's search() only exposes query.term,
    so registry searches call pephack.http.get with query.intr/query.outc directly.

What is deliberately NOT reused:
  - tracks/2_claim_to_source/solution.py turns any exception into
    "no_evidence_found". Here a failed request is recorded as a failure and the
    claim's retrieval status becomes "failed" or "partial". It never becomes an
    empty result and never becomes a scientific verdict.
  - the count-only Track 2 baseline (publication counts are not evidence).
  - offline mode (one fixture for every query) - see ensure_live_mode().
"""
from __future__ import annotations

import re
import xml.etree.ElementTree as ET
from dataclasses import asdict, dataclass, field
from typing import Any

import requests

from . import ensure_live_mode  # noqa: F401  (also sets PEPHACK_CACHE first)
from pephack import ctgov as _ctgov
from pephack import europepmc as _epmc
from pephack import http as _http
from pephack import pubmed as _pubmed

# Anything in here means "we could not find out", not "there is nothing".
RETRIEVAL_ERRORS: tuple[type[BaseException], ...] = (
    _http.ApiError,
    requests.RequestException,
    ET.ParseError,
    ValueError,
    KeyError,
    TypeError,
    AttributeError,
)

NCT_RE = re.compile(r"\bNCT\d{8}\b")

CTGOV_FIELDS = [
    "NCTId", "BriefTitle", "OverallStatus", "StudyType", "Phase", "EnrollmentCount",
    "StartDate", "CompletionDate", "HasResults", "InterventionName", "InterventionType",
    "Condition", "PrimaryOutcomeMeasure", "LeadSponsorName", "LeadSponsorClass",
    "DesignAllocation", "DesignMasking",
]


def describe_error(exc: BaseException) -> str:
    return f"{type(exc).__name__}: {str(exc)[:400]}"


@dataclass
class SearchResult:
    source: str
    parameters: dict[str, Any]
    status: str  # "completed" | "failed"
    hit_count: int | None = None
    ids: list[str] = field(default_factory=list)
    truncated: bool = False
    error: str | None = None

    def to_json(self) -> dict[str, Any]:
        d = asdict(self)
        d["retrievedCount"] = len(self.ids)
        d["hitCount"] = d.pop("hit_count")
        return d


# --------------------------------------------------------------------------- PubMed

def pubmed_search(term: str, retmax: int) -> SearchResult:
    ensure_live_mode()
    params = {"term": term, "retmax": retmax}
    try:
        total = _pubmed.count(term)
        ids = _pubmed.search(term, retmax=retmax)
    except RETRIEVAL_ERRORS as exc:
        return SearchResult("pubmed", params, "failed", error=describe_error(exc))
    return SearchResult("pubmed", params, "completed", hit_count=total, ids=list(ids),
                        truncated=total > len(ids))


def _text(node: ET.Element | None) -> str:
    # Identical to pephack.pubmed._text so quotes validate against the same strings.
    if node is None:
        return ""
    return "".join(node.itertext()).strip()


def _pubmed_extras(xml_text: str) -> dict[str, dict[str, Any]]:
    """Fields pephack.pubmed.Paper does not carry: ids, registry links, grants,
    conflict-of-interest statements, labelled abstract sections, corrections."""
    out: dict[str, dict[str, Any]] = {}
    root = ET.fromstring(xml_text)
    for art in root.findall(".//PubmedArticle"):
        medline = art.find("MedlineCitation")
        if medline is None:
            continue
        pmid = _text(medline.find("PMID"))
        article = medline.find("Article")
        ids = {a.get("IdType"): _text(a) for a in art.findall("PubmedData/ArticleIdList/ArticleId")}
        registry: set[str] = set()
        for bank in (article.findall("DataBankList/DataBank") if article is not None else []):
            if "clinicaltrials" in _text(bank.find("DataBankName")).lower():
                registry.update(_text(n) for n in bank.findall("AccessionNumberList/AccessionNumber"))
        sections = []
        if article is not None:
            for seg in article.findall(".//Abstract/AbstractText"):
                sections.append({"label": seg.get("Label") or "", "text": _text(seg)})
        abstract_text = " ".join(s["text"] for s in sections)
        registry.update(NCT_RE.findall(abstract_text))
        corrections = [
            {"type": c.get("RefType", ""), "ref": _text(c.find("RefSource"))}
            for c in medline.findall("CommentsCorrectionsList/CommentsCorrections")
            if c.get("RefType") in {"RetractionIn", "ExpressionOfConcernIn", "ErratumIn"}
        ]
        pub_types = [_text(p) for p in article.findall(".//PublicationType")] if article is not None else []
        out[pmid] = {
            "pmcid": ids.get("pmc") or None,
            "abstractSections": sections,
            "registryIds": sorted(x for x in registry if NCT_RE.fullmatch(x)),
            "grants": [
                {"id": _text(g.find("GrantID")) or None, "agency": _text(g.find("Agency")) or None,
                 "country": _text(g.find("Country")) or None}
                for g in (article.findall("GrantList/Grant") if article is not None else [])
            ],
            "coiStatement": _text(medline.find("CoiStatement")) or None,
            "language": [_text(lang) for lang in article.findall("Language")] if article is not None else [],
            "corrections": corrections,
            "retracted": "Retracted Publication" in pub_types
                          or any(c["type"] == "RetractionIn" for c in corrections),
        }
    return out


@dataclass
class FetchResult:
    records: dict[str, dict[str, Any]]
    problems: list[dict[str, Any]]  # batches that failed or ids that did not come back


def pubmed_fetch(pmids: list[str], batch: int = 100) -> FetchResult:
    """Full PubMed records. A failed batch is reported, not dropped silently."""
    ensure_live_mode()
    records: dict[str, dict[str, Any]] = {}
    problems: list[dict[str, Any]] = []
    for i in range(0, len(pmids), batch):
        chunk = pmids[i:i + batch]
        try:
            xml_text = _http.get(
                f"{_pubmed.BASE}/efetch.fcgi",
                params={"db": "pubmed", "id": ",".join(chunk), "retmode": "xml", **_pubmed._key()},
                parse="text",
            )
            papers = _pubmed.parse_efetch(xml_text)
            extras = _pubmed_extras(xml_text)
        except RETRIEVAL_ERRORS as exc:
            problems.append({"kind": "batch_failed", "ids": chunk, "error": describe_error(exc)})
            continue
        for p in papers:
            rec = p.to_dict()
            rec.pop("affiliations", None)  # not needed downstream; keeps snapshots small
            rec.update(extras.get(p.pmid, {}))
            records[p.pmid] = rec
        missing = [x for x in chunk if x not in records]
        if missing:
            problems.append({"kind": "not_returned", "ids": missing,
                             "error": "efetch returned no record for these ids"})
    return FetchResult(records, problems)


# ----------------------------------------------------------------------- Europe PMC

def _slim_epmc(rec: dict[str, Any]) -> dict[str, Any]:
    return {
        "id": rec.get("id"),
        "source": rec.get("source"),  # MED, PMC, PPR (preprint), ...
        "pmid": rec.get("pmid"),
        "pmcid": rec.get("pmcid"),
        "doi": rec.get("doi"),
        "title": rec.get("title"),
        "pubYear": rec.get("pubYear"),
        "journal": (rec.get("journalInfo") or {}).get("journal", {}).get("title"),
        "isOpenAccess": rec.get("isOpenAccess") == "Y",
        "pubTypes": (rec.get("pubTypeList") or {}).get("pubType", []),
        "isPreprint": rec.get("source") == "PPR",
    }


def europepmc_search(query: str, max_results: int) -> tuple[SearchResult, dict[str, dict[str, Any]]]:
    ensure_live_mode()
    params = {"query": query, "maxResults": max_results, "resultType": "core"}
    try:
        total = _epmc.hit_count(query)
        raw = _epmc.search(query, page_size=min(max_results, 1000), result_type="core",
                           max_results=max_results)
    except RETRIEVAL_ERRORS as exc:
        return SearchResult("europepmc", params, "failed", error=describe_error(exc)), {}
    records = {f"{r.get('source')}:{r.get('id')}": _slim_epmc(r) for r in raw}
    return (SearchResult("europepmc", params, "completed", hit_count=total, ids=list(records),
                         truncated=total > len(records)), records)


_FUNDING_HEADINGS = re.compile(r"fund|conflict|competing|acknowledg|disclos|declaration of interest", re.I)


def _jats_sections(xml_text: str) -> list[dict[str, str]]:
    """Funding, conflict-of-interest and acknowledgement text from JATS full text."""
    root = ET.fromstring(xml_text)
    found: list[dict[str, str]] = []
    seen: set[str] = set()

    def add(heading: str, node: ET.Element) -> None:
        text = re.sub(r"\s+", " ", "".join(node.itertext())).strip()
        if text and text not in seen:
            seen.add(text)
            found.append({"heading": heading, "text": text})

    for node in root.iter("funding-group"):
        add("funding-group", node)
    for node in root.iter("fn"):
        kind = node.get("fn-type", "")
        if kind in {"COI-statement", "conflict", "financial-disclosure", "supported-by"}:
            add(f"fn:{kind}", node)
    for tag in ("sec", "notes", "ack", "fn"):
        for node in root.iter(tag):
            title = node.find("title")
            heading = "".join(title.itertext()).strip() if title is not None else ""
            if tag == "ack" or _FUNDING_HEADINGS.search(heading) or _FUNDING_HEADINGS.search(node.get("sec-type", "")):
                add(heading or tag, node)
    return found


def europepmc_funding_sections(pmcid: str) -> dict[str, Any]:
    """Open-access full text sections about funding and interests, or the failure."""
    ensure_live_mode()
    url = f"{_epmc.BASE}/{pmcid}/fullTextXML"
    try:
        xml_text = _http.get(url, parse="text")
        sections = _jats_sections(xml_text)
    except RETRIEVAL_ERRORS as exc:
        return {"status": "failed", "error": describe_error(exc), "sections": []}
    return {"status": "completed", "error": None, "sections": sections}


# ------------------------------------------------------------- ClinicalTrials.gov

def _slim_ctgov(study: dict[str, Any]) -> dict[str, Any]:
    ps = study.get("protocolSection", {})
    ident = ps.get("identificationModule", {})
    status = ps.get("statusModule", {})
    design = ps.get("designModule", {})
    info = design.get("designInfo", {})
    sponsor = ps.get("sponsorCollaboratorsModule", {}).get("leadSponsor", {})
    return {
        "nctId": ident.get("nctId"),
        "title": ident.get("briefTitle"),
        "overallStatus": status.get("overallStatus"),
        "studyType": design.get("studyType"),
        "allocation": info.get("allocation"),
        "masking": (info.get("maskingInfo") or {}).get("masking"),
        "phases": design.get("phases", []),
        "enrollment": (design.get("enrollmentInfo") or {}).get("count"),
        "startDate": (status.get("startDateStruct") or {}).get("date"),
        "completionDate": (status.get("completionDateStruct") or {}).get("date"),
        "hasResults": bool(study.get("hasResults")),
        "interventions": [
            {"type": i.get("type"), "name": i.get("name")}
            for i in ps.get("armsInterventionsModule", {}).get("interventions", [])
        ],
        "conditions": ps.get("conditionsModule", {}).get("conditions", []),
        "primaryOutcomes": [o.get("measure") for o in ps.get("outcomesModule", {}).get("primaryOutcomes", [])],
        "leadSponsor": {"name": sponsor.get("name"), "class": sponsor.get("class")},
    }


def ctgov_search(intervention: str, outcome: str, max_results: int) -> tuple[SearchResult, dict[str, dict[str, Any]]]:
    ensure_live_mode()
    params: dict[str, Any] = {
        "query.intr": intervention, "query.outc": outcome, "fields": ",".join(CTGOV_FIELDS),
        "pageSize": min(max_results, 1000), "countTotal": "true", "format": "json",
    }
    public_params = {"query.intr": intervention, "query.outc": outcome, "maxResults": max_results}
    records: dict[str, dict[str, Any]] = {}
    total: int | None = None
    token: str | None = None
    try:
        while len(records) < max_results:
            page = dict(params, **({"pageToken": token} if token else {}))
            data = _http.get(f"{_ctgov.BASE}/studies", params=page)
            if total is None:
                total = int(data.get("totalCount", 0))
            batch = data.get("studies", [])
            for s in batch:
                slim = _slim_ctgov(s)
                records[slim["nctId"]] = slim
            token = data.get("nextPageToken")
            if not batch or not token:
                break
    except RETRIEVAL_ERRORS as exc:
        status = "failed"
        result = SearchResult("clinicaltrials.gov", public_params, status, hit_count=total,
                              ids=list(records), error=describe_error(exc))
        # Pages fetched before the failure are kept but the search is not "completed".
        return result, records
    return (SearchResult("clinicaltrials.gov", public_params, "completed", hit_count=total,
                         ids=list(records), truncated=(total or 0) > len(records)), records)
