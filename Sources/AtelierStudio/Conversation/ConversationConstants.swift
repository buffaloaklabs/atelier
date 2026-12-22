import AtelierCore
import Foundation

/// The designer conversation's fixed amounts (decision 1206; the alternatives' are decision 1210's to use). Each is the
/// planner's call, changeable.
public enum ConversationConstants {
    /// How far a move goes when the request gives no length, or only a vague one ("a bit"): 6″.
    public static let defaultMoveStep = 0.1524
    /// The share of a kind's typical width and depth span one "smaller" or "larger" changes each by.
    public static let resizeStepFraction = 0.25
    /// The least an alternative arrangement stands from the current layout and from each other, in meters, by
    /// `Diversity.difference`.
    public static let alternativeMinimumDifference = 0.5
    /// What an alternative arrangement also does to at least one item it may move: move its center this far, in meters,
    /// or turn it `alternativeMinimumTurn`. `Diversity.difference` adds 1 m for an anchor against another wall, which a
    /// nudge of a few inches can do alone.
    public static let alternativeMinimumMove = 0.5
    /// In degrees.
    public static let alternativeMinimumTurn = 45.0
    /// The least share of the current plain score an alternative arrangement keeps.
    public static let alternativeScoreShare = 0.95
    /// The most alternative arrangements one request offers.
    public static let maximumAlternatives = 3
    /// A resize within this of a typical size's bound counts as at the bound, in meters: 1 mm.
    public static let boundTolerance = 0.001
    /// The widest gap between footprints at which an added item is called "beside" another, in meters: the larger of
    /// the two gaps the pose proposer's `beside` leaves by default, `RuleConstants.besideDefaultGap` (0.30 m).
    public static let besideReach = RuleConstants.standard.besideDefaultGap
}
