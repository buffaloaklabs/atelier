import AtelierCore
import Foundation

/// New items a person adds by hand (decision 257).
public enum ItemFactory {
    /// The kinds a person may add by hand in M4: every kind placed on the floor (not `tv`, `tableLamp`,
    /// `wallLamp`, `ceilingLight`, `wallArt` or `mirror`, which need a support, the ceiling or a wall chosen).
    public static let addableKinds: [FurnitureKind] = FurnitureKind.allCases.filter {
        ![.tv, .tableLamp, .wallLamp, .ceilingLight, .wallArt, .mirror].contains($0)
    }

    /// A new item of `kind` at `position`: the middle of `kind.typicalSize`, yaw 0, floor-mounted, unlocked,
    /// `placedBy: .user`, ID `<kebab kind>-<n>` with the lowest free n (`coffee-table-2`), name the kind in words. An ID
    /// among `avoiding` is not free either (decision 1500).
    public static func item(
        kind: FurnitureKind, at position: Vec2, in layout: Layout, avoiding: Set<String> = []
    ) -> PlacedItem {
        let size = kind.typicalSize
        let stem = kebab(kind)
        let taken = avoiding.union(layout.items.map(\.id))
        var number = 1
        while taken.contains("\(stem)-\(number)") { number += 1 }
        return PlacedItem(
            id: "\(stem)-\(number)", kind: kind, name: words(kind),
            size: ItemSize(width: middle(size.width), depth: middle(size.depth), height: middle(size.height)),
            position: position, yawDegrees: 0, elevation: 0, mount: .floor, locked: false, placedBy: .user)
    }

    /// The kinds added on a wall, a piece or the ceiling, by a click on the plan (decision 314).
    public static let mountedKinds: [FurnitureKind] = [.tv, .tableLamp, .wallLamp, .ceilingLight, .wallArt, .mirror]

    /// Why a click placed no mounted item.
    public enum MountedRefusal: Error, Sendable, Equatable, CustomStringConvertible {
        /// Nothing meant as a surface lies under the click.
        case noSupport(FurnitureKind)

        public var description: String {
            switch self {
            case .noSupport(let kind):
                "Click on a table, shelf, counter or other piece to stand the \(sentenceWords(kind)) on."
            }
        }
    }

    /// A new item of a mounted kind placed by a click at `point` (decision 314): art, a mirror or a wall lamp on the nearest wall;
    /// a lamp on the piece clicked, which must be one of `MountedPlacement.surfaceKinds`, or on a base cabinet or
    /// another built-in that holds things (decision 1843); a TV on such a piece, or on
    /// the nearest wall when no piece is under the click; a ceiling light at the drop `pendantHeadClearance` scores
    /// ideal. Sized at the middle of `kind.typicalSize` (the ceiling light's height cut to the room), with the ID,
    /// name, `placedBy` and lock `item(kind:at:in:)` gives.
    ///
    /// With `size`, a catalog piece's (decision 491), the item takes that size instead, and a ceiling light keeps the
    /// piece's height, its bottom at the same drop unless its top would then pass the ceiling, when it hangs flush
    /// with the ceiling (never below the floor).
    ///
    /// A click in a closet hangs on the closet's nearest wall, or under its ceiling (decision 1325).
    public static func mountedItem(
        kind: FurnitureKind, at point: Vec2, in layout: Layout, room: PreparedRoom, size: ItemSize? = nil
    ) -> Result<PlacedItem, MountedRefusal> {
        var item = ItemFactory.item(kind: kind, at: point, in: layout)
        if let size { item.size = size }
        let constants = room.constants
        let region = ItemFactory.region(at: point, in: room.room)
        func hang() -> PlacedItem {
            let wall = MountedPlacement.nearestWall(to: point, in: region)
            let pose = MountedPlacement.onWall(
                wall, near: point, size: item.size, kind: kind, constants: constants, in: region)
            var hung = item
            hung.position = pose.position
            hung.yawDegrees = pose.yawDegrees
            hung.elevation = pose.elevation
            hung.mount = .wall
            return hung
        }
        switch kind {
        case .wallArt, .mirror, .wallLamp:
            return .success(hang())
        case .ceilingLight:
            let drop = MountedPlacement.ceilingLight(
                typicalHeight: kind.typicalSize.height, ceilingHeight: region.ceilingHeight, constants: constants)
            if let size {
                item.elevation = max(0, min(drop.elevation, region.ceilingHeight - size.height))
            } else {
                item.size.height = drop.height
                item.elevation = drop.elevation
            }
            item.mount = .surface
            return .success(item)
        case .tableLamp, .tv:
            let support = MountedPlacement.support(at: point, among: layout.items)
            // A counter over the stool under it, or with nothing on it there (decision 1843).
            if let builtIn = Stacking.builtIn(at: point, in: room.room),
                support.map({ Stacking.top(of: $0) < builtIn.top - 1e-9 }) ?? true
            {
                item.elevation = builtIn.top
                item.yawDegrees = builtIn.footprint.yawDegrees
                item.mount = .surface
                let held = Resting.builtIns(
                    under: layout.items + [item], in: room.room, tolerance: constants.restingTolerance)
                return held[item.id] == nil ? .failure(.noSupport(kind)) : .success(item)
            }
            guard let support else {
                return kind == .tv ? .success(hang()) : .failure(.noSupport(kind))
            }
            guard MountedPlacement.surfaceKinds.contains(support.kind) else { return .failure(.noSupport(kind)) }
            item.elevation = support.elevation + support.size.height
            item.yawDegrees = support.yawDegrees
            item.mount = .surface
            // The rules must read it as resting on the piece clicked, not another.
            let read = Resting.supports(of: layout.items + [item], tolerance: constants.restingTolerance)[item.id]
            guard read == support.id else { return .failure(.noSupport(kind)) }
            return .success(item)
        default:
            return .success(item)
        }
    }

    /// The closet of `room` that holds `point`, as a room in the same frame (`Closet.asRoom(in:)`), else `room`: the
    /// walls, directions and ceiling an item added there takes (decision 1325).
    static func region(at point: Vec2, in room: Room) -> Room {
        guard !room.outlinePolygon.contains(point),
            let closet = room.closets?.first(where: { $0.polygon.contains(point) })
        else { return room }
        return closet.asRoom(in: room) ?? room
    }

    /// `coffeeTable` → `coffee-table`.
    public static func kebab(_ kind: FurnitureKind) -> String { kind.kebab }

    /// `coffeeTable` → "coffee table", `tvStand` → "TV stand": a kind inside a sentence.
    public static func sentenceWords(_ kind: FurnitureKind) -> String {
        kind.lowercaseWords.map { $0 == "tv" ? "TV" : $0 }.joined(separator: " ")
    }

    /// `coffeeTable` → "Coffee table", `tvStand` → "TV stand".
    public static func words(_ kind: FurnitureKind) -> String {
        let text = sentenceWords(kind)
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    private static func middle(_ range: ClosedRange<Double>) -> Double {
        (range.lowerBound + range.upperBound) / 2
    }
}
