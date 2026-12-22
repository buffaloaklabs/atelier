import Foundation

/// What repair did to one item. Every item of the layout gets exactly one entry, in the layout's item order.
public struct RepairEntry: Codable, Sendable, Equatable {
    public enum Action: String, Codable, Sendable {
        /// Untouched.
        case kept
        /// Turned to one of the room's allowed directions; `ruleID` is `alignment`. Not moved, except that a coffee table
        /// turns with the sofa it serves as one body about the sofa's center, which moves the table.
        case snapped
        /// Moved, and turned too if it was snapped first; `ruleID` is the hard rule the first move cleared.
        case shifted
        /// Made smaller, which only `RepairOptions.allowResize` allows.
        case resized
        /// The item repair could not place; the result's `rejection` says why.
        case rejected
    }

    public var itemID: String
    public var action: Action
    public var ruleID: RuleID?
    /// How far the item's center moved, in meters.
    public var displacement: Double
    /// The signed turn in degrees, counterclockwise as seen from above.
    public var rotation: Double
    /// What happened, for a person, in feet and inches.
    public var note: String

    public init(itemID: String, action: Action, ruleID: RuleID?, displacement: Double, rotation: Double, note: String) {
        self.itemID = itemID
        self.action = action
        self.ruleID = ruleID
        self.displacement = displacement
        self.rotation = rotation
        self.note = note
    }
}

/// A soft finding a kept repair scored lower than the input did: what the repair cost.
public struct SoftLoss: Codable, Sendable, Equatable {
    public var ruleID: RuleID
    /// The finding's items, openings and features, as the report names them.
    public var itemIDs: [String]
    public var openingIDs: [String]
    public var featureIDs: [String]
    /// The finding's score in the input, and in the repaired layout.
    public var before: Double
    public var after: Double

    public init(
        ruleID: RuleID, itemIDs: [String], openingIDs: [String] = [], featureIDs: [String] = [], before: Double,
        after: Double
    ) {
        self.ruleID = ruleID
        self.itemIDs = itemIDs
        self.openingIDs = openingIDs
        self.featureIDs = featureIDs
        self.before = before
        self.after = after
    }

    /// A score at the precision `description` shows it, two decimals; a loss is listed only when the two differ there.
    static func shown(_ score: Double) -> String {
        String(format: "%.2f", score)
    }

    /// "coffeeTableGap (coffee-table-1, sofa-1) 1.00 → 0.40", for a person.
    public var description: String {
        let names = itemIDs + openingIDs + featureIDs
        let subject = names.isEmpty ? "" : " (\(names.joined(separator: ", ")))"
        return "\(ruleID)\(subject) \(Self.shown(before)) → \(Self.shown(after))"
    }
}

/// What `LayoutRepairer.repair` returns: the repaired layout, or the reason there is none, and what it did.
public struct RepairResult: Codable, Sendable {
    /// Why a layout could not be repaired.
    public struct Rejection: Codable, Sendable, Equatable {
        public enum Reason: String, Codable, Sendable {
            /// The room has no door or passage, so every layout in it fails `passageConnectivity`.
            case doorlessRoom
            /// A locked item is in the way, and repair never moves one.
            case lockedItem
            /// No move of one or two items within `maximumDisplacementPerItem` clears the failure.
            case noMoveWithinLimit
            /// Every move that clears the failure leaves the soft score under the floor, zeros a soft finding or makes
            /// one the layout ignores worse, and the nearest of them is under the floor.
            case softScoreFloor
            /// Every move that clears the failure leaves the soft score under the floor, zeros a soft finding or makes
            /// one the layout ignores worse, and the nearest of them keeps the floor but takes a soft finding from above
            /// 0 in the input to 0, or makes an ignored one worse; the message says which.
            case zeroedSoftFinding
            /// `maximumPasses` moves were made and a hard failure remains.
            case passesExhausted
            /// The evaluations its caller allowed (`LayoutRepairer.repairCounting`'s `evaluationCap`) were spent first.
            case evaluationBudget
        }

        public var reason: Reason
        public var ruleID: RuleID?
        public var itemIDs: [String]
        /// Why, for a person, in feet and inches.
        public var message: String
        /// For `noMoveWithinLimit`: what would fit where the item stands, and the free wall runs near it.
        public var slot: SlotReport?

        public init(reason: Reason, ruleID: RuleID?, itemIDs: [String], message: String, slot: SlotReport? = nil) {
            self.reason = reason
            self.ruleID = ruleID
            self.itemIDs = itemIDs
            self.message = message
            self.slot = slot
        }
    }

    /// The repaired layout, which passes every hard rule; `nil` when repair rejects the input.
    public var layout: Layout?
    /// The repaired layout's full report when there is one, else the input's.
    public var report: RuleReport
    public var log: [RepairEntry]
    /// Items moved or resized.
    public var itemsMoved: Int
    /// Items turned to one of the room's directions, whether or not they were then moved.
    public var itemsSnapped: Int
    /// The sum of every item's displacement, in meters.
    public var totalDisplacement: Double
    public var softScoreBefore: Double
    /// The repaired layout's soft score; `nil` when repair rejects the input.
    public var softScoreAfter: Double?
    public var rejection: Rejection?
    /// How many snaps (an item, or a sofa and the table it serves, turned together) the snapping step did not make
    /// because the layout's soft score would fall under the floor. Squaring a seat turned toward what it faces can cost
    /// `seatingFacesFocal` more than it gains in `alignment`.
    public var snapsRefusedForScore: Int
    /// Every soft finding the repaired layout scores lower than the input did at two decimals, in report order, with
    /// both scores, without those it ignores; empty when repair rejects the input.
    public var softLosses: [SoftLoss]

    public init(
        layout: Layout?, report: RuleReport, log: [RepairEntry], itemsMoved: Int, itemsSnapped: Int,
        totalDisplacement: Double, softScoreBefore: Double, softScoreAfter: Double?, rejection: Rejection?,
        snapsRefusedForScore: Int = 0, softLosses: [SoftLoss] = []
    ) {
        self.layout = layout
        self.report = report
        self.log = log
        self.itemsMoved = itemsMoved
        self.itemsSnapped = itemsSnapped
        self.totalDisplacement = totalDisplacement
        self.softScoreBefore = softScoreBefore
        self.softScoreAfter = softScoreAfter
        self.rejection = rejection
        self.snapsRefusedForScore = snapsRefusedForScore
        self.softLosses = softLosses
    }

    /// The largest turn any item was given, in degrees, unsigned.
    public var largestRotation: Double {
        log.map { abs($0.rotation) }.max() ?? 0
    }
}
