import Foundation

/// Applies a critic's or a person's edit operations to a layout through the validator, never as raw coordinate writes.
///
/// Operations apply in order, each to the layout as the earlier ones left it. `move`, `rotate`, `remove`, `lock`,
/// `unlock`, `resize`, `place`, `setProfile`, `setPiece`, `setSurfaces`, `setCoverings`, `ignoreFinding`,
/// `restoreFinding`, `setZonePurpose`, `stand` and `setSeatHeight` are supported; every other case (`swap`, `add`,
/// `restyle`, `changeZoneIntent` and `tryAlternative`) is refused as `unsupported`. The critic proposes `move`,
/// `rotate` and `remove` (`ProposedEdit`), and where adds are allowed an item Core sizes and places, which arrives here
/// as a `place` (`ProposedEditWithAdds`, decision 1217); the other twelve are a person's (decisions 251, 285, 306, 763,
/// 883, 1201, 1404, 1830 and 1872).
/// An operation is refused, and the layout left as it was, when it names no item in the layout (`unknownItem`), a
/// locked item or an item carrying a locked rider (`lockedItem`, so every kept item), a position, yaw or size that is
/// not finite (`notFinite`), a position outside the room (`outsideRoom`), a yaw the item may not take
/// (`yawNotAllowed`), an ID already in the layout (`duplicateItem`), or an item an earlier operation removed or already
/// moved, turned or resized the same way (`sameItemTwice`: a move then a turn of one item are two edits, two moves are
/// one too many). A refusal leaves the other operations to apply.
///
/// - `move` puts the item's footprint center at the position, and what rests on it (`Resting.supports`, followed
///   through stacks, as repair carries riders) moves by the same offset; a rider another item's move or turn already
///   carried earlier in the batch is not carried again (decision 626). It is refused as `outsideRoom` when the item's
///   center, or a rider's, would lie outside the room's outline by more than `containmentTolerance`; an item that only
///   reaches past a wall is `containment`'s to judge. With `placesInClosets`, a center in one of the room's closets, or
///   in the wall between the two, is not outside (decision 1325), but a move that would put a zone's focal item in a
///   closet, itself or as a rider, is refused as `focalPoint`, since a closet's item belongs to no zone.
/// - `rotate` normalizes the yaw (`Angle.normalized(_:)`) and turns the item to the nearest of the yaws it may take,
///   `ProfileYaws.yaws(for:zone:in:layout:profile:)`: the room's allowed directions with no profile, and also the
///   profile's 15° steps and focal yaw under one that allows angled furniture. A yaw more than
///   `RoomDirections.mergeTolerance` from every one of them is refused as `yawNotAllowed`, naming the nearest allowed
///   yaws on each side. A rug under a profile with `allowsRugsOffDirections` keeps any yaw, normalized. What rests on
///   the item turns with it about its center, and each rider then takes the nearest of its own yaws, so no rider is
///   left at a free angle. A person's turn (`turnsFreely`) keeps the yaw asked, normalized, and turns each rider by
///   the same turn without snapping it (decision 1398). With `placesInClosets`, a turn that would swing a rider that is
///   a zone's focal item into a closet is refused as `focalPoint`, as a move is (decision 1433).
/// - `remove` takes the item out, and what rests on it with it. It drops every ignored finding about one of them, and
///   takes their IDs out of what the others accepted in the way, dropping an ignore left accepting no item (decision
///   1404).
/// - `lock` and `unlock` set the item's `locked`. `unlock` is the one edit a locked item takes, so it skips the lock
///   checks; `lock` is not refused for a locked rider, and locking a locked item applies with no change.
/// - `resize` gives the item the size and keeps its `position`, `yawDegrees` and `elevation`; what rests on it, followed
///   through stacks, rises or falls by the change in the item's top (decision 1831), and is refused as `aboveCeiling`
///   when that would lift one of them through the ceiling. A seat height is kept, or lowered to the new height, and
///   what stands on the seat follows the seat (decision 1872). A size not above zero is applied and left to the
///   validator to report.
/// - `place` appends a hand-placed item at the end of `items`, `placedBy` `user`, its yaw turned to the nearest allowed
///   one by `rotate`'s rule, refused as `outsideRoom` by `move`'s test of its center. With `placesInClosets`, an item
///   placed in a closet may take the closet's own directions too. It treats the ignored findings naming the item's ID,
///   left over from another item, as `remove` does, so no old ignore covers the new one (decision 1404). With
///   `placesAgain`, an item the batch removed and places again is not a new one.
/// - `setPiece` puts a catalog piece on an item of the piece's kind: its `pieceID` and its size, keeping its
///   `position`, `yawDegrees` and `mount`, with `resize`'s refusals (a `resize` or `setPiece` of the item earlier in
///   the batch is `sameItemTwice`), and `pieceMismatch` for a piece of another kind or an ID no piece can have. Unlike
///   `resize` it keeps what stands or hangs right (decision 306): a ceiling light keeps its top, a wall-mounted item
///   keeps its center height (neither falls below the floor), and what rests on the item, followed through stacks,
///   rises or falls by the change in the item's top, refused as `resize` refuses it at the ceiling. `nil` clears
///   `pieceID`, keeping the size, so nothing moves.
/// - `setProfile` names the layout's design profile, its style, in `provenance.profileID`, or clears it with `nil`; it
///   moves nothing, and the operations after it in the batch still take their yaws from the `profile` given. An ID no
///   profile could have (`DesignProfile.isValidID`) is refused as `invalidProfileID`; whether the playbook holds the
///   profile is the caller's to judge (decision 285).
/// - `setSurfaces` sets the floor and wall finishes the layout proposes, `proposedSurfaces`, or clears them with `nil`
///   or an empty `RoomSurfaces`; it moves nothing, the last one in a batch wins, and `Layout.validated(in:)` reports a
///   wall the room lacks and sets the layout's version (decision 763).
/// - `setCoverings` sets the window coverings the layout proposes, `proposedCoverings`, or clears them with `nil` or
///   an empty list; it moves nothing, the last one in a batch wins, and `Layout.validated(in:)` reports an opening that
///   takes no covering and sets the layout's version (decision 883).
/// - `ignoreFinding` stores the record it carries in `ignoredFindings`, in place of an ignore of the same identity, else
///   at the end; no rule is evaluated, so whether the layout has such a finding is the caller's to judge. It is refused
///   as `unknownRule` for a rule with no `FindingIdentityPolicy`, `unknownSubject` when its identity names an item the
///   layout lacks or an opening or feature the room lacks, and `notFinite` for a value or score that is not finite.
///   `restoreFinding` takes the ignore out, or is refused as `notIgnored`; with the last one gone `ignoredFindings` is
///   `nil`. Neither moves anything or reads `locked` (decision 1404).
/// - `setZonePurpose` gives the zone `zoneID` the purpose; it moves nothing, and a zone the layout lacks is refused as
///   `unknownZone` (decision 1201).
/// - `stand` puts the item on top of another, `mount` `surface` and its `elevation` the other's top, or with `nil` back
///   on the floor, `mount` `floor` and `elevation` 0; what rests on it moves, rises and falls with it (decision 1830). Its
///   center goes to the position given, else stays; one that is not over the support, or from which
///   `Resting.supports` would read another item as the support, goes to the support's center. It counts as a move
///   (`sameItemTwice`) and is refused as one is (`outsideRoom`, `focalPoint`), and also when the support is locked
///   (`lockedItem`), is the item or rests on it (`supportCycle`), when either is a rug, a ceiling light or hung on a
///   wall (`cannotStand`), when a lamp or a TV is put on the floor (`needsSupport`), when the item or what it carries
///   would pass the ceiling (`aboveCeiling`), and when it would rest on another item even from the support's center
///   (`notOnSupport`). Its refusals are in words for a person. The support may also be a built-in of the room or a
///   closet that holds things (`Stacking.holdsThings`), named by its ID; an item of that ID comes first. The item is
///   then `placedBy` `user` (decisions 1843 and 1844). On a seat, a bed or a crib the item stands at the support's
///   `seatHeight`, which takes `Stacking.defaultSeatHeight(of:)` when it has none, and is `placedBy` `user` too; what a
///   person had on the support's top comes down to the seat with it, refused as `lockedItem` when locked (decision
///   1872).
/// - `setSeatHeight` sets the seat height of a seat, a bed or a crib, or forgets it with `nil`, and what a person stood
///   on it follows. It is refused for a locked item or rider, for another kind (`cannotStand`), for a height not above
///   zero or above the item's own (`badSeatHeight`), and as `resize` is at the ceiling (decision 1872).
///
/// The edited layout's provenance is `edited`, keeping the input's `model`, `profileID` (or the last `setProfile`'s)
/// and `createdAt`, so the same operations on the same layout always give the same result. When it does not validate
/// (`Layout.validated(in:)`), `layout` is `nil` and `issues` holds why. When no operation applied, `layout` is the
/// input unchanged, not validated again. Whether the edited layout passes the rules is the caller's to judge.
public enum EditApplier {
    ///
    /// With `turnsFreely`, a person's edits from the studio (`EditSession`), a `rotate` keeps the yaw asked, normalized,
    /// rather than the nearest of the item's yaws, so a person may turn an item by 15° or to a typed yaw (decision
    /// 1398, amending 229), and what rests on it turns by the same turn, unsnapped, keeping its yaw to its support. A
    /// critic's edits never set it.
    ///
    /// With `placesInClosets`, also a person's edits only, a `move` or `place` may put a center, a rider's too, in one of
    /// the room's closets, or in the wall between a closet and the room, where the rules report what it runs into
    /// (decision 1325). An item that lands in a closet leaves its zone (decision 1314). Models do not see
    /// closets (decision 1317), so for a critic a closet is outside the room.
    ///
    /// With `placesAgain`, a request's operations only, a `place` of an item an earlier operation of the batch removed,
    /// the same in everything but its pose, places that item again: its ignored findings come back as they were, since
    /// `PoseOperations` changes an elevation or a mount that way (decisions 1206 and 1404).
    public static func apply(
        _ operations: [EditOperation], to layout: Layout, in room: PreparedRoom, profile: DesignProfile? = nil,
        turnsFreely: Bool = false, placesInClosets: Bool = false, placesAgain: Bool = false
    ) -> EditResult {
        var editing = Editing(
            layout: layout, room: room, profile: profile, turnsFreely: turnsFreely, placesInClosets: placesInClosets,
            placesAgain: placesAgain)
        for (index, operation) in operations.enumerated() {
            editing.apply(operation, at: index)
        }
        guard !editing.applied.isEmpty else {
            return EditResult(layout: layout, applied: [], refused: editing.refused, issues: [])
        }

        var edited = editing.layout
        edited.provenance = LayoutProvenance(
            path: .edited, model: layout.provenance.model, createdAt: layout.provenance.createdAt,
            profileID: editing.profileID)

        do {
            edited = try edited.validated(in: room.room)
        } catch {
            return EditResult(layout: nil, applied: editing.applied, refused: editing.refused, issues: error.issues)
        }
        return EditResult(layout: edited, applied: editing.applied, refused: editing.refused, issues: [])
    }
}

