import AtelierCore
import Foundation

/// A direct edit (move, rotate, resize, remove, lock, unlock) turned into the one `EditOperation` `EditApplier`
/// applies, every position, yaw and size computed here from the layout as the request's earlier edits left it
/// (decision 1206). The resolver applies it, through `EditApplier`, to see whether it is refused.
enum DirectEdits {
    /// An edit's operation with its title and notes.
    struct Resolved: Sendable, Equatable {
        var operation: EditOperation
        var title: String
        var notes: [String]
        /// A move's distance as asked, or the default step, before a wall stopped it.
        var moveDistance: Double?
    }

    enum Outcome: Sendable, Equatable {
        case resolved(Resolved)
        /// Why the edit makes no operation, in the owner's words.
        case refused(String)
    }

    /// `edit`'s operation in `layout`. A search edit is never handed here; it is refused if it is.
    ///
    /// - `move`: toward a wall, the wall's inward normal reversed, refused when the footprint swept that way never meets
    ///   the wall's segment; toward or away from another item, along the line between their centers; left, right,
    ///   forward or back, along the item's own `right` or `forward`, negated for left and back. The request's distance,
    ///   else `ConversationConstants.defaultMoveStep` with a note that says so, cut in every direction so the footprint
    ///   stops at the first wall whose segment it meets (`WallSweep`), touching its inner face, with a note naming that
    ///   wall. An item in a closet meets the closet's own walls, and one in the room the room's, so none crosses between.
    ///   A floor item that would end on a cabinet standing on the floor stops at the first one it meets (decision 1368);
    ///   one that ends past it, or under a hung one, is not stopped, and neither is one by a cabinet it already overlaps.
    /// - `rotate`: facing an item, an opening's middle or a wall's nearest point, the yaw `RoomDirections.facing` gives;
    ///   a quarter left adds 90°, a quarter right takes 90° away, a half turn adds 180°. `EditApplier` then takes the
    ///   nearest yaw the item may take, or refuses (decision 229).
    /// - `resize`: smaller or larger steps width and depth each by `resizeStepFraction` of the kind's typical span, held
    ///   in that range and never past a dimension already outside it; a size given replaces only what it names, and is
    ///   refused when a dimension it names is longer than the room's longer side, or higher than its ceiling.
    static func resolve(_ edit: RequestedEdit, in layout: Layout, room: PreparedRoom) -> Outcome {
        switch edit {
        case .move(let itemID, let direction, let distance):
            guard let item = layout.item(itemID) else { return .refused(ConversationText.notInLayout(itemID)) }
            return move(item, direction: direction, distance: distance, in: layout, room: room)
        case .rotate(let itemID, let target):
            guard let item = layout.item(itemID) else { return .refused(ConversationText.notInLayout(itemID)) }
            return rotate(item, target: target, in: layout, room: room)
        case .resize(let itemID, let request):
            guard let item = layout.item(itemID) else { return .refused(ConversationText.notInLayout(itemID)) }
            return resize(item, request: request, room: room)
        case .remove(let itemID):
            guard layout.item(itemID) != nil else { return .refused(ConversationText.notInLayout(itemID)) }
            return .resolved(Resolved(operation: .remove(itemID: itemID), title: "Remove \(itemID)", notes: []))
        case .lock(let itemID):
            guard let item = layout.item(itemID) else { return .refused(ConversationText.notInLayout(itemID)) }
            guard !item.locked else { return .refused("\(itemID) is already locked.") }
            return .resolved(Resolved(operation: .lock(itemID: itemID), title: "Lock \(itemID)", notes: []))
        case .unlock(let itemID):
            guard let item = layout.item(itemID) else { return .refused(ConversationText.notInLayout(itemID)) }
            guard item.locked else { return .refused("\(itemID) is not locked.") }
            return .resolved(Resolved(operation: .unlock(itemID: itemID), title: "Unlock \(itemID)", notes: []))
        case .swap, .add, .restyle, .changeZoneIntent, .tryAlternative:
            return .refused(ConversationText.notSupported(edit))
        }
    }

