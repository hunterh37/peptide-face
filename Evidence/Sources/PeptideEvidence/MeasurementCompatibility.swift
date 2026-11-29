import Foundation

/// HealthObservation types the subsystem understands, with their canonical units and
/// the daily value the analysis uses.
public struct MetricDefinition: Sendable, Hashable {
    public let id: MetricID
    public let label: String
    public let canonicalUnit: String
    public let dailyValueUnit: String
    public let dailyValueDescription: String
    /// nil for metrics measured from photos.
    public let healthKitTypeIdentifier: String?
}

public enum MetricCatalog {
    public static let restingHeartRate = MetricDefinition(
        id: .restingHeartRate, label: "Resting heart rate", canonicalUnit: "count/min", dailyValueUnit: "count/min",
        dailyValueDescription: "median of one source's resting heart rate samples that day",
        healthKitTypeIdentifier: "HKQuantityTypeIdentifierRestingHeartRate")
    public static let sleepAnalysis = MetricDefinition(
        id: .sleepAnalysis, label: "Sleep (time asleep)", canonicalUnit: "category", dailyValueUnit: "min",
        dailyValueDescription: "minutes asleep in the night ending that morning (one source, overlaps merged, in-bed and awake time excluded)",
        healthKitTypeIdentifier: "HKCategoryTypeIdentifierSleepAnalysis")
    public static let stepCount = MetricDefinition(
        id: .stepCount, label: "Steps", canonicalUnit: "count", dailyValueUnit: "count",
        dailyValueDescription: "step total from the single source with the most steps that day (devices are never added together)",
        healthKitTypeIdentifier: "HKQuantityTypeIdentifierStepCount")

    static let photoDay = "median of that day's accepted check-in photos from the main camera setup"
    public static let facialWrinkleIndex = MetricDefinition(
        id: .facialWrinkleIndex, label: "Wrinkle index (photos)", canonicalUnit: "index", dailyValueUnit: "index",
        dailyValueDescription: "\(photoDay): crease energy in the wrinkle zones (critic.py definition)",
        healthKitTypeIdentifier: nil)
    public static let facialWrinkleArea = MetricDefinition(
        id: .facialWrinkleArea, label: "Wrinkle area (photos)", canonicalUnit: "fraction", dailyValueUnit: "fraction",
        dailyValueDescription: "\(photoDay): share of wrinkle-zone area with visible creases",
        healthKitTypeIdentifier: nil)
    public static let facialRoughnessIndex = MetricDefinition(
        id: .facialRoughnessIndex, label: "Roughness index (photos)", canonicalUnit: "index", dailyValueUnit: "index",
        dailyValueDescription: "\(photoDay): fine skin texture (critic.py definition)", healthKitTypeIdentifier: nil)
    public static let facialBlotchinessIndex = MetricDefinition(
        id: .facialBlotchinessIndex, label: "Tone unevenness index (photos)", canonicalUnit: "index",
        dailyValueUnit: "index", dailyValueDescription: "\(photoDay): colour and dark-spot variation (critic.py blotch)",
        healthKitTypeIdentifier: nil)
    public static let photoSkinLightness = MetricDefinition(
        id: .photoSkinLightness, label: "Photo skin lightness", canonicalUnit: "L*", dailyValueUnit: "L*",
        dailyValueDescription: "\(photoDay): mean skin L* (a capture condition)", healthKitTypeIdentifier: nil)
    public static let photoSharpness = MetricDefinition(
        id: .photoSharpness, label: "Photo sharpness", canonicalUnit: "ratio", dailyValueUnit: "ratio",
        dailyValueDescription: "\(photoDay): fine-to-mid detail around the eyes (a capture condition)",
        healthKitTypeIdentifier: nil)

    /// Metrics that can measure a claim's endpoint (listed in every compatibility result).
    /// Capture conditions are not listed: they only check comparability.
    public static let all: [MetricDefinition] = [restingHeartRate, sleepAnalysis, stepCount, facialWrinkleIndex,
                                                 facialWrinkleArea, facialRoughnessIndex, facialBlotchinessIndex]

    public static func definition(_ id: MetricID) -> MetricDefinition {
        switch id {
        case .restingHeartRate: return restingHeartRate
        case .sleepAnalysis: return sleepAnalysis
        case .stepCount: return stepCount
        case .facialWrinkleIndex: return facialWrinkleIndex
        case .facialWrinkleArea: return facialWrinkleArea
        case .facialRoughnessIndex: return facialRoughnessIndex
        case .facialBlotchinessIndex: return facialBlotchinessIndex
        case .photoSkinLightness: return photoSkinLightness
        case .photoSharpness: return photoSharpness
        }
    }

