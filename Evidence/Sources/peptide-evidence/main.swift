import Foundation
import PeptideEvidence

// peptide-evidence: offline command-line entry point to the PeptideEvidence package.
//
//   swift run peptide-evidence demo                 the four reproducible demonstrations
//   swift run peptide-evidence assess CLAIM_ID      literature assessment only [--json]
//   swift run peptide-evidence compare REQUEST.json full three-part report [--json]
//   swift run peptide-evidence track2               JSONL for the starter's Track 2 scorer
//   swift run peptide-evidence validate-bundle [PATH]
//   swift run peptide-evidence fixtures DIR         write synthetic request fixtures
//   swift run peptide-evidence facial-demo          SYNTHETIC check-in photos -> wrinkle claim comparison
//   swift run peptide-evidence facial-synthetic [key=value ...]   measure a SYNTHETIC rendered face
//   swift run peptide-evidence facial-metrics IMAGE.ppm ZONES.pfm W  critic.py metrics on given zones

let usage = """
    usage: peptide-evidence <command> [args]
      demo                      run the offline demonstrations
      assess <claim-id> [--json]
      compare <request.json> [--json]
      track2                    print starter-compatible JSONL (claims without a verdict go to stderr)
      validate-bundle [path]
      fixtures <dir>            write synthetic ComparisonRequest JSON files
      claims                    list claim ids
      facial-demo               SYNTHETIC check-in photos measured and compared with the wrinkle claim
      facial-synthetic [k=v ...] render and measure a SYNTHETIC face (depth, rough, blotch, roll, face,
                                std, blur, bright, gradient, open, mouth, smile, seed, dark=1,
                                hair=crease_safe|critic|none, out=FILE.ppm)
      facial-metrics <image.ppm> <zones.pfm> <W> [critic|crease_safe|none]
                                critic.py metrics with the given zones (r = wrinkle weight, g = skin)
      facial-lab <image.ppm> <out.pfm>
                                OpenCV-scale 8-bit Lab planes (parity checks)
    """

func fail(_ message: String) -> Never {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    exit(2)
}

func printJSON<T: Encodable>(_ value: T) {
    let data = try! PEJSON.encoder().encode(value)
    print(String(decoding: data, as: UTF8.self))
}

func loadEngine() -> ClaimComparisonEngine {
    do { return try ClaimComparisonEngine.bundled() } catch { fail("cannot load evidence bundle: \(error)") }
}

func banner(_ title: String) {
    print("\n" + String(repeating: "=", count: 100))
    print(title)
    print(String(repeating: "=", count: 100))
}

