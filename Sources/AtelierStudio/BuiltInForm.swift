import AtelierCore
import Foundation

/// The built-in sheet's fields for one fixed feature as a person types them, and the feature they describe (decision
/// 1730): its kind, where it stands, its size and whether it blocks the floor. It adds a feature or changes one, and
/// says in words why it cannot be saved.
///
/// A field nobody edited keeps the exact length it opened with, so changing a height never moves a cabinet by the half
/// inch its other fields are rounded to.
///
/// A built-in of a closet (decision 1814) is measured from the closet's walls and has to fit the closet. Every method
/// takes the whole room, and reads the closet out of it.
public struct BuiltInForm: Sendable, Equatable {
    /// How far the nearest side of a feature on no wall is from one of the two walls it is placed by.
    public struct NearSide: Sendable, Equatable {
        public var wallID: String
        public var distance: LengthEntry

        init(wallID: String, distance: Double) {
            self.wallID = wallID
            self.distance = LengthEntry(distance)
        }
    }

    public enum Place: Sendable, Equatable {
        /// Its back on a wall, `offset` from the wall's right end (`DoorText.fromWallStart`) to its nearer side.
        case wall(wallID: String, offset: LengthEntry)
        /// On no wall: the distances from two walls that are not parallel.
        case free([NearSide])
    }

    /// The feature being changed; `nil` while adding.
    public let stored: FixedFeature?
    /// The closet it stands in, or is added to; `nil` for the room. A stored one stays where it is.
    public private(set) var closetID: String?
    public private(set) var kind: FixedFeature.Kind
    public var place: Place
    public var width: LengthEntry
    public var depth: LengthEntry
    public var height: LengthEntry
    /// The height of its bottom above the floor.
    public var bottom: LengthEntry
    public var blocksFloor: Bool

    /// The box and place the form opened with.
    private let startBox: OrientedBox
    private let startPlace: Place
    /// The gap between the wall it opened on and its back, which it keeps along that wall.
    private let startGap: Double
    /// The way it faces while on no wall.
    private var freeYaw: Double

    // MARK: Opening the form

    /// `feature`, a fixed feature of `room` or of one of its closets, as it is stored.
    public static func changing(_ feature: FixedFeature, in room: Room) -> BuiltInForm {
        let closetID = room.closet(holding: feature.id)?.id
        return BuiltInForm(
            feature, stored: feature, closetID: closetID, in: room.space(inCloset: closetID) ?? room)
    }

    /// A new `kind` of a usual size, on the first wall with space for it that no other built-in, door or window takes,
    /// else on the room's first wall; an island or a column in the middle of the room. With `closetID` the same in that
    /// closet, or in the room when the closet cannot take one.
    public static func adding(
        _ kind: FixedFeature.Kind = .baseCabinet, to room: Room, closetID: String? = nil
    ) -> BuiltInForm {
        guard let closetID, let space = room.space(inCloset: closetID) else {
            return BuiltInForm(newFeature(kind, in: room), stored: nil, closetID: nil, in: room)
        }
        return BuiltInForm(newFeature(kind, in: space), stored: nil, closetID: closetID, in: space)
    }

    /// `room` is the space the feature stands in, as in every private function here.
    private init(_ feature: FixedFeature, stored: FixedFeature?, closetID: String?, in room: Room) {
        self.stored = stored
        self.closetID = closetID
        kind = feature.kind
        width = LengthEntry(feature.footprint.width)
        depth = LengthEntry(feature.footprint.depth)
        height = LengthEntry(feature.height)
        bottom = LengthEntry(feature.bottom)
        blocksFloor = feature.blocksFloor
        startBox = feature.footprint
        freeYaw = feature.footprint.yawDegrees
        if let wall = CabinetRuns.wall(behind: feature.footprint, in: room.walls) {
            startPlace = .wall(
                wallID: wall.id,
                offset: LengthEntry(Self.nearest(feature.footprint, from: wall.start, along: wall.segment.direction)))
            startGap = Self.nearest(feature.footprint, from: wall.start, along: wall.inwardNormal)
        } else {
            startPlace = .free(Self.nearSides(of: feature.footprint, in: room))
            startGap = 0
        }
        place = startPlace
    }

