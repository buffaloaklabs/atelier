import AtelierCore
import Foundation

/// What the owner decides on a room update's review (decisions 1043, 1052, 1375, 1388, 1458, 1460 and 1461): for each
/// conflicting value, floor and closet shape, whether to keep theirs, where they changed the default; which proposed
/// features and new closets to bring in; and which features gone from the plan and which closets to take out. Empty
/// means every default.
public struct RoomUpdateChoices: Sendable, Equatable {
    /// A value, by the updated room's IDs, to whether the owner's old value is kept over MagicPlan's new one.
    public var keepOld: [UnconfirmedValue: Bool]
    /// A feature proposal's ID to whether it is brought in, where the owner changed its box.
    public var features: [String: Bool]
    /// The ID of a feature gone from the plan to whether it is taken out, where the owner changed its box; `gone` says
    /// the default.
    public var removals: [String: Bool]
    /// What becomes of a feature gone from the plan that `removals` does not name.
    public var gone: GoneFeatures
    /// A closet's ID to whether the owner's shape is kept over MagicPlan's, where the owner changed the default.
    public var keepOldShape: [String: Bool]
    /// Whether the owner's floor is kept over MagicPlan's, where the owner changed the default (decision 1388).
    public var keepOldFloor: Bool?
    /// The ID of a closet gone from the plan, or of one with no place in the updated room, to whether it is taken out
    /// (decisions 1459 and 1461). It does nothing to any other closet.
    public var closetRemovals: [String: Bool]
    /// A new closet's `foundIndex` to whether it is added, where the owner changed its box (decision 1460).
    public var closets: [Int: Bool]
    /// Whether the defaults add new closets and take out those gone from the plan. When false only `closets` and
    /// `closetRemovals` do.
    public var bringsClosets: Bool
    /// Whether those defaults also add a new closet whose only reason to stay out is that an earlier import offered it
    /// (`UncheckedReason.hadEarlier`). The app leaves its box unchecked; the command's `--accept-closets` adds it
    /// (decision 1464).
    public var bringsClosetsLeftOut: Bool

    /// What becomes of the features gone from the plan. One that stays keeps its uid, so a later update can still take
    /// it out.
    public enum GoneFeatures: Sendable, Equatable {
        /// Each is taken out.
        case remove
        /// Each is taken out, but not while the review offers a new object of its `updateFamily` that is not brought in:
        /// MagicPlan may have redrawn it under another uid.
        case removeUnlessRedrawn
        /// Each stays.
        case leave
    }

    public init(
        keepOld: [UnconfirmedValue: Bool] = [:], features: [String: Bool] = [:], removals: [String: Bool] = [:],
        gone: GoneFeatures = .removeUnlessRedrawn, keepOldShape: [String: Bool] = [:],
        closetRemovals: [String: Bool] = [:], closets: [Int: Bool] = [:], bringsClosets: Bool = true,
        bringsClosetsLeftOut: Bool = false, keepOldFloor: Bool? = nil
    ) {
        self.gone = gone
        self.keepOldShape = keepOldShape
        self.keepOldFloor = keepOldFloor
        self.closetRemovals = closetRemovals
        self.closets = closets
        self.bringsClosets = bringsClosets
        self.bringsClosetsLeftOut = bringsClosetsLeftOut
        self.keepOld = keepOld
        self.features = features
        self.removals = removals
    }

    public static let defaults = RoomUpdateChoices()
}

/// What MagicPlan said about the room at the import that last added or updated it, its found room as imported: the
/// numbers a conflict compares (decision 1052), and the opening kinds a kind change compares (decision 1055).
public struct PreviousImport: Sendable, Equatable {
    /// The found room as the importer made it, never the house room.
    public var room: Room
    /// Whether its opening IDs are the house room's: true for a room added from it, false for one updated from it,
    /// whose openings are then found by `sourceUID` alone.
    public var sharesIDs: Bool
    /// The floor MagicPlan last gave the room: `room`'s, else an earlier import's, since a plan with no floor type says
    /// nothing of it (decision 1388).
    public var floor: SurfaceFinish?

    public init(room: Room, sharesIDs: Bool, floor: SurfaceFinish? = nil) {
        self.room = room
        self.sharesIDs = sharesIDs
        self.floor = room.surfaces?.floor ?? floor
    }

    /// MagicPlan's earlier opening for the house opening `opening`: by `sourceUID`, else by ID when they are shared.
    func opening(for opening: Opening) -> Opening? {
        if let uid = opening.sourceUID, let match = room.openings.first(where: { $0.sourceUID == uid }) { return match }
        return sharesIDs ? room.opening(opening.id) : nil
    }
}

/// Something of the owner's an update cannot carry, and why: always named, never dropped silently.
public struct DroppedAnswer: Sendable, Equatable {
    /// "window-2's covering".
    public var what: String
    /// "the window is gone".
    public var why: String
}

/// A value the owner may have measured that MagicPlan now gives another number for (decision 1043).
public struct ValueConflict: Sendable, Equatable, Identifiable {
    public var value: UnconfirmedValue
    public var old: Double
    public var new: Double
    /// Whether the owner's old value is kept, by the owner's choice or by default.
    public var keepsOld: Bool
    /// The default: the owner's when MagicPlan has no earlier number to compare, MagicPlan's when it changed its own
    /// (decision 1052).
    public var keepsOldByDefault: Bool

    public var id: UnconfirmedValue { value }
}

/// A room update, planned: the updated room and what changed, for the review and for applying (decisions 1042 to
/// 1045). Pure: built from the house room, the found room and the owner's choices, with no file read.
public struct RoomUpdatePlan: Sendable {
    public enum WallChange: Sendable, Equatable {
        case moved(wallID: String, by: Double)
        case split(wallID: String, into: [String])
        case merged(wallIDs: [String], into: String)
        case added(wallID: String)
        case removed(wallID: String)
    }