/// What `EditApplier.apply` made of a list of operations.
public struct EditResult: Codable, Sendable, Equatable {
    /// The edited layout, validated; `nil` when it does not validate, and then `issues` says why. When no operation
    /// applied, the input layout as it was given.
    public var layout: Layout?
    /// The indices of the operations applied, in order.
    public var applied: [Int]
    /// The operations refused, in order, each with its reason.
    public var refused: [RefusedEdit]
    /// Why the edited layout does not validate, each path indexing the edited layout's items (an item removed before
    /// it shifts the indices); empty when it does.
    public var issues: [ValidationIssue]

    public init(layout: Layout?, applied: [Int], refused: [RefusedEdit], issues: [ValidationIssue]) {
        self.layout = layout
        self.applied = applied
        self.refused = refused
        self.issues = issues
    }
}

/// An operation `EditApplier` did not apply.
public struct RefusedEdit: Codable, Sendable, Equatable {
    public enum Reason: String, Codable, Sendable, CaseIterable {
        /// The operation names no item in the layout.
        case unknownItem
        /// The item is locked, or carries a locked item.
        case lockedItem
        /// Only `move`, `rotate`, `remove`, `lock`, `unlock`, `resize`, `place`, `setProfile`, `setPiece`,
        /// `setSurfaces`, `setCoverings`, `ignoreFinding`, `restoreFinding`, `setZonePurpose`, `stand` and
        /// `setSeatHeight` are applied.
        case unsupported
        /// The position, yaw or size, or an ignored finding's value or score, is not a finite number.
        case notFinite
        /// An earlier operation removed the item, or already moved (or turned) it.
        case sameItemTwice
        /// A move would put the item's center, or a rider's, outside the room's outline, and for a person's edit outside
        /// its closets too.
        case outsideRoom
        /// A person's move would put a zone's focal item, or a rider that is one, in a closet, whose items belong to no
        /// zone; or a person's turn would swing such a rider into one.
        case focalPoint
        /// A turn to a yaw more than `RoomDirections.mergeTolerance` from every yaw the item may take.
        case yawNotAllowed
        /// A placed item's ID is already in the layout.
        case duplicateItem
        /// A `setProfile` names an ID no design profile could have.
        case invalidProfileID
        /// A `setPiece` names a piece of another kind than the item's, or a piece ID no piece can have.
        case pieceMismatch
        /// An `ignoreFinding` names a rule no finding can be ignored under.
        case unknownRule
        /// An `ignoreFinding` is about an item the layout lacks, or an opening, feature or closet the room lacks.
        case unknownSubject
        /// A `restoreFinding` names a finding the layout does not ignore.
        case notIgnored
        /// A `setZonePurpose` names no zone of the layout (decision 1201).
        case unknownZone
        /// A `stand` names a support that is the item itself or rests on it (decision 1830).
        case supportCycle
        /// A `stand` of, or on, a rug, a ceiling light or an item hung on a wall.
        case cannotStand
        /// A `stand` puts a table lamp or a TV on the floor.
        case needsSupport
        /// A `stand`, or a `resize` or `setPiece` of what an item rests on, would lift an item through the ceiling.
        case aboveCeiling
        /// A `stand` whose item would rest on another item than the support it names.
        case notOnSupport
        /// A `setSeatHeight` not above zero, or above the item's own height (decision 1872).
        case badSeatHeight
    }

