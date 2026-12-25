import AtelierCore
import Foundation

/// The closet sheet's fields as a person types them, and the closet they describe (decision 1439): four lengths behind a
/// door (`ClosetRectangle`), a name and a ceiling. It adds a closet behind a door the room has or a new one, or changes a
/// closet, and says in words why it cannot be saved.
///
/// A field nobody edited keeps the exact length it opened with, whatever that is, so a stored closet whose importer put
/// it a hair off its wall can still be renamed.
public struct ClosetForm: Sendable, Equatable {
    public enum Door: Sendable, Equatable {
        case existing(openingID: String)
        case new(wallID: String, offset: LengthEntry, width: LengthEntry)
    }

    /// The closet being changed; `nil` while adding.
    public var closetID: String?
    public var name: String
    /// While changing, the closet's first opening, which `left` is measured from.
    public var door: Door
    /// `ClosetRectangle`'s four lengths.
    public var left: LengthEntry
    public var width: LengthEntry
    public var depth: LengthEntry
    public var wall: LengthEntry
    public var ceiling: LengthEntry
    /// False for a closet four lengths cannot describe: only `name` and `ceiling` are then read.
    public var isRectangle: Bool

    // MARK: Opening the form

    /// A new closet behind `openingID`, or behind a new door centered on `wallID`. With neither, the door goes on the
    /// first wall where the form has no problem and no built-in stands in front of the door, else the first with no
    /// problem, or on the room's first wall when each has one.
    public static func adding(to room: Room, behind openingID: String?, onWall wallID: String?) -> ClosetForm {
        if let openingID, let opening = room.opening(openingID) {
            return ClosetForm(
                closetID: nil, name: "", door: .existing(openingID: openingID),
                lengths: .standard(doorWidth: opening.width), ceiling: room.ceilingHeight, isRectangle: true)
        }
        if let wall = wallID.flatMap({ room.wall($0) }) { return adding(to: room, onWall: wall) }
        let forms = room.walls.map { adding(to: room, onWall: $0) }.filter { $0.problem(in: room) == nil }
        return forms.first { $0.builtInsBeforeNewDoor(in: room).isEmpty } ?? forms.first
            ?? adding(to: room, onWall: room.walls.first)
    }

    /// A new closet behind a new door centered on `wall`.
    private static func adding(to room: Room, onWall wall: Wall?) -> ClosetForm {
        let doorWidth = Closet.standardNewDoorWidth
        let offset = max(((wall?.length ?? 0) - doorWidth) / 2, 0)
        return ClosetForm(
            closetID: nil, name: "",
            door: .new(wallID: wall?.id ?? "", offset: LengthEntry(offset), width: LengthEntry(doorWidth)),
            lengths: .standard(doorWidth: doorWidth), ceiling: room.ceilingHeight, isRectangle: true)
    }

    /// `closet`, a closet of `room`, as it is stored.
    public static func changing(_ closet: Closet, in room: Room) -> ClosetForm {
        let lengths = ClosetRectangle(closet, in: room)
        return ClosetForm(
            closetID: closet.id, name: closet.name ?? "", door: .existing(openingID: closet.openingIDs.first ?? ""),
            lengths: lengths ?? ClosetRectangle(left: 0, width: 0, depth: 0, wall: 0), ceiling: closet.ceilingHeight,
            isRectangle: lengths != nil)
    }

    private init(
        closetID: String?, name: String, door: Door, lengths: ClosetRectangle, ceiling: Double, isRectangle: Bool
    ) {
        self.closetID = closetID
        self.name = name
        self.door = door
        left = LengthEntry(lengths.left)
        width = LengthEntry(lengths.width)
        depth = LengthEntry(lengths.depth)
        wall = LengthEntry(lengths.wall)
        self.ceiling = LengthEntry(ceiling)
        self.isRectangle = isRectangle
    }

    /// The openings Add a Closet… offers: each closet door and passage no closet names, in the room's order.
    public static func freeDoors(in room: Room) -> [Opening] {
        room.openings.filter {
            ($0.kind == .closetDoor || $0.kind == .passage) && room.closet(behind: $0.id) == nil
        }
    }

