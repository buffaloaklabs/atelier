import AtelierCore
import FoundationModels

// The model-facing shapes of a critic's answers. Flat, string IDs; nothing here is trusted until
// `ProposedEdit.converted()` and `EditApplier` have checked it against the room and the layout.

/// A critic's review of one candidate layout: whether to keep it as it is, why, and the revisions it wants.
@Generable(description: "A review of one candidate layout")
public struct CandidateReview: Sendable, Equatable {
    @Guide(description: "true to keep the candidate as it is, and then any revisions are ignored; false to revise it")
    public var keep: Bool
    @Guide(description: "Two or three sentences on what works and what the revisions fix")
    public var rationale: String
    @Guide(description: "The revisions, applied in order when keep is false; empty when keep is true")
    public var revisions: [ProposedEdit]

    public init(keep: Bool, rationale: String, revisions: [ProposedEdit]) {
        self.keep = keep
        self.rationale = rationale
        self.revisions = revisions
    }
}

/// One revision to a candidate: move, turn or remove one item.
@Generable(description: "One revision: move, rotate or remove one item")
public struct ProposedEdit: Sendable, Equatable {
    @Guide(description: "What to do to the item", .anyOf(ProposedEdit.operations))
    public var operation: String
    @Guide(description: "The ID of the item, as the candidate's placement names it")
    public var itemID: String
    @Guide(description: "For move: the new footprint center x in meters; otherwise omit")
    public var x: Double?
    @Guide(description: "For move: the new footprint center z in meters; otherwise omit")
    public var z: Double?
    @Guide(description: "For rotate: the new yaw in degrees counterclockwise seen from above; otherwise omit")
    public var yawDegrees: Double?

    /// The values `operation` may take.
    public static let operations = ["move", "rotate", "remove"]

    public init(operation: String, itemID: String, x: Double? = nil, z: Double? = nil, yawDegrees: Double? = nil) {
        self.operation = operation
        self.itemID = itemID
        self.x = x
        self.z = z
        self.yawDegrees = yawDegrees
    }

    /// The edit operation this revision states, or why it states none: an operation other than `move`, `rotate` and
    /// `remove`, an empty item ID, a `move` without both `x` and `z`, or a `rotate` without `yawDegrees`. The issue's
    /// path is relative to the revision (`/x`, `/operation`); a caller prefixes the revision's own path. Whether the
    /// numbers are finite, and whether the item may be edited, is `EditApplier`'s to judge.
    public func converted() -> (EditOperation?, ValidationIssue?) {
        guard !itemID.isEmpty else {
            return (nil, ValidationIssue(path: "/itemID", problem: "is empty; a revision names the item it changes"))
        }
        switch operation {
        case "move":
            guard let x else { return (nil, ValidationIssue(path: "/x", problem: "is missing; a move needs x and z")) }
            guard let z else { return (nil, ValidationIssue(path: "/z", problem: "is missing; a move needs x and z")) }
            return (.move(itemID: itemID, position: Vec2(x: x, z: z)), nil)
        case "rotate":
            guard let yawDegrees else {
                return (nil, ValidationIssue(path: "/yawDegrees", problem: "is missing; a rotate needs yawDegrees"))
            }
            return (.rotate(itemID: itemID, yawDegrees: yawDegrees), nil)
        case "remove":
            return (.remove(itemID: itemID), nil)
        default:
            return (
                nil,
                ValidationIssue(
                    path: "/operation",
                    problem: "is '\(operation)'; a revision may only move, rotate or remove an item")
            )
        }
    }
}

/// The critic's choice among the candidates.
@Generable(description: "The candidate chosen")
public struct CandidateChoice: Sendable, Equatable {
    @Guide(description: "The ID of the chosen candidate, exactly as the comparison table gives it")
    public var candidateID: String
    @Guide(description: "Two or three sentences on why it is the best for the person in the brief")
    public var rationale: String

    public init(candidateID: String, rationale: String) {
        self.candidateID = candidateID
        self.rationale = rationale
    }
}
