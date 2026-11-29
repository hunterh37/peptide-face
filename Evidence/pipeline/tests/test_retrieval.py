"""Retrieval failures stay operational errors; they never become "no evidence"."""
from __future__ import annotations

import datetime as dt
import json

import pytest
import requests

from pe_pipeline import OfflineModeRefused, ensure_live_mode, retrieve, sources
from pephack.http import ApiError

CLAIM = {
    "id": "test-claim",
    "searches": {
        "pubmed": {"query": "collagen AND elasticity", "retmax": 10},
        "europepmc": {"query": "collagen", "maxResults": 10},
        "clinicaltrials": {"intervention": "collagen", "outcome": "elasticity", "maxResults": 10},
    },
}
FIXED_NOW = lambda: dt.datetime(2026, 11, 29, 12, 0, tzinfo=dt.timezone.utc)  # noqa: E731

EFETCH_XML = """<?xml version="1.0"?>
<PubmedArticleSet><PubmedArticle><MedlineCitation><PMID>111</PMID>
<Article><Journal><Title>J Test</Title><JournalIssue><PubDate><Year>2020</Year></PubDate></JournalIssue></Journal>
<ArticleTitle>Oral collagen and skin elasticity: a randomized trial</ArticleTitle>
<Abstract><AbstractText Label="METHODS">60 women took 5 g daily for 8 weeks.</AbstractText>
<AbstractText Label="RESULTS">Elasticity improved versus placebo (NCT01234567).</AbstractText></Abstract>
<AuthorList><Author><LastName>Example</LastName><Initials>A</Initials></Author></AuthorList>
<PublicationTypeList><PublicationType>Randomized Controlled Trial</PublicationType></PublicationTypeList>
<DataBankList><DataBank><DataBankName>ClinicalTrials.gov</DataBankName>
<AccessionNumberList><AccessionNumber>NCT07654321</AccessionNumber></AccessionNumberList></DataBank></DataBankList>
<GrantList><Grant><GrantID>G1</GrantID><Agency>Example Foods Inc</Agency><Country>US</Country></Grant></GrantList>
</Article>
<CoiStatement>A1 is an employee of Example Foods Inc.</CoiStatement>
<MeshHeadingList><MeshHeading><DescriptorName>Humans</DescriptorName></MeshHeading></MeshHeadingList>
</MedlineCitation><PubmedData><ArticleIdList><ArticleId IdType="pmc">PMC999</ArticleId>
<ArticleId IdType="doi">10.1/abc</ArticleId></ArticleIdList></PubmedData></PubmedArticle></PubmedArticleSet>"""


@pytest.fixture
def all_sources_ok(monkeypatch):
    monkeypatch.setattr(sources._pubmed, "count", lambda term: 1)
    monkeypatch.setattr(sources._pubmed, "search", lambda term, retmax: ["111"])
    monkeypatch.setattr(sources._epmc, "hit_count", lambda q: 1)
    monkeypatch.setattr(sources._epmc, "search", lambda q, **kw: [
        {"id": "111", "source": "MED", "pmid": "111", "pmcid": "PMC999", "doi": "10.1/ABC",
         "title": "Oral collagen", "isOpenAccess": "N"}])

    def fake_get(url, params=None, **kw):
        if "efetch" in url:
            return EFETCH_XML
        if "clinicaltrials" in url:
            return {"totalCount": 1, "studies": [{"protocolSection": {
                "identificationModule": {"nctId": "NCT07654321", "briefTitle": "Collagen trial"},
                "statusModule": {"overallStatus": "COMPLETED"},
                "armsInterventionsModule": {"interventions": [{"type": "DIETARY_SUPPLEMENT", "name": "Collagen"}]}},
                "hasResults": False}]}
        raise AssertionError(url)

    monkeypatch.setattr(sources._http, "get", fake_get)


def test_complete_retrieval_links_and_dedupes(all_sources_ok):
    snap = retrieve.retrieve_claim(CLAIM, now=FIXED_NOW)
    assert snap["status"] == "completed"
    assert snap["retrievedAt"] == "2026-11-29T12:00:00Z"
    rec = snap["records"]["pubmed"]["111"]
    # registry ids come from both the DataBank list and the abstract text
    assert rec["registryIds"] == ["NCT01234567", "NCT07654321"]
    assert rec["coiStatement"].startswith("A1 is an employee")
    assert rec["grants"][0]["agency"] == "Example Foods Inc"
    assert [s["label"] for s in rec["abstractSections"]] == ["METHODS", "RESULTS"]
    # PubMed and Europe PMC describe the same publication: one entry, one duplicate collapsed
    assert len(snap["publications"]) == 1
    assert snap["publications"][0]["duplicateRecords"] == 1
    # the registration found by the registry search is linked to its publication
    assert snap["registryLinks"]["NCT07654321"] == ["111"]
    assert snap["records"]["clinicaltrials"]["NCT07654321"]["hasResults"] is False