    /// The operation's index in the list given to `apply`.
    public var index: Int
    public var reason: Reason
    public var message: String

    public init(index: Int, reason: Reason, message: String) {
        self.index = index
        self.reason = reason
        self.message = message
    }
}

/// How far an edit raises an item, or lowers it when negative.
private struct Lift {
    var itemID: String
    var rise: Double
}

/// The work of one `apply`: the layout as the operations so far left it.
private struct Editing {
    var layout: Layout
    let room: PreparedRoom
    let profile: DesignProfile?
    /// Whether a `rotate` keeps the yaw asked (a person's turn; decision 1398).
    let turnsFreely: Bool
    /// Whether a center may stand in a closet (a person's edit; decision 1325).
    let placesInClosets: Bool
    /// Whether an item removed and placed again is the same item (a request's operations; decision 1404).
    let placesAgain: Bool
    var applied: [Int] = []
    var refused: [RefusedEdit] = []
    /// Each item an operation removed (riders included), with the operation's index.
    var removed: [String: Int] = [:]
    /// Each item an operation moved, each it turned and each it resized, by name, with the operation's index.
    var movedBy: [String: Int] = [:]
    var turnedBy: [String: Int] = [:]
    var resizedBy: [String: Int] = [:]
    /// Each rider a move or turn carried, with the item that carried it, so another item's move later in the batch
    /// never carries it a second time (decision 626).
    var carriedBy: [String: String] = [:]
    /// The profile the layout names, as the `setProfile` operations so far left it.
    var profileID: String?
    /// The ignores as the last `ignoreFinding` or `restoreFinding` left them, else the input's, and the items forgotten
    /// in them since: the layout's ignores are always `ignores` less `forgotten` (`forgetInIgnores`).
    var ignores: [IgnoredFinding]
    var forgotten: Set<String> = []
    /// Each item an operation removed, as it stood, and the IDs a `place` gave to a new item.
    var removedItems: [String: PlacedItem] = [:]
    var newItemIDs: Set<String> = []

    init(
        layout: Layout, room: PreparedRoom, profile: DesignProfile?, turnsFreely: Bool, placesInClosets: Bool,
        placesAgain: Bool
    ) {
        self.placesAgain = placesAgain
        self.turnsFreely = turnsFreely
        self.placesInClosets = placesInClosets
        self.layout = layout
        ignores = layout.ignoredFindings ?? []
        profileID = layout.provenance.profileID
        self.room = room
        self.profile = profile
    }

