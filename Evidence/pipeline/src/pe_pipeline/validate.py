"""Mechanical checks that keep curated extractions honest.

Study extractions in data/curation/ were proposed by an AI assistant reading
the retrieved abstracts (and open-access funding statements). Nothing in them
is trusted on its own. Every extracted value must be backed by a verbatim quote
from a record in the claim's retrieval snapshot, and every number we store as
"reported by the source" must literally appear in its quote:

  - the publication (PMID) must have been retrieved by the claim's own search
  - each quote must occur verbatim (whitespace/dash-normalised) in its source text
  - population size, ages, duration, dose and effect numbers must appear in the quote
  - every outcome, the design and the comparator need a supporting quote
  - "industry involvement: yes/no" needs a quote; otherwise it stays unknown

Values our code derives (for example days from weeks) are labelled as computed
in the bundle, never as reported.
"""
from __future__ import annotations

import re
import unicodedata
from dataclasses import dataclass, field
from typing import Any

DESIGNS = {
    "systematic_review_meta_analysis", "systematic_review", "meta_research_reanalysis",
    "randomized_controlled_trial", "nonrandomized_controlled_trial", "uncontrolled_human_study",
    "case_report", "animal_study", "in_vitro_study", "trial_registration",
}
SPECIES = {"human", "animal", "in_vitro"}
COMPARATORS = {"placebo", "untreated_control", "active_comparator", "none", "pooled_controls", "mixed_controls"}
DIRECTIONS = {"improved", "worsened", "no_significant_difference", "mixed", "unclear"}
COMPARISONS = {"vs_placebo", "vs_untreated_control", "vs_active_comparator", "within_group_only",
               "pooled_vs_control", "not_stated"}
ROUTES = {"oral", "topical", "subcutaneous_injection", "intradermal_injection", "intramuscular_injection",
          "intravenous", "mixed", "unspecified", "not_applicable"}
INDUSTRY = {"yes", "no", "not_reported", "unclear"}
LOCATION_KINDS = {"pubmed_abstract", "pubmed_coi", "pubmed_grants", "europepmc_fulltext"}
SEXES = {"female", "male", "mixed", "any", "not_reported"}

_UNITS = ["", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
          "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen",
          "nineteen"]
_TENS = ["", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]
DASHES = dict.fromkeys(map(ord, "‐‑‒–—−"), "-")


def spell(n: int) -> str | None:
    """English words for 1..99 ("eighty-five"), as abstracts often spell counts out."""
    if 0 < n < 20:
        return _UNITS[n]
    if 20 <= n < 100:
        tens, units = divmod(n, 10)
        return _TENS[tens] + (f"-{_UNITS[units]}" if units else "")
    return None


def normalise(text: str) -> str:
    text = unicodedata.normalize("NFKC", text).translate(DASHES)
    return re.sub(r"\s+", " ", text).strip()


def number_in(value: float | int, quote: str) -> bool:
    """Does the number literally appear in the quote? 5 matches "5", "5.0", "5-g" and
    "five"; 1000 matches "1,000"; 1.1 matches "1.10"; 5 does not match "55" or "2.5"."""
    q = normalise(quote).lower()
    patterns = []
    if float(value).is_integer():
        iv = int(value)
        patterns.append(rf"{iv}(?:\.0+)?")
        patterns.append(re.escape(f"{iv:,}"))
        word = spell(iv)
        if word:
            patterns.append(rf"\b{word}\b")
    else:
        whole, frac = repr(float(value)).split(".")
        patterns.append(rf"{whole}\.{frac}0*")
    return any(re.search(rf"(?<![\d.]){p}(?![\d])", q) for p in patterns)


@dataclass
class Issue:
    severity: str  # "error" | "warning"
    where: str
    message: str