    /// The kinds the sheet offers. A closet has a sheet of its own, and a vent or an outlet has no row in the Built-ins
    /// group to change it by again; each is still offered for a feature that is one.
    /// No closet has a fireplace (decision 1810).
    public var kinds: [FixedFeature.Kind] {
        let left: Set<FixedFeature.Kind> =
            closetID == nil ? [.closet, .vent, .outlet] : [.closet, .vent, .outlet, .fireplace]
        return FixedFeature.Kind.allCases.filter { !left.contains($0) || $0 == stored?.kind }
    }

    // MARK: Changing it

    /// Another kind. Whether it blocks the floor follows the kind while it is as usual for the kind before. A new
    /// feature takes the new kind's usual lengths but for those typed, and its usual place while nothing was typed or
    /// placed; a stored one keeps its own.
    public mutating func setKind(_ new: FixedFeature.Kind, in room: Room) {
        guard new != kind else { return }
        if stored == nil {
            let usual = Self.adding(new, to: room, closetID: closetID)
            if place == startPlace && ![width, depth, height, bottom].contains(where: \.isEdited) {
                self = usual
                return
            }
            if !width.isEdited { width = usual.width }
            if !depth.isEdited { depth = usual.depth }
            if !height.isEdited { height = usual.height }
            if !bottom.isEdited { bottom = usual.bottom }
        }
        if blocksFloor == kind.defaultBlocksFloor { blocksFloor = new.defaultBlocksFloor }
        kind = new
    }

    /// Puts a new feature into the closet `id`, or into the room for `nil`, where one of its kind would usually go there
    /// (decision 1814). The lengths typed are kept. Nothing for a stored one, or for a closet that cannot take one; a
    /// kind the closet does not take becomes a base cabinet.
    public mutating func setCloset(_ id: String?, in room: Room) {
        guard stored == nil, id != closetID, room.space(inCloset: id) != nil else { return }
        var moved = Self.adding(kind, to: room, closetID: id)
        if !moved.kinds.contains(kind) { moved = Self.adding(to: room, closetID: id) }
        if width.isEdited { moved.width = width }
        if depth.isEdited { moved.depth = depth }
        if height.isEdited { moved.height = height }
        if bottom.isEdited { moved.bottom = bottom }
        if moved.kind == kind { moved.blocksFloor = blocksFloor }
        self = moved
    }

    /// The wall it stands on; `nil` on no wall.
    public var wallID: String? {
        if case .wall(let id, _) = place { id } else { nil }
    }

    /// Stands it on another wall, as near along it as the wall allows to where it is, or on no wall, where it is. The
    /// wall it opened on gives its place there back.
    public mutating func setWall(_ id: String?, in room: Room) {
        guard id != wallID, let room = room.space(inCloset: closetID) else { return }
        let box = footprint(in: room) ?? startBox
        guard let id else {
            freeYaw = box.yawDegrees
            place = .free(Self.nearSides(of: box, in: room))
            return
        }
        if case .wall(id, _) = startPlace {
            place = startPlace
            return
        }
        guard let wall = room.wall(id) else { return }
        let along = (box.center - wall.start).dot(wall.segment.direction) - box.width / 2
        place = .wall(wallID: id, offset: LengthEntry(min(max(along, 0), max(wall.length - box.width, 0))))
    }

    /// Turns it a quarter counterclockwise as seen from above, its near sides staying as far from their walls; nothing
    /// on a wall, which says which way it faces.
    public mutating func turnQuarter() {
        guard case .free = place else { return }
        freeYaw = Angle.normalized(freeYaw + 90)
    }

    // MARK: What the fields describe

    /// The ID a new feature has while the form checks it. `BuiltInChanges.named(_:in:store:)` gives it its own when it is
    /// added.
    static let newID = "new-built-in"