    private static func move(
        _ item: PlacedItem, direction: MoveDirection, distance: Double?, in layout: Layout, room: PreparedRoom
    ) -> Outcome {
        let asked = distance ?? ConversationConstants.defaultMoveStep
        let box = item.footprint
        let unit: Vec2
        switch direction {
        case .towardWall(let wallID):
            guard let wall = room.room.walls.first(where: { $0.id == wallID }) else {
                return .refused(ConversationText.notInRoom(wallID))
            }
            unit = -wall.inwardNormal
            // The named wall must lie ahead: the footprint swept toward it meets its segment.
            guard
                WallSweep.contact(of: box, along: unit, walls: [wall], tolerance: room.constants.containmentTolerance)
                    != nil
            else {
                return .refused(ConversationText.doesNotFace(item.id, wallID: wallID))
            }
        case .towardItem(let otherID), .awayFromItem(let otherID):
            guard let other = layout.item(otherID) else { return .refused(ConversationText.notInLayout(otherID)) }
            let span = other.position - item.position
            guard span.length > 1e-9 else { return .refused("\(item.id) and \(otherID) share a center.") }
            if case .towardItem = direction { unit = span.normalized } else { unit = -span.normalized }
        case .left: unit = -box.right
        case .right: unit = box.right
        case .forward: unit = box.forward
        case .back: unit = -box.forward
        }
        var moved = asked
        var stoppedAt: String?
        var notes = distance == nil ? [ConversationText.defaultStep(item.id)] : []
        // An item in a closet is held by the closet's own walls (decision 1219) and stopped by its own cabinets (decision
        // 1814).
        let closet = EditResolver.closet(of: item, in: room)
        let region = ItemFactory.region(at: item.footprint.center, in: room.room)
        if let stop = WallSweep.contact(
            of: box, along: unit, walls: region.walls, tolerance: room.constants.containmentTolerance),
            stop.distance < asked - 1e-9
        {
            let wall = closet.map(ConversationText.closetWall) ?? stop.wallID
            guard stop.distance > ConversationConstants.boundTolerance else {
                return .refused(ConversationText.alreadyAgainst(item.id, wallID: wall))
            }
            moved = stop.distance
            stoppedAt = wall
        }
        if item.occupiesFloor,
            let stop = cabinetStop(
                of: box, along: unit, distance: moved, in: region, tolerance: room.constants.containmentTolerance)
        {
            guard stop.distance > ConversationConstants.boundTolerance else {
                return .refused(ConversationText.alreadyAgainst(item.id, wallID: stop.wallID))
            }
            moved = stop.distance
            stoppedAt = stop.wallID
        }
        if let stoppedAt {
            notes.append(
                ConversationText.stoppedAtWall(stoppedAt, short: asked - moved, ofDefaultStep: distance == nil))
        }
        return .resolved(
            Resolved(
                operation: .move(itemID: item.id, position: item.position + unit * moved),
                title: ConversationText.moveTitle(item.id, distance: moved, direction: direction), notes: notes,
                moveDistance: asked))
    }

    /// Where a cabinet standing on the floor stops a footprint that would slide `distance` and end on one: at the first it
    /// meets; `nil` when none does. A cabinet the footprint starts more than `tolerance` into never stops it, since the
    /// rules judge an overlap that is already there; up to `tolerance` into one, it stands against it, as against a wall.
    private static func cabinetStop(
        of box: OrientedBox, along unit: Vec2, distance: Double, in room: Room, tolerance: Double
    ) -> WallSweep.Contact? {
        let standing = room.fixedFeatures.filter { $0.blocksFloor && $0.kind.isCabinetry }
        // A footprint a little into a run slides along it, so the edge of the run's next cabinet is not in its way.
        let isInOne = standing.contains { $0.footprint.shape.overlaps(box.shape) }
        let inset = isInOne ? -tolerance : 0
        let path = box.expanded(front: inset, back: inset, left: inset, right: inset)
        let inTheWay = standing.filter {
            !$0.footprint.shape.overlaps(box.shape, tolerance: tolerance)
                && WallSweep.contact(of: path, along: unit, features: [$0], tolerance: 2 * tolerance) != nil
        }
        var landed = box
        landed.center = box.center + unit * distance
        guard inTheWay.contains(where: { $0.footprint.shape.overlaps(landed.shape) }),
            let stop = WallSweep.contact(of: box, along: unit, features: inTheWay, tolerance: tolerance),
            stop.distance < distance
        else { return nil }
        return stop
    }

    private static func rotate(_ item: PlacedItem, target: TurnTarget, in layout: Layout, room: PreparedRoom)
        -> Outcome
    {
        // What hangs on a wall faces the room.
        guard item.mount != .wall else { return .refused(ConversationText.hangsOnTheWall(item.id)) }
        let yaw: Double
        switch target {
        case .faceItem(let id), .faceOpening(let id), .faceWall(let id):
            let point: Vec2
            if case .faceItem = target {
                guard let other = layout.item(id) else { return .refused(ConversationText.notInLayout(id)) }
                point = other.position
            } else if case .faceOpening = target {
                guard let opening = room.room.openings.first(where: { $0.id == id }),
                    let segment = opening.segment(in: room.room)
                else { return .refused(ConversationText.notInRoom(id)) }
                point = (segment.a + segment.b) * 0.5
            } else {
                guard let wall = room.room.walls.first(where: { $0.id == id }) else {
                    return .refused(ConversationText.notInRoom(id))
                }
                point = wall.segment.closestPoint(to: item.position)
            }
            guard (point - item.position).length > 1e-9 else {
                return .refused("\(item.id) stands where \(id) is, so it cannot face it.")
            }
            yaw = RoomDirections(ItemFactory.region(at: item.footprint.center, in: room.room)).facing(
                from: item.position, toward: point)
            guard turn(from: item.yawDegrees, to: yaw) > 1e-6 else {
                return .refused(ConversationText.alreadyFaces(item.id, targetID: id))
            }
        case .quarterLeft: yaw = Angle.normalized(item.yawDegrees + 90)
        case .quarterRight: yaw = Angle.normalized(item.yawDegrees - 90)
        case .half: yaw = Angle.normalized(item.yawDegrees + 180)
        }
        return .resolved(
            Resolved(
                operation: .rotate(itemID: item.id, yawDegrees: yaw),
                title: ConversationText.turnTitle(item.id, target: target), notes: []))
    }