    mutating func apply(_ operation: EditOperation, at index: Int) {
        switch operation {
        case .move(let itemID, let position):
            guard let item = target(itemID, at: index, earlier: movedBy, verb: "moved") else { return }
            guard position.x.isFinite, position.z.isFinite else {
                return refuse(
                    index, .notFinite, "moves '\(itemID)' to (\(position.x), \(position.z)), not a finite position")
            }
            if let outside = outsideRoom(item, at: position) {
                return refuse(
                    index, .outsideRoom,
                    "moves '\(itemID)' to (\(format(position.x)), \(format(position.z))), which puts the center of "
                        + "'\(outside)' outside the room")
            }
            if let focal = focalItemEnteringCloset(item, at: position) {
                // Only a person's edit reaches this, so the message is theirs to read.
                refused.append(
                    RefusedEdit(
                        index: index, reason: .focalPoint,
                        message: "\(focal) is its zone's focal point, so "
                            + (focal == itemID
                                ? "it can't move into a closet." : "\(itemID) can't carry it into a closet.")))
                return
            }
            move(item, to: position, turn: 0)
            movedBy[itemID] = index
            carriedBy[itemID] = nil
        case .rotate(let itemID, let yawDegrees):
            guard let item = target(itemID, at: index, earlier: turnedBy, verb: "turned") else { return }
            guard yawDegrees.isFinite else {
                return refuse(index, .notFinite, "turns '\(itemID)' to \(yawDegrees)°, not a finite yaw")
            }
            let yaw: Double
            if turnsFreely {
                yaw = Angle.normalized(yawDegrees)
            } else {
                guard let allowed = allowedYaw(yawDegrees, for: item, at: index, asking: "turns '\(itemID)' to")
                else { return }
                yaw = allowed
            }
            let turn = signedTurn(from: item.yawDegrees, to: yaw)
            // The turned item's own center stays where it is, so only a rider can be the one named.
            if let focal = focalItemEnteringCloset(item, at: item.position, turn: turn) {
                refused.append(
                    RefusedEdit(
                        index: index, reason: .focalPoint,
                        message: "\(focal) is its zone's focal point, so \(itemID) can't turn it into a closet."))
                return
            }
            move(item, to: item.position, turn: turn, yaw: yaw)
            turnedBy[itemID] = index
            carriedBy[itemID] = nil
        case .remove(let itemID):
            guard target(itemID, at: index, earlier: [:], verb: "removed") != nil else { return }
            let gone = Set([itemID] + carriedRiders(of: itemID))
            for item in layout.items where gone.contains(item.id) && !newItemIDs.contains(item.id) {
                removedItems[item.id] = item
            }
            layout.items.removeAll { gone.contains($0.id) }
            for id in gone { removed[id] = index }
            forgotten.formUnion(gone)
            forgetInIgnores()
        case .lock(let itemID):
            guard let position = editable(itemID, at: index) else { return }
            layout.items[position].locked = true
        case .unlock(let itemID):
            guard let position = editable(itemID, at: index) else { return }
            layout.items[position].locked = false
        case .resize(let itemID, let size):
            guard target(itemID, at: index, earlier: resizedBy, verb: "resized") != nil else { return }
            guard size.width.isFinite, size.depth.isFinite, size.height.isFinite else {
                return refuse(
                    index, .notFinite,
                    "resizes '\(itemID)' to \(size.width) × \(size.depth) × \(size.height), not a finite size")
            }
            guard let position = layout.items.firstIndex(where: { $0.id == itemID }) else { return }
            let item = layout.items[position]
            let seatHeight = item.seatHeight.map { min($0, size.height) }
            let lifts = lifts(
                on: item, topRise: size.height - item.size.height, height: size.height, seatHeight: seatHeight)
            if refusesLift(of: itemID, lifts, at: index) { return }
            lift(lifts)
            layout.items[position].size = size
            layout.items[position].seatHeight = seatHeight
            resizedBy[itemID] = index
        case .setPiece(let itemID, let piece):
            guard let item = target(itemID, at: index, earlier: resizedBy, verb: "resized") else { return }
            guard let piece else {
                guard let position = layout.items.firstIndex(where: { $0.id == itemID }) else { return }
                layout.items[position].pieceID = nil
                resizedBy[itemID] = index
                break
            }
            guard Piece.isValidID(piece.pieceID) else {
                return refuse(index, .pieceMismatch, "names the piece '\(piece.pieceID)', an ID no piece can have")
            }
            guard piece.kind == item.kind else {
                return refuse(
                    index, .pieceMismatch,
                    "puts '\(piece.pieceID)', a \(piece.kind.rawValue), on '\(itemID)', a \(item.kind.rawValue); a "
                        + "piece goes only on an item of its kind")
            }
            let size = piece.size
            guard size.width.isFinite, size.depth.isFinite, size.height.isFinite else {
                return refuse(
                    index, .notFinite,
                    "puts '\(piece.pieceID)' on '\(itemID)' at \(size.width) × \(size.depth) × \(size.height), not a "
                        + "finite size")
            }
            if refusesLift(of: itemID, lifts(on: item, taking: piece), at: index) { return }
            setPiece(piece, on: item)
            resizedBy[itemID] = index
        case .place(var item):
            guard layout.item(item.id) == nil else {
                return refuse(index, .duplicateItem, "places '\(item.id)', an ID already in the layout")
            }
            guard item.position.x.isFinite, item.position.z.isFinite, item.yawDegrees.isFinite else {
                return refuse(
                    index, .notFinite,
                    "places '\(item.id)' at (\(item.position.x), \(item.position.z)) turned \(item.yawDegrees)°, "
                        + "not a finite position and yaw")
            }
            if let outside = outsideRoom(item, at: item.position) {
                return refuse(
                    index, .outsideRoom,
                    "places '\(outside)' at (\(format(item.position.x)), \(format(item.position.z))), outside the "
                        + "room")
            }
            guard let yaw = allowedYaw(item.yawDegrees, for: item, at: index, asking: "places '\(item.id)' turned")
            else { return }
            item.yawDegrees = yaw
            item.placedBy = .user
            layout.items.append(unzonedInCloset(item))
            // A placed item may take the ID of one an earlier operation removed; it is a new item, free to edit.
            for record in [\Editing.removed, \.movedBy, \.turnedBy, \.resizedBy] {
                self[keyPath: record][item.id] = nil
            }
            carriedBy[item.id] = nil
            if placesAgain, let gone = removedItems[item.id], !newItemIDs.contains(item.id), isSameItem(item, as: gone)
            {
                forgotten.remove(item.id)
            } else {
                newItemIDs.insert(item.id)
                forgotten.insert(item.id)
            }
            forgetInIgnores()
        case .setProfile(let id):
            if let id, !DesignProfile.isValidID(id) {
                return refuse(index, .invalidProfileID, "names the profile '\(id)', an ID no design profile can have")
            }
            profileID = id
        case .setSurfaces(let surfaces):
            layout.proposedSurfaces = surfaces?.nonEmpty
        case .setCoverings(let coverings):
            layout.proposedCoverings = coverings?.nonEmpty
        case .ignoreFinding(let ignore):
            let identity = ignore.identity
            guard FindingIdentityPolicy.policy(for: identity.ruleID, key: identity.key) != nil else {
                return refuse(
                    index, .unknownRule,
                    "ignores a finding of '\(identity.ruleID)', a rule no finding can be ignored under")
            }
            if let unknown = unknownSubject(of: identity) {
                return refuse(index, .unknownSubject, "ignores a finding about \(unknown)")
            }
            guard ignore.value?.isFinite ?? true, ignore.score?.isFinite ?? true else {
                return refuse(
                    index, .notFinite,
                    "ignores a finding of '\(identity.ruleID)' whose value or score is not a finite number")
            }
            var ignores = layout.ignoredFindings ?? []
            if let position = ignores.firstIndex(where: { $0.identity == identity }) {
                ignores[position] = ignore
            } else {
                ignores.append(ignore)
            }
            setIgnores(ignores)
        case .restoreFinding(let identity):
            let ignores = layout.ignoredFindings ?? []
            guard ignores.contains(where: { $0.identity == identity }) else {
                return refuse(
                    index, .notIgnored, "restores a finding of '\(identity.ruleID)' that the layout does not ignore")
            }
            setIgnores(ignores.filter { $0.identity != identity })
        case .setZonePurpose(let zoneID, let purpose):
            guard let zoneIndex = layout.zones.firstIndex(where: { $0.id == zoneID }) else {
                return refuse(index, .unknownZone, "names the zone '\(zoneID)', which is not in the layout")
            }
            layout.zones[zoneIndex].purpose = purpose
        case .stand(let itemID, let supportID, let position):
            guard stand(itemID, on: supportID, position: position, at: index) else { return }
        case .setSeatHeight(let itemID, let height):
            guard let item = target(itemID, at: index, earlier: [:], verb: "changed") else { return }
            guard Stacking.seatKinds.contains(item.kind) else {
                return refusePlainly(index, .cannotStand, "\(itemID) has no seat, so things stand on its top.")
            }
            if let height, !(height > 0) || height > item.size.height + 1e-9 {
                return refusePlainly(
                    index, .badSeatHeight,
                    "\(itemID)'s seat must be above the floor and no higher than \(itemID) itself, "
                        + "\(Length.feetAndInches(item.size.height)).")
            }
            let lifts = lifts(on: item, topRise: 0, height: item.size.height, seatHeight: height)
            if refusesLift(of: itemID, lifts, at: index) { return }
            setSeatHeight(height, of: item)
        case .swap, .add, .restyle, .changeZoneIntent, .tryAlternative:
            return refuse(
                index, .unsupported,
                "is a \(name(of: operation)), which is not applied to a layout; only move, rotate, remove, lock, "
                    + "unlock, resize, place, setProfile, setPiece, setSurfaces, setCoverings, ignoreFinding, "
                    + "restoreFinding, setZonePurpose, stand and setSeatHeight are")
        }
        applied.append(index)
    }

