Verified results gallery

Code: App/Sources/ResultsGallery.swift, wired at the bottom of WhatIfView (collapsed by default).
The week chip follows the selected timeline tab (2 wk, 1 mo, 3 mo, 6 mo -> weeks 2, 4, 13, 26).

Data: App/Resources/results_gallery.json ships empty ([]). No user photos were downloaded.
No public source provides consented, provenance-checked, protocol-proven photos of named
peptide users; scraping Reddit/forum before-afters would be unverifiable and unlicensed, so
those images cannot meet "100% confirmed validated". Rows appear only when consent,
provenance, protocolProof, reviewer and reviewedAt are all filled (ResultPhoto.isVerified).

Row format:
{"id":"r1","peptideId":"ghk-cu","week":13,
 "imageURL":"https://cdn.example/r1_w13.jpg","baselineURL":"https://cdn.example/r1_w0.jpg",
 "product":"...","dose":"...",
 "verification":{"consent":true,"provenance":"in-app capture, EXIF intact",
  "protocolProof":"receipt + lot","reviewer":"name","reviewedAt":"2026-11-29"}}

Sourcing path: in-app opt-in submission from CheckInView photos (dated, captured in app),
signed release, receipt upload, manual review, then publish to the manifest or a remote feed.