    public enum OpeningChange: Sendable, Equatable {
        case moved(openingID: String, by: Double)
        case resized(openingID: String, from: Double, to: Double)
        case added(openingID: String, kind: Opening.Kind, needsSwing: Bool)
        /// An opening MagicPlan draws up to its ceiling, `from` tall, cut to fit under the room's (decision 1577).
        case cut(openingID: String, from: Double, to: Double)
        /// `why` says why one the owner added by hand could not be kept (decision 1459).
        case removed(openingID: String, kind: Opening.Kind, why: String? = nil)
        case kindChanged(openingID: String, from: Opening.Kind, to: Opening.Kind)
    }

    /// What happens to a feature: a proposal brought in as a new feature, an old feature moved to MagicPlan's place, a
    /// proposal left out, an old feature that never came from MagicPlan, or one that did and is no longer placed there
    /// (decision 1375).
    public enum FeatureOutcome: Sendable, Equatable {
        case added(featureID: String, proposal: String)
        case moved(featureID: String, proposal: String, by: Double)
        case notBroughtIn(proposal: String)
        case onlyInDrawingRoom(featureID: String)
        /// It came from MagicPlan, is gone from the plan, and is taken out.
        case removed(featureID: String)
        /// It is gone from the plan and kept: the owner unchecked its removal, or the variants `namedBy` face it.
        case keptThoughGone(featureID: String, namedBy: [String])
        /// It is gone from the plan and kept, because the layouts of the variants `unread` cannot be read and may face it.
        case keptUnread(featureID: String, unread: [String])
        /// It is gone from the plan and nobody decided to take it out (`RoomUpdateChoices.gone`).
        case leftThoughGone(featureID: String)
        /// It is gone from the plan and stays until the owner decides: a new object of its family is not brought in, and
        /// may be it, redrawn.
        case perhapsRedrawn(featureID: String)
        /// The plan still has it but cannot place it, so it is kept: `placement` is its proposal's, `nil` when it is no
        /// longer read as a fixed object.
        case keptUnplaced(featureID: String, placement: FeatureProposal.Placement?)
        /// The owner confirmed or changed it, and the plan has it as it was: it keeps the owner's place and size, with
        /// nothing to ask (decision 1726).
        case keptAsYours(featureID: String)
        /// It is gone from the plan, the owner confirmed or changed it, and it stays with its uid until they choose
        /// (decision 1727).
        case goneButYours(featureID: String)
        /// The plan has its uid in two parts of the room, so which is it is not known, and it is kept (decision 1817).
        case keptAmbiguous(featureID: String)

        /// Why a proposal's box starts unchecked, and why `--accept-features` leaves it out (decisions 1726 to 1728).
        public enum UncheckedReason: Sendable, Equatable {
            /// The owner took it out of the room by hand.
            case removedByHand
            /// It is new to the room, and a line of the room's history that cannot be read may say it was taken out.
            case historyUnread
            /// It would stand in the one the owner added by hand.
            case overlaps(featureID: String)
            /// It is one the owner confirmed or changed, and MagicPlan has moved or resized it since the earlier plan.
            case yoursAndMoved
            /// The same, with no earlier plan to say whether MagicPlan did.
            case yoursWithNoEarlierPlan
            /// The owner set it to a built-in, and MagicPlan has a cabinet of a kind.
            case yourKind
            /// The plan has its uid on another object too, in the room or a closet of it (decision 1817).
            case sharedID

            /// Whether it chooses between what the owner has and what MagicPlan has, as `--take-magicplan` does.
            public var isYours: Bool {
                switch self {
                case .yoursAndMoved, .yoursWithNoEarlierPlan, .yourKind: true
                case .removedByHand, .historyUnread, .overlaps, .sharedID: false
                }
            }
        }

        /// The room's feature it is about; `nil` for a proposal left out.
        public var featureID: String? {
            switch self {
            case .added(let id, _), .moved(let id, _, _), .onlyInDrawingRoom(let id), .removed(let id),
                .keptThoughGone(let id, _), .keptUnread(let id, _), .leftThoughGone(let id),
                .perhapsRedrawn(let id), .keptUnplaced(let id, _), .keptAsYours(let id), .goneButYours(let id),
                .keptAmbiguous(let id):
                id
            case .notBroughtIn: nil
            }
        }
    }

    /// What happens to a closet the room has, or to one that is new in the plan (decisions 1457 to 1461).
    public enum ClosetOutcome: Sendable, Equatable {
        case unchanged(closetID: String)
        /// MagicPlan's shape, ceiling, name or doors taken, or a door lost; `from` is the house's old closet, to compare.
        case changed(closetID: String, from: Closet)
        /// A drawn closet moved with its door.
        case movedWithDoor(closetID: String, by: Double)
        /// Kept as it was although the plan says otherwise, and why.
        case kept(closetID: String, why: String)
        /// Still MagicPlan's, with no place and nothing to choose that would give it one: dropped.
        case dropped(closetID: String, why: String)
        /// The owner's in shape or ceiling, or gone from the plan and kept by the owner, with no place: Update is off
        /// until its removal is chosen (`RoomUpdateChoices.closetRemovals`).
        case blocked(closetID: String, why: String)
        /// Taken out: gone from the plan, or by the owner's choice.
        case removed(closetID: String)
        /// New in the plan and added as `closetID`.
        case added(closetID: String, foundIndex: Int)
        /// New in the plan and not added: `reason` says why it is not checked by default, when there is one beyond the
        /// owner's choice.
        case offered(foundIndex: Int, reason: UncheckedReason?)
        /// New in the plan and cannot be added, and why.
        case refused(foundIndex: Int, why: String)
        /// Gone from the plan and still in the room. `canRemove` is false while a layout that cannot be read may have
        /// furniture in it.
        case leftThoughGone(closetID: String, canRemove: Bool)

        /// Why a new closet starts unchecked (decision 1460).
        public enum UncheckedReason: Sendable, Equatable {
            /// It is a room of its own in the house, of this name.
            case ownRoom(name: String)
            /// An earlier import offered it and the room does not have it: it was left out then, or removed since.
            case hadEarlier
        }

        /// The box that takes the closet out, and whether it is checked; `nil` for a closet with none. One gone from the
        /// plan has none while a layout that cannot be read may have furniture in it, nor has one that is dropped, since
        /// neither choice would change anything.
        var removalBox: (closetID: String, isRemoved: Bool)? {
            switch self {
            case .removed(let id): (id, true)
            case .blocked(let id, _), .leftThoughGone(let id, canRemove: true): (id, false)
            case .unchanged, .changed, .movedWithDoor, .kept, .dropped, .added, .offered, .refused, .leftThoughGone:
                nil
            }
        }
    }