    /// Whether `item`, placed, is `gone`, which an earlier operation of the batch removed, standing elsewhere: the same
    /// in everything but its pose and who placed it. A change of elevation or mount is a `remove` and a `place`
    /// (decision 1206), and the item keeps its ignores through it.
    private func isSameItem(_ item: PlacedItem, as gone: PlacedItem) -> Bool {
        var posed = item
        posed.position = gone.position
        posed.yawDegrees = gone.yawDegrees
        posed.elevation = gone.elevation
        posed.mount = gone.mount
        posed.placedBy = gone.placedBy
        return posed == gone
    }

    /// Drops every ignored finding whose subject names one of `forgotten`, and takes them out of the others' accepted
    /// items: an ignore still accepting another item stays, since something leaving the way makes a finding no worse
    /// (decision 1406), and one left accepting none is dropped. A problem naming one of them goes too, so a new item with
    /// its ID is not taken for the one accepted.
    private mutating func forgetInIgnores() {
        let itemIDs = forgotten
        let left: [IgnoredFinding] =
            ignores.compactMap { ignore in
                guard itemIDs.isDisjoint(with: ignore.identity.itemIDs) else { return nil }
                var shorter = ignore
                shorter.problems.removeAll { !itemIDs.isDisjoint(with: $0.split(separator: " ").map(String.init)) }
                guard !itemIDs.isDisjoint(with: ignore.acceptedItemIDs) else { return shorter }
                shorter.acceptedItemIDs.removeAll { itemIDs.contains($0) }
                return shorter.acceptedItemIDs.isEmpty ? nil : shorter
            }
        layout.ignoredFindings = left.isEmpty ? nil : left
    }

    /// Stores `ignores`, as `nil` rather than an empty list, and starts the forgetting again from them.
    private mutating func setIgnores(_ ignores: [IgnoredFinding]) {
        self.ignores = ignores
        forgotten = []
        layout.ignoredFindings = ignores.isEmpty ? nil : ignores
    }

    /// The first ID of `identity`'s subject that names nothing, in words for a refusal; `nil` when each names an item of
    /// the layout or an opening or fixed feature of the room.
    private func unknownSubject(of identity: FindingIdentity) -> String? {
        if let id = identity.closetID, room.room.closets?.contains(where: { $0.id == id }) != true {
            return "the closet '\(id)', which is not in the room"
        }
        if let id = identity.itemIDs.first(where: { layout.item($0) == nil }) {
            return "'\(id)', which is not in the layout"
        }
        if let id = identity.openingIDs.first(where: { id in !room.room.openings.contains { $0.id == id } }) {
            return "the opening '\(id)', which is not in the room"
        }
        // A closet's finding is about what is built into that closet, the room's about the room's own.
        let features =
            identity.closetID.map { room.room.closet($0)?.fixedFeatures ?? [] } ?? room.room.fixedFeatures
        if let id = identity.featureIDs.first(where: { id in !features.contains { $0.id == id } }) {
            return "the feature '\(id)', which is not in the room"
        }
        return nil
    }

    /// The item `itemID` names when an operation of the kind `earlier` records may edit it; otherwise the refusal is
    /// recorded and the result is `nil`.
    private mutating func target(_ itemID: String, at index: Int, earlier: [String: Int], verb: String) -> PlacedItem? {
        if let by = removed[itemID] {
            refuse(index, .sameItemTwice, "names '\(itemID)', which operation \(by) removed")
            return nil
        }
        guard let item = layout.item(itemID) else {
            refuse(index, .unknownItem, "names '\(itemID)', which is not in the layout")
            return nil
        }
        if item.locked {
            refuse(index, .lockedItem, "names '\(itemID)', which is locked; an edit never changes a locked item")
            return nil
        }
        if let rider = riders(of: itemID).first(where: { layout.item($0)?.locked == true }) {
            refuse(
                index, .lockedItem,
                "names '\(itemID)', which carries the locked '\(rider)'; an edit never changes a locked item")
            return nil
        }
        if let by = earlier[itemID] {
            refuse(index, .sameItemTwice, "names '\(itemID)', which operation \(by) already \(verb)")
            return nil
        }
        return item
    }

    /// The index in `items` of the item `lock` or `unlock` names, which neither lock check refuses; otherwise the
    /// refusal is recorded and the result is `nil`.
    private mutating func editable(_ itemID: String, at index: Int) -> Int? {
        if let by = removed[itemID] {
            refuse(index, .sameItemTwice, "names '\(itemID)', which operation \(by) removed")
            return nil
        }
        guard let position = layout.items.firstIndex(where: { $0.id == itemID }) else {
            refuse(index, .unknownItem, "names '\(itemID)', which is not in the layout")
            return nil
        }
        return position
    }

    /// The yaw `item` takes when asked for `yawDegrees`: normalized, then the nearest of the yaws it may take; `nil`,
    /// with the refusal recorded, when that is more than `RoomDirections.mergeTolerance` away. `asking` begins the
    /// refusal's message, before the yaw.
    private mutating func allowedYaw(
        _ yawDegrees: Double, for item: PlacedItem, at index: Int, asking: String
    ) -> Double? {
        let asked = Angle.normalized(yawDegrees)
        guard let allowed = allowedYaws(for: item) else { return asked }
        guard let nearest = ProfileYaws.nearest(to: asked, in: allowed),
            RoomDirections.difference(nearest, asked, period: 360) <= RoomDirections.mergeTolerance + 1e-9
        else {
            let named = neighbors(of: asked, in: allowed).map { "\(format($0))°" }.joined(separator: " or ")
            refuse(
                index, .yawNotAllowed,
                "\(asking) \(format(asked))°, which is not one of the yaws it may take; the nearest "
                    + "\(named.contains(" or ") ? "are" : "is") \(named)")
            return nil
        }
        return nearest
    }