    // MARK: What the fields describe

    /// The closet the fields describe, for the preview and the answer. `nil` while a field holds no usable length, when
    /// `room` lacks the closet, door or wall the form names, and for a closet that would reach farther from the room's
    /// origin than validation allows.
    public func closet(in room: Room) -> Closet? {
        guard let ceiling = Self.length(ceiling) else { return nil }
        let typedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var closet: Closet
        if let closetID {
            guard let stored = room.closet(closetID) else { return nil }
            closet = stored
        } else {
            var openingIDs: [String] = []
            if case .existing(let openingID) = door { openingIDs = [openingID] }
            closet = Closet(
                id: room.nextClosetID, outline: [], ceilingHeight: ceiling, openingIDs: openingIDs, origin: .annotated)
        }
        closet.name = typedName.isEmpty ? nil : typedName
        closet.ceilingHeight = ceiling
        if closetID == nil || changesShape {
            guard let outline = rectangle.flatMap({ outline(of: $0, in: room) }),
                outline.allSatisfy({ max(abs($0.x), abs($0.z)) <= Self.farthestCorner })
            else { return nil }
            closet.outline = outline
        }
        return closet
    }

    /// The new door, for the preview; `nil` for an existing one or while a field holds no usable length.
    public func newDoor(in room: Room) -> NewClosetDoor? {
        guard case .new(let wallID, let offset, let width) = door, let wall = room.wall(wallID),
            let offsetLength = Self.length(offset, mayBeZero: true), let widthLength = Self.length(width)
        else { return nil }
        return NewClosetDoor(
            wallID: wallID, offset: offsetLength, width: widthLength, height: Self.newDoorHeight(on: wall))
    }

    /// A standard door's height, or the wall's when that is lower: no field gives a new door's height.
    private static func newDoorHeight(on wall: Wall) -> Double {
        min(RoomAnswer.standardDoorHeight, wall.height)
    }

    /// `addCloset` (with `door` for a new one, the closet then naming no opening) or `setCloset`; `nil` with a problem.
    public func answer(in room: Room) -> RoomAnswer? {
        guard problem(in: room) == nil else { return nil }
        return closet(in: room).map { answer(with: $0, in: room) }
    }

    // MARK: Why it cannot be saved

    /// The first reason Save is off, in words; `nil` when it may be saved.
    public func problem(in room: Room) -> String? {
        if let field = fields.first(where: { Self.length($0.entry, mayBeZero: $0.mayBeZero) == nil }) {
            return ClosetText.enterLength(field.name)
        }
        if let missing = missingID(in: room) { return RoomAnswerError.unknownElement(missing).description }
        let newDoor = newDoor(in: room)
        if let newDoor, let reason = Self.problem(with: newDoor, in: room) { return reason }
        let isTooThick = isRectangle && (wall.value ?? 0) > Closet.maximumWallGap + 1e-9
        guard let closet = closet(in: room) else {
            return isTooThick ? ClosetText.wallTooThick : ClosetText.reachesTooFar
        }

        // The room and the closet as the answer would leave them, so a new door is asked what a stored one is.
        var answered = room
        var opened = closet
        if let newDoor {
            answered.openings.append(
                Opening(
                    id: Self.newDoorID, kind: .closetDoor, wallID: newDoor.wallID, offset: newDoor.offset,
                    width: newDoor.width, sillHeight: 0, height: newDoor.height))
            opened.openingIDs = [Self.newDoorID]
        }
        if let openingID = openingNotSpanned(by: opened, in: answered) {
            return ClosetText.doesNotSpan(Self.doorName(openingID))
        }
        if let opening = opened.openingAboveCeiling(in: answered) {
            return ClosetText.ceilingBelow(
                Self.doorName(opening.id), top: opening.sillHeight + opening.height, typed: ceiling.text)
        }
        if closet.ceilingHeight > RoomAnswer.highestCeiling { return ClosetText.ceilingTooHigh }
        if isTooThick { return ClosetText.wallTooThick }
        switch room.closetConflict(of: closet.outline, replacing: closetID) {
        case .room: return ClosetText.reachesIntoRoom
        case .closet(let id): return ClosetText.overlaps(room.closet(id).map(ClosetText.title) ?? id)
        case nil: break
        }
        let left = (closetID.flatMap { room.closet($0) }?.fixedFeatures ?? []).filter { feature in
            !closet.polygon.contains(feature.footprint.shape, tolerance: 0.01)
                || feature.top > closet.ceilingHeight + 0.01
        }
        if !left.isEmpty { return ClosetText.leavesOut(left.map(\.id)) }
        do {
            _ = try room.answering(answer(with: closet, in: room))
            return nil
        } catch {
            return ClosetText.refusal(error)
        }
    }