    /// The first rule that matched the rooms.
    public var match: RoomUpdateMatch
    public var correspondence: RoomCorrespondence
    /// The house room before the update.
    public var before: Room
    /// The updated room, normalized: validated when `issues` is empty.
    public var room: Room
    /// Why the updated room does not validate; Update is off until it does.
    public var issues: [ValidationIssue]
    public var walls: [WallChange]
    /// The house room's ceiling and the updated room's, when they differ by more than a millimeter: not MagicPlan's where
    /// the owner's stands (decision 1578).
    public var ceiling: (old: Double, new: Double)?
    public var openings: [OpeningChange]
    /// Every proposal MagicPlan places, in its order, and whether it is brought in.
    public var proposals: [FeatureProposal]
    public var accepted: Set<String>
    public var features: [FeatureOutcome]
    /// What the box that takes a feature gone from the plan out shows with no choice made of its removal and every other
    /// choice as it is, by the feature's ID (decision 1579).
    public var featureRemovalDefaults: [String: Bool] = [:]
    /// Why each proposal that does starts unchecked, by its ID (decisions 1726 to 1728).
    public var uncheckedFeatures: [String: FeatureOutcome.UncheckedReason] = [:]
    /// The proposals with nothing to choose: each is a feature of the owner's that MagicPlan has not changed.
    public var settledFeatures: Set<String> = []
    /// Each placed proposal that is a feature the room already has, to that feature's ID, brought in or not.
    public var matchedFeatures: [String: String]
    /// An added feature's ID to the finish it took from its run, in words (decision 1375).
    public var finishesTaken: [String: String]
    /// An added feature's ID to the room it was moved from and the finish it kept, in words (decision 1475).
    public var finishesKept: [String: String] = [:]
    /// A feature the updated outline no longer held, by its ID, to how far it moved to the plan's place with its wall.
    public var movedWithWall: [String: Double]
    /// A feature the plan does not place and the updated outline no longer held, by its ID, to how far it was slid back
    /// inside.
    public var slidIn: [String: Double]
    /// The hung features that hang lower or are shorter than they were or now stand, and those added that the ceiling
    /// holds lower than usual.
    public var lowered: [String]
    /// Wall- and ceiling-mounted objects not brought over.
    public var wallMounted: Int
    /// Placed symbols the table does not name, counted and not brought over.
    public var otherObjects: Int
    /// What the plan has in each of the room's closets, chosen and applied with the room's own (decision 1815): one for
    /// each closet with anything to say, in the room's order.
    public var closetFeatures: [ClosetFeaturePlan] = []
    /// Whether this is a closet's part of another plan: `before` and `room` are the closet as a room of its outline.
    public var isCloset = false
    /// Each feature the plan now has in another part of the room, by its ID, to that part's name.
    public var nowIn: [String: String] = [:]
    /// What is said of a closet whose fixed objects cannot be offered: its plan cannot be read, or it is new in the plan
    /// and not chosen.
    public var closetNotes: [String] = []
    public var conflicts: [ValueConflict]
    /// The owner's answers carried: "door-1's swing", "the room's type".
    public var carried: [String]
    public var dropped: [DroppedAnswer]
    /// What happens to each closet of `before`, in its order, then to each that is new in the plan, in the plan's.
    public var closets: [ClosetOutcome] = []
    /// Each new closet `closets` lists, added or not, by its `foundIndex`: in the frame and by the opening IDs of `room`.
    public var closetProposals: [Int: Closet] = [:]
    /// Whether the room had a door or passage that leads out of it and now every door it has leads into a closet, one
    /// it had or a new one. A warning: the update is still allowed (decision 1460).
    public var leavesNoWayIn = false
    public var closetConflicts: [ClosetShapeConflict] = []
    /// Each closet of `before` gone from the plan, to whether the defaults take it out: nothing stands in it, its shape
    /// is MagicPlan's and every layout was read. The owner's choices do not change it.
    public var goneClosets: [String: Bool] = [:]
    /// What the box that takes a closet out shows with no choice made of that closet's removal and every other choice as
    /// it is, by the closet's ID. One that would then have no box is not here.
    public var closetRemovalDefaults: [String: Bool] = [:]
    /// The found rooms to record as closets of the updated room.
    var attachments: [PlannedAttachment] = []
    /// MagicPlan's floor taken, and what it replaces (decision 1388); `nil` when the floor stays as it was.
    public var floorChange: FloorChange?
    public var floorConflict: FloorConflict?
    /// "floor", when the room's own is kept, "walls", then each wall whose finish is.
    public var finishesCarried: [String]
    public var finishesDropped: [DroppedAnswer]
    /// The values still to measure on the updated room, by its IDs.
    public var unconfirmed: [UnconfirmedValue]
    /// MagicPlan's proposals for the updated room, by its IDs: swings for doors still without one, and the type.
    public var magicPlanProposals: MagicPlanProposals
    /// How the old room's openings compare with the new room's (decision 1041, as amended).
    public var openingAgreement: OpeningAgreement
    /// Whether this is the room's own plan read again for its built-ins alone (decision 1376).
    public var isRereading = false

    /// This plan and each closet's part of it, for what is said or chosen of all their features.
    public var parts: [RoomUpdatePlan] { [self] + closetFeatures.map(\.plan) }

    /// This plan without its closets' parts, which a sheet shows under their names.
    public var ownPart: RoomUpdatePlan {
        var plan = self
        plan.closetFeatures = []
        return plan
    }

    /// The IDs of the closets of `before` that the updated room still has.
    public var closetsCarried: [String] {
        (before.closets ?? []).map(\.id).filter { room.closet($0) != nil }
    }

    /// The IDs of the closets that stop the update: those with no place in the updated room that are the owner's
    /// (decision 1459), or gone from the plan and kept by the owner (decision 1461).
    public var blockedClosets: [String] {
        closets.compactMap { if case .blocked(let id, _) = $0 { id } else { nil } }
    }

