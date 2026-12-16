import AtelierCore
import Foundation

/// One of matching's numbers, with its imperial value and where it comes from.
public struct SuggestionConstant: Sendable, Equatable {
    public var value: Double
    /// The value in the words a person reads: `6″`, `10%`.
    public var imperial: String
    public var source: String

    public init(_ value: Double, imperial: String, source: String = "interpretation") {
        self.value = value
        self.imperial = imperial
        self.source = source
    }
}

/// Matching's numbers (the suggestions design, 5.5; decision 870). They are not rule thresholds, so they stay out of
/// `RuleConstants` and its perturbation test; each is an interpretation, changeable.
public enum SuggestionConstants {
    // Size prefilter: an axis matches within the larger of a length and a share of the item's size.
    public static let widthTolerance = SuggestionConstant(0.15, imperial: "6″")
    public static let widthToleranceShare = SuggestionConstant(0.10, imperial: "10%")
    public static let depthTolerance = SuggestionConstant(0.10, imperial: "4″")
    public static let depthToleranceShare = SuggestionConstant(0.10, imperial: "10%")
    public static let heightTolerance = SuggestionConstant(0.10, imperial: "4″")
    public static let heightToleranceShare = SuggestionConstant(0.15, imperial: "15%")

    // The score: a weighted sum of size closeness, style and taste. Style is a weak signal while the judge's precision
    // of typical stays under the bake-off's bar (about 0.43 against 0.50, pooled), so ranking leans on size and taste,
    // and kind, budget and fit filter and order before any score (decision 870). Raise `styleWeight` when the judge
    // improves; the weights sum to 1.
    public static let sizeWeight = SuggestionConstant(0.5, imperial: "0.5")
    public static let styleWeight = SuggestionConstant(0.2, imperial: "0.2")
    public static let tasteWeight = SuggestionConstant(0.3, imperial: "0.3")

    /// Style's score for each verdict.
    public static let typicalScore = SuggestionConstant(1, imperial: "1", source: "the suggestions design, 5.5")
    public static let compatibleScore = SuggestionConstant(0.5, imperial: "0.5", source: "the suggestions design, 5.5")

    /// How many days after its refresh deadline a source's expired product is kept and offered by Show expired,
    /// before the purge removes it (decision 957). The host's reading of the terms, not a figure any source states:
    /// a source's own `removalDeadlineDays`, when it is shorter, and the owner's tightenings cap it.
    public static let expiredGraceDays = SuggestionConstant(7, imperial: "7 days")

    /// How many of the best candidates the rules check (`PieceFit`).
    public static let shortlist = 12

    /// The kinds a profile's `heightBias: low` breaks ties for, as the `lowness` tendency reads them: floor-mounted
    /// lounge seats, ottomans, and coffee, side and console tables.
    public static let lownessKinds: Set<FurnitureKind> = [
        .sofa, .loveseat, .sectional, .armchair, .bench, .ottoman, .coffeeTable, .sideTable, .consoleTable,
    ]

    /// The tolerance on one axis for an item `itemValue` meters long on it.
    public static func tolerance(_ length: SuggestionConstant, share: SuggestionConstant, itemValue: Double) -> Double {
        max(length.value, share.value * itemValue)
    }

    /// Every constant, by name, for the docs and the tests.
    public static let all: [(name: String, constant: SuggestionConstant)] = [
        ("widthTolerance", widthTolerance), ("widthToleranceShare", widthToleranceShare),
        ("depthTolerance", depthTolerance), ("depthToleranceShare", depthToleranceShare),
        ("heightTolerance", heightTolerance), ("heightToleranceShare", heightToleranceShare),
        ("sizeWeight", sizeWeight), ("styleWeight", styleWeight), ("tasteWeight", tasteWeight),
        ("typicalScore", typicalScore), ("compatibleScore", compatibleScore),
        ("expiredGraceDays", expiredGraceDays),
    ]
}