@dataclass
class ValidationReport:
    issues: list[Issue] = field(default_factory=list)
    checked_quotes: int = 0
    checked_numbers: int = 0
    studies: int = 0

    def error(self, where: str, message: str) -> None:
        self.issues.append(Issue("error", where, message))

    def warn(self, where: str, message: str) -> None:
        self.issues.append(Issue("warning", where, message))

    @property
    def ok(self) -> bool:
        return not any(i.severity == "error" for i in self.issues)

    def render(self) -> str:
        lines = [f"validated {self.studies} studies: {self.checked_quotes} quotes and "
                 f"{self.checked_numbers} numbers checked against retrieved source text"]
        for i in self.issues:
            lines.append(f"  {i.severity.upper():<7} {i.where}: {i.message}")
        lines.append("OK" if self.ok else "FAILED")
        return "\n".join(lines)


def source_text(snapshot: dict[str, Any], kind: str, ident: str) -> str | None:
    records = snapshot["records"]
    if kind in {"pubmed_abstract", "pubmed_coi", "pubmed_grants"}:
        rec = records["pubmed"].get(ident)
        if rec is None:
            return None
        if kind == "pubmed_abstract":
            body = " ".join(s["text"] for s in rec.get("abstractSections", [])) or rec.get("abstract", "")
            return f"{rec.get('title', '')} {body}"
        if kind == "pubmed_coi":
            return rec.get("coiStatement") or ""
        return " ".join(f"{g.get('agency') or ''} {g.get('id') or ''}" for g in rec.get("grants", []))
    if kind == "europepmc_fulltext":
        ft = records["fulltext"].get(ident)
        if ft is None or ft.get("status") != "completed":
            return None
        return " ".join(s["text"] for s in ft.get("sections", []))
    return None


def _passages(study: dict[str, Any]) -> dict[str, list[dict[str, Any]]]:
    """evidence entries may be a bare quote (from the study's abstract) or an object."""
    out: dict[str, list[dict[str, Any]]] = {}
    for fieldname, entry in study.get("evidence", {}).items():
        entries = entry if isinstance(entry, list) else [entry]
        for e in entries:
            if isinstance(e, str):
                e = {"quote": e, "kind": "pubmed_abstract", "id": study["pmid"]}
            else:
                e = {"kind": "pubmed_abstract", "id": study["pmid"], **e}
            out.setdefault(fieldname, []).append(e)
    return out