    /// Whether the owner still has a choice to make between their value or shape of a closet and MagicPlan's: not for a
    /// closet that is taken out. One that stops the update has it, since the other answer may give it a place.
    public func hasLiveConflicts(_ closetID: String) -> Bool {
        !closets.contains(.removed(closetID: closetID))
    }

    /// The proposals a rereading offers: those that are not in the room yet, one the plan cannot place included, and
    /// those that would make an earlier built-in the cabinet it is.
    public var offered: [FeatureProposal] {
        let uids = Set(before.fixedFeatures.compactMap(\.sourceUID))
        return proposals.filter { proposal in
            if let twin = matchedFeatures[proposal.id].flatMap({ before.fixedFeature($0) }) {
                return FeatureUpdate.becomes(proposal.feature, twin)
            }
            return !(proposal.feature.sourceUID.map(uids.contains) ?? false)
        }
    }

    /// A center or wall moved less than this is unchanged on the review: half a centimeter.
    public static let unchanged = 0.005
    /// Values within a millimeter are the same (decision 1043).
    public static let sameValue = 0.001
    /// An old feature of the same kind whose center is this close to a proposal's is the same feature (decision 1045).
    public static let sameFeature = 0.30

    /// The update of `old`, the validated house room, from `found`, the room a newer plan found for it, with
    /// `oldUnconfirmed`, the values the old room's import record still lists as unmeasured, `previous`, what MagicPlan
    /// said at that import, `reading`, the found room's fixed objects, `usedIDs`, every ID the room, its variants'
    /// references and its earlier rooms have used, which no new element takes (decision 1054), `closets`, what the plan
    /// and the records say of the room's closets, `closetContents`, the items standing in each, `facing`, the variants
    /// with a focal point on each feature, by its ID, `unread`, the variants whose layout cannot be read,
    /// `movedFinishes`, what objects new to the room had in another room, by uid, `earlierFeatures`, the fixed objects of
    /// the plan of that import, by uid in the house room's frame, `featureHistory`, what the room's history says of its
    /// features, and the owner's `choices`.
    static func make(
        old: Room, oldUnconfirmed: [UnconfirmedValue], previous previousImport: PreviousImport? = nil,
        found: FoundRoom,
        reading: FeatureReading, match: RoomUpdateMatch, usedIDs: Set<String> = [],
        closets closetReading: ClosetReading = .none, closetContents: ClosetContents = [:],
        facing: [String: [String]] = [:], unread: [String] = [], movedFinishes: [String: MovedFinish] = [:],
        earlierFeatures: [String: FeatureProposal]? = nil, featureHistory: FeatureHistory = .none,
        choices: RoomUpdateChoices = .defaults
    ) -> RoomUpdatePlan {
        let correspondence = RoomCorrespondence.make(old: old, new: found.room, usedIDs: usedIDs)
        var room = correspondence.aligned
        room.id = old.id
        room.name = old.name
        room.roomType = old.roomType
        room.about = old.about
        room.sourceUID = found.room.sourceUID ?? old.sourceUID
        var carried: [String] = []
        var dropped: [DroppedAnswer] = []
        if old.roomType != .unspecified { carried.append("the room's type") }
        if old.about != nil { carried.append("what is written about the room") }
        func final(_ value: UnconfirmedValue) -> UnconfirmedValue? {
            switch value {
            case .ceiling: .ceiling
            case .sill(let id): correspondence.openingIDs[id].map { .sill(openingID: $0) }
            case .height(let id): correspondence.openingIDs[id].map { .height(openingID: $0) }
            // A closet's is kept with its attachment, never in a found room's list.
            case .closetCeiling: nil
            }
        }
        var unconfirmed = found.unconfirmed.compactMap(final)
        var conflicts: [ValueConflict] = []
        let oldUnmeasured = Set(oldUnconfirmed).union(
            closetReading.guessedCeilings.map { .closetCeiling(closetID: $0) })
        /// The value to use for `key` (decision 1052, amending 1043): the old one when they agree, then no longer
        /// unconfirmed unless it was; MagicPlan's when the old one was never measured; the owner's, quietly, when
        /// MagicPlan's own number did not change since the previous import (`was`); otherwise a conflict, MagicPlan's
        /// checked when MagicPlan changed its number, the owner's when there is no previous number to compare.
        func settle(_ key: UnconfirmedValue, old oldValue: Double, new newValue: Double, was: Double?) -> Double {
            func keepOwners() -> Double {
                unconfirmed.removeAll { $0 == key }
                return oldValue
            }
            if abs(oldValue - newValue) <= sameValue {
                if !oldUnmeasured.contains(key) { unconfirmed.removeAll { $0 == key } }
                return oldValue
            }
            if oldUnmeasured.contains(key) { return newValue }
            if let was, abs(was - newValue) <= sameValue { return keepOwners() }
            let byDefault = was == nil
            let keepsOld = choices.keepOld[key] ?? byDefault
            conflicts.append(
                ValueConflict(
                    value: key, old: oldValue, new: newValue, keepsOld: keepsOld, keepsOldByDefault: byDefault))
            return keepsOld ? keepOwners() : newValue
        }

        // The ceiling.
        let newCeiling = room.ceilingHeight
        let ceilingValue = settle(
            .ceiling, old: old.ceilingHeight, new: newCeiling, was: previousImport?.room.ceilingHeight)
        room.ceilingHeight = ceilingValue
        for index in room.walls.indices { room.walls[index].height = ceilingValue }
        let ceiling = abs(old.ceilingHeight - ceilingValue) > sameValue ? (old.ceilingHeight, ceilingValue) : nil

        // Openings.
        var openingChanges: [OpeningChange] = []
        /// Cuts `opening`, whose height is MagicPlan's, to the settled ceiling when MagicPlan draws it up to its own, from
        /// `sill`, and validation would refuse it (decision 1577). A window may rise to the room's highest point.
        func cutToCeiling(_ opening: inout Opening, magicPlansSill sill: Double) {
            let height = opening.height
            let limit = opening.kind == .window ? max(ceilingValue, old.ceilingPeakHeight ?? 0) : ceilingValue
            guard abs(sill + height - newCeiling) <= sameValue, opening.sillHeight + height > limit + 1e-6,
                opening.sillHeight < ceilingValue
            else { return }
            opening.height = ceilingValue - opening.sillHeight
            openingChanges.append(.cut(openingID: opening.id, from: height, to: opening.height))
        }
        for index in room.openings.indices {
            let id = room.openings[index].id
            guard let previous = old.opening(id) else { continue }
            var opening = room.openings[index]
            let sameClass = (previous.kind == .window) == (opening.kind == .window)
            let magicPlanKind = opening.kind
            let earlier = previousImport?.opening(for: previous)
            if sameClass {
                // MagicPlan turning a door into a passage, or back, is MagicPlan's to say when it changed its own kind
                // since the previous import; else the owner's kind stands, a difference named (decision 1055).
                let walkable = { (kind: Opening.Kind) in kind == .passage ? "passage" : "door" }
                if let earlier, walkable(earlier.kind) != walkable(magicPlanKind),
                    walkable(previous.kind) != walkable(magicPlanKind)
                {
                    opening.kind = magicPlanKind
                    openingChanges.append(.kindChanged(openingID: id, from: previous.kind, to: magicPlanKind))
                    opening.swing = nil
                    if previous.swing != nil {
                        dropped.append(
                            DroppedAnswer(what: "\(id)'s swing", why: "MagicPlan made it a \(noun(magicPlanKind))"))
                    }
                } else {
                    opening.kind = previous.kind
                    opening.swing = previous.isDoor ? previous.swing : nil
                    if previous.swing != nil { carried.append("\(id)'s swing") }
                    if previous.kind == .closetDoor { carried.append("\(id) as a closet door") }
                    if walkable(previous.kind) != walkable(magicPlanKind) {
                        carried.append(
                            "\(id) as a \(noun(previous.kind)), though MagicPlan calls it a \(noun(magicPlanKind))")
                    }
                }
                opening.glazed = opening.isDoor ? previous.glazed : nil
                if previous.glazed != nil, opening.isDoor { carried.append("\(id)'s glass") }
            } else {
                openingChanges.append(.kindChanged(openingID: id, from: previous.kind, to: opening.kind))
                if previous.swing != nil {
                    dropped.append(
                        DroppedAnswer(what: "\(id)'s swing", why: "MagicPlan made it a \(opening.kind.rawValue)"))
                }
            }
            // Only a door has glass (decision 1580).
            if previous.glazed != nil, !opening.isDoor {
                dropped.append(
                    DroppedAnswer(what: "\(id)'s glass", why: "MagicPlan made it a \(noun(opening.kind))"))
            }
            if previous.origin != .inferred { opening.origin = previous.origin ?? opening.origin }
            let magicPlans = (sill: opening.sillHeight, height: opening.height)
            if sameClass {
                opening.sillHeight = settle(
                    .sill(openingID: id), old: previous.sillHeight, new: opening.sillHeight, was: earlier?.sillHeight)
                opening.height = settle(
                    .height(openingID: id), old: previous.height, new: opening.height, was: earlier?.height)
            } else {
                // A window's sill is no door's, so MagicPlan's stand, and what the owner measured is named (decision 1957).
                func drop(_ value: UnconfirmedValue, old oldValue: Double, new newValue: Double, was: Double?) {
                    let isMagicPlans = was.map { abs(oldValue - $0) <= sameValue } ?? false
                    guard !isMagicPlans, !oldUnmeasured.contains(value), abs(oldValue - newValue) > sameValue else {
                        return
                    }
                    dropped.append(
                        DroppedAnswer(
                            what: RoomUpdateText.value(value), why: "MagicPlan made it a \(noun(opening.kind))"))
                }
                drop(
                    .sill(openingID: id), old: previous.sillHeight, new: opening.sillHeight, was: earlier?.sillHeight)
                drop(.height(openingID: id), old: previous.height, new: opening.height, was: earlier?.height)
            }
            // Never a height of the owner's that stands.
            if opening.height == magicPlans.height, !sameClass || abs(previous.height - magicPlans.height) > sameValue {
                cutToCeiling(&opening, magicPlansSill: magicPlans.sill)
            }
            if let before = previous.segment(in: old), let after = opening.segment(in: room) {
                let distance = before.midpoint.distance(to: after.midpoint)
                if distance > unchanged { openingChanges.append(.moved(openingID: id, by: distance)) }
            }
            if abs(previous.width - opening.width) > unchanged {
                openingChanges.append(.resized(openingID: id, from: previous.width, to: opening.width))
            }
            room.openings[index] = opening
        }
        for id in correspondence.addedOpenings {
            guard let index = room.openings.firstIndex(where: { $0.id == id }) else { continue }
            let opening = room.openings[index]
            openingChanges.append(.added(openingID: id, kind: opening.kind, needsSwing: opening.isDoor))
            cutToCeiling(&room.openings[index], magicPlansSill: opening.sillHeight)
        }
        // Those the owner added by hand, which no plan has (decision 1459).
        let handAdded = HandAddedOpenings.keep(
            of: old, on: room, correspondence: correspondence, previous: previousImport)
        room = handAdded.room
        for id in handAdded.kept {
            guard let opening = room.opening(id) else { continue }
            if opening.swing != nil { carried.append("\(id)'s swing") }
            if opening.kind == .closetDoor { carried.append("\(id) as a closet door") }
            if opening.glazed != nil { carried.append("\(id)'s glass") }
            if let before = old.opening(id)?.segment(in: old), let after = opening.segment(in: room) {
                let distance = before.midpoint.distance(to: after.midpoint)
                if distance > unchanged { openingChanges.append(.moved(openingID: id, by: distance)) }
            }
        }
        let removed = Set(correspondence.removedOpenings).subtracting(handAdded.kept)
        for id in correspondence.removedOpenings where removed.contains(id) {
            guard let opening = old.opening(id) else { continue }
            openingChanges.append(
                .removed(
                    openingID: id, kind: opening.kind, why: handAdded.removed.first { $0.openingID == id }?.why))
        }
        let gone = { (id: String) -> String in
            "the \(old.opening(id).map { Self.noun($0.kind) } ?? "opening") is gone"
        }

        // An object two parts of the room have is none's, whichever closets come in.
        var closetReading = closetReading
        let reading = FeatureReading.settingApart(reading, &closetReading.features)

        // Closets, before the main entry, which cannot be a passage into one (decision 1324).
        let roomConflicts = conflicts
        var closets = ClosetUpdate.make(choices: choices) { choices, asking in
            // The conflicts of an earlier run are not this one's.
            conflicts = roomConflicts
            return ClosetUpdate.make(
                old: old, room: room, correspondence: correspondence, reading: closetReading, contents: closetContents,
                unread: unread, usedIDs: usedIDs, choices: choices, asking: asking,
                settleCeiling: { id, old, new, was in
                    let value = UnconfirmedValue.closetCeiling(closetID: id)
                    let height = settle(value, old: old, new: new, was: was)
                    return (height, conflicts.contains { $0.value == value })
                })
        }
        room = closets.room
        for index in closets.attachments.indices {
            let id = closets.attachments[index].closetID
            let ceiling = UnconfirmedValue.closetCeiling(closetID: id)
            // Nobody has measured a new closet's.
            guard let before = old.closet(id), !oldUnmeasured.contains(ceiling) else { continue }
            // An update that failed to save its record left MagicPlan's closet attached nowhere, so nothing says
            // whether its ceiling was measured. While it is still the plan's, the proposal says (decision 1463).
            let proposal = closetReading.proposals.first { $0.foundIndex == closets.attachments[index].foundIndex }
            let isPlans =
                proposal.map { abs($0.closet.ceilingHeight - before.ceilingHeight) <= Self.sameValue } ?? false
            if closetReading.attached.contains(id) || !isPlans {
                closets.attachments[index].ceilingUnconfirmed = false
            }
        }
        // MagicPlan calls the doors into a closet plain doors.
        openingChanges = openingChanges.map { change in
            switch change {
            case .kindChanged(let id, let from, .door) where room.opening(id)?.kind == .closetDoor:
                .kindChanged(openingID: id, from: from, to: .closetDoor)
            case .added(let id, .door, let needsSwing) where room.opening(id)?.kind == .closetDoor:
                .added(openingID: id, kind: .closetDoor, needsSwing: needsSwing)
            default: change
            }
        }
        // A door of the room that a closet took, new in the plan or larger than it was.
        for opening in room.openings where opening.kind == .closetDoor && old.opening(opening.id)?.kind == .door {
            let isSaid = openingChanges.contains {
                if case .kindChanged(opening.id, _, _) = $0 { true } else { false }
            }
            if !isSaid { openingChanges.append(.kindChanged(openingID: opening.id, from: .door, to: .closetDoor)) }
        }

        // The main entry.
        if let entry = old.mainEntryID {
            if let closet = room.closet(behind: entry) {
                dropped.append(
                    DroppedAnswer(what: "the main entry, \(entry)", why: "it leads only into \(closet.id)"))
            } else if let opening = room.opening(entry), opening.kind == .door || opening.kind == .passage {
                room.mainEntryID = entry
                carried.append("the main entry")
            } else {
                dropped.append(
                    DroppedAnswer(
                        what: "the main entry, \(entry)",
                        why: removed.contains(entry) ? gone(entry) : "it is no longer a way in"))
            }
        }

        // Coverings.
        var coverings: [OpeningCovering] = []
        for covering in old.coverings ?? [] {
            if let opening = room.opening(covering.openingID), opening.canTakeCovering {
                coverings.append(covering)
                carried.append("\(covering.openingID)'s covering")
            } else {
                dropped.append(
                    DroppedAnswer(
                        what: "\(covering.openingID)'s covering",
                        why: removed.contains(covering.openingID)
                            ? gone(covering.openingID) : "it can no longer take a covering"))
            }
        }
        room.coverings = coverings.isEmpty ? nil : coverings.sorted(by: room.openings)

        // The peak.
        if let peak = old.ceilingPeakHeight {
            let highest = room.openings.map { $0.sillHeight + $0.height }.max() ?? 0
            if peak >= room.ceilingHeight - 1e-9 && peak >= highest - 1e-9 {
                room.ceilingPeakHeight = peak
                carried.append("the ceiling's highest point")
            } else {
                dropped.append(
                    DroppedAnswer(what: "the ceiling's highest point", why: "it is below the new ceiling or an opening")
                )
            }
        }

        // Finishes (decision 1044, amending 769): the floor by its own rules (decision 1388), then the walls', which
        // MagicPlan never gives.
        var finishesCarried: [String] = []
        var finishesDropped: [DroppedAnswer] = []
        let floor = FloorUpdate.settle(
            old: old.surfaces?.floor, new: room.surfaces?.floor, was: previousImport?.floor,
            keepOld: choices.keepOldFloor)
        var surfaces = RoomSurfaces(floor: floor.floor, walls: old.surfaces?.walls)
        if surfaces.floor != nil && floor.change == nil { finishesCarried.append("floor") }
        if surfaces.walls != nil { finishesCarried.append("walls") }
        for entry in old.surfaces?.wallFinishes ?? [] {
            if correspondence.isOneToOne(entry.wallID) {
                surfaces.wallFinishes.append(entry)
                finishesCarried.append(entry.wallID)
            } else {
                finishesDropped.append(
                    DroppedAnswer(what: "\(entry.wallID)'s finish", why: wallFate(entry.wallID, correspondence)))
            }
        }
        room.surfaces = surfaces.isEmpty ? nil : surfaces.sorted(by: room.walls)

        // Fixed features (decisions 1045, 1375 and 1815), under the ceilings settled above. One may be called `closet-<n>`
        // too.
        let parts = RoomFeatureUpdate.make(
            old: old, room: room, reading: reading,
            closets: Dictionary(
                closets.attachments.map { ($0.closetID, $0.foundIndex) }, uniquingKeysWith: { first, _ in first }),
            closetReading: closetReading, shift: correspondence.shift, usedIDs: usedIDs, facing: facing,
            unread: unread, moved: movedFinishes, earlier: earlierFeatures, history: featureHistory, choices: choices)
        let features = parts.own
        room = parts.room
        dropped += features.dropped + parts.closets.flatMap(\.update.dropped)
        let closetNotes = Self.notes(on: closets, reading: closetReading, room: room)

        // MagicPlan's proposals, by the updated room's IDs, for doors still without a swing.
        var magicPlanProposals = MagicPlanProposals(roomType: found.proposals.roomType, swings: [:])
        for (rawID, swing) in found.proposals.swings {
            guard let id = correspondence.openingIDs[rawID], let opening = room.opening(id), opening.isDoor,
                opening.swing == nil
            else { continue }
            magicPlanProposals.swings[id] = swing
        }

        var (normalized, issues) = room.normalized()
        if correspondence.alignment == .none && !old.walls.isEmpty { issues.insert(unaligned, at: 0) }
        // A room left with no door at all, or with one that is no way in and leads into no closet, is the openings' to
        // say.
        let doors = normalized.openings.filter { $0.kind != .window }
        let leavesNoWayIn =
            !old.waysIn().isEmpty && normalized.waysIn().isEmpty && !doors.isEmpty
            && doors.allSatisfy { $0.kind == .closetDoor || normalized.closet(behind: $0.id) != nil }
        var seen = Set<UnconfirmedValue>()
        unconfirmed = unconfirmed.filter { seen.insert($0).inserted }
        var plan = RoomUpdatePlan(
            match: match, correspondence: correspondence, before: old, room: normalized, issues: issues,
            walls: wallChanges(old: old, correspondence: correspondence), ceiling: ceiling, openings: openingChanges,
            proposals: features.proposals, accepted: features.accepted, features: features.outcomes,
            featureRemovalDefaults: features.removalDefaults, uncheckedFeatures: features.unchecked,
            settledFeatures: features.settled,
            matchedFeatures: features.matches, finishesTaken: features.finishesTaken,
            finishesKept: features.finishesKept,
            movedWithWall: features.movedWithWall, slidIn: features.slidIn, lowered: features.lowered,
            wallMounted: reading.wallMounted, otherObjects: reading.others,
            conflicts: conflicts, carried: carried, dropped: dropped, closets: closets.outcomes,
            closetProposals: closets.proposals, leavesNoWayIn: leavesNoWayIn,
            closetConflicts: closets.shapeConflicts, goneClosets: closets.gone,
            closetRemovalDefaults: closets.removalDefaults, attachments: closets.attachments,
            floorChange: floor.change, floorConflict: floor.conflict, finishesCarried: finishesCarried,
            finishesDropped: finishesDropped, unconfirmed: unconfirmed,
            magicPlanProposals: magicPlanProposals,
            openingAgreement: OpeningAgreement.of(
                old: old, correspondence: correspondence, keeping: Set(handAdded.kept)))
        plan.nowIn = features.nowIn
        plan.closetFeatures = parts.plans(match: match, isRereading: false)
        plan.closetNotes = closetNotes
        return plan
    }

