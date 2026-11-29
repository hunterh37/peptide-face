"""An uncurated claim ships as "not_started" (the app then says "not assessed", never "no evidence"),
and the photo-measurable skin endpoints carry the stated metric roles. Runs offline."""
from __future__ import annotations

import json
import shutil
from pathlib import Path

import pytest

from pe_pipeline import BUNDLE_PATH, DATA_DIR, SNAPSHOT_DIR
from pe_pipeline.build import build_bundle

WRINKLES = "collagen-oral-facial-wrinkles"
ELASTICITY = "collagen-oral-skin-elasticity"


def _endpoints() -> dict[str, dict]:
    return {e["id"]: e for e in json.loads((DATA_DIR / "endpoints.json").read_text())["endpoints"]}


def _claims() -> dict[str, dict]:
    return {c["id"]: c for c in json.loads((DATA_DIR / "claims.json").read_text())["claims"]}


def _roles(endpoint: dict) -> dict[str, str]:
    return {r["metricId"]: r["role"] for r in endpoint["metricRoles"]}


def test_skin_endpoints_give_photo_metrics_their_roles():
    eps = _endpoints()
    w = eps["skin_wrinkles"]
    assert w["label"] == "Facial wrinkles" and w["improvementDirection"] == "decrease"
    assert _roles(w) == {"facial_wrinkle_index": "proxy", "facial_wrinkle_area": "context",
                         "facial_roughness_index": "context"}
    methods = " ".join(w["measurementMethods"])
    for instrument in ("PRIMOS", "Antera 3D", "Visioscan", "VISIA", "visual grading"):
        assert instrument in methods, instrument
    assert _roles(eps["skin_roughness"]) == {"facial_roughness_index": "proxy"}
    assert _roles(eps["skin_tone_unevenness"]) == {"facial_blotchiness_index": "proxy"}
    for eid in ("skin_wrinkles", "skin_roughness", "skin_tone_unevenness"):
        assert all(r["role"] != "direct" for r in eps[eid]["metricRoles"]), eid  # a photo index is a proxy
        assert all(r["rationale"] for r in eps[eid]["metricRoles"]), eid
    elasticity = eps["skin_elasticity"]
    assert elasticity["metricRoles"] == []
    assert "Photos cannot measure it" in elasticity["notMeasurableExplanation"]
    assert "Cutometer" in elasticity["notMeasurableExplanation"]


def test_wrinkle_claim_is_specific_and_not_curated():
    claims = _claims()
    c, ref = claims[WRINKLES], claims[ELASTICITY]
    assert c["compound"] == ref["compound"]
    assert c["endpoint"] == {"endpointId": "skin_wrinkles", "claimedDirection": "decrease"}
    assert (c["timeHorizon"]["minDays"], c["timeHorizon"]["maxDays"]) == (56, 84)
    assert c["population"]["ageMin"] == 18 and c["assessable"] is True and c["isSynthetic"] is False
    assert c["curation"] == "not_started"
    s = c["searches"]
    assert "wrinkle" in s["pubmed"]["query"] and "collagen" in s["pubmed"]["query"]
    assert "wrinkle" in s["europepmc"]["query"] and "collagen" in s["europepmc"]["query"]
    assert s["clinicaltrials"]["intervention"] == "collagen" and "wrinkle" in s["clinicaltrials"]["outcome"]


def test_committed_bundle_ships_the_wrinkle_claim_as_not_started():
    b = json.loads(BUNDLE_PATH.read_text())
    claims = {c["id"]: c for c in b["claims"]}
    w = claims[WRINKLES]
    assert w["curation"] == "not_started"
    assert w["studyIds"] == [] and w["excludedRecords"] == []
    assert w["retrieval"]["status"] in {"completed", "partial", "failed"}  # retrieval ran and is recorded
    assert [s["source"] for s in w["retrieval"]["searches"]] == ["pubmed", "europepmc", "clinicaltrials.gov"]
    if w["coverage"] is not None:
        assert w["coverage"]["curatedStudies"] == 0
        assert w["coverage"]["note"].startswith("Curation has not started")
    assert claims[ELASTICITY]["curation"] == "curated"
    assert {"skin_wrinkles", "skin_roughness", "skin_tone_unevenness"} <= {e["id"] for e in b["endpoints"]}


