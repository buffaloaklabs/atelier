import Foundation

/// One piece the placement guide asks the owner to place: the item's design and the ghost drawn for it (decision 1293).
public struct PlacementTarget: Sendable, Equatable {
    public var itemID: String
    public var name: String
    public var kind: FurnitureKind
    public var size: ItemSize
    public var placementClass: PlacementClass
    /// The design's pose, `PlacementPose(item:)`.
    public var designed: PlacementPose
    /// The ghost's pose: `designed` moved by its wall's snap, a surface piece's by its support's (decision 1294).
    public var pose: PlacementPose
    /// The wall a wall piece hangs on or a floor piece backs onto; nil for a ceiling or surface piece and a piece in
    /// the open.
    public var wallID: String?
    /// A surface piece's support, the item it stands on; nil for every other class.
    public var supportID: String?
    /// Its twin group's first item ID in layout order (`PlacementTargets.twinGroups(of:)`).
    public var groupID: String

    public init(
        itemID: String, name: String, kind: FurnitureKind, size: ItemSize, placementClass: PlacementClass,
        designed: PlacementPose, pose: PlacementPose, wallID: String? = nil, supportID: String? = nil,
        groupID: String
    ) {
        self.itemID = itemID
        self.name = name
        self.kind = kind
        self.size = size
        self.placementClass = placementClass
        self.designed = designed
        self.pose = pose
        self.wallID = wallID
        self.supportID = supportID
        self.groupID = groupID
    }

    /// The turns that leave the piece looking the same, so none is asked for: a half turn for a kind with no front,
    /// such as a rug read from its other end (decision 1296). A wall piece's reading takes its wall's yaw, so a turn
    /// there means another wall and always counts.
    public var yawSymmetry: YawSymmetry {
        placementClass == .wall || kind.hasFront ? .none : .halfTurn
    }
}

/// A ghost whose piece backs onto a plan wall rides that wall's snap, so it lies against the real wall the headset
/// sees and not the plan's (decision 1294). Footprints are rectangles in phase 1.
public enum WallBackedGhost {
    /// The wall nearest the item whose line lies within `wallBackedDistance` of the item's back edge (a wall piece's,
    /// within `maximumOffWall`) and within `wallBackedDegrees` of parallel to it; nil for a ceiling or surface piece.
    ///
    /// Both back corners must lie within that distance of the wall's line, either side, and the back edge must overlap
    /// the wall along its length, so a wall in line with another across a notch is not taken. Nearest is the farther
    /// back corner's distance from the line; the earlier wall in `room.walls` on a tie. A wall piece always hangs on a
    /// wall, so it is given the wider reach a pinch on it is allowed (decision 1294).
    public static func wall(behind item: PlacedItem, in room: Room) -> Wall? {
        let reach: Double
        switch PlacementClass(item: item) {
        case .ceiling, .surface: return nil
        case .floor: reach = PlacementConstants.wallBackedDistance
        case .wall: reach = PlacementConstants.maximumOffWall
        }
        let back = item.footprint.backEdge
        let backDirection = back.direction
        guard back.length > 1e-9 else { return nil }
        let sineLimit = sin(PlacementConstants.wallBackedDegrees * .pi / 180)
        var best: (wall: Wall, distance: Double)?
        for wall in room.walls {
            let length = wall.length
            guard length > 1e-9 else { continue }
            let direction = wall.segment.direction
            guard abs(backDirection.cross(direction)) <= sineLimit + 1e-12 else { continue }
            let inward = wall.inwardNormal
            let distance = max(abs((back.a - wall.start).dot(inward)), abs((back.b - wall.start).dot(inward)))
            guard distance <= reach + 1e-9 else { continue }
            let a = (back.a - wall.start).dot(direction)
            let b = (back.b - wall.start).dot(direction)
            guard min(max(a, b), length) - max(min(a, b), 0) > 1e-9 else { continue }
            if best.map({ distance < $0.distance - 1e-12 }) ?? true { best = (wall, distance) }
        }
        return best?.wall
    }

    /// `wall.inwardNormal * slide` for that wall's snapped entry; zero when there is no wall or it is not snapped.
    public static func offset(for item: PlacedItem, in room: Room, snaps: [SnappedWall]) -> Vec2 {
        guard let wall = wall(behind: item, in: room) else { return .zero }
        return offset(of: wall, snaps: snaps)
    }

    /// `wall`'s snap as a move in the room's frame; zero when `snaps` holds no snapped entry for it.
    static func offset(of wall: Wall, snaps: [SnappedWall]) -> Vec2 {
        guard let snap = snaps.first(where: { $0.wallID == wall.id }), snap.snapped, snap.slide.isFinite else {
            return .zero
        }
        return wall.inwardNormal * snap.slide
    }
}

/// The pieces of a layout as the placement guide's targets (decision 1293).
public enum PlacementTargets {
    /// Every item whose width, depth and height are finite and positive. Phase 1 knows nothing of ownership.
    public static func isPlaceable(_ item: PlacedItem) -> Bool {
        [item.size.width, item.size.depth, item.size.height].allSatisfy { $0.isFinite && $0 > 0 }
    }