    /// Under a new door's fields: how tall it will be, whatever is being typed; `nil` for a door the room has.
    public func newDoorNote(in room: Room) -> String? {
        guard case .new(let wallID, _, _) = door, let wall = room.wall(wallID) else { return nil }
        return ClosetText.newDoorNote(height: Self.newDoorHeight(on: wall))
    }

    /// Under a new door's fields: the built-ins that would stand in front of the door; `nil` when none would. Never a
    /// problem, since the owner may be about to take them out.
    public func blockedDoorNote(in room: Room) -> String? {
        let builtIns = builtInsBeforeNewDoor(in: room)
        return builtIns.isEmpty ? nil : ClosetText.blockedDoorNote(builtIns)
    }

    /// The IDs of the fixed features that stand within a foot of the wall in front of the new door, or hang there below
    /// its top.
    private func builtInsBeforeNewDoor(in room: Room) -> [String] {
        guard let door = newDoor(in: room), let wall = room.wall(door.wallID) else { return [] }
        let start = wall.start + wall.segment.direction * door.offset
        let end = start + wall.segment.direction * door.width
        let reach = wall.inwardNormal * 0.3048
        let front = ConvexShape(vertices: [start, end, end + reach, start + reach])
        return room.fixedFeatures
            .filter { $0.bottom < door.height && $0.footprint.shape.overlaps(front, tolerance: 0.001) }
            .map(\.id)
    }

    /// Under Depth: a door that swings into the closet and is wider than the closet is deep. Never a problem.
    public func depthNote(in room: Room) -> String? {
        guard isRectangle, case .existing(let first) = door, let depth = Self.length(depth) else { return nil }
        let openingIDs = closetID.flatMap { room.closet($0)?.openingIDs } ?? [first]
        for opening in openingIDs.compactMap({ room.opening($0) }) {
            guard let swing = opening.swing, swing.style == .hinged, swing.direction == .outward,
                let leaf = opening.hingedLeaves.first?.width, leaf > depth,
                Length.feetAndInches(leaf) != Length.feetAndInches(depth)
            else { continue }
            return ClosetText.depthNote(opening.id, leaf: leaf, isPair: swing.isPair, depth: depth)
        }
        return nil
    }

    /// The first layout with an item that stands in the changed closet under `stored` and in no closet under `answered`,
    /// with those items' IDs; `nil` for none. `ProjectStore.replaceRoom` refuses the same rooms (decision 1314).
    public static func stranded(
        from stored: Room, to answered: Room, layouts: [(name: String, layout: Layout)]
    ) -> (variant: String, itemIDs: [String])? {
        for (name, layout) in layouts {
            let itemIDs = ClosetRegions.closetItems(of: layout, in: stored)
                .filter { ClosetRegions.closetID(of: $0, in: answered) == nil }
                .map(\.id)
            if !itemIDs.isEmpty { return (name, itemIDs) }
        }
        return nil
    }

    // MARK: Reading the fields

    /// 1000 m: how far from the origin validation lets a closet's corner lie.
    private static let farthestCorner = 1000.0
    /// The new door's ID while the form checks it, never shown or stored: the room gives it one when the closet is added.
    /// Nothing in the app makes an ID with a space.
    private static let newDoorID = "new door"

