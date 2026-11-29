import Foundation

/// Plain-text rendering of results, used by the CLI and for sharing/debugging.
public enum ReportRenderer {
    public static func render(_ r: ClaimComparisonReport, detail: Bool = true) -> String {
        var lines: [String] = []
        lines.append("CLAIM \(r.claim.id)\(r.claim.isSynthetic ? "  [SYNTHETIC]" : "")")
        lines.append("  \"\(r.claim.text)\"")
        for n in r.notices { lines.append("  ! \(n)") }
        lines.append("")
        lines.append(render(r.literature, detail: detail))
        lines.append("")
        lines.append(render(r.measurement))
        lines.append("")
        lines.append(render(r.personal, detail: detail))
        lines.append("")
        lines.append("  versions: contracts \(r.schemaVersion), analysis \(r.analysisVersion), evidence bundle \(r.evidenceBundleVersion)")
        return lines.joined(separator: "\n")
    }

    public static func render(_ a: LiteratureAssessment, detail: Bool = true) -> String {
        var lines = ["1. LITERATURE: \(a.status.rawValue)  (retrieval: \(a.retrieval.status.rawValue)\(a.retrieval.retrievedAt.map { ", \($0)" } ?? ""))",
                     "   \(a.headline)"]
        for e in a.operationalErrors { lines.append("   operational: \(e)") }
        if let t = a.track2.verdict {
            lines.append("   Track 2 export: \(t)  (\(a.track2.citedIds.count) cited ids)")
        } else {
            lines.append("   Track 2 export: no verdict (not assessed)")
        }
        guard detail, !a.appraisals.isEmpty else {
            if detail { for l in a.limitations { lines.append("   - \(l)") } }
            return lines.joined(separator: "\n")
        }
        let c = a.counts
        lines.append("   counted: \(c.supports) supporting, \(c.against) against, \(c.nullResults) null, \(c.mixed) mixed; listed: \(c.uninformative) without a between-group result, \(c.indirect) indirect, \(c.preclinical) preclinical, \(c.notApplicable) not applicable")
        lines.append("   studies:")
        for s in a.appraisals {
            let mark = s.counted ? "*" : " "
            let n = s.sampleSize.map { "n=\($0)" } ?? "n=?"
            let effect = s.reportedEffect.map { e in
                " [\(e.metric) \(e.value)\(e.ciLower.map { " (\($0) to \(e.ciUpper ?? .nan))" } ?? "")]"
            } ?? ""
            lines.append("    \(mark) \(s.contribution.rawValue.padding(toLength: 13, withPad: " ", startingAt: 0)) \(s.applicability.rawValue.padding(toLength: 19, withPad: " ", startingAt: 0)) \(s.citation) | \(s.design.label), \(n)\(effect)")
            lines.append("        \(s.findingSummary)")
            for note in s.applicabilityNotes { lines.append("        - \(note)") }
            if let pmid = s.identifiers.first(where: { $0.kind == "pmid" }) { lines.append("        \(pmid.url)") }
        }
        lines.append("   (* = counted in the status)")
        lines.append("   qualifiers:")
        for q in a.qualifiers { lines.append("    - [\(q.code)] \(q.text)") }
        for l in a.limitations { lines.append("   - \(l)") }
        return lines.joined(separator: "\n")
    }

    public static func render(_ m: MeasurementCompatibility) -> String {
        var lines = ["2. MEASUREMENT: \(m.status.rawValue)\(m.endpointLabel.map { " (endpoint: \($0))" } ?? "")",
                     "   \(m.explanation)"]
        if !m.studyMeasurementMethods.isEmpty {
            lines.append("   studies measure it with: \(m.studyMeasurementMethods.joined(separator: "; "))")
        }
        for x in m.metrics {
            lines.append("   - \(x.metricLabel): \(x.role.rawValue), \(x.availability.rawValue)\(x.usedAsResult ? ", USED AS RESULT" : "")")
        }
        for i in m.missingInputs { lines.append("   missing: \(i)") }
        return lines.joined(separator: "\n")
    }

    public static func render(_ p: PersonalObservationResult, detail: Bool = true) -> String {
        var lines = ["3. PERSONAL OBSERVATION: \(p.status.rawValue)  (framing: \(p.framing.rawValue))",
                     "   \(p.headline)"]
        if let w = p.windows { lines.append("   windows: baseline \(w.baseline), follow-up \(w.followUp)") }
        for (name, s) in [("baseline", p.baseline), ("follow-up", p.followUp)] {
            guard let s else { continue }
            lines.append("   \(name): \(s.coveredDays)/\(s.dayCount) days covered, median \(fmt(s.median)) \(s.unit), IQR \(fmt(s.p25))-\(fmt(s.p75))\(s.inaccessibleDays > 0 ? ", \(s.inaccessibleDays) days not readable" : "")")
        }
        if let c = p.change {
            lines.append("   change: \(fmt(c.absolute)) \(c.unit)\(c.relativePercent.map { " (\(fmt($0))%)" } ?? ""); threshold \(fmt(c.threshold)) \(c.unit); clear: \(c.isClear)")
            if let note = c.relativeNote { lines.append("   \(note)") }
        }
        for ctx in p.context {
            let change = ctx.change.map { "\(fmt($0.absolute)) \($0.unit)" } ?? "not enough data"
            lines.append("   context (\(ctx.metric.rawValue)): change \(change). \(ctx.note)")
        }
        if let s = p.sources, !s.daysBySource.isEmpty {
            lines.append("   sources: " + s.daysBySource.sorted { $0.key < $1.key }
                .map { "\(s.sourceNames[$0.key] ?? $0.key) (\($0.value) days)" }.joined(separator: ", "))
        }
        if !p.excludedSamples.isEmpty {
            lines.append("   excluded samples: " + p.excludedSamples.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
        }
        if detail {
            for c in p.checks { lines.append("   check \(c.code): \(c.outcome.rawValue) - \(c.detail)") }
        }
        for r in p.reasons { lines.append("   reason: \(r)") }
        for m in p.missingInputs { lines.append("   missing: \(m)") }
        if detail { for l in p.limitations { lines.append("   - \(l)") } }
        return lines.joined(separator: "\n")
    }

    static func fmt(_ x: Double?) -> String {
        guard let x, x.isFinite else { return "-" }
        return ObservationAnalyzer.format(x)
    }
}
