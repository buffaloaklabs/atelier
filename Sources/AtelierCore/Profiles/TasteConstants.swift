import Foundation

/// A bound a learned target may not have, since a design rule marks down what it asks for (decisions 208 and 1242).
/// Either limit, when set, conflicts on its own.
public struct TasteRuleConflict: Sendable, Equatable {
    public var measure: TendencyMeasure
    /// A target whose maximum is at or below this conflicts, within `Tendency.tolerance`; `nil` when no maximum does.
    public var maximumAtMost: Double?
    /// A target whose minimum is at or above this conflicts, within `Tendency.tolerance`; `nil` when no minimum does.
    public var minimumAtLeast: Double?
    /// The rule that marks down a layout meeting such a target.
    public var ruleID: RuleID
    /// Why, in a sentence for the owner, so it cites no decision.
    public var reason: String

    public init(
        measure: TendencyMeasure, maximumAtMost: Double?, minimumAtLeast: Double?, ruleID: RuleID, reason: String
    ) {
        self.measure = measure
        self.maximumAtMost = maximumAtMost
        self.minimumAtLeast = minimumAtLeast
        self.ruleID = ruleID
        self.reason = reason
    }
}

/// The thresholds `TasteFit` proposes targets by, and the targets it never proposes. Every number is an
/// interpretation: no source gives one, and each was chosen so that a proposal rests on more than a few layouts
/// (decision 1241).
public struct TasteConstants: Sendable, Equatable {
    /// The least number of liked layouts that read a measure before a target is proposed for it: 8. Interpretation.
    public var minimumLiked: Int
    /// The percentile of the liked readings a proposed minimum lies at: 0.2, so one odd layout does not set it.
    /// Interpretation.
    public var lowerPercentile: Double
    /// The percentile of the liked readings a proposed maximum lies at: 0.8. Interpretation.
    public var upperPercentile: Double
    /// The share of the span of every sample's readings that a proposed range must be narrower than: 0.6. A wider one
    /// says that the owner likes the measure at most of its values. Interpretation.
    public var indifferenceShare: Double
    /// The least number of disliked layouts that read a measure before they are asked whether they support the target:
    /// 5. Interpretation.
    public var minimumDislikedToJudge: Int
    /// The share of the disliked layouts that must miss the target for it to be supported rather than weak: 0.5.
    /// Interpretation.
    public var dislikedOutsideShare: Double
    /// How many more liked and disliked samples a measure needs before a declined proposal may show again: 5.
    /// Interpretation.
    public var declinedRevisitSamples: Int
    /// The targets a rule marks down, which are neither proposed nor merged into the personal profile. The rows are a
    /// reading of the rules, made by hand (decision 1242).
    public var ruleConflicts: [TasteRuleConflict]

    public init(
        minimumLiked: Int, lowerPercentile: Double, upperPercentile: Double, indifferenceShare: Double,
        minimumDislikedToJudge: Int, dislikedOutsideShare: Double, declinedRevisitSamples: Int,
        ruleConflicts: [TasteRuleConflict]
    ) {
        self.minimumLiked = minimumLiked
        self.lowerPercentile = lowerPercentile
        self.upperPercentile = upperPercentile
        self.indifferenceShare = indifferenceShare
        self.minimumDislikedToJudge = minimumDislikedToJudge
        self.dislikedOutsideShare = dislikedOutsideShare
        self.declinedRevisitSamples = declinedRevisitSamples
        self.ruleConflicts = ruleConflicts
    }

    public static let standard = TasteConstants(
        minimumLiked: 8, lowerPercentile: 0.2, upperPercentile: 0.8, indifferenceShare: 0.6,
        minimumDislikedToJudge: 5, dislikedOutsideShare: 0.5, declinedRevisitSamples: 5,
        ruleConflicts: [
            // Decision 208's own case.
            TasteRuleConflict(
                measure: .ceilingLightShare, maximumAtMost: 0, minimumAtLeast: nil, ruleID: "lightingLayers",
                reason: "Lighting layers reads a ceiling light as the room's ambient light, so a room without one "
                    + "fails it."),
            TasteRuleConflict(
                measure: .lampsPerTenSquareMeters, maximumAtMost: 0, minimumAtLeast: nil, ruleID: "lightingLayers",
                reason: "Lighting layers wants a lamp by every reading and work seat."),
            // `openFloor` is 1 less the coverage `furnitureScale` measures, so each end of the coverage it accepts is
            // the other bound's limit here.
            TasteRuleConflict(
                measure: .openFloor, maximumAtMost: 1 - acceptableCoverage.upperBound,
                minimumAtLeast: 1 - acceptableCoverage.lowerBound, ruleID: "furnitureScale",
                reason: "Furniture scale scores 0 when furniture covers "
                    + "\(percent(acceptableCoverage.lowerBound)) of the floor or less, or "
                    + "\(percent(acceptableCoverage.upperBound)) or more."),
            TasteRuleConflict(
                measure: .tallPiecesAgainstWalls, maximumAtMost: 0, minimumAtLeast: nil, ruleID: "wallAnchoring",
                reason: "Anchored to the wall marks down a tall storage piece that stands free in the room."),
            TasteRuleConflict(
                measure: .rugsOffDirections, maximumAtMost: nil, minimumAtLeast: 1, ruleID: "alignment",
                reason: "Aligned to the walls marks down a rug turned off the room's directions."),
        ])

    /// The share of the floor furniture may cover before `furnitureScale` scores it 0.
    private static let acceptableCoverage = RuleConstants.standard.floorCoverageAcceptable

    private static func percent(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }

    /// The first conflict `tendency` has, in the table's order; `nil` with none. The limits are compared within
    /// `Tendency.tolerance`, since a proposed bound is widened by that much: liked readings that are all 0 propose a
    /// maximum of 1e-9, which asks for 0. A count's minimum is read as the whole number it asks for, so a target
    /// accepted while a count could have a fractional bound is held to the same limit (decision 1671).
    public func conflict(for tendency: Tendency) -> TasteRuleConflict? {
        ruleConflicts.first { conflict in
            guard conflict.measure == tendency.measure else { return false }
            if let limit = conflict.maximumAtMost, let maximum = tendency.maximum,
                maximum <= limit + Tendency.tolerance
            {
                return true
            }
            if let limit = conflict.minimumAtLeast, let minimum = tendency.minimum {
                let asked = tendency.measure.unit == .count ? Tendency.wholeMinimum(minimum) : minimum
                return asked >= limit - Tendency.tolerance
            }
            return false
        }
    }
}