    /// `old` with the built-ins `choices` names from `reading`, its own plan's, and nothing else changed: `found`, the
    /// room that plan made, only says how the plan's frame lies on the room's (decision 1376). `closets` holds the found
    /// room of each of the room's closets that the plan has, by the closet's ID, and `closetReading` their fixed objects.
    static func rereading(
        old: Room, found: FoundRoom, reading: FeatureReading, match: RoomUpdateMatch, usedIDs: Set<String>,
        pending: (proposals: MagicPlanProposals, unconfirmed: [UnconfirmedValue]),
        featureHistory: FeatureHistory = .none, closets: [String: Int] = [:], closetReading: ClosetReading = .none,
        choices: RoomUpdateChoices
    ) -> RoomUpdatePlan {
        let frame = RoomCorrespondence.make(old: old, new: found.room, usedIDs: usedIDs)
        var closetReading = closetReading
        let reading = FeatureReading.settingApart(reading, &closetReading.features)
        let parts = RoomFeatureUpdate.make(
            old: old, room: old, reading: reading, closets: closets, closetReading: closetReading, shift: frame.shift,
            usedIDs: usedIDs, history: featureHistory, rereading: true, choices: choices)
        let features = parts.own
        var room = parts.room
        var issues: [ValidationIssue] = []
        if room != old {
            room.schemaVersion = room.lowestSchemaVersion
            (room, issues) = room.normalized()
        }
        if frame.alignment == .none && !old.walls.isEmpty { issues.insert(unaligned, at: 0) }
        let same = RoomCorrespondence.identity(of: old)
        var plan = RoomUpdatePlan(
            match: match, correspondence: same, before: old, room: room, issues: issues, walls: [], ceiling: nil,
            openings: [], proposals: features.proposals, accepted: features.accepted, features: features.outcomes,
            uncheckedFeatures: features.unchecked, matchedFeatures: features.matches,
            finishesTaken: features.finishesTaken, movedWithWall: [:], slidIn: [:], lowered: features.lowered,
            wallMounted: reading.wallMounted, otherObjects: reading.others, conflicts: [],
            carried: [], dropped: [], finishesCarried: [], finishesDropped: [], unconfirmed: pending.unconfirmed,
            magicPlanProposals: pending.proposals,
            openingAgreement: OpeningAgreement.of(old: old, correspondence: same), isRereading: true)
        plan.closetFeatures = parts.plans(match: match, isRereading: true)
        if closetReading.isUnread {
            plan.closetNotes = closets.keys.sorted().compactMap { room.closet($0) }.map {
                ClosetText.builtInsNotChecked(ClosetText.title($0))
            }
        }
        return plan
    }

