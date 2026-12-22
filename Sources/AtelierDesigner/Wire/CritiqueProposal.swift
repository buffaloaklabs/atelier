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

/// A critic's review of one candidate layout when the critic may add an item (`CritiqueLoop.addPlacer`; decision 1217):
/// `CandidateReview` with `ProposedEditWithAdds` revisions. It is a type of its own so that `CandidateReview`'s schema,
/// which a critic that may not add is sent, stays byte for byte.
@Generable(description: "A review of one candidate layout")
public struct CandidateReviewWithAdds: Sendable, Equatable {
    @Guide(description: "true to keep the candidate as it is, and then any revisions are ignored; false to revise it")
    public var keep: Bool
    @Guide(description: "Two or three sentences on what works and what the revisions fix")
    public var rationale: String
    @Guide(description: "The revisions, applied in order when keep is false; empty when keep is true")
    public var revisions: [ProposedEditWithAdds]

    public init(keep: Bool, rationale: String, revisions: [ProposedEditWithAdds]) {
        self.keep = keep
        self.rationale = rationale
        self.revisions = revisions
    }
}

/// One revision to a candidate: move, turn or remove one item, or add one by its kind and zone. An add has no size
/// and no position: Core chooses both, and `itemID`, `x`, `z` and `yawDegrees` given with one are ignored.
@Generable(description: "One revision: move, rotate or remove one item, or add one")
public struct ProposedEditWithAdds: Sendable, Equatable {
    @Guide(description: "What to do", .anyOf(ProposedEditWithAdds.operations))
    public var operation: String
    @Guide(
        description: "For move, rotate and remove: the ID of the item, as the candidate's placement names it; "
            + "otherwise omit")
    public var itemID: String?
    @Guide(description: "For move: the new footprint center x in meters; otherwise omit")
    public var x: Double?
    @Guide(description: "For move: the new footprint center z in meters; otherwise omit")
    public var z: Double?
    @Guide(description: "For rotate: the new yaw in degrees counterclockwise seen from above; otherwise omit")
    public var yawDegrees: Double?
    @Guide(
        description: "For add: the kind of furniture; otherwise omit", .anyOf(FurnitureKind.allCases.map(\.rawValue)))
    public var kind: String?
    @Guide(
        description: "For add: the ID of the zone the item joins, as the candidate's placement names it; "
            + "otherwise omit")
    public var zoneID: String?

    /// The values `operation` may take.
    public static let operations = ProposedEdit.operations + ["add"]

    public init(
        operation: String, itemID: String? = nil, x: Double? = nil, z: Double? = nil, yawDegrees: Double? = nil,
        kind: String? = nil, zoneID: String? = nil
    ) {
        self.operation = operation
        self.itemID = itemID
        self.x = x
        self.z = z
        self.yawDegrees = yawDegrees
        self.kind = kind
        self.zoneID = zoneID
    }

    /// The edit operation this revision states in `layout`, the candidate as the revisions before it left it, or why it
    /// states none. An `add` becomes a `place` of the item `placer` finds a place for; it is an issue when it names no
    /// kind or no zone of the layout, when nowhere takes the item, or when the task was canceled before a place was found.
    /// The critic's own words in an issue are cleaned and cut at 60 characters, since the studio shows them. Every other operation converts as `ProposedEdit`
    /// does.
    public func converted(
        placer: any CriticAddPlacing, layout: Layout, room: PreparedRoom, profile: DesignProfile?
    ) -> (EditOperation?, ValidationIssue?) {
        func quoted(_ text: String) -> String { QuotedName.clean(text, maximumLength: 60) }
        guard Self.operations.contains(operation) else {
            return (
                nil,
                ValidationIssue(
                    path: "/operation",
                    problem: "is '\(quoted(operation))'; a revision may only move, rotate, remove or add an item")
            )
        }
        guard operation == "add" else {
            return ProposedEdit(operation: operation, itemID: itemID ?? "", x: x, z: z, yawDegrees: yawDegrees)
                .converted()
        }
        guard let kind = kind.flatMap(FurnitureKind.init(rawValue:)) else {
            return (
                nil,
                ValidationIssue(
                    path: "/kind",
                    problem: kind.flatMap { $0.isEmpty ? nil : "is '\(quoted($0))', which is not a kind of furniture" }
                        ?? "is missing; an add names a kind of furniture and a zone")
            )
        }
        guard let zoneID, !zoneID.isEmpty else {
            return (
                nil,
                ValidationIssue(path: "/zoneID", problem: "is missing; an add names a kind of furniture and a zone")
            )
        }
        guard layout.zone(zoneID) != nil else {
            return (
                nil,
                ValidationIssue(
                    path: "/zoneID", problem: "is '\(quoted(zoneID))', which is not a zone of the layout")
            )
        }
        guard let item = placer.place(kind: kind, zoneID: zoneID, in: layout, room: room, profile: profile) else {
            return (
                nil,
                ValidationIssue(
                    path: "/kind",
                    problem: Task.isCancelled
                        ? "is '\(kind.rawValue)', and the search for its place was stopped"
                        : "is '\(kind.rawValue)', and nowhere takes one without failing a hard rule")
            )
        }
        return (.place(item: item), nil)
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