    private static func resize(_ item: PlacedItem, request: ResizeRequest, room: PreparedRoom) -> Outcome {
        let size: ItemSize
        switch request {
        case .smaller, .larger:
            let smaller = request == .smaller
            let typical = item.kind.typicalSize
            let width = stepped(item.size.width, within: typical.width, smaller: smaller)
            let depth = stepped(item.size.depth, within: typical.depth, smaller: smaller)
            let tolerance = ConversationConstants.boundTolerance
            guard abs(width - item.size.width) > tolerance || abs(depth - item.size.depth) > tolerance else {
                return .refused(ConversationText.atBound(item, smaller: smaller))
            }
            size = ItemSize(width: width, depth: depth, height: item.size.height)
        case .by(let width, let depth, let height):
            // Each side named changes, and is then held to the room as a size is.
            for (added, now, word) in [
                (width, item.size.width, "wide"), (depth, item.size.depth, "deep"), (height, item.size.height, "tall"),
            ] {
                guard let added, now + added <= ConversationConstants.boundTolerance else { continue }
                return .refused(ConversationText.tooLittleToTake(item.id, now: now, word: word, taken: -added))
            }
            let sized = ResizeRequest.size(
                width: width.map { item.size.width + $0 }, depth: depth.map { item.size.depth + $0 },
                height: height.map { item.size.height + $0 })
            guard case .resolved(var resolved) = resize(item, request: sized, room: room) else {
                return resize(item, request: sized, room: room)
            }
            resolved.title = ConversationText.resizeTitle(item.id, request: request, size: item.size)
            return .resolved(resolved)
        case .size(let width, let depth, let height):
            let closet = EditResolver.closet(of: item, in: room)
            let place = closet.map(ClosetText.title)
            let closetSize = closet.map { ClosetText.size($0, in: room.room) }
            let room = ItemFactory.region(at: item.footprint.center, in: room.room)
            let box = room.outlinePolygon.boundingBox
            let sizeText = closetSize ?? "\(Length.feetAndInches(box.width)) × \(Length.feetAndInches(box.depth))"
            let longest = max(box.width, box.depth) + ConversationConstants.boundTolerance
            if let width, width > longest {
                return .refused(
                    ConversationText.tooLongForRoom(item.kind, width, "wide", size: sizeText, closet: place))
            }
            if let depth, depth > longest {
                return .refused(
                    ConversationText.tooLongForRoom(item.kind, depth, "deep", size: sizeText, closet: place))
            }
            let ceiling = room.ceilingPeakHeight ?? room.ceilingHeight
            if let height, height > ceiling + ConversationConstants.boundTolerance {
                return .refused(ConversationText.tooTallForRoom(item.kind, height, ceiling: ceiling, closet: place))
            }
            size = ItemSize(
                width: width ?? item.size.width, depth: depth ?? item.size.depth, height: height ?? item.size.height)
            guard size != item.size else { return .refused(ConversationText.alreadyThatSize(item.id)) }
        }
        return .resolved(
            Resolved(
                operation: .resize(itemID: item.id, size: size),
                title: ConversationText.resizeTitle(item.id, request: request, size: size), notes: []))
    }

    /// `value` one step smaller or larger, a step being `resizeStepFraction` of `range`'s span, held inside `range`;
    /// a value already at or past the bound it moves toward, within `boundTolerance`, stays as it is.
    static func stepped(_ value: Double, within range: ClosedRange<Double>, smaller: Bool) -> Double {
        let step = ConversationConstants.resizeStepFraction * (range.upperBound - range.lowerBound)
        let tolerance = ConversationConstants.boundTolerance
        if smaller {
            guard value > range.lowerBound + tolerance else { return value }
            return max(range.lowerBound, value - step)
        }
        guard value < range.upperBound - tolerance else { return value }
        return min(range.upperBound, value + step)
    }

    /// The unsigned difference between two yaws, in degrees.
    static func turn(from a: Double, to b: Double) -> Double {
        let difference = abs(Angle.normalized(a) - Angle.normalized(b))
        return min(difference, 360 - difference)
    }
}
