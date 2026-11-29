"""The validator must reject invented quotes, numbers and citations; builds are deterministic."""
from __future__ import annotations

import copy
import json
import shutil
from pathlib import Path

import pytest

from pe_pipeline import BUNDLE_PATH, CURATION_DIR, DATA_DIR, SNAPSHOT_DIR
from pe_pipeline.build import build_bundle
from pe_pipeline.retrieve import load_snapshot
from pe_pipeline.validate import ValidationReport, number_in, validate_study

CLAIM_ID = "collagen-oral-skin-elasticity"


NEEDS_TEXT = ("abstract text is not committed (publisher copyright; public repository); "
              "run `uv run pe-pipeline fetch-sources` to run the checks on the real curation")


@pytest.fixture(scope="module")
def snapshot():
    snap = load_snapshot(CLAIM_ID)
    assert snap is not None, "committed snapshot missing"
    if not snap["sourceText"]["available"]:
        pytest.skip(NEEDS_TEXT)
    return snap


@pytest.fixture(scope="module")
def curated():
    return json.loads((CURATION_DIR / f"{CLAIM_ID}.json").read_text())["studies"]


def study(curated, sid):
    return copy.deepcopy(next(s for s in curated if s["id"] == sid))


def errors(s, snapshot):
    report = ValidationReport()
    validate_study(s, snapshot, report)
    return [i.message for i in report.issues if i.severity == "error"]


@pytest.mark.parametrize("value,quote,expected", [
    (5, "daily intake of 5-g oral CH", True),
    (5, "women aged 35-55 years", False),          # 5 inside 55
    (5, "2.5 g or placebo", False),                 # 5 inside 2.5
    (5.0, "2.5 g or 5.0 g of CH", True),
    (1000, "1,000 mg CTP daily", True),
    (85, "Eighty-five healthy women", True),
    (32, "Thirty-two healthy volunteers", True),
    (1.1, "95% CI: 0.15-1.10", True),
    (0.61, "SMD 0.61 (CI: 0.21-1.02)", True),
    (0.6, "SMD 0.61", False),
    (12, "for twelve weeks", True),
])
def test_number_matching(value, quote, expected):
    assert number_in(value, quote) is expected


def test_all_committed_curation_passes(snapshot, curated):
    for s in curated:
        assert errors(s, snapshot) == [], s["id"]


def test_fabricated_quote_is_rejected(snapshot, curated):
    s = study(curated, "proksch-2014")
    s["evidence"]["outcomes[0]"] = "Skin elasticity improved by 45% compared with placebo."
    assert any("not found verbatim" in e for e in errors(s, snapshot))


def test_number_missing_from_its_quote_is_rejected(snapshot, curated):
    s = study(curated, "proksch-2014")
    s["population"]["n"] = 96  # the source says 69
    assert any("population.n: value 96" in e for e in errors(s, snapshot))
    s = study(curated, "batool-2026")
    s["outcomes"][0]["effect"]["value"] = 0.82
    assert any("value 0.82" in e for e in errors(s, snapshot))


def test_unretrieved_citation_is_rejected(snapshot, curated):
    s = study(curated, "proksch-2014")
    s["pmid"] = "12345678"
    assert any("was not retrieved" in e for e in errors(s, snapshot))


def test_funding_claim_needs_a_source(snapshot, curated):
    s = study(curated, "proksch-2014")
    s["funding"]["industryInvolvement"] = "yes"
    assert any("industry involvement must be quoted" in e for e in errors(s, snapshot))


def test_informative_null_needs_power_evidence(snapshot, curated):
    s = study(curated, "grimes-2026")
    s["outcomes"][0]["nullIsInformative"] = True
    assert any("power or precision" in e for e in errors(s, snapshot))


def test_registration_cannot_carry_results(snapshot, curated):
    s = study(curated, "tak-2020")
    s["design"] = "trial_registration"
    s["resultsAvailable"] = True
    assert any("registration-only" in e for e in errors(s, snapshot))


