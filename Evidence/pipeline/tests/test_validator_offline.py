"""Validator rules on a small SYNTHETIC snapshot, so they run offline in every checkout.

The text below is invented for testing; it is not a real abstract.
"""
from __future__ import annotations

import copy
import json
from pathlib import Path

from pe_pipeline.retrieve import attach_sources, load_snapshot, sha256, split_sources, write_snapshot
from pe_pipeline.validate import ValidationReport, validate_study

TITLE = "SYNTHETIC: Oral collagen peptides and skin elasticity: a randomized trial"
SECTIONS = [
    {"label": "METHODS", "text": "In this double-blind, placebo-controlled trial, 40 adults aged 30-60 years took 5 g daily for 8 weeks."},
    {"label": "RESULTS", "text": "Skin elasticity improved compared with placebo (p = 0.01)."},
]
SNAPSHOT = {
    "schema": "pe.retrieval-snapshot/1", "claimId": "synthetic-claim", "retrievedAt": "2026-11-29T00:00:00Z",
    "status": "completed", "searches": [], "problems": [], "auxiliaryProblems": [], "publications": [],
    "registryLinks": {},
    "records": {"pubmed": {"1": {"pmid": "1", "title": TITLE, "abstract": " ".join(s["text"] for s in SECTIONS),
                                 "abstractSections": SECTIONS, "coiStatement": "Author A is an employee of Example Foods.",
                                 "registryIds": [], "grants": [], "retracted": False}},
                "europepmc": {}, "clinicaltrials": {}, "fulltext": {}},
}
STUDY = {
    "id": "synthetic-1", "pmid": "1", "design": "randomized_controlled_trial", "species": "human",
    "comparator": "placebo",
    "population": {"sex": "mixed", "ageMin": 30, "ageMax": 60, "n": 40},
    "intervention": {"substanceId": "collagen_hydrolysate", "formulation": "hydrolyzed_collagen_peptides",
                     "route": "oral", "doseValues": [5], "coInterventions": []},
    "duration": {"value": 8, "unit": "week"},
    "outcomes": [{"endpointId": "skin_elasticity", "direction": "improved", "comparison": "vs_placebo"}],
    "funding": {"industryInvolvement": "yes"},
    "evidence": {
        "design": "double-blind, placebo-controlled trial",
        "comparator": "placebo-controlled trial",
        "population.n": "40 adults aged 30-60 years",
        "population.age": "40 adults aged 30-60 years",
        "duration": "took 5 g daily for 8 weeks",
        "intervention": "Oral collagen peptides and skin elasticity",
        "intervention.dose": "took 5 g daily",
        "outcomes[0]": "Skin elasticity improved compared with placebo (p = 0.01).",
        "funding": {"quote": "Author A is an employee of Example Foods.", "kind": "pubmed_coi", "id": "1"},
    },
}


def errors(study, snapshot=SNAPSHOT):
    report = ValidationReport()
    validate_study(study, snapshot, report)
    return [i.message for i in report.issues if i.severity == "error"]


def test_valid_synthetic_study_passes():
    assert errors(copy.deepcopy(STUDY)) == []


def test_fabricated_quote_fails():
    s = copy.deepcopy(STUDY)
    s["evidence"]["outcomes[0]"] = "Skin elasticity improved by 45% compared with placebo."
    assert any("not found verbatim" in e for e in errors(s))


def test_number_not_in_quote_fails():
    s = copy.deepcopy(STUDY)
    s["population"]["n"] = 400
    assert any("population.n: value 400" in e for e in errors(s))


def test_unretrieved_pmid_fails():
    s = copy.deepcopy(STUDY)
    s["pmid"] = "2"
    assert any("was not retrieved" in e for e in errors(s))


def test_funding_claim_needs_quote():
    s = copy.deepcopy(STUDY)
    del s["evidence"]["funding"]
    assert any("industry involvement must be quoted" in e for e in errors(s))


def test_split_and_reattach_round_trip(tmp_path: Path):
    write_snapshot(copy.deepcopy(SNAPSHOT), directory=tmp_path / "snap", sources_dir=tmp_path / "src")
    raw = json.loads((tmp_path / "snap" / "synthetic-claim.json").read_text())
    rec = raw["records"]["pubmed"]["1"]
    assert "abstractSections" not in rec and "abstract" not in rec
    assert rec["abstractSha256"] == sha256(SNAPSHOT["records"]["pubmed"]["1"]["abstract"])
    assert rec["abstractSectionLabels"] == ["METHODS", "RESULTS"]
    loaded = load_snapshot("synthetic-claim", directory=tmp_path / "snap", sources_dir=tmp_path / "src")
    assert loaded["sourceText"] == {"available": True, "changed": [], "missing": []}
    assert errors(copy.deepcopy(STUDY), loaded) == []


def test_changed_abstract_is_flagged_and_rechecked(tmp_path: Path):
    public, cache = split_sources(copy.deepcopy(SNAPSHOT))
    cache["abstracts"]["1"]["abstractSections"][1]["text"] = "Skin elasticity did not differ from placebo."
    (tmp_path / "synthetic-claim.json").write_text(json.dumps(cache))
    snap = attach_sources(public, tmp_path)
    assert snap["sourceText"]["changed"] == ["1"]
    report = ValidationReport()
    validate_study(copy.deepcopy(STUDY), snap, report)
    assert any(i.severity == "warning" and "changed since retrieval" in i.message for i in report.issues)
    assert any("not found verbatim" in i.message for i in report.issues if i.severity == "error")
