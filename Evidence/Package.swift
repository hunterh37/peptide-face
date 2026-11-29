// swift-tools-version:5.9
// PeptideEvidence: claim assessment, Apple Health normalisation and
// evidence-to-observation comparison for PeptideFace. Foundation-only core
// (builds and tests on macOS and Linux); the HealthKit adapter compiles only
// where HealthKit exists.
import PackageDescription

let package = Package(
    name: "PeptideEvidence",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "PeptideEvidence", targets: ["PeptideEvidence"]),
        .executable(name: "peptide-evidence", targets: ["peptide-evidence"]),
    ],
    targets: [
        .target(
            name: "PeptideEvidence",
            resources: [.copy("Resources/evidence-bundle.json")]
        ),
        .executableTarget(
            name: "peptide-evidence",
            dependencies: ["PeptideEvidence"]
        ),
        .testTarget(
            name: "PeptideEvidenceTests",
            dependencies: ["PeptideEvidence"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