def test_network_failure_is_a_failed_retrieval_not_an_empty_result(monkeypatch):
    def boom(*a, **k):
        raise requests.ConnectionError("network unreachable")
    monkeypatch.setattr(sources._pubmed, "count", boom)
    monkeypatch.setattr(sources._epmc, "hit_count", boom)
    monkeypatch.setattr(sources._http, "get", boom)

    snap = retrieve.retrieve_claim(CLAIM, now=FIXED_NOW)
    assert snap["status"] == "failed"
    assert all(s["status"] == "failed" for s in snap["searches"])
    assert all("ConnectionError" in s["error"] for s in snap["searches"])
    # hit counts are unknown, not zero
    assert all(s["hitCount"] is None for s in snap["searches"])
    assert "no_evidence" not in json.dumps(snap)


def test_one_failed_source_makes_retrieval_partial(all_sources_ok, monkeypatch):
    def epmc_down(q):
        raise ApiError("503 from www.ebi.ac.uk")
    monkeypatch.setattr(sources._epmc, "hit_count", epmc_down)
    snap = retrieve.retrieve_claim(CLAIM, now=FIXED_NOW)
    assert snap["status"] == "partial"
    statuses = {s["source"]: s["status"] for s in snap["searches"]}
    assert statuses == {"pubmed": "completed", "europepmc": "failed", "clinicaltrials.gov": "completed"}


def test_failed_fetch_batch_is_reported(all_sources_ok, monkeypatch):
    def efetch_breaks(url, params=None, **kw):
        if "efetch" in url:
            return "<PubmedArticleSet><broken"
        return {"totalCount": 0, "studies": []}
    monkeypatch.setattr(sources._http, "get", efetch_breaks)
    snap = retrieve.retrieve_claim(CLAIM, now=FIXED_NOW)
    assert snap["status"] == "partial"
    assert snap["problems"][0]["kind"] == "batch_failed"
    assert "ParseError" in snap["problems"][0]["error"]


def test_truncated_search_is_partial(all_sources_ok, monkeypatch):
    monkeypatch.setattr(sources._pubmed, "count", lambda term: 5000)
    snap = retrieve.retrieve_claim(CLAIM, now=FIXED_NOW)
    pm = snap["searches"][0]
    assert pm["truncated"] is True and pm["hitCount"] == 5000 and pm["retrievedCount"] == 1
    assert snap["status"] == "partial"


def test_registry_failure_mid_pagination_keeps_pages_but_fails(monkeypatch):
    pages = iter([{"totalCount": 2, "nextPageToken": "t2", "studies": [{"protocolSection": {
        "identificationModule": {"nctId": "NCT00000001"}}}]}])

    def get(url, params=None, **kw):
        try:
            return next(pages)
        except StopIteration:
            raise ApiError("500 from clinicaltrials.gov")
    monkeypatch.setattr(sources._http, "get", get)
    result, records = sources.ctgov_search("collagen", "elasticity", 10)
    assert result.status == "failed"
    assert list(records) == ["NCT00000001"]
    assert "500" in result.error


def test_offline_fixture_mode_is_refused(monkeypatch):
    monkeypatch.setenv("PEPHACK_OFFLINE", "1")
    with pytest.raises(OfflineModeRefused):
        ensure_live_mode()
    with pytest.raises(OfflineModeRefused):
        sources.pubmed_search("collagen", 5)


def test_jats_funding_sections_are_extracted():
    xml = """<article><front><article-meta><funding-group><award-group>
    <funding-source>Acme Collagen GmbH</funding-source></award-group></funding-group></article-meta></front>
    <back><ack><p>We thank the volunteers.</p></ack>
    <fn-group><fn fn-type="COI-statement"><p>A.B. is an employee of Acme.</p></fn></fn-group>
    <sec><title>Funding</title><p>This study was funded by Acme.</p></sec></back></article>"""
    sections = sources._jats_sections(xml)
    text = " | ".join(s["text"] for s in sections)
    assert "Acme Collagen GmbH" in text
    assert "employee of Acme" in text
    assert "funded by Acme" in text