    /// The feature the fields describe; `nil` while a field holds no usable length or `room` lacks its wall.
    public func feature(in room: Room) -> FixedFeature? {
        guard let space = room.space(inCloset: closetID), let footprint = footprint(in: space),
            let height = Self.length(height),
            let bottom = Self.length(bottom, mayBeZero: true)
        else { return nil }
        var feature =
            stored
            ?? FixedFeature(
                id: Self.newID, kind: kind, footprint: footprint, height: height, blocksFloor: blocksFloor)
        feature.kind = kind
        feature.footprint = footprint
        feature.height = height
        feature.blocksFloor = blocksFloor
        if stored == nil || self.bottom.isEdited { feature.elevation = Self.isZero(bottom) ? nil : bottom }
        if !kind.takesCounter { feature.counterFinish = nil }
        feature.origin = .annotated
        return feature
    }

    private func footprint(in room: Room) -> OrientedBox? {
        guard let width = Self.length(width), let depth = Self.length(depth) else { return nil }
        var box = startBox
        box.width = width
        box.depth = depth
        let sides: [(from: Vec2, along: Vec2, distance: Double)]
        switch place {
        case .wall(let id, let offset):
            guard let wall = room.wall(id), let offset = Self.length(offset, mayBeZero: true) else { return nil }
            let isStart = if case .wall(id, _) = startPlace { true } else { false }
            if !isStart { box.yawDegrees = Self.yaw(facing: wall.inwardNormal) }
            sides = [
                (wall.start, wall.segment.direction, offset), (wall.start, wall.inwardNormal, isStart ? startGap : 0),
            ]
        case .free(let nearSides):
            box.yawDegrees = freeYaw
            var found: [(from: Vec2, along: Vec2, distance: Double)] = []
            for side in nearSides {
                guard let wall = room.wall(side.wallID), let distance = Self.length(side.distance, mayBeZero: true)
                else { return nil }
                found.append((wall.start, wall.inwardNormal, distance))
            }
            sides = found
        }
        // Nothing of it changed: the box as it is, not one worked out again.
        if place == startPlace && box == startBox { return startBox }
        return Self.moved(box, to: sides)
    }

    /// `setFixedFeatures` with the feature; `nil` with a problem.
    public func answer(in room: Room) -> RoomAnswer? {
        guard problem(in: room) == nil else { return nil }
        return feature(in: room).map { .setFixedFeatures([$0], closetID: stored == nil ? closetID : nil) }
    }

    // MARK: Why it cannot be saved

    /// The first reason Save is off, in words; `nil` when it may be saved.
    public func problem(in room: Room) -> String? {
        for field in fields where Self.length(field.entry, mayBeZero: field.mayBeZero) == nil {
            return BuiltInText.enterLength(field.name)
        }
        guard let space = room.space(inCloset: closetID), let feature = feature(in: room) else {
            return BuiltInText.wallIsGone
        }
        if case .wall(let id, let offset) = place, place != startPlace || width.isEdited, let wall = space.wall(id),
            let offset = offset.value, offset + feature.footprint.width > wall.length + 0.01,
            !space.outlinePolygon.contains(feature.footprint.shape, tolerance: 0.01)
        {
            return BuiltInText.runsPast(wall, stored?.id, inCloset: closetID)
        }
        return Self.problem(with: [feature], inCloset: closetID, of: room)
    }

    /// Why `features` cannot be set in `room`, or in its closet `closetID`: the first that leaves it, stands above its
    /// ceiling or below its floor, else whatever the room's validation says, in words with no path and no meters.
    static func problem(with features: [FixedFeature], inCloset closetID: String?, of room: Room) -> String? {
        guard let space = room.space(inCloset: closetID) else { return BuiltInText.wallIsGone }
        let closet = closetID.flatMap { room.closet($0) }.map(ClosetText.title)
        for feature in features {
            let stored = room.placedFeature(feature.id)
            let name = stored?.id
            if feature.bottom < 0 { return BuiltInText.belowFloor(name) }
            if feature.footprint != stored?.footprint,
                !space.outlinePolygon.contains(feature.footprint.shape, tolerance: 0.01)
            {
                return BuiltInText.outsideRoom(name, closet: closet)
            }
            // Validation asks this only of a feature with an elevation (decision 1362).
            if feature.height != stored?.height || feature.bottom != stored?.bottom,
                feature.top > space.openingLimit + 0.01
            {
                return BuiltInText.aboveCeiling(name, limit: space.openingLimit, closet: closet)
            }
        }
        do throws(RoomAnswerError) {
            _ = try room.answering(.setFixedFeatures(features, closetID: closetID))
            return nil
        } catch .noChange {
            return nil
        } catch {
            return BuiltInText.refusal(error)
        }
    }

