import AtelierCore
import Foundation
import FoundationModels

// The model-facing shape of a style judgment (decision 784). It has no free-text field and no number: every value is
// one of a closed list, so nothing a model writes is shown or measured (the suggestions design, "Anti-goals").

/// One product judged against every style.
@Generable(description: "One furniture product judged against each style, in the listed words only")
struct StyleJudgmentWire: Sendable, Equatable, Codable {
    @Guide(description: "One verdict for each listed style, every style exactly once")
    var verdicts: [ProfileVerdictWire]
    @Guide(
        description: "What the product is: one of the listed kinds, or notFurniture",
        .anyOf(FurnitureKind.allCases.map(\.rawValue) + [StyleJudgment.notFurnitureWord]))
    var kind: String
    @Guide(description: "The product's visible materials, each one of the listed material words")
    var materials: [String]
    @Guide(description: "How heavy the product looks", .anyOf(VisualWeight.allCases.map(\.rawValue)))
    var visualWeight: String
    @Guide(description: "What it stands on", .anyOf(Legs.allCases.map(\.rawValue)))
    var legs: String
    @Guide(description: "How much ornament it carries", .anyOf(Ornament.allCases.map(\.rawValue)))
    var ornament: String
}

/// One style's verdict.
@Generable(description: "A verdict for one style")
struct ProfileVerdictWire: Sendable, Equatable, Codable {
    @Guide(description: "The style's ID, as listed")
    var profileID: String
    @Guide(
        description: "typical: a designer would choose it for this style; compatible: it would sit well in it; off: it "
            + "would not",
        .anyOf(StyleVerdict.allCases.map(\.rawValue)))
    var verdict: String
}

extension StyleJudgmentWire {
    /// The judgment in Drawing Room's terms, checked against `profiles` (their IDs, in order) and `materialWords`. A
    /// missing, unknown or repeated profile, an unknown kind or an unknown verdict, weight, legs or ornament is a
    /// problem, an `answer` failure; a material outside `materialWords` is dropped and counted.
    ///
    /// `optional` are the profiles whose verdict the answer may leave out, the personal one: the schema cannot require
    /// each listed style, and the other verdicts are good without it. The judgment then holds no verdict for it, which
    /// reads as not judged (decision 1594).
    func converted(
        profiles: [String], optional: Set<String> = [], materialWords: [String]
    ) -> Result<StyleJudgment, StyleJudgeProblem> {
        var verdicts: [String: StyleVerdict] = [:]
        let known = Set(profiles)
        for entry in self.verdicts {
            guard known.contains(entry.profileID) else { return .failure(.unknownProfile(entry.profileID)) }
            guard verdicts[entry.profileID] == nil else { return .failure(.repeatedProfile(entry.profileID)) }
            guard let verdict = StyleVerdict(rawValue: entry.verdict) else {
                return .failure(.unknownWord(field: "verdict", word: entry.verdict))
            }
            verdicts[entry.profileID] = verdict
        }
        if let missing = profiles.first(where: { verdicts[$0] == nil && !optional.contains($0) }) {
            return .failure(.missingProfile(missing))
        }
        let notFurniture = kind == StyleJudgment.notFurnitureWord
        let furnitureKind = FurnitureKind(rawValue: kind)
        guard notFurniture || furnitureKind != nil else { return .failure(.unknownWord(field: "kind", word: kind)) }
        guard let weight = VisualWeight(rawValue: visualWeight) else {
            return .failure(.unknownWord(field: "visualWeight", word: visualWeight))
        }
        guard let legs = Legs(rawValue: legs) else { return .failure(.unknownWord(field: "legs", word: self.legs)) }
        guard let ornament = Ornament(rawValue: ornament) else {
            return .failure(.unknownWord(field: "ornament", word: self.ornament))
        }
        let allowed = Set(materialWords)
        var kept: [String] = []
        var dropped = 0
        for material in materials {
            let word = material.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if allowed.contains(word) {
                if !kept.contains(word) { kept.append(word) }
            } else {
                dropped += 1
            }
        }
        return .success(
            StyleJudgment(
                verdicts: verdicts, kind: furnitureKind, notFurniture: notFurniture, materials: kept,
                visualWeight: weight, legs: legs, ornament: ornament, droppedMaterials: dropped))
    }
}

/// Why a judge's answer was refused: an `answer` failure.
public enum StyleJudgeProblem: Error, Equatable, CustomStringConvertible {
    case missingProfile(String)
    case unknownProfile(String)
    case repeatedProfile(String)
    case unknownWord(field: String, word: String)

    public var description: String {
        switch self {
        case .missingProfile(let id): "The answer gives no verdict for the style \(id)."
        case .unknownProfile(let id): "The answer names the style \(id), which was not listed."
        case .repeatedProfile(let id): "The answer gives the style \(id) more than one verdict."
        case .unknownWord(let field, let word):
            "The answer's \(field) is \(word), which is not one of the listed words."
        }
    }
}