    /// The items resting on `itemID`, directly or through another, in layout order.
    private func riders(of itemID: String) -> [String] {
        RepairSession.stacks(in: layout, tolerance: room.constants.restingTolerance).carried[itemID] ?? []
    }

    /// What `itemID` carries when it moves, turns or is removed: its riders as the layout now stands, less any that
    /// another item's move or turn already carried in this batch. A rider carried onto a second support is not carried
    /// again by it, so each item moves at most once with a support, as a group move needs (decision 626).
    private func carriedRiders(of itemID: String) -> [String] {
        riders(of: itemID).filter { carriedBy[$0].map { $0 == itemID } ?? true }
    }

    /// The yaws `item` may take, or `nil` for any yaw: a rug under a profile that allows rugs off the room's
    /// directions.
    private func allowedYaws(for item: PlacedItem) -> [Double]? {
        if item.kind == .rug, profile?.allowsRugsOffDirections == true { return nil }
        let zone = item.zoneID.flatMap { layout.zone($0) }
        let yaws = ProfileYaws.yaws(for: item, zone: zone, in: room, layout: layout, profile: profile)
        guard placesInClosets, let closetID = ClosetRegions.closetID(of: item, in: room.room),
            let closet = room.room.closet(closetID)?.asRoom(in: room.room)
        else { return yaws }
        let own = RoomDirections(closet).yaws.filter { yaw in
            yaws.allSatisfy { RoomDirections.difference($0, yaw, period: 360) > RoomDirections.mergeTolerance + 1e-9 }
        }
        return own.isEmpty ? yaws : (yaws + own).sorted()
    }

    /// The nearest of `yaws` counterclockwise and clockwise of `yaw`, one when they are the same yaw.
    private func neighbors(of yaw: Double, in yaws: [Double]) -> [Double] {
        var above: (yaw: Double, turn: Double)?
        var below: (yaw: Double, turn: Double)?
        for candidate in yaws {
            let turn = signedTurn(from: yaw, to: candidate)
            if turn >= 0, above.map({ turn < $0.turn }) ?? true { above = (candidate, turn) }
            if turn <= 0, below.map({ turn > $0.turn }) ?? true { below = (candidate, turn) }
        }
        let found = [below?.yaw, above?.yaw].compactMap { $0 }
        return found.count == 2 && found[0] == found[1] ? [found[0]] : found
    }

    /// The ID of `item`, or of one of its riders, whose center would lie outside the room's outline by more than
    /// `containmentTolerance` were `item` moved to `position`; `nil` when every center stays in the room. With
    /// `placesInClosets`, a center in a closet or in the wall in front of one is not outside.
    private func outsideRoom(_ item: PlacedItem, at position: Vec2) -> String? {
        let outline = room.room.outlinePolygon
        let tolerance = room.constants.containmentTolerance
        func outside(_ point: Vec2) -> Bool {
            guard !outline.contains(point) else { return false }
            let past = outline.distanceToBoundary(from: point)
            guard past > tolerance + 1e-9 else { return false }
            guard placesInClosets, let closets = room.room.closets else { return true }
            return !closets.contains { closet in
                let polygon = closet.polygon
                return polygon.contains(point)
                    || past + polygon.distanceToBoundary(from: point) <= Closet.maximumWallGap + 1e-9
            }
        }
        if outside(position) { return item.id }
        return carriedRiders(of: item.id).first { id in
            layout.item(id).map { outside(position + ($0.position - item.position)) } ?? false
        }
    }

    /// The ID of `item`, or of one of its riders, that is a zone's focal point and would stand in a closet were `item`
    /// moved to `position` and turned by `turn` degrees about its center, as `move` carries what rests on it; `nil` for
    /// none, and always without `placesInClosets`.
    private func focalItemEnteringCloset(_ item: PlacedItem, at position: Vec2, turn: Double = 0) -> String? {
        guard placesInClosets, room.room.closets?.isEmpty == false else { return nil }
        return ([item.id] + carriedRiders(of: item.id)).first { id in
            guard layout.zones.contains(where: { $0.focalPoint == .item(id: id) }), var moved = layout.item(id) else {
                return false
            }
            moved.position = position + (moved.position - item.position).rotated(byDegrees: turn)
            return ClosetRegions.closetID(of: moved, in: room.room) != nil
        }
    }