    /// What is said of the closets whose fixed objects this update cannot offer: each attached one when the plan cannot
    /// be read, and each new one not chosen that has some.
    private static func notes(on closets: ClosetUpdate, reading: ClosetReading, room: Room) -> [String] {
        if reading.isUnread {
            return closets.attachments.compactMap { room.closet($0.closetID) }.map {
                ClosetText.builtInsNotChecked(ClosetText.title($0))
            }
        }
        return closets.outcomes.compactMap { outcome in
            guard case .offered(let index, _) = outcome, let closet = closets.proposals[index],
                let features = reading.features[index]
            else { return nil }
            return ClosetText.builtInsToChoose(closet.name ?? "A new closet", features)
        }
    }

    /// Why an update stops when nothing says how the plan's room lies on the house room's.
    private static let unaligned = ValidationIssue(
        path: "/update",
        problem: "No wall of the plan's room matches the house room's, and no opening the two share aligns "
            + "them: the room may have moved on its floor in MagicPlan. Choose the right room, or add the "
            + "plan's room as a new one.")

    /// Why a closet with `issues`, validation's under `/closets`, cannot be on the room: "it no longer fits behind its
    /// wall" when it reaches into the room or no longer faces its door, else what validation says of the part at fault.
    /// With `ofPlan` it is of the plan's version: "MagicPlan's shape no longer fits behind its wall". With `isNew` it
    /// was never there: "it does not fit behind its wall".
    static func closetReason(_ issues: [ValidationIssue], ofPlan: Bool = false, isNew: Bool = false) -> String {
        let whose = ofPlan ? "MagicPlan's" : "its"
        let whole = ofPlan ? "MagicPlan's shape" : "it"
        let isPlacement = { (issue: ValidationIssue) in
            issue.problem.hasPrefix("reaches into the room")
                || issue.path.contains("/openingIDs/") && issue.problem.contains("does not face the closet")
        }
        guard let issue = issues.first, !issues.contains(where: isPlacement) else {
            return "\(whole) \(isNew ? "does not fit" : "no longer fits") behind its wall"
        }
        let parts = issue.path.split(separator: "/")
        let part =
            switch parts.count > 2 ? parts[2] : "" {
            case "id": "its ID"
            case "ceilingHeight": "\(whose) ceiling"
            case "openingIDs": whole
            // "puts 'shelving-1' outside the closet's outline".
            case "fixedFeatures": whole
            default: "\(whose) outline"
            }
        return "\(part) \(ProblemText.inFeet(issue.problem))"
    }