def validate_study(study: dict[str, Any], snapshot: dict[str, Any], report: ValidationReport) -> None:
    sid = study.get("id", "?")
    where = f"study {sid}"
    report.studies += 1
    pmid = study.get("pmid")
    if not pmid or pmid not in snapshot["records"]["pubmed"]:
        report.error(where, f"PMID {pmid} was not retrieved by this claim's search; cannot cite it")
        return
    rec = snapshot["records"]["pubmed"][pmid]
    if rec.get("retracted"):
        report.error(where, f"PMID {pmid} is retracted")

    def enum(name: str, value: Any, allowed: set[str]) -> None:
        if value not in allowed:
            report.error(where, f"{name}={value!r} not in {sorted(allowed)}")

    enum("design", study.get("design"), DESIGNS)
    enum("species", study.get("species"), SPECIES)
    enum("comparator", study.get("comparator"), COMPARATORS)
    iv = study.get("intervention", {})
    enum("intervention.route", iv.get("route"), ROUTES)
    pop = study.get("population", {})
    enum("population.sex", pop.get("sex"), SEXES)
    funding = study.get("funding", {})
    enum("funding.industryInvolvement", funding.get("industryInvolvement"), INDUSTRY)
    for i, o in enumerate(study.get("outcomes", [])):
        enum(f"outcomes[{i}].direction", o.get("direction"), DIRECTIONS)
        enum(f"outcomes[{i}].comparison", o.get("comparison"), COMPARISONS)
        if o.get("nullIsInformative") and o.get("direction") != "no_significant_difference":
            report.error(where, f"outcomes[{i}]: nullIsInformative only applies to no_significant_difference")
    for nct in study.get("registryIds", []):
        if not re.fullmatch(r"NCT\d{8}", nct):
            report.error(where, f"bad registry id {nct!r}")

    passages = _passages(study)
    text_state = snapshot.get("sourceText", {"available": True})
    if not text_state.get("available", True) and rec.get("abstractSha256") and "abstractSections" not in rec:
        report.error(where, "abstract text is not available locally, so quotes cannot be verified; "
                            "run `uv run pe-pipeline fetch-sources` (network) first")
        return
    if pmid in text_state.get("changed", []):
        report.warn(where, f"PubMed abstract for {pmid} changed since retrieval; quotes are checked against the new text")

    # 1. every quote must exist verbatim in its source
    for fieldname, entries in passages.items():
        for e in entries:
            report.checked_quotes += 1
            if e["kind"] not in LOCATION_KINDS:
                report.error(where, f"{fieldname}: unknown source kind {e['kind']!r}")
                continue
            text = source_text(snapshot, e["kind"], e["id"])
            if text is None:
                report.error(where, f"{fieldname}: source {e['kind']}:{e['id']} not in snapshot")
            elif normalise(e["quote"]) not in normalise(text):
                report.error(where, f"{fieldname}: quote not found verbatim in {e['kind']}:{e['id']}: "
                                    f"{e['quote'][:90]!r}")

    def quotes_for(key: str) -> list[str]:
        return [e["quote"] for e in passages.get(key, [])]

    def require(key: str, why: str) -> None:
        if not passages.get(key):
            report.error(where, f"missing evidence quote for {key} ({why})")

    def numbers(key: str, *values: Any) -> None:
        for v in values:
            if v is None:
                continue
            report.checked_numbers += 1
            if not any(number_in(v, q) for q in quotes_for(key)):
                report.error(where, f"{key}: value {v} does not appear in its supporting quote")

    # 2. design, comparator, intervention and every outcome need support
    require("design", "study design must be traceable")
    require("intervention", "compound, formulation and route must be traceable")
    if study.get("species") == "human" and study.get("design") not in {"trial_registration"}:
        require("comparator", "comparator must be traceable")
    for i, _ in enumerate(study.get("outcomes", [])):
        require(f"outcomes[{i}]", "each finding needs a supporting passage")
    if not study.get("outcomes"):
        report.error(where, "no outcomes recorded")

    # 3. numbers reported by the source must literally appear in their quotes
    if pop.get("n") is not None:
        require("population.n", "sample size is a reported number")
        numbers("population.n", pop["n"])
    if pop.get("ageMin") is not None or pop.get("ageMax") is not None:
        require("population.age", "ages are reported numbers")
        numbers("population.age", pop.get("ageMin"), pop.get("ageMax"))
    dur = study.get("duration")
    if dur:
        require("duration", "duration is a reported number")
        numbers("duration", dur.get("value"))
    if iv.get("doseValues"):
        require("intervention.dose", "dose is a reported number")
        numbers("intervention.dose", *iv["doseValues"])
    for i, o in enumerate(study.get("outcomes", [])):
        eff = o.get("effect")
        if eff:
            numbers(f"outcomes[{i}]", eff.get("value"), eff.get("ciLower"), eff.get("ciUpper"))
        if o.get("nullIsInformative"):
            require(f"outcomes[{i}].power", "an informative null needs a quote about power or precision")

    # 4. funding claims need a source; absence stays "not_reported"
    if funding.get("industryInvolvement") in {"yes", "no"}:
        require("funding", "industry involvement must be quoted, not inferred")
    if study.get("riskOfBias", {}).get("status") == "reported_by_source":
        require("riskOfBias", "risk-of-bias statements must come from the source")

    # 5. registrations: an NCT id on a study must be linked by the publication itself
    linked = set(rec.get("registryIds", []))
    for nct in study.get("registryIds", []):
        if nct not in linked:
            report.warn(where, f"{nct} is not linked from the PubMed record; check the link by hand")

    if study.get("design") == "trial_registration" and study.get("resultsAvailable"):
        report.error(where, "a registration-only record cannot have resultsAvailable=true")
