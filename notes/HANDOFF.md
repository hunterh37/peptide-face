# Handoff: iOS v1

Build: `** BUILD SUCCEEDED **` (generic iOS Simulator, 0 errors, 0 source warnings). No simulator run.

## File map
- project.yml: XcodeGen, target PeptideFace, org.dicyaninlabs.peptideface, iOS 18, Swift 5 mode, no packages.
- App/Info.plist, App/PeptideFace.entitlements: generated from project.yml (camera, photos, health strings; HealthKit entitlement).
- App/Resources/peptides.json: seed data (collagen, GHK-Cu, BPC-157, Matrixyl, Argireline, Epitalon).
- App/Sources/PeptideFaceApp.swift: app entry, RootView tabs.
- Models.swift: SwiftData CheckInPhoto, SurveyEntry.
- Peptide.swift: Codable models, JSON loader, recommendation score.
- LibraryView.swift: timeline, PhotosPicker, camera button, CompareView and CompareSlider.
- CameraPicker.swift: UIImagePickerController wrapper.
- PeptidesView.swift: ranked list (Popular / For you), detail with research and community notes placeholder.
- WhatIfView.swift, WhatIfEngine.swift: Core Image pipeline, Vision face-landmark mask, two variants with probabilities.
- CheckInView.swift: survey, weekly UNCalendarNotificationTrigger reminder, Health section.
- HealthStore.swift: optional HealthKit read (resting HR, steps, sleep); app works if denied.

## Open
- No app icon. Probabilities and effect strengths are placeholder values in peptides.json.
- PeptideFace.xcodeproj is generated, not committed.