@pytest.mark.parametrize("path", sorted(SNAPSHOT_DIR.glob("*.json")), ids=lambda p: p.stem)
def test_no_committed_snapshot_contains_abstract_text(path: Path):
    raw = json.loads(path.read_text())
    for pmid, rec in raw["records"]["pubmed"].items():
        assert "abstract" not in rec and "abstractSections" not in rec, pmid
    assert "copyright" in raw["sourceTextPolicy"]


# ---------------------------------------------------------------- builds on a temporary copy

def _data(tmp_path: Path, curation: str | None = "not_started") -> Path:
    data = tmp_path / "data"
    shutil.copytree(DATA_DIR, data, ignore=shutil.ignore_patterns("snapshots", "curation"))
    (data / "snapshots").mkdir()
    (data / "curation").mkdir()
    doc = json.loads((data / "claims.json").read_text())
    for c in doc["claims"]:
        if c["id"] == WRINKLES:
            c["curation"] = curation
    (data / "claims.json").write_text(json.dumps(doc))
    snap = {  # SYNTHETIC: one completed search with one record
        "schema": "pe.retrieval-snapshot/1", "claimId": WRINKLES, "retrievedAt": "2026-11-29T12:00:00Z",
        "tool": {}, "status": "completed", "problems": [], "auxiliaryProblems": [],
        "searches": [{"source": "pubmed", "parameters": {"term": "x"}, "status": "completed", "hitCount": 1,
                      "retrievedCount": 1, "truncated": False, "error": None, "ids": ["1"]}],
        "records": {"pubmed": {"1": {"pmid": "1", "title": "SYNTHETIC",
                                     "publication_types": ["Randomized Controlled Trial"]}},
                    "europepmc": {}, "clinicaltrials": {}, "fulltext": {}},
        "publications": [{"keys": ["pmid:1"], "records": ["pubmed:1"], "duplicateRecords": 0}],
        "registryLinks": {},
    }
    (data / "snapshots" / f"{WRINKLES}.json").write_text(json.dumps(snap))
    return data


def _build(data: Path, tmp_path: Path):
    return build_bundle(write=True, data_dir=data, snapshot_dir=data / "snapshots",
                        curation_dir=data / "curation", out_path=tmp_path / "bundle.json")


def _errors(report) -> list[str]:
    return [i.message for i in report.issues if i.severity == "error"]


def test_completed_retrieval_without_curation_ships_as_not_started(tmp_path: Path):
    bundle, report = _build(_data(tmp_path), tmp_path)
    assert report.ok, report.render()
    assert any(i.severity == "warning" and "not assessed" in i.message for i in report.issues)
    claim = next(c for c in bundle["claims"] if c["id"] == WRINKLES)
    assert claim["curation"] == "not_started"
    assert claim["retrieval"]["status"] == "completed" and claim["studyIds"] == []
    assert claim["coverage"]["note"].startswith("Curation has not started")
    assert claim["coverage"]["uncuratedTrialRecords"] == ["PMID:1"]


def test_without_an_explicit_state_only_a_curation_file_means_curated(tmp_path: Path):
    bundle, report = _build(_data(tmp_path, curation=None), tmp_path)
    assert report.ok, report.render()
    assert next(c for c in bundle["claims"] if c["id"] == WRINKLES)["curation"] == "not_started"


@pytest.mark.parametrize("state,curation_file,message", [
    ("not_started", {"studies": [], "excluded": [{"pmid": "1", "reason": "SYNTHETIC"}]}, "has extractions"),
    ("curated", None, "does not exist"),
    ("in_review", None, "unknown curation state"),
])
def test_contradictory_curation_states_are_errors(tmp_path: Path, state, curation_file, message):
    data = _data(tmp_path, curation=state)
    if curation_file is not None:
        (data / "curation" / f"{WRINKLES}.json").write_text(json.dumps(curation_file))
    _, report = _build(data, tmp_path)
    assert not report.ok
    assert any(message in e for e in _errors(report)), report.render()
    assert not (tmp_path / "bundle.json").exists()