func runDemo() {
    let engine = loadEngine()
    let bundle = engine.bundle
    print("PeptideEvidence demo - offline, evidence bundle \(bundle.bundleVersion) (\(bundle.studies.count) studies, retrieved \(bundle.generatedAt))")
    print(bundle.notice)

    banner("DEMO 1  Real claim, real retrieved studies: qualified literature assessment")
    print(ReportRenderer.render(engine.assessLiterature(claimId: "collagen-oral-skin-elasticity"), detail: true))

    banner("DEMO 2  The same claim against Apple Health-type data: skin elasticity cannot be measured")
    print("(Observations here are SYNTHETIC test data standing in for imported Health samples.)")
    var collagenExposure = ExposureRecord(
        id: "demo-collagen", compound: AppCatalogAdapter.compound(forPeptideId: "collagen")!,
        startDate: SyntheticDemo.defaultStart, endDate: nil, isOngoing: true,
        amount: ReportedAmount(value: 10, unit: "g", frequency: "daily"))
    collagenExposure.compound.productName = "Example collagen powder"
    let skinRequest = ComparisonRequest(
        claimId: "collagen-oral-skin-elasticity", exposure: collagenExposure, asOf: SyntheticDemo.defaultAsOf,
        timeZoneIdentifier: SyntheticDemo.defaultTimeZone,
        observations: SyntheticDemo.observations(scenario: .clearDecrease))
    let skin = engine.compare(skinRequest)
    print(ReportRenderer.render(skin.measurement))
    print("")
    print(ReportRenderer.render(skin.personal, detail: false))

    banner("DEMO 3  SYNTHETIC claim and SYNTHETIC observations: the numerical comparison")
    print(ReportRenderer.render(engine.compare(SyntheticDemo.request(scenario: .clearDecrease)), detail: true))
    print("\n-- same synthetic data without a start date (descriptive trend, explicit windows):")
    print(ReportRenderer.render(engine.compare(SyntheticDemo.request(scenario: .clearDecrease, withExposure: false)).personal,
                                detail: false))
    print("\n-- synthetic data with no underlying change:")
    print(ReportRenderer.render(engine.compare(SyntheticDemo.request(scenario: .noChange)).personal, detail: false))

    banner("DEMO 4  Failure and missing-data states keep their own status")
    print("4a. Retrieval failed during evidence preparation (as the pipeline records a network outage):")
    var broken = bundle
    if let i = broken.claims.firstIndex(where: { $0.id == "collagen-oral-skin-elasticity" }) {
        broken.claims[i].retrieval = RetrievalRecord(
            status: .failed, retrievedAt: "2026-11-29T12:00:00Z",
            searches: [SearchRecord(source: "pubmed", parameters: [:], status: "failed", hitCount: nil,
                                    retrievedCount: 0, truncated: false,
                                    error: "ConnectionError: network unreachable")],
            problems: [])
        broken.claims[i].studyIds = []
    }
    print(ReportRenderer.render(LiteratureAssessor(bundle: broken).assess(claimId: "collagen-oral-skin-elasticity"),
                                detail: false))
    print("\n4b. Watch barely worn after the start date (SYNTHETIC):")
    print(ReportRenderer.render(engine.compare(SyntheticDemo.request(scenario: .sparseFollowUp)).personal, detail: false))
    print("\n4c. A claim too vague to check:")
    print(ReportRenderer.render(engine.assessLiterature(claimId: "collagen-vague-skin-health"), detail: true))
    print("\n4d. No Health data at all (literature assessment still works):")
    let none = engine.compare(ComparisonRequest(claimId: "collagen-oral-skin-elasticity", exposure: collagenExposure,
                                                asOf: SyntheticDemo.defaultAsOf,
                                                timeZoneIdentifier: SyntheticDemo.defaultTimeZone, observations: []))
    print("   literature: \(none.literature.status.rawValue); measurement: \(none.measurement.status.rawValue); personal: \(none.personal.status.rawValue)")
}

func runTrack2() {
    let engine = loadEngine()
    for claim in engine.bundle.claims {
        let a = engine.assessLiterature(claimId: claim.id)
        if let verdict = a.track2.verdict {
            let line: [String: Any] = ["id": claim.id, "verdict": verdict, "cited_ids": a.track2.citedIds, "note": a.track2.note]
            let data = try! JSONSerialization.data(withJSONObject: line, options: [.sortedKeys])
            print(String(decoding: data, as: UTF8.self))
        } else {
            FileHandle.standardError.write("\(claim.id): no Track 2 verdict (\(a.status.rawValue)): \(a.headline)\n".data(using: .utf8)!)
        }
    }
}