    public static func metric(forHealthKitType identifier: String) -> MetricID? {
        all.first { $0.healthKitTypeIdentifier == identifier }?.id
    }
}

/// Decides whether the available observation types can measure a claim's endpoint.
/// "Cannot be measured with the available observations" is a valid, successful result.
public enum MeasurementCompatibilityEvaluator {
    public static func evaluate(endpointId: String?, endpoint: EndpointDefinition?,
                                metricsWithData: Set<MetricID>) -> MeasurementCompatibility {
        guard let endpointId else {
            return MeasurementCompatibility(
                status: .endpointNotSpecified, endpointId: nil, endpointLabel: nil, studyMeasurementMethods: [],
                metrics: matches(endpoint: nil, metricsWithData: metricsWithData, chosen: nil),
                explanation: "The claim names no measurable outcome, so no observation can be compared with it.",
                missingInputs: ["A specific, measurable outcome in the claim"])
        }
        guard let endpoint else {
            return MeasurementCompatibility(
                status: .endpointUnknown, endpointId: endpointId, endpointLabel: nil, studyMeasurementMethods: [],
                metrics: matches(endpoint: nil, metricsWithData: metricsWithData, chosen: nil),
                explanation: "The endpoint \(endpointId) is not in the endpoint catalogue.",
                missingInputs: ["An endpoint definition for \(endpointId)"])
        }
        let direct = MetricCatalog.all.filter { endpoint.role(of: $0.id)?.role == .direct }.map(\.id)
        let proxy = MetricCatalog.all.filter { endpoint.role(of: $0.id)?.role == .proxy }.map(\.id)
        let status: MeasurementStatus
        let chosen: MetricID?
        let explanation: String
        var missing: [String] = []
        if let m = direct.first(where: metricsWithData.contains) {
            status = .measurableDirect
            chosen = m
            explanation = "\(MetricCatalog.definition(m).label) data measures \(endpoint.label.lowercased()) directly. Consumer devices estimate it differently from study instruments."
        } else if !direct.isEmpty {
            status = .noAccessibleData
            chosen = nil
            let names = direct.map { MetricCatalog.definition($0).label.lowercased() }.joined(separator: " or ")
            explanation = "\(endpoint.label) could be measured from \(names), but no readable data was found. The app cannot tell whether no data exists or read access was not granted."
            missing.append("Readable \(names) data")
        } else if let m = proxy.first(where: metricsWithData.contains) {
            status = .measurableByProxyOnly
            chosen = m
            explanation = "Only an indirect proxy (\(MetricCatalog.definition(m).label.lowercased())) is available. It does not measure \(endpoint.label.lowercased()) itself."
        } else if !proxy.isEmpty {
            status = .noAccessibleData
            chosen = nil
            explanation = "Only proxy measurements could relate to \(endpoint.label.lowercased()), and none had readable data."
            missing.append("Readable proxy data")
        } else {
            status = .notMeasurable
            chosen = nil
            explanation = endpoint.notMeasurableExplanation
                ?? "None of the supported observation types measures \(endpoint.label.lowercased())."
            missing.append("A measurement of \(endpoint.label.lowercased()) (\(endpoint.measurementMethods.first ?? "study instrument"))")
        }
        return MeasurementCompatibility(
            status: status, endpointId: endpoint.id, endpointLabel: endpoint.label,
            studyMeasurementMethods: endpoint.measurementMethods,
            metrics: matches(endpoint: endpoint, metricsWithData: metricsWithData, chosen: chosen),
            explanation: explanation, missingInputs: missing)
    }

    static func matches(endpoint: EndpointDefinition?, metricsWithData: Set<MetricID>,
                        chosen: MetricID?) -> [MetricMatch] {
        MetricCatalog.all.map { def in
            let role = endpoint?.role(of: def.id)
            let kind = role?.role ?? .unrelated
            let rationale: String
            switch kind {
            case .unrelated:
                rationale = endpoint.map { "\(def.label) does not measure \($0.label.lowercased()) and is not used for this claim." }
                    ?? "Not used: the claim has no measurable endpoint."
            default:
                rationale = role?.rationale ?? ""
            }
            return MetricMatch(metric: def.id, metricLabel: def.label, role: kind,
                               availability: metricsWithData.contains(def.id) ? .hasData : .noAccessibleData,
                               usedAsResult: def.id == chosen, rationale: rationale)
        }
    }
}