    /// `value` with at most two decimals, for a message.
    private func format(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)
    }

    /// Puts `item` at `position`, turned by `turn` degrees to `yaw`, and carries what rests on it: each rider's offset
    /// from the item's center turns with it, and its yaw turns by the same amount and then takes the nearest of its own
    /// yaws, whether or not it stood on one before. Repair differs here: when it snaps a support, a rider that was
    /// already square keeps its turn (entry 97).
    private mutating func move(_ item: PlacedItem, to position: Vec2, turn: Double, yaw: Double? = nil) {
        let carried = carriedRiders(of: item.id)
        let before = layout
        for id in carried {
            guard let index = layout.items.firstIndex(where: { $0.id == id }) else { continue }
            var rider = layout.items[index]
            let offset = (rider.position - item.position).rotated(byDegrees: turn)
            rider.position = position + offset
            if turn != 0, turnsFreely {
                // A person's turn carries each rider through the same turn, unsnapped (decision 1398).
                rider.yawDegrees = Angle.normalized(rider.yawDegrees + turn)
            } else if turn != 0 {
                let turned = RoomDirections.clean(rider.yawDegrees + turn)
                let zone = rider.zoneID.flatMap { before.zone($0) }
                let yaws = ProfileYaws.yaws(for: rider, zone: zone, in: room, layout: before, profile: profile)
                rider.yawDegrees = ProfileYaws.nearest(to: turned, in: yaws) ?? turned
            }
            layout.items[index] = unzonedInCloset(rider)
            carriedBy[id] = item.id
        }
        guard let index = layout.items.firstIndex(where: { $0.id == item.id }) else { return }
        layout.items[index].position = position
        if let yaw { layout.items[index].yawDegrees = yaw }
        layout.items[index] = unzonedInCloset(layout.items[index])
    }

    /// `item`, out of its zone when it stands in a closet, whose items belong to none (decision 1314).
    private func unzonedInCloset(_ item: PlacedItem) -> PlacedItem {
        guard placesInClosets, item.zoneID != nil, ClosetRegions.closetID(of: item, in: room.room) != nil else {
            return item
        }
        var item = item
        item.zoneID = nil
        return item
    }

    /// Gives `item` the piece's ID and size. A ceiling light keeps its top and a wall-mounted item its center height,
    /// neither below the floor; what rests on the item, followed through stacks, moves up or down by the change in the
    /// item's top, so it still rests there.
    private mutating func setPiece(_ piece: PieceAssignment, on item: PlacedItem) {
        guard let index = layout.items.firstIndex(where: { $0.id == item.id }) else { return }
        lift(lifts(on: item, taking: piece))
        layout.items[index].pieceID = piece.pieceID
        layout.items[index].size = piece.size
        layout.items[index].seatHeight = item.seatHeight.map { min($0, piece.size.height) }
        layout.items[index].elevation = elevation(of: item, taking: piece)
    }

    /// The elevation `item` takes with `piece` on it (`setPiece(_:on:)`).
    private func elevation(of item: PlacedItem, taking piece: PieceAssignment) -> Double {
        let heightChange = piece.size.height - item.size.height
        if item.kind == .ceilingLight { return max(0, item.elevation - heightChange) }
        if item.mount == .wall { return max(0, item.elevation - heightChange / 2) }
        return item.elevation
    }

    /// How far the item's top rises, or falls, with `piece` on it.
    private func topChange(of item: PlacedItem, taking piece: PieceAssignment) -> Double {
        (elevation(of: item, taking: piece) + piece.size.height) - (item.elevation + item.size.height)
    }

    /// How far each item resting on `item` rises, or falls, when `item` becomes `height` tall with its seat at
    /// `seatHeight` and its top rises by `topRise`: what stands on the seat goes with the seat, and anything else, such
    /// as what the designer set on the top, with the top (`Stacking.level(of:under:)`). What rests on one of them goes
    /// with it.
    private func lifts(on item: PlacedItem, topRise: Double, height: Double, seatHeight: Double?) -> [Lift] {
        let riders = riders(of: item.id)
        guard item.seatHeight != nil || seatHeight != nil else { return riders.map { Lift(itemID: $0, rise: topRise) } }
        let seatRise = (seatHeight ?? height) - (item.seatHeight ?? item.size.height)
        let supports = Resting.supports(of: layout.items, tolerance: room.constants.restingTolerance)
        return riders.map { id in
            var direct = id
            var seen: Set<String> = [id]
            while let next = supports[direct], next != item.id, seen.insert(next).inserted { direct = next }
            return Lift(itemID: id, rise: layout.item(direct)?.placedBy == .user ? seatRise : topRise)
        }
    }

    /// `lifts` for `piece` put on the item.
    private func lifts(on item: PlacedItem, taking piece: PieceAssignment) -> [Lift] {
        lifts(
            on: item, topRise: topChange(of: item, taking: piece), height: piece.size.height,
            seatHeight: item.seatHeight.map { min($0, piece.size.height) })
    }

    private mutating func lift(_ lifts: [Lift]) {
        for change in lifts { lift([change.itemID], by: change.rise) }
    }

    /// Gives `item` the seat height, and moves what stands on its seat with it.
    private mutating func setSeatHeight(_ height: Double?, of item: PlacedItem) {
        lift(lifts(on: item, topRise: 0, height: item.size.height, seatHeight: height))
        guard let index = layout.items.firstIndex(where: { $0.id == item.id }) else { return }
        layout.items[index].seatHeight = height
    }

    /// Raises the items by `rise`, or lowers them, none below the floor.
    private mutating func lift(_ itemIDs: [String], by rise: Double) {
        guard rise != 0 else { return }
        for index in layout.items.indices where itemIDs.contains(layout.items[index].id) {
            layout.items[index].elevation = max(0, layout.items[index].elevation + rise)
        }
    }

    /// Whether `lifts`, of what rests on `itemID`, would put one of them through the ceiling, the refusal recorded
    /// (decision 1831). An item that comes down is never refused.
    private mutating func refusesLift(of itemID: String, _ lifts: [Lift], at index: Int) -> Bool {
        guard
            let rider = lifts.first(where: { change in
                change.rise > 0
                    && layout.item(change.itemID).map {
                        Stacking.passesCeiling($0, raisedBy: change.rise, in: room)
                    } == true
            })
        else { return false }
        refusePlainly(index, .aboveCeiling, "\(rider.itemID) stands on \(itemID) and would go through the ceiling.")
        return true
    }

    /// `stand`: whether it was applied; when not, the refusal is recorded and nothing changed.
    private mutating func stand(_ itemID: String, on supportID: String?, position: Vec2?, at index: Int) -> Bool {
        guard let item = target(itemID, at: index, earlier: movedBy, verb: "moved") else { return false }
        if let position, !position.x.isFinite || !position.z.isFinite {
            refuse(index, .notFinite, "stands '\(itemID)' at (\(position.x), \(position.z)), not a finite position")
            return false
        }
        guard Stacking.canStand(item) else {
            refusePlainly(index, .cannotStand, "\(itemID) is \(Stacking.hungWords(item)), so it stands on nothing.")
            return false
        }
        guard let supportID else {
            guard !Stacking.needsSupport.contains(item.kind) else {
                refusePlainly(
                    index, .needsSupport,
                    "\(itemID) is a \(item.kind == .tv ? "TV" : "table lamp"), which stands on a piece, not on the floor."
                )
                return false
            }
            return stand(item, at: position ?? item.position, elevation: 0, mount: .floor, index: index)
        }
        if let by = removed[supportID] {
            refuse(index, .sameItemTwice, "stands '\(itemID)' on '\(supportID)', which operation \(by) removed")
            return false
        }
        if layout.item(supportID) == nil, let builtIn = room.room.placedFeature(supportID) {
            return stand(item, onBuiltIn: builtIn, position: position, at: index)
        }
        guard let support = layout.item(supportID) else {
            refuse(index, .unknownItem, "stands '\(itemID)' on '\(supportID)', which is not in the layout")
            return false
        }
        guard supportID != itemID else {
            refusePlainly(index, .supportCycle, "\(itemID) can't stand on itself.")
            return false
        }
        guard Stacking.canStand(support) else {
            refusePlainly(
                index, .cannotStand, "\(supportID) is \(Stacking.hungWords(support)), so nothing stands on it.")
            return false
        }
        guard !riders(of: itemID).contains(supportID) else {
            refusePlainly(index, .supportCycle, "\(supportID) rests on \(itemID), so \(itemID) can't stand on it.")
            return false
        }
        guard !support.locked else {
            refusePlainly(index, .lockedItem, "\(supportID) is locked. Unlock it to stand something on it.")
            return false
        }
        // A seat stood on for the first time takes its height, in this step (decision 1872).
        var seated = self
        if support.seatHeight == nil, let seatHeight = Stacking.defaultSeatHeight(of: support) {
            let lifts = lifts(on: support, topRise: 0, height: support.size.height, seatHeight: seatHeight)
            if let held = lifts.first(where: { $0.rise != 0 && layout.item($0.itemID)?.locked == true }) {
                refusePlainly(
                    index, .lockedItem,
                    "\(held.itemID) is locked on top of \(supportID), and would come down to its seat. Unlock it first."
                )
                return false
            }
            seated.setSeatHeight(seatHeight, of: support)
        }
        guard let support = seated.layout.item(supportID), let item = seated.layout.item(itemID) else { return false }
        let top = Stacking.level(of: support)
        for center in [position ?? item.position, support.position] {
            guard support.footprint.shape.contains(center) else { continue }
            var trial = seated
            guard trial.stand(item, at: center, elevation: top, mount: .surface, index: index) else {
                refused = trial.refused
                return false
            }
            // Only what a person placed stands on a seat (decision 1874).
            if support.seatHeight != nil, let itemIndex = trial.layout.items.firstIndex(where: { $0.id == itemID }) {
                trial.layout.items[itemIndex].placedBy = .user
            }
            let supports = Resting.supports(of: trial.layout.items, tolerance: room.constants.restingTolerance)
            if supports[itemID] == supportID {
                self = trial
                return true
            }
        }
        refusePlainly(
            index, .notOnSupport, "\(itemID) would rest on another piece beside \(supportID), not on \(supportID).")
        return false
    }

    /// `stand` on a built-in (decision 1843), whose top must be open where the item's center goes: the place asked for,
    /// else the built-in's center. The item becomes the person's, `placedBy` `user`, as one `place` adds is, since only
    /// those rest on a built-in (`Resting.builtIn(under:in:tolerance:)`).
    private mutating func stand(
        _ item: PlacedItem, onBuiltIn builtIn: FixedFeature, position: Vec2?, at index: Int
    ) -> Bool {
        guard Stacking.holdsThings(builtIn) else {
            refusePlainly(
                index, .cannotStand,
                "\(builtIn.id) is \(Stacking.builtInWords(builtIn)), so nothing stands on it.")
            return false
        }
        for center in [position ?? item.position, builtIn.footprint.center]
        where Stacking.isOpen(builtIn, at: center, in: room.room) {
            var trial = self
            guard trial.stand(item, at: center, elevation: builtIn.top, mount: .surface, index: index) else {
                refused = trial.refused
                return false
            }
            if let itemIndex = trial.layout.items.firstIndex(where: { $0.id == item.id }) {
                trial.layout.items[itemIndex].placedBy = .user
            }
            let held = Resting.builtIns(
                under: trial.layout.items, in: room.room, tolerance: room.constants.restingTolerance)
            if held[item.id] != nil {
                self = trial
                return true
            }
        }
        refusePlainly(
            index, .notOnSupport,
            "\(item.id) would rest on something else beside or over \(builtIn.id), not on \(builtIn.id).")
        return false
    }

    /// Puts `item` at `position` and `elevation`, with what it carries; `false`, the refusal recorded and nothing
    /// changed, when one of them would leave the room, enter a closet as a focal point or pass the ceiling.
    private mutating func stand(
        _ item: PlacedItem, at position: Vec2, elevation: Double, mount: Mount, index: Int
    ) -> Bool {
        if let outside = outsideRoom(item, at: position) {
            refusePlainly(index, .outsideRoom, "That puts the center of \(outside) outside the room.")
            return false
        }
        if let focal = focalItemEnteringCloset(item, at: position) {
            refusePlainly(
                index, .focalPoint, "\(focal) is its zone's focal point, so it can't stand in a closet.")
            return false
        }
        let carried = carriedRiders(of: item.id)
        let rise = elevation - item.elevation
        var trial = self
        trial.move(item, to: position, turn: 0)
        trial.lift([item.id] + carried, by: rise)
        if let itemIndex = trial.layout.items.firstIndex(where: { $0.id == item.id }) {
            trial.layout.items[itemIndex].elevation = elevation
            trial.layout.items[itemIndex].mount = mount
        }
        if rise > 0,
            let high = ([item.id] + carried).compactMap({ trial.layout.item($0) }).first(where: {
                Stacking.passesCeiling($0, raisedBy: 0, in: room)
            })
        {
            refusePlainly(index, .aboveCeiling, "\(high.id) would go through the ceiling there.")
            return false
        }
        trial.movedBy[item.id] = index
        trial.carriedBy[item.id] = nil
        self = trial
        return true
    }

    /// Records a refusal in words for a person, who alone can ask for it.
    private mutating func refusePlainly(_ index: Int, _ reason: RefusedEdit.Reason, _ message: String) {
        refused.append(RefusedEdit(index: index, reason: reason, message: message))
    }

    private mutating func refuse(_ index: Int, _ reason: RefusedEdit.Reason, _ message: String) {
        refused.append(RefusedEdit(index: index, reason: reason, message: "Operation \(index) \(message)."))
    }

    private func name(of operation: EditOperation) -> String {
        switch operation {
        case .move: "move"
        case .rotate: "rotate"
        case .swap: "swap"
        case .add: "add"
        case .remove: "remove"
        case .restyle: "restyle"
        case .changeZoneIntent: "changeZoneIntent"
        case .lock: "lock"
        case .unlock: "unlock"
        case .tryAlternative: "tryAlternative"
        case .resize: "resize"
        case .place: "place"
        case .setProfile: "setProfile"
        case .setPiece: "setPiece"
        case .setSurfaces: "setSurfaces"
        case .setCoverings: "setCoverings"
        case .ignoreFinding: "ignoreFinding"
        case .restoreFinding: "restoreFinding"
        case .setZonePurpose: "setZonePurpose"
        case .stand: "stand"
        case .setSeatHeight: "setSeatHeight"
        }
    }
}
