"""Evidence preparation for the PeptideFace claim-comparison subsystem.

Development-time only. This package touches public research APIs and public
records. It never reads, receives or writes personal health data; personal
analysis happens on the phone in the Swift package (Evidence/Sources).

Layout:
    data/claims.json        claim definitions and the claim-specific searches
    data/endpoints.json     endpoint catalogue (how each endpoint is measured)
    data/snapshots/         what each retrieval run returned, minus abstract text (committed)
    .cache/sources/         abstract text for quote verification (local only; fetch-sources)
    data/curation/          structured study extractions with verbatim quotes
    ../Sources/PeptideEvidence/Resources/evidence-bundle.json   built output
"""
from __future__ import annotations

import os
from pathlib import Path

__version__ = "0.1.0"

PIPELINE_ROOT = Path(__file__).resolve().parents[2]
DATA_DIR = PIPELINE_ROOT / "data"
SNAPSHOT_DIR = DATA_DIR / "snapshots"
CURATION_DIR = DATA_DIR / "curation"
CACHE_ROOT = PIPELINE_ROOT / ".cache" / "http"
# Full abstract text lives here, not in git: abstracts can carry publisher copyright and
# the repository is public. `pe-pipeline fetch-sources` restores it for quote checks.
SOURCES_DIR = PIPELINE_ROOT / ".cache" / "sources"
BUNDLE_PATH = PIPELINE_ROOT.parent / "Sources" / "PeptideEvidence" / "Resources" / "evidence-bundle.json"

# The starter decides its cache directory at import time. Point it at our own
# gitignored cache before anything imports pephack.http.
os.environ.setdefault("PEPHACK_CACHE", str(CACHE_ROOT / "default"))

STARTER_COMMIT = "6db89675784e4aff02e4c6ada758a9070534c54c"


class OfflineModeRefused(RuntimeError):
    """The starter's offline mode replays one fixed fixture for *any* query.

    Using it for evidence preparation would silently fabricate search results,
    so the pipeline refuses to run with PEPHACK_OFFLINE set.
    """


def ensure_live_mode() -> None:
    if os.environ.get("PEPHACK_OFFLINE", "") not in ("", "0", "false", "False"):
        raise OfflineModeRefused(
            "PEPHACK_OFFLINE is set. The starter's offline mode returns the same "
            "fixture for every query, which would fabricate search results. Unset "
            "it; the committed snapshots in data/snapshots/ are the offline path."
        )
