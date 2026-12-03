import Foundation

/// Applies a critic's or a person's edit operations to a layout through the validator, never as raw coordinate writes.
///
/// Operations apply in order, each to the layout as the earlier ones left it. `move`, `rotate` and `remove` are
/// supported; every other case is refused as `unsupported`. An operation is refused, and the layout left as it was, when
/// it names no item in the layout (`unknownItem`), a locked item or an item carrying a locked rider (`lockedItem`, so
/// every kept item), a position or yaw that is not finite (`notFinite`), a position outside the room (`outsideRoom`), a
/// yaw the item may not take (`yawNotAllowed`), or an item an earlier operation removed or already moved or turned the
/// same way (`sameItemTwice`: a move then a turn of one item are two edits, two moves are one too many). A refusal
/// leaves the other operations to apply.
///
/// - `move` puts the item's footprint center at the position, and what rests on it (`Resting.supports`, followed
///   through stacks, as repair carries riders) moves by the same offset. It is refused as `outsideRoom` when the item's
///   center, or a rider's, would lie outside the room's outline by more than `containmentTolerance`; an item that only
///   reaches past a wall is `containment`'s to judge.
/// - `rotate` normalizes the yaw (`Angle.normalized(_:)`) and turns the item to the nearest of the yaws it may take,
///   `ProfileYaws.yaws(for:zone:in:layout:profile:)`: the room's allowed directions with no profile, and also the
///   profile's 15° steps and focal yaw under one that allows angled furniture. A yaw more than
///   `RoomDirections.mergeTolerance` from every one of them is refused as `yawNotAllowed`, naming the nearest allowed
///   yaws on each side. A rug under a profile with `allowsRugsOffDirections` keeps any yaw, normalized. What rests on
///   the item turns with it about its center, and each rider then takes the nearest of its own yaws, so no rider is
///   left at a free angle.
/// - `remove` takes the item out, and what rests on it with it.
///
/// The edited layout's provenance is `edited`, keeping the input's `model`, `profileID` and `createdAt`, so the same
/// operations on the same layout always give the same result. When it does not validate (`Layout.validated(in:)`),
/// `layout` is `nil` and `issues` holds why. When no operation applied, `layout` is the input unchanged, not
/// validated again. Whether the edited layout passes the rules is the caller's to judge.
public enum EditApplier {
    public static func apply(
        _ operations: [EditOperation], to layout: Layout, in room: PreparedRoom, profile: DesignProfile? = nil
    ) -> EditResult {
        var editing = Editing(layout: layout, room: room, profile: profile)
        for (index, operation) in operations.enumerated() {
            editing.apply(operation, at: index)
        }
        guard !editing.applied.isEmpty else {
            return EditResult(layout: layout, applied: [], refused: editing.refused, issues: [])
        }

        var edited = editing.layout
        edited.provenance = LayoutProvenance(
            path: .edited, model: layout.provenance.model, createdAt: layout.provenance.createdAt,
            profileID: layout.provenance.profileID)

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
        /// Only `move`, `rotate` and `remove` are applied.
        case unsupported
        /// The position or yaw is not a finite number.
        case notFinite
        /// An earlier operation removed the item, or already moved (or turned) it.
        case sameItemTwice
        /// A move would put the item's center, or a rider's, outside the room's outline.
        case outsideRoom
        /// A turn to a yaw more than `RoomDirections.mergeTolerance` from every yaw the item may take.
        case yawNotAllowed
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

/// The work of one `apply`: the layout as the operations so far left it.
private struct Editing {
    var layout: Layout
    let room: PreparedRoom
    let profile: DesignProfile?
    var applied: [Int] = []
    var refused: [RefusedEdit] = []
    /// Each item an operation removed (riders included), with the operation's index.
    var removed: [String: Int] = [:]
    /// Each item an operation moved, and each it turned, by name, with the operation's index.
    var movedBy: [String: Int] = [:]
    var turnedBy: [String: Int] = [:]

    init(layout: Layout, room: PreparedRoom, profile: DesignProfile?) {
        self.layout = layout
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
            move(item, to: position, turn: 0)
            movedBy[itemID] = index
        case .rotate(let itemID, let yawDegrees):
            guard let item = target(itemID, at: index, earlier: turnedBy, verb: "turned") else { return }
            guard yawDegrees.isFinite else {
                return refuse(index, .notFinite, "turns '\(itemID)' to \(yawDegrees)°, not a finite yaw")
            }
            let asked = Angle.normalized(yawDegrees)
            let allowed = allowedYaws(for: item)
            let yaw: Double
            if let allowed {
                guard let nearest = ProfileYaws.nearest(to: asked, in: allowed),
                    RoomDirections.difference(nearest, asked, period: 360) <= RoomDirections.mergeTolerance + 1e-9
                else {
                    let named = neighbors(of: asked, in: allowed).map { "\(format($0))°" }.joined(separator: " or ")
                    return refuse(
                        index, .yawNotAllowed,
                        "turns '\(itemID)' to \(format(asked))°, which is not one of the yaws it may take; the nearest "
                            + "\(named.contains(" or ") ? "are" : "is") \(named)")
                }
                yaw = nearest
            } else {
                yaw = asked
            }
            move(item, to: item.position, turn: signedTurn(from: item.yawDegrees, to: yaw), yaw: yaw)
            turnedBy[itemID] = index
        case .remove(let itemID):
            guard target(itemID, at: index, earlier: [:], verb: "removed") != nil else { return }
            let gone = Set([itemID] + riders(of: itemID))
            layout.items.removeAll { gone.contains($0.id) }
            for id in gone { removed[id] = index }
        case .swap, .add, .restyle, .changeZoneIntent, .lock, .unlock, .tryAlternative, .resize, .place:
            return refuse(
                index, .unsupported,
                "is a \(name(of: operation)), which is not applied to a layout; only move, rotate and remove are")
        }
        applied.append(index)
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

    /// The items resting on `itemID`, directly or through another, in layout order.
    private func riders(of itemID: String) -> [String] {
        RepairSession.stacks(in: layout, tolerance: room.constants.restingTolerance).carried[itemID] ?? []
    }

    /// The yaws `item` may take, or `nil` for any yaw: a rug under a profile that allows rugs off the room's
    /// directions.
    private func allowedYaws(for item: PlacedItem) -> [Double]? {
        if item.kind == .rug, profile?.allowsRugsOffDirections == true { return nil }
        let zone = item.zoneID.flatMap { layout.zone($0) }
        return ProfileYaws.yaws(for: item, zone: zone, in: room, layout: layout, profile: profile)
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
    /// `containmentTolerance` were `item` moved to `position`; `nil` when every center stays in the room.
    private func outsideRoom(_ item: PlacedItem, at position: Vec2) -> String? {
        let outline = room.room.outlinePolygon
        let tolerance = room.constants.containmentTolerance
        func outside(_ point: Vec2) -> Bool {
            !outline.contains(point) && outline.distanceToBoundary(from: point) > tolerance + 1e-9
        }
        if outside(position) { return item.id }
        return riders(of: item.id).first { id in
            layout.item(id).map { outside(position + ($0.position - item.position)) } ?? false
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
        let carried = riders(of: item.id)
        let before = layout
        for id in carried {
            guard let index = layout.items.firstIndex(where: { $0.id == id }) else { continue }
            var rider = layout.items[index]
            let offset = (rider.position - item.position).rotated(byDegrees: turn)
            rider.position = position + offset
            if turn != 0 {
                let turned = RoomDirections.clean(rider.yawDegrees + turn)
                let zone = rider.zoneID.flatMap { before.zone($0) }
                let yaws = ProfileYaws.yaws(for: rider, zone: zone, in: room, layout: before, profile: profile)
                rider.yawDegrees = ProfileYaws.nearest(to: turned, in: yaws) ?? turned
            }
            layout.items[index] = rider
        }
        guard let index = layout.items.firstIndex(where: { $0.id == item.id }) else { return }
        layout.items[index].position = position
        if let yaw { layout.items[index].yawDegrees = yaw }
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
        }
    }
}
