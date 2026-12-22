import Foundation

/// Where an item that does not stand on the floor goes: the support under a point, a wall item's pose and height, and
/// a hand-added ceiling light's drop. The solver's `PoseProposer` reads the support and the wall height here, and so
/// does the studio when a person adds an item by a click, so the two cannot disagree (decision 314).
public enum MountedPlacement {
    /// The highest floor or surface item (not a rug or ceiling light) whose footprint holds `point`; the lower ID on a
    /// tie.
    public static func support(at point: Vec2, among items: [PlacedItem]) -> PlacedItem? {
        items.filter { support in
            support.kind != .rug && support.kind != .ceilingLight
                && (support.mount == .floor || support.mount == .surface)
                && support.footprint.shape.contains(point)
        }
        .max { a, b in
            let (ta, tb) = (a.elevation + a.size.height, b.elevation + b.size.height)
            return ta < tb - 1e-9 || (abs(ta - tb) <= 1e-9 && a.id > b.id)
        }
    }

    /// The kinds the studio stands a lamp or TV on: pieces meant as a surface (the coordinator's ruling on the plan
    /// review's I2), never a seat, bed or ottoman.
    public static let surfaceKinds: Set<FurnitureKind> = [
        .coffeeTable, .sideTable, .consoleTable, .tvStand, .bookshelf, .shelvingUnit, .nightstand, .dresser, .desk,
        .diningTable,
        .sideboard,
    ]

    /// The kinds Add to Room and the conversation stand a table lamp on (decision 492 as amended): tables, dressers and
    /// desks. Never a TV or another lamp, nor a TV stand or shelves. A lamp a person sets by hand goes on any of
    /// `surfaceKinds`.
    public static let lampSurfaceKinds: Set<FurnitureKind> = [
        .coffeeTable, .sideTable, .consoleTable, .nightstand, .dresser, .desk, .diningTable, .sideboard,
    ]

    /// Whether a table lamp set at `point` would stand on one of `lampSurfaceKinds` that carries no TV.
    public static func takesLamp(at point: Vec2, among items: [PlacedItem], tolerance: Double) -> Bool {
        guard let support = support(at: point, among: items), lampSurfaceKinds.contains(support.kind) else {
            return false
        }
        let supports = Resting.supports(of: items, tolerance: tolerance)
        return !items.contains { $0.kind == .tv && supports[$0.id] == support.id }
    }

    /// A wall-mounted item's elevation: its center `wallMountCenterHeight` up, never below the floor.
    public static func wallElevation(height: Double, constants: RuleConstants) -> Double {
        max(0, constants.wallMountCenterHeight - height / 2)
    }

    /// A wall-mounted item of `kind`'s elevation: a wall lamp's center `wallLampCenterHeight` up (decision 930), any
    /// other kind's `wallMountCenterHeight`, never below the floor.
    public static func wallElevation(kind: FurnitureKind, height: Double, constants: RuleConstants) -> Double {
        guard kind == .wallLamp else { return wallElevation(height: height, constants: constants) }
        return max(0, constants.wallLampCenterHeight - height / 2)
    }

    /// A hand-added ceiling light's elevation and height under `ceilingHeight`: its bottom at
    /// `pendantClearanceIdeal`'s lower bound (the drop `pendantHeadClearance` scores ideal), its height the middle of
    /// `typicalHeight` cut to the room left under the ceiling and never below `typicalHeight`'s lower bound; flush
    /// with the ceiling at that lower bound when even that does not fit.
    public static func ceilingLight(
        typicalHeight: ClosedRange<Double>, ceilingHeight: Double, constants: RuleConstants
    ) -> (elevation: Double, height: Double) {
        let bottom = constants.pendantClearanceIdeal.lowerBound
        let middle = (typicalHeight.lowerBound + typicalHeight.upperBound) / 2
        let room = ceilingHeight - bottom
        guard room >= typicalHeight.lowerBound else {
            return (max(0, ceilingHeight - typicalHeight.lowerBound), typicalHeight.lowerBound)
        }
        return (bottom, min(middle, room))
    }

    /// The wall nearest `point`, the earlier in `room.walls` on a tie.
    public static func nearestWall(to point: Vec2, in room: Room) -> Wall {
        var best = room.walls[0]
        var bestDistance = best.segment.distance(to: point)
        for wall in room.walls.dropFirst() {
            let distance = wall.segment.distance(to: point)
            if distance < bestDistance - 1e-12 {
                best = wall
                bestDistance = distance
            }
        }
        return best
    }

    /// A wall item of `size` hung on `wall` nearest `point`: its center along the wall at the point's closest point,
    /// moved just enough to keep its whole width on the wall (centered on a wall narrower than it), its back
    /// `PoseProposer.wallGap` off the wall line, turned to face the room, and its center `wallMountCenterHeight` up (a wall lamp's, `wallLampCenterHeight`).
    public static func onWall(
        _ wall: Wall, near point: Vec2, size: ItemSize, kind: FurnitureKind = .wallArt, constants: RuleConstants,
        in room: Room
    ) -> (position: Vec2, yawDegrees: Double, elevation: Double) {
        let length = wall.length
        let direction = wall.segment.direction
        let projected = (point - wall.start).dot(direction)
        let half = size.width / 2
        let along = length < size.width ? length / 2 : min(max(projected, half), length - half)
        let position = wall.start + direction * along + wall.inwardNormal * (PoseProposer.wallGap + size.depth / 2)
        return (
            position, RoomDirections.yaw(backTo: wall),
            wallElevation(kind: kind, height: size.height, constants: constants)
        )
    }
}