    /// The walls' changes, old walls first in the old room's order, then the walls added.
    static func wallChanges(old: Room, correspondence: RoomCorrespondence) -> [WallChange] {
        var changes: [WallChange] = []
        var mergedInto = Set<String>()
        for wall in old.walls {
            let sources = correspondence.wallSources[wall.id] ?? []
            if sources.isEmpty {
                changes.append(.removed(wallID: wall.id))
            } else if sources.count > 1 {
                changes.append(.split(wallID: wall.id, into: sources.sorted()))
            } else if let target = correspondence.wallTargets[sources[0]], target.count > 1 {
                guard mergedInto.insert(sources[0]).inserted else { continue }
                changes.append(.merged(wallIDs: target.sorted(), into: sources[0]))
            } else if let new = correspondence.aligned.wall(sources[0]) {
                let line = wall.segment
                let offset =
                    [new.start, new.end].map { point -> Double in
                        let along = (point - line.a).dot(line.direction)
                        return (line.a + line.direction * along).distance(to: point)
                    }.max() ?? 0
                if offset > unchanged { changes.append(.moved(wallID: wall.id, by: offset)) }
            }
        }
        for wall in correspondence.aligned.walls where correspondence.wallTargets[wall.id] == nil {
            changes.append(.added(wallID: wall.id))
        }
        return changes
    }