    // MARK: Reading the fields

    private struct Field {
        var name: String
        var entry: LengthEntry
        var mayBeZero = false
    }

    /// The fields that are read, in the sheet's order.
    private var fields: [Field] {
        var fields: [Field] = []
        switch place {
        case .wall(_, let offset):
            fields.append(Field(name: DoorText.fromWallStart("distance"), entry: offset, mayBeZero: true))
        case .free(let sides):
            fields += sides.map {
                Field(
                    name: "distance from \(BuiltInText.wallName($0.wallID, inCloset: closetID))", entry: $0.distance,
                    mayBeZero: true)
            }
        }
        return fields + [
            Field(name: "width", entry: width), Field(name: "depth", entry: depth),
            Field(name: "height", entry: height),
            Field(name: "height above the floor", entry: bottom, mayBeZero: true),
        ]
    }

    /// The length a field holds: the one it opened with while nobody edited it, else the typed one, `nil` when that is no
    /// length or, unless it may be zero, one that is not above it.
    static func length(_ entry: LengthEntry, mayBeZero: Bool = false) -> Double? {
        guard let value = entry.value else { return nil }
        guard entry.isEdited, !mayBeZero else { return value }
        return value < 0 || isZero(value) ? nil : value
    }

    private static func isZero(_ length: Double) -> Bool {
        Length.feetAndInches(length) == Length.feetAndInches(0)
    }

    // MARK: Placing a box

    /// How far the nearest corner of `box` is from `origin` along `axis`.
    private static func nearest(_ box: OrientedBox, from origin: Vec2, along axis: Vec2) -> Double {
        box.corners.map { ($0 - origin).dot(axis) }.min() ?? 0
    }

    /// `box` moved so that its nearest corner is as far as each of `sides` says, along each one's axis; where it is with
    /// fewer than two, or with two that run the same way.
    private static func moved(_ box: OrientedBox, to sides: [(from: Vec2, along: Vec2, distance: Double)])
        -> OrientedBox
    {
        guard sides.count == 2 else { return box }
        let (a, b) = (sides[0].along, sides[1].along)
        let first = sides[0].distance - nearest(box, from: sides[0].from, along: a)
        let second = sides[1].distance - nearest(box, from: sides[1].from, along: b)
        let determinant = a.x * b.z - a.z * b.x
        guard abs(determinant) > 1e-6 else { return box }
        let shift = Vec2(
            x: (first * b.z - second * a.z) / determinant, z: (second * a.x - first * b.x) / determinant)
        var box = box
        box.center = box.center + shift
        return box
    }

    /// The nearest wall `box` is in front of and the nearest one across from it, with how far its near sides are from
    /// each; empty in a room with no two such walls.
    private static func nearSides(of box: OrientedBox, in room: Room) -> [NearSide] {
        let walls = room.walls.compactMap { wall -> (wall: Wall, distance: Double, reach: Double)? in
            let distance = nearest(box, from: wall.start, along: wall.inwardNormal)
            guard distance > -0.02 else { return nil }
            return (wall, distance, box.corners.map { wall.segment.distance(to: $0) }.min() ?? 0)
        }
        // By reach, the room's order deciding between two as near.
        let nearestFirst = walls.enumerated().sorted { ($0.element.reach, $0.offset) < ($1.element.reach, $1.offset) }
            .map(\.element)
        guard let first = nearestFirst.first,
            let second = nearestFirst.first(where: {
                abs($0.wall.segment.direction.cross(first.wall.segment.direction)) > 0.7
            })
        else { return [] }
        return [first, second].map { NearSide(wallID: $0.wall.id, distance: max($0.distance, 0)) }
    }