def test_every_outcome_needs_a_passage(snapshot, curated):
    s = study(curated, "lee-2023")
    del s["evidence"]["outcomes[0]"]
    assert any("outcomes[0]" in e for e in errors(s, snapshot))


def test_committed_bundle_is_current_and_build_is_deterministic():
    if not load_snapshot(CLAIM_ID)["sourceText"]["available"]:
        pytest.skip(NEEDS_TEXT)
    first, report = build_bundle(write=False)
    assert report.ok, report.render()
    second, _ = build_bundle(write=False)
    assert first == second
    committed = json.loads(BUNDLE_PATH.read_text())
    assert committed["contentHash"] == first["contentHash"]


def test_bundle_marks_extractions_as_unreviewed_and_computed_values():
    b = json.loads(BUNDLE_PATH.read_text())
    assert all(s["extraction"]["humanReviewed"] is False for s in b["studies"])
    proksch = next(s for s in b["studies"] if s["id"] == "proksch-2014")
    assert proksch["duration"] == {"reportedValue": 8, "reportedUnit": "week", "days": 56,
                                   "daysComputedByPipeline": True}
    vague = next(c for c in b["claims"] if c["id"] == "collagen-vague-skin-health")
    assert vague["assessable"] is False and vague["retrieval"]["status"] == "not_performed"


def test_failed_snapshot_flows_into_bundle_as_failed(tmp_path: Path):
    data = tmp_path / "data"
    shutil.copytree(DATA_DIR, data, ignore=shutil.ignore_patterns("snapshots", "curation"))
    (data / "snapshots").mkdir()
    (data / "curation").mkdir()
    failed = {
        "schema": "pe.retrieval-snapshot/1", "claimId": CLAIM_ID, "retrievedAt": "2026-11-29T12:00:00Z",
        "tool": {}, "status": "failed", "problems": [], "auxiliaryProblems": [],
        "searches": [{"source": "pubmed", "parameters": {"term": "x"}, "status": "failed", "hitCount": None,
                      "retrievedCount": 0, "truncated": False, "error": "ConnectionError: offline", "ids": []}],
        "records": {"pubmed": {}, "europepmc": {}, "clinicaltrials": {}, "fulltext": {}},
        "publications": [], "registryLinks": {},
    }
    (data / "snapshots" / f"{CLAIM_ID}.json").write_text(json.dumps(failed))
    out = tmp_path / "bundle.json"
    bundle, report = build_bundle(write=True, data_dir=data, snapshot_dir=data / "snapshots",
                                  curation_dir=data / "curation", out_path=out)
    assert report.ok
    claim = next(c for c in bundle["claims"] if c["id"] == CLAIM_ID)
    assert claim["retrieval"]["status"] == "failed"
    assert claim["retrieval"]["searches"][0]["error"] == "ConnectionError: offline"
    assert claim["studyIds"] == []


def test_committed_snapshot_contains_no_abstract_text():
    raw = json.loads((SNAPSHOT_DIR / f"{CLAIM_ID}.json").read_text())
    for pmid, rec in raw["records"]["pubmed"].items():
        assert "abstract" not in rec and "abstractSections" not in rec, pmid
        if rec.get("abstractSectionLabels"):
            assert len(rec["abstractSha256"]) == 64, pmid
    assert "copyright" in raw["sourceTextPolicy"]


def test_missing_abstract_text_is_an_error_not_a_pass(tmp_path: Path):
    """Without the local text cache, quotes are unverifiable: validation must fail loudly."""
    snap = load_snapshot(CLAIM_ID, sources_dir=tmp_path / "empty")
    assert snap["sourceText"]["available"] is False
    curated = json.loads((CURATION_DIR / f"{CLAIM_ID}.json").read_text())["studies"]
    report = ValidationReport()
    validate_study(copy.deepcopy(curated[0]), snap, report)
    assert not report.ok
    assert any("fetch-sources" in i.message for i in report.issues)