    /// Why an old wall's reference cannot stay: it split, merged with another, or has no match.
    static func wallFate(_ wallID: String, _ correspondence: RoomCorrespondence) -> String {
        let sources = correspondence.wallSources[wallID] ?? []
        if sources.isEmpty { return "the wall is gone" }
        if sources.count > 1 { return "the wall split" }
        return "the wall merged with another"
    }

    static func noun(_ kind: Opening.Kind) -> String {
        switch kind {
        case .door: "door"
        case .window: "window"
        case .passage: "passage"
        case .closetDoor: "closet door"
        }
    }
}

/// How the house room's openings compare with the found room's, shown beside the match (decision 1041, as amended): an
/// opening whose `sourceUID` the new room has agrees; one gone from the new room is removed and counts against nothing;
/// one whose place the new room holds with an opening of another uid disagrees, which is what suggests a wrong match.
public struct OpeningAgreement: Sendable, Equatable {
    public var agree: Int
    public var removed: Int
    public var disagree: Int

    public init(agree: Int, removed: Int, disagree: Int) {
        self.agree = agree
        self.removed = removed
        self.disagree = disagree
    }

    /// The comparison of `old`'s openings with the aligned room of `correspondence`: an old opening matched by its
    /// `sourceUID` agrees; an unmatched old opening with a uid disagrees when an opening of the same class (a window
    /// with a window, anything else with anything else) of another uid stands within `SourceUIDMatcher.centerTolerance`
    /// of its place and was matched to no old opening, else it is removed; an old opening without a uid, matched by
    /// position or not, neither agrees nor disagrees, and counts as removed when unmatched. The openings `kept`, which
    /// the owner added by hand and the updated room still has, count as nothing.
    public static func of(
        old: Room, correspondence: RoomCorrespondence, keeping kept: Set<String> = []
    ) -> OpeningAgreement {
        let new = correspondence.aligned
        let matched = Set(correspondence.matchedOpenings)
        var agree = 0
        var removed = 0
        var disagree = 0
        for opening in old.openings where !kept.contains(opening.id) {
            if matched.contains(opening.id) {
                if opening.sourceUID != nil && !correspondence.matchedByPosition.contains(opening.id) { agree += 1 }
                continue
            }
            guard let uid = opening.sourceUID, let span = opening.segment(in: old) else {
                removed += 1
                continue
            }
            let center = span.midpoint
            let rival = new.openings.contains { other in
                guard !matched.contains(other.id), (other.kind == .window) == (opening.kind == .window),
                    let otherUID = other.sourceUID, otherUID != uid, let otherSpan = other.segment(in: new)
                else { return false }
                return otherSpan.midpoint.distance(to: center) <= SourceUIDMatcher.centerTolerance
            }
            if rival { disagree += 1 } else { removed += 1 }
        }
        return OpeningAgreement(agree: agree, removed: removed, disagree: disagree)
    }
}