    /// Items naming the same piece, or with no piece sharing a kind, a class and a size within `sizeTolerance`.
    ///
    /// Each group lists its items in the order given, and the groups run in the order of their first items. An item
    /// with no piece joins the first group whose first item has no piece, its kind and class, and a width, depth and
    /// height each within `sizeTolerance` of its own; an item naming a piece never twins with one that names none.
    public static func twinGroups(of items: [PlacedItem]) -> [[String]] {
        var groups: [(first: PlacedItem, ids: [String])] = []
        for item in items {
            let index = groups.firstIndex { group in
                let first = group.first
                if let piece = item.pieceID { return first.pieceID == piece }
                return first.pieceID == nil && first.kind == item.kind
                    && PlacementClass(item: first) == PlacementClass(item: item) && sameSize(first.size, item.size)
            }
            if let index {
                groups[index].ids.append(item.id)
            } else {
                groups.append((item, [item.id]))
            }
        }
        return groups.map(\.ids)
    }

    /// One target per placeable item, in the layout's order.
    ///
    /// A floor or wall piece backed onto a wall (`WallBackedGhost.wall(behind:in:)`) has its ghost moved by that
    /// wall's snap; a surface piece's support is what the rules read it as resting on (`Resting.supports`), or for one
    /// that rests on nothing, `MountedPlacement.support(at:among:)` among the layout's other items. Its ghost moves with
    /// the ghost of the piece at the bottom of its stack, so a lamp stays on a table that rides its wall, and so does a
    /// box on a box on a dresser (decisions 1294 and 1837). One on a built-in has no support ID and moves with the wall
    /// behind the built-in (decision 1847).
    public static func make(layout: Layout, room: Room, snaps: [SnappedWall]) -> [PlacementTarget] {
        let placeable = layout.items.filter(isPlaceable)
        var groupOf: [String: String] = [:]
        for group in twinGroups(of: placeable) {
            guard let first = group.first else { continue }
            for id in group { groupOf[id] = first }
        }
        let supports = Resting.supports(of: layout.items, tolerance: RuleConstants.standard.restingTolerance)
        let builtIns = Resting.builtIns(
            under: layout.items, in: room, tolerance: RuleConstants.standard.restingTolerance)
        let byID = Dictionary(layout.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return placeable.map { item in
            let placementClass = PlacementClass(item: item)
            let designed = PlacementPose(item: item)
            var pose = designed
            let wall = WallBackedGhost.wall(behind: item, in: room)
            if let wall { pose.center = designed.center + WallBackedGhost.offset(of: wall, snaps: snaps) }
            let support =
                placementClass == .surface && builtIns[item.id] == nil
                ? supports[item.id].flatMap { byID[$0] }
                    ?? MountedPlacement.support(at: item.position, among: layout.items.filter { $0.id != item.id })
                : nil
            if var bottom = support {
                var seen: Set<String> = [item.id, bottom.id]
                while let next = supports[bottom.id].flatMap({ byID[$0] }), seen.insert(next.id).inserted {
                    bottom = next
                }
                pose.center =
                    designed.center + offset(under: bottom, on: builtIns[bottom.id], in: room, snaps: snaps)
            } else if let builtInID = builtIns[item.id] {
                pose.center = designed.center + offset(under: item, on: builtInID, in: room, snaps: snaps)
            }
            return PlacementTarget(
                itemID: item.id, name: item.name, kind: item.kind, size: item.size, placementClass: placementClass,
                designed: designed, pose: pose, wallID: wall?.id, supportID: support?.id,
                groupID: groupOf[item.id] ?? item.id)
        }
    }

    /// How far the ghosts of a stack move with the wall behind its bottom piece, or behind the built-in that piece stands
    /// on, which lies against the real wall as the wall is seen (decision 1847).
    private static func offset(
        under bottom: PlacedItem, on builtInID: String?, in room: Room, snaps: [SnappedWall]
    ) -> Vec2 {
        guard let box = builtInID.flatMap({ room.placedFeature($0) })?.footprint else {
            return WallBackedGhost.offset(for: bottom, in: room, snaps: snaps)
        }
        var standIn = bottom
        standIn.mount = .floor
        standIn.elevation = 0
        standIn.position = box.center
        standIn.yawDegrees = box.yawDegrees
        standIn.size = ItemSize(width: box.width, depth: box.depth, height: bottom.size.height)
        return WallBackedGhost.offset(for: standIn, in: room, snaps: snaps)
    }

    private static func sameSize(_ a: ItemSize, _ b: ItemSize) -> Bool {
        let tolerance = PlacementConstants.sizeTolerance + 1e-12
        return abs(a.width - b.width) <= tolerance && abs(a.depth - b.depth) <= tolerance
            && abs(a.height - b.height) <= tolerance
    }
}