    private static func doorName(_ openingID: String) -> String {
        openingID == newDoorID ? ClosetText.theNewDoor : openingID
    }

    private struct Field {
        var name: String
        var entry: LengthEntry
        var mayBeZero = false
    }

    /// The fields that are read, in the sheet's order.
    private var fields: [Field] {
        var fields: [Field] = []
        if case .new(_, let offset, let width) = door {
            fields.append(Field(name: DoorText.fromWallStart("distance"), entry: offset, mayBeZero: true))
            fields.append(Field(name: "door width", entry: width))
        }
        if isRectangle {
            fields.append(Field(name: "width", entry: width))
            fields.append(Field(name: "depth", entry: depth))
            fields.append(Field(name: "distance left of the door", entry: left, mayBeZero: true))
            fields.append(Field(name: "wall thickness", entry: wall))
        }
        fields.append(Field(name: "ceiling", entry: ceiling))
        return fields
    }

    /// The length a field holds: the one it opened with while nobody edited it, else the typed one, `nil` when that is no
    /// length or, unless it may be zero, one the sheet would show as `0′ 0″`.
    private static func length(_ entry: LengthEntry, mayBeZero: Bool = false) -> Double? {
        guard let value = entry.value else { return nil }
        guard entry.isEdited, !mayBeZero else { return value }
        return Length.feetAndInches(value) == Length.feetAndInches(0) ? nil : value
    }

    private var rectangle: ClosetRectangle? {
        guard isRectangle, let left = Self.length(left, mayBeZero: true), let width = Self.length(width),
            let depth = Self.length(depth), let wall = Self.length(wall)
        else { return nil }
        return ClosetRectangle(left: left, width: width, depth: depth, wall: wall)
    }

    /// Whether one of the four lengths is no longer what the form opened with, so the outline is drawn again.
    private var changesShape: Bool {
        isRectangle && [left, width, depth, wall].contains { $0.value != $0.original }
    }

    private func outline(of rectangle: ClosetRectangle, in room: Room) -> [Vec2]? {
        switch door {
        case .existing(let openingID): return rectangle.outline(behind: openingID, in: room)
        case .new:
            return newDoor(in: room).flatMap {
                rectangle.outline(onWall: $0.wallID, offset: $0.offset, doorWidth: $0.width, in: room)
            }
        }
    }

    /// The closet, opening or wall the form names that `room` does not have.
    private func missingID(in room: Room) -> String? {
        if let closetID, room.closet(closetID) == nil { return closetID }
        switch door {
        case .existing(let openingID): return room.opening(openingID) == nil ? openingID : nil
        case .new(let wallID, _, _): return room.wall(wallID) == nil ? wallID : nil
        }
    }

    private func answer(with closet: Closet, in room: Room) -> RoomAnswer {
        closetID == nil ? .addCloset(closet, door: newDoor(in: room)) : .setCloset(closet.withoutFixedFeatures)
    }

    /// Why `door` cannot stand on its wall, as validation judges it.
    private static func problem(with door: NewClosetDoor, in room: Room) -> String? {
        guard let wall = room.wall(door.wallID) else { return nil }
        if door.offset + door.width > wall.length + 1e-6 { return ClosetText.newDoorRunsPast(wall) }
        return room.openings
            .first {
                $0.wallID == door.wallID && $0.offset < door.offset + door.width - 1e-6
                    && door.offset < $0.offset + $0.width - 1e-6
            }
            .map { ClosetText.newDoorOverlaps($0.id) }
    }

    /// The first opening `closet` names that it does not reach across. The wall's thickness has its own words, so the
    /// closet is asked with a standard one.
    private func openingNotSpanned(by closet: Closet, in room: Room) -> String? {
        guard var rectangle, closetID == nil || changesShape else { return nil }
        rectangle.wall = Closet.standardWallThickness
        guard let outline = outline(of: rectangle, in: room) else { return nil }
        var asked = closet
        asked.outline = outline
        return closet.openingIDs.first {
            asked.openingIDs = [$0]
            return asked.doorways(in: room) == nil
        }
    }
}
