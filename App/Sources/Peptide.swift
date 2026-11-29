import Foundation

struct PeptideEffect: Codable, Hashable {
    var smoothing: Double
    var firmness: Double
    var glow: Double
}

struct WhatIfModel: Codable, Hashable {
    var likelyLabel: String
    var likelyPct: Int
    var unlikelyLabel: String
    var unlikelyPct: Int
    var unlikelyStrength: Double
    var effect: PeptideEffect
}

struct Peptide: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var popularity: Int
    var evidence: Int
    var tags: [String]
    var summary: String
    var studies: [String]
    var sideEffectNotes: [String]
    var whatIf: WhatIfModel
    var profile: EffectProfile?
    var route: String?
    var goal: String?
    var evidenceLabel: String?
    var evidenceScore: Int?
    var dose: String?
    var timeToAssess: String?
    var priority: String?
    var caution: String?
    var source: String?

    func recommendation(concern: String) -> Double {
        let match = tags.contains(concern.lowercased()) ? 1.0 : 0.0
        return 0.5 * Double(evidence) + 0.2 * Double(popularity) + 30 * match
    }

    static let all: [Peptide] = {
        guard let url = Bundle.main.url(forResource: "peptides", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([Peptide].self, from: data) else { return [] }
        return list
    }()
}

enum Concern {
    static let all = ["wrinkles", "texture", "firmness", "dullness", "acne"]
}