    /// The yaw of a box whose front faces along `normal`.
    private static func yaw(facing normal: Vec2) -> Double {
        Angle.normalized(atan2(normal.x, normal.z) * 180 / .pi)
    }

    // MARK: A new feature

    /// A new feature's usual width and depth, in meters (interpretation): only where the fields start.
    private static func usualSize(of kind: FixedFeature.Kind) -> (width: Double, depth: Double) {
        let inches: (Double, Double) =
            switch kind {
            case .baseCabinet, .tallCabinet, .builtIn, .other: (24, 24)
            case .wallCabinet: (24, 13)
            case .island: (60, 36)
            case .shelving: (36, 12)
            case .fireplace: (48, 16)
            case .radiator: (36, 8)
            case .column: (12, 12)
            case .closet: (48, 24)
            case .vent, .outlet: (12, 4)
            }
        return (inches.0 * Length.metersPerInch, inches.1 * Length.metersPerInch)
    }

    private static func newFeature(_ kind: FixedFeature.Kind, in room: Room) -> FixedFeature {
        let size = usualSize(of: kind)
        let hangs = kind == .wallCabinet
        let height = FeatureDefaults.height(of: kind, ceiling: room.ceilingHeight, overhead: hangs)
        let bottom = hangs ? min(FeatureDefaults.wallCabinetElevation, max(room.ceilingHeight - height, 0)) : 0
        func feature(_ box: OrientedBox) -> FixedFeature {
            FixedFeature(
                id: newID, kind: kind, footprint: box, height: height, blocksFloor: kind.defaultBlocksFloor,
                origin: .annotated, elevation: isZero(bottom) ? nil : bottom)
        }
        if kind == .island || kind == .column {
            let xs = room.outline.map(\.x)
            let zs = room.outline.map(\.z)
            let middle = Vec2(
                x: ((xs.min() ?? 0) + (xs.max() ?? 0)) / 2, z: ((zs.min() ?? 0) + (zs.max() ?? 0)) / 2)
            return feature(OrientedBox(center: middle, width: size.width, depth: size.depth, yawDegrees: 0))
        }
        func against(_ wall: Wall, at offset: Double) -> FixedFeature {
            feature(
                OrientedBox(
                    center: wall.start + wall.segment.direction * (offset + size.width / 2)
                        + wall.inwardNormal * (size.depth / 2),
                    width: size.width, depth: size.depth, yawDegrees: yaw(facing: wall.inwardNormal)))
        }
        for wall in room.walls where wall.length >= size.width {
            // At the wall's right end, or beside something that stands along it.
            let ends = room.fixedFeatures.flatMap { other in
                other.footprint.corners.map { ($0 - wall.start).dot(wall.segment.direction) }
            }
            let openings = room.openings.filter { $0.wallID == wall.id }
            let candidates: [Double] = [0] + ends + openings.map { $0.offset + $0.width }
            let offsets = candidates.filter { $0 >= 0 && $0 + size.width <= wall.length }
                .sorted()
            for offset in offsets {
                let new = against(wall, at: offset)
                let covers = openings.contains {
                    $0.offset < offset + size.width - 0.01 && offset < $0.offset + $0.width - 0.01
                        && $0.sillHeight < new.top && new.bottom < $0.sillHeight + $0.height
                }
                if !covers, room.outlinePolygon.contains(new.footprint.shape, tolerance: 0.01),
                    !room.fixedFeatures.contains(where: { BuiltInChanges.overlap(new, $0) })
                {
                    return new
                }
            }
        }
        guard let wall = room.walls.first else {
            return feature(OrientedBox(center: .zero, width: size.width, depth: size.depth, yawDegrees: 0))
        }
        return against(wall, at: 0)
    }
}
