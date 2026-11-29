"""pe-pipeline: retrieve public evidence, help screen it, validate curation, build the bundle.

    uv run pe-pipeline retrieve                 # network: refresh data/snapshots/*.json
    uv run pe-pipeline fetch-sources            # network: restore abstract text to .cache/sources/
    uv run pe-pipeline screen --claim ID        # offline: one line per retrieved record
    uv run pe-pipeline show --claim ID PMID...  # offline: abstracts + funding text for curation
    uv run pe-pipeline check                    # offline: validate curation against snapshots
    uv run pe-pipeline build                    # offline: check, then write the evidence bundle

`screen` works offline from the committed snapshots. `show`, `check` and `build` also need
the abstract text, which is not committed (publisher copyright; the repository is public):
run `fetch-sources` once per checkout.
"""
from __future__ import annotations

import argparse
import json
import sys
import textwrap
from typing import Any

from . import BUNDLE_PATH, DATA_DIR


def _claims() -> list[dict[str, Any]]:
    return json.loads((DATA_DIR / "claims.json").read_text())["claims"]


def cmd_retrieve(args: argparse.Namespace) -> int:
    from .retrieve import retrieve_claim, write_snapshot
    exit_code = 0
    for claim in _claims():
        if args.claim and claim["id"] != args.claim:
            continue
        if not claim.get("searches"):
            print(f"{claim['id']}: no searches defined (claim not assessable) - skipped")
            continue
        snap = retrieve_claim(claim, fetch_fulltext=not args.no_fulltext)
        path = write_snapshot(snap)
        print(f"{claim['id']}: retrieval {snap['status']} -> {path}")
        for s in snap["searches"]:
            line = f"  {s['source']:<20} {s['status']:<9} hits={s['hitCount']} retrieved={s['retrievedCount']}"
            if s["truncated"]:
                line += " TRUNCATED"
            if s["error"]:
                line += f" error={s['error']}"
            print(line)
        for p in snap["problems"]:
            print(f"  problem: {p}")
        if snap["status"] != "completed":
            exit_code = 1
    return exit_code


def cmd_fetch_sources(args: argparse.Namespace) -> int:
    from .retrieve import fetch_sources, load_raw_snapshot
    exit_code = 0
    for claim in _claims():
        if args.claim and claim["id"] != args.claim:
            continue
        if load_raw_snapshot(claim["id"]) is None:
            continue
        r = fetch_sources(claim["id"])
        print(f"{r['claimId']}: abstract text for {r['fetched']} of {r['requested']} records -> .cache/sources/")
        if r["changedSinceRetrieval"]:
            print(f"  changed since retrieval (quotes are re-checked by `check`): {r['changedSinceRetrieval']}")
        for p in r["problems"]:
            print(f"  problem: {p}")
            exit_code = 1
    return exit_code


def cmd_screen(args: argparse.Namespace) -> int:
    from .retrieve import load_snapshot
    snap = load_snapshot(args.claim)
    if snap is None:
        print(f"no snapshot for {args.claim}; run `pe-pipeline retrieve` first", file=sys.stderr)
        return 2
    rows = []
    for pmid, rec in snap["records"]["pubmed"].items():
        c = rec.get("classification", {})
        if args.design and args.design.lower() not in c.get("design", "").lower():
            continue
        rows.append((rec.get("year") or 0, pmid, c.get("species", "?"), c.get("design", "?"),
                     ",".join(rec.get("registryIds", [])), rec.get("title", "")))
    for year, pmid, species, design, reg, title in sorted(rows, reverse=True):
        print(f"{year} {pmid:>9} {species:<7} {design[:24]:<24} {reg:<12} {title[:110]}")
    print(f"\n{len(rows)} records; retrieval status {snap['status']} at {snap['retrievedAt']}")
    return 0


def cmd_show(args: argparse.Namespace) -> int:
    from .retrieve import load_snapshot
    snap = load_snapshot(args.claim)
    if snap is None:
        print(f"no snapshot for {args.claim}", file=sys.stderr)
        return 2
    for pmid in args.pmids:
        rec = snap["records"]["pubmed"].get(pmid)
        if rec is None:
            print(f"== {pmid}: not in snapshot")
            continue
        print(f"== PMID {pmid} | {rec.get('year')} | {rec.get('journal')} | doi {rec.get('doi')} | {rec.get('pmcid')}")
        print(f"   {rec.get('title')}")
        print(f"   types={rec.get('publication_types')} registry={rec.get('registryIds')} retracted={rec.get('retracted')}")
        if "abstractSections" not in rec and rec.get("abstractSha256"):
            print("   (abstract text not available locally: run `uv run pe-pipeline fetch-sources`)")
        for s in rec.get("abstractSections", []):
            label = f"[{s['label']}] " if s["label"] else ""
            print(textwrap.fill(label + s["text"], 160, initial_indent="   ", subsequent_indent="   "))
        if rec.get("coiStatement"):
            print(textwrap.fill("COI: " + rec["coiStatement"], 160, initial_indent="   ", subsequent_indent="   "))
        if rec.get("grants"):
            print(f"   grants={rec['grants']}")
        ft = snap["records"]["fulltext"].get(rec.get("pmcid") or "")
        if ft:
            for sec in ft.get("sections", []):
                print(textwrap.fill(f"FULLTEXT {sec['heading']}: {sec['text']}", 160,
                                    initial_indent="   ", subsequent_indent="   "))
        print()
    return 0


def cmd_check(args: argparse.Namespace) -> int:
    from .build import build_bundle
    _, report = build_bundle(write=False)
    print(report.render())
    return 0 if report.ok else 1


def cmd_build(args: argparse.Namespace) -> int:
    from .build import build_bundle
    bundle, report = build_bundle(write=True, bundle_version=args.bundle_version)
    print(report.render())
    if report.ok:
        print(f"wrote {BUNDLE_PATH} (bundleVersion {bundle['bundleVersion']}, {bundle['contentHash']})")
        return 0
    return 1


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="pe-pipeline", description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    r = sub.add_parser("retrieve", help="run searches (network) and write snapshots")
    r.add_argument("--claim")
    r.add_argument("--no-fulltext", action="store_true")
    r.set_defaults(fn=cmd_retrieve)
    f = sub.add_parser("fetch-sources", help="re-fetch abstract text (network) into .cache/sources/")
    f.add_argument("--claim")
    f.set_defaults(fn=cmd_fetch_sources)
    s = sub.add_parser("screen", help="list retrieved PubMed records")
    s.add_argument("--claim", required=True)
    s.add_argument("--design", help="substring filter on the MeSH design, e.g. 'Randomized'")
    s.set_defaults(fn=cmd_screen)
    sh = sub.add_parser("show", help="print abstracts and funding text")
    sh.add_argument("--claim", required=True)
    sh.add_argument("pmids", nargs="+")
    sh.set_defaults(fn=cmd_show)
    c = sub.add_parser("check", help="validate curation against snapshots")
    c.set_defaults(fn=cmd_check)
    b = sub.add_parser("build", help="validate and write the evidence bundle")
    b.add_argument("--bundle-version", help="override the bundle version label")
    b.set_defaults(fn=cmd_build)
    args = ap.parse_args(argv)
    return args.fn(args)


if __name__ == "__main__":
    raise SystemExit(main())