func writeFixtures(_ dir: String) {
    let url = URL(fileURLWithPath: dir, isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    let items: [(String, ComparisonRequest)] = [
        ("synthetic-rhr-clear-decrease.request.json", SyntheticDemo.request(scenario: .clearDecrease)),
        ("synthetic-rhr-no-exposure.request.json", SyntheticDemo.request(scenario: .clearDecrease, withExposure: false)),
        ("synthetic-rhr-sparse.request.json", SyntheticDemo.request(scenario: .sparseFollowUp)),
    ]
    for (name, req) in items {
        let data = try! PEJSON.encoder(pretty: false).encode(req)
        try! data.write(to: url.appendingPathComponent(name))
        print("wrote \(url.appendingPathComponent(name).path)")
    }
}

func runFacialSynthetic(_ pairs: [String]) {
    var o = SyntheticFaceOptions()
    var standard = FacialAnalyzer.standardFaceWidth
    var hair = HairMaskMode.creaseSafe
    var out: String?
    for pair in pairs {
        let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
        guard kv.count == 2 else { fail("expected key=value, got \(pair)") }
        let v = Double(kv[1])
        switch kv[0] {
        case "depth": o.creaseDepth = v ?? o.creaseDepth
        case "rough": o.roughness = v ?? o.roughness
        case "blotch": o.blotchiness = v ?? o.blotchiness
        case "roll": o.rollDegrees = v ?? 0
        case "face":
            o.faceWidth = v ?? o.faceWidth
            o.imageWidth = Int(o.faceWidth * 1.9); o.imageHeight = Int(o.faceWidth * 2.35)
        case "std": standard = v ?? standard
        case "blur": o.blurSigma = v ?? 0
        case "bright": o.brightness = v ?? 1
        case "gradient": o.lightingGradient = v ?? 0
        case "open": o.eyeOpenness = v ?? o.eyeOpenness
        case "mouth": o.mouthOpenness = v ?? 0
        case "smile": o.smile = v ?? 0
        case "seed": o.seed = UInt32(v ?? 1)
        case "dark": if v == 1 { o.skin = (110, 72, 52) }
        case "out": out = kv[1]
        case "hair": hair = HairMaskMode(rawValue: kv[1]) ?? hair
        default: fail("unknown key \(kv[0])")
        }
    }
    let (image, face) = SyntheticFace.render(o)
    if let out { try! Netpbm.ppmData(image).write(to: URL(fileURLWithPath: out)) }
    let t0 = Date()
    let a = FacialAnalyzer.analyze(image: image, faces: [face], options: FacialAnalysisOptions(faceWidth: standard, hairMask: hair))
    let elapsed = Date().timeIntervalSince(t0)
    struct Output: Encodable {
        let synthetic = true
        let accepted: Bool
        let issues: [FacialQualityIssue]
        let metrics: FacialMetricValues?
        let quality: FacialQualityValues
        let seconds: Double
    }
    printJSON(Output(accepted: a.accepted, issues: a.issues, metrics: a.metrics, quality: a.quality,
                     seconds: (elapsed * 1000).rounded() / 1000))
}

/// SYNTHETIC: rendered faces stand in for check-in photos. Baseline creases are deeper than
/// follow-up creases (a simulated improvement); some photos fail the gates on purpose.
func runFacialDemo() {
    let engine = loadEngine()
    let claimId = "collagen-oral-facial-wrinkles"
    guard engine.bundle.claims.contains(where: { $0.id == claimId }) else {
        fail("the evidence bundle has no \(claimId) claim; rebuild the bundle")
    }
    let tz = TimeZone(identifier: "America/New_York")!
    let front = PhotoMetadata(make: "Apple", model: "SYNTHETIC phone", lensModel: "SYNTHETIC front camera 2.7mm f/2.2",
                              focalLength35mm: 23)
    var back = front
    back.lensModel = "SYNTHETIC back camera 6.8mm f/1.8"
    back.focalLength35mm = 24
    // (day, crease depth, tweak, camera)
    let plan: [(String, Double, String, PhotoMetadata)] = [
        ("2026-01-05", 0.62, "", front), ("2026-01-05", 0.60, "", front), ("2026-01-11", 0.61, "", front),
        ("2026-01-17", 0.59, "smile", front), ("2026-01-18", 0.60, "", front), ("2026-01-24", 0.63, "", front),
        ("2026-03-02", 0.44, "", front), ("2026-03-08", 0.42, "blur", front), ("2026-03-09", 0.43, "", front),
        ("2026-03-15", 0.41, "", front), ("2026-03-20", 0.30, "", back), ("2026-03-21", 0.42, "", front),
    ]
    print("SYNTHETIC demo: rendered faces stand in for check-in photos. Nothing here is a real person.")
    print("Measuring \(plan.count) photos at the standard face width (600 px)...\n")
    var records: [FacialMeasurementRecord] = []
    for (i, (day, depth, tweak, camera)) in plan.enumerated() {
        var o = SyntheticFaceOptions()
        o.faceWidth = 700; o.imageWidth = 1330; o.imageHeight = 1645
        o.creaseDepth = depth; o.seed = UInt32(i + 1)
        if tweak == "smile" { o.smile = 0.2 }
        if tweak == "blur" { o.blurSigma = 4 }
        let (image, face) = SyntheticFace.render(o)
        var meta = camera
        meta.dateTimeOriginal = day.replacingOccurrences(of: "-", with: ":") + " 08:\(String(format: "%02d", i)):00"
        meta.offsetTimeOriginal = "-05:00"
        let analysis = FacialAnalyzer.analyze(image: image, faces: [face], metadata: meta)
        let r = FacialMeasurementRecord.make(photoId: "synthetic-\(i)", participantId: "synthetic-participant",
                                             analysis: analysis, metadata: meta, appRecordDate: Date(), timeZone: tz)
        records.append(r)
        let status = r.accepted ? String(format: "measured  wrinkle index %.2f", r.metrics!.wrinkleIndex)
            : "not used: " + r.issues.map(\.code.title).joined(separator: "; ")
        let lens = r.camera.lens == .front ? "front" : "back "
        print("  \(day)  \(lens)  \(status)")
    }
    let exposure = ExposureRecord(id: "synthetic-collagen", compound: AppCatalogAdapter.compound(forPeptideId: "collagen")!,
                                  startDate: LocalDate("2026-01-29")!, endDate: nil, isOngoing: true,
                                  amount: ReportedAmount(value: 10, unit: "g", frequency: "daily"))
    let request = ComparisonRequest(claimId: claimId, exposure: exposure, asOf: LocalDate("2026-03-27")!,
                                    timeZoneIdentifier: tz.identifier, observations: records.flatMap { $0.observations() })
    print("")
    print(ReportRenderer.render(engine.compare(request)))
}

func readFile(_ path: String) -> Data {
    do { return try Data(contentsOf: URL(fileURLWithPath: path)) } catch { fail("cannot read \(path): \(error)") }
}

var args = Array(CommandLine.arguments.dropFirst())
let json = args.contains("--json")
args.removeAll { $0 == "--json" }
guard let command = args.first else { print(usage); exit(0) }

switch command {
case "demo":
    runDemo()
case "claims":
    for c in loadEngine().availableClaims { print("\(c.id)\(c.isSynthetic ? "  [synthetic]" : "")  \(c.text)") }
case "assess":
    guard args.count >= 2 else { fail(usage) }
    let a = loadEngine().assessLiterature(claimId: args[1])
    if json { printJSON(a) } else { print(ReportRenderer.render(a, detail: true)) }
case "compare":
    guard args.count >= 2 else { fail(usage) }
    let data: Data
    do { data = try Data(contentsOf: URL(fileURLWithPath: args[1])) } catch { fail("cannot read \(args[1]): \(error)") }
    let request: ComparisonRequest
    do { request = try PEJSON.decoder().decode(ComparisonRequest.self, from: data) } catch { fail("invalid request: \(error)") }
    let report = loadEngine().compare(request)
    if json { printJSON(report) } else { print(ReportRenderer.render(report)) }
case "track2":
    runTrack2()
case "validate-bundle":
    do {
        let b = args.count >= 2 ? try EvidenceBundle.load(from: URL(fileURLWithPath: args[1])) : try EvidenceBundle.loadBundled()
        print("OK: bundle \(b.bundleVersion), schema \(b.schemaVersion), \(b.claims.count) claims, \(b.studies.count) studies, \(b.endpoints.count) endpoints, \(b.contentHash)")
    } catch { fail("INVALID: \(error)") }
case "fixtures":
    guard args.count >= 2 else { fail(usage) }
    writeFixtures(args[1])
case "facial-demo":
    runFacialDemo()
case "facial-synthetic":
    runFacialSynthetic(Array(args.dropFirst()))
case "facial-metrics":
    guard args.count >= 4, let w = Double(args[3]) else { fail(usage) }
    do {
        let image = try Netpbm.readPPM(readFile(args[1]))
        let zones = try Netpbm.readPFM(readFile(args[2]))
        guard zones.count == 3, zones[0].width == image.width, zones[0].height == image.height else {
            fail("zones must be a 3-channel PFM the size of the image")
        }
        let mode = args.count >= 5 ? (HairMaskMode(rawValue: args[4]) ?? .critic) : .critic
        printJSON(FacialAnalyzer.criticMetrics(image: image, wrinkleWeight: zones[0], skin: zones[1], faceWidth: w,
                                               hairMask: mode))
    } catch { fail("\(error)") }
case "facial-lab":
    guard args.count >= 3 else { fail(usage) }
    do {
        let lab = ImageFilters.lab8(try Netpbm.readPPM(readFile(args[1])))
        try Netpbm.pfmData([lab.L, lab.a, lab.b]).write(to: URL(fileURLWithPath: args[2]))
    } catch { fail("\(error)") }
default:
    fail(usage)
}
