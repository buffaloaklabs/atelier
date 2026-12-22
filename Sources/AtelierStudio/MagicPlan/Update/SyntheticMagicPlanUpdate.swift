import AtelierCore
import Foundation

/// A made-up pair of MagicPlan plans of one room, before and after the owner corrects it in MagicPlan, for the room
/// update's tests and screenshots (decision 1048). Every uid, name and number is made up, and the output is the same
/// every time.
///
/// The room is a rectangle with a door and two windows, as the fixture `living-rect` is: walls in its outline order
/// west, south, east and north once validated (+x right, +z down the page), a door in the north wall, a window in the
/// west wall and one in the east wall. The before plan is that room; the after plan holds each kind of change an update
/// handles:
///
/// - the west wall moved 4 cm out of the room, which also moves the outline's minimum corner, so the two imports'
///   frames differ;
/// - the south wall split by a 10 cm jog: its east part 10 cm further out from 2.2 m along x;
/// - the ceiling 5 cm higher;
/// - the west window moved 15 cm along its wall;
/// - the east window removed, and a door added in the east wall 3.0 m to 3.8 m down the page;
/// - a fireplace on the north wall and a radiator under the west window, both named exactly by the table, and an
///   outlet among the wall items;
/// - a sofa and an armchair, for the catalog.
///
/// With `cabinets`, the before plan also has three base cabinets along the south wall, and in the after plan one is where
/// it was, one moved 1 m to stand beside it, one is gone, and a new one ends the run (decision 1375).
///
/// The room's uid and each kept opening's instance uid are the same in both plans.
public enum SyntheticMagicPlanUpdate {
    /// The room's made-up `floorRoom` uid in both plans.
    public static let roomUID = "a17e0000.00000001"
    /// The added door's center down the page and its width.
    public static let addedDoorCenter = 3.4
    public static let addedDoorWidth = 0.8

    public enum PairError: Error, Equatable, CustomStringConvertible {
        case notARectangle

        public var description: String {
            "The update pair needs a rectangular room with a door in its north wall and a window in its west and east "
                + "walls, such as living-rect."
        }
    }

    /// The made-up uids of the cabinets `cabinets` adds.
    public enum CabinetUID {
        public static let kept = "a17e0201.00000201"
        public static let moved = "a17e0202.00000202"
        public static let gone = "a17e0203.00000203"
        public static let added = "a17e0204.00000204"
    }

    /// The before and after plans of `room`, a validated rectangle laid out as `living-rect` is, with cabinets when
    /// `cabinets`.
    public static func pair(of room: Room, cabinets: Bool = false) throws(PairError) -> (
        before: SyntheticMagicPlanExport, after: SyntheticMagicPlanExport
    ) {
        let xs = room.outline.map(\.x)
        let zs = room.outline.map(\.z)
        guard room.outline.count == 4, let minX = xs.min(), let maxX = xs.max(), let minZ = zs.min(),
            let maxZ = zs.max()
        else { throw .notARectangle }
        func wall(_ test: (Wall) -> Bool) -> Wall? { room.walls.first(where: test) }
        let tolerance = 1e-6
        guard let west = wall({ abs($0.start.x - minX) < tolerance && abs($0.end.x - minX) < tolerance }),
            let east = wall({ abs($0.start.x - maxX) < tolerance && abs($0.end.x - maxX) < tolerance }),
            let north = wall({ abs($0.start.z - minZ) < tolerance && abs($0.end.z - minZ) < tolerance }),
            let westWindow = room.openings.first(where: { $0.kind == .window && $0.wallID == west.id }),
            let eastWindow = room.openings.first(where: { $0.kind == .window && $0.wallID == east.id }),
            let door = room.openings.first(where: { $0.isDoor && $0.wallID == north.id })
        else { throw .notARectangle }

        let uids = Dictionary(
            uniqueKeysWithValues: [door.id, westWindow.id, eastWindow.id].enumerated().map {
                ($1, String(format: "a17e%04x.%08x", $0 + 1, $0 + 2))
            })
        var before = SyntheticMagicPlanExport.roomSpec(of: room, at: 0)
        before.uid = roomUID
        before.label = "Made-up Living"
        for (index, opening) in room.openings.enumerated() { before.items[index].uid = uids[opening.id] }

        // The after room, in the before room's frame: corners counterclockwise from above, as validation keeps them.
        let moved = minX - 0.04
        let jogX = minX + 2.2
        let jogZ = maxZ + 0.10
        let outline = [
            Vec2(x: moved, z: minZ), Vec2(x: moved, z: maxZ), Vec2(x: jogX, z: maxZ), Vec2(x: jogX, z: jogZ),
            Vec2(x: maxX, z: jogZ), Vec2(x: maxX, z: minZ),
        ]
        let ceiling = room.ceilingHeight + 0.05
        var walls: [Wall] = []
        for index in outline.indices {
            walls.append(
                Wall(
                    id: "after-\(index + 1)", start: outline[index], end: outline[(index + 1) % outline.count],
                    height: ceiling))
        }
        // The west wall is the first edge, the east wall the fifth, the north wall the sixth.
        func onWall(_ opening: Opening, _ index: Int, offset: Double) -> Opening {
            var placed = opening
            placed.wallID = walls[index].id
            placed.offset = offset
            placed.swing = nil
            return placed
        }
        let northStart = north.start
        var openings: [Opening] = []
        for opening in room.openings where opening.id != eastWindow.id {
            switch opening.id {
            case westWindow.id:
                openings.append(onWall(opening, 0, offset: opening.offset + 0.15))
            case door.id:
                // Measured along the north wall from its start, the room's east end, which did not move.
                let offset = walls[5].start.distance(to: northStart) + opening.offset
                openings.append(onWall(opening, 5, offset: offset))
            default:
                // Anything else stays at its place in the room, on the wall the importer finds there.
                guard let segment = opening.segment(in: room),
                    let index = walls.firstIndex(where: { $0.segment.distance(to: segment.a) < 1e-6 })
                else { continue }
                openings.append(onWall(opening, index, offset: walls[index].start.distance(to: segment.a)))
            }
        }
        let doorTop = addedDoorCenter + addedDoorWidth / 2
        let addedDoor = Opening(
            id: "door-added", kind: .door, wallID: walls[4].id, offset: jogZ - doorTop, width: addedDoorWidth,
            sillHeight: 0, height: MagicPlanDefaults.doorHeight)
        openings.append(addedDoor)
        let afterRoom = Room(
            id: room.id, name: room.name, roomType: room.roomType, outline: outline, ceilingHeight: ceiling,
            walls: walls, openings: openings, fixedFeatures: [], provenance: room.provenance)
        // Placed on the floor where its moved west wall now is, so the two imports' frames differ by 4 cm.
        var after = SyntheticMagicPlanExport.roomSpec(of: afterRoom, at: moved - minX)
        after.uid = roomUID
        after.label = "Made-up Living"
        for (index, opening) in afterRoom.openings.enumerated() {
            after.items[index].uid = opening.id == addedDoor.id ? "a17e00ff.000000ff" : uids[opening.id]
        }
        after.items.append(
            .init(element: .door, symbolID: "outlet", wallIndex: 0, u: 0.1, width: 0.1, typeCode: 0))
        // Furniture positions are room-relative: from the after room's minimum corner.
        let corner = Vec2(x: moved, z: minZ)
        func local(_ x: Double, _ z: Double) -> Vec2 { Vec2(x: x, z: z) - corner }
        let windowCenter = westWindow.offset + 0.15 + westWindow.width / 2
        after.furniture = [
            .plain(
                "fireplace", width: 1.5, depth: 0.45, height: 1.1, at: local(minX + 1.5, minZ + 0.225),
                uid: "a17e0101.00000101"),
            .plain(
                "radiator", width: 1.0, depth: 0.15, height: 0.6, at: local(moved + 0.075, minZ + windowCenter),
                angle: .pi / 2, uid: "a17e0102.00000102"),
            .plain(
                "sofa", width: 2.0, depth: 0.9, height: 0.85, at: local(minX + 2, minZ + 3), uid: "a17e0103.00000103"),
            .plain(
                "armchair", width: 0.85, depth: 0.8, height: 0.95, at: local(minX + 1, minZ + 2),
                uid: "a17e0104.00000104"),
        ]
        if cabinets {
            // Along the south wall west of the jog, each 0.5 m wide with its center `x` along it.
            func cabinet(_ uid: String, x: Double, from corner: Vec2) -> SyntheticMagicPlanExport.FurnitureSpec {
                .plain(
                    "basecabinet", width: 0.5, depth: 0.6, height: 0.9, at: Vec2(x: minX + x, z: maxZ - 0.3) - corner,
                    angle: .pi, uid: uid)
            }
            let beforeCorner = Vec2(x: minX, z: minZ)
            before.furniture = [
                cabinet(CabinetUID.kept, x: 0.45, from: beforeCorner),
                cabinet(CabinetUID.moved, x: 1.95, from: beforeCorner),
                cabinet(CabinetUID.gone, x: 3.45, from: beforeCorner),
            ]
            after.furniture += [
                cabinet(CabinetUID.kept, x: 0.45, from: corner), cabinet(CabinetUID.moved, x: 0.95, from: corner),
                cabinet(CabinetUID.added, x: 1.45, from: corner),
            ]
        }
        let name = "Made-up Floor"
        return (
            SyntheticMagicPlanExport(floors: [.init(floorType: 0, floorName: name, rooms: [before])]),
            SyntheticMagicPlanExport(floors: [.init(floorType: 0, floorName: name, rooms: [after])])
        )
    }

    /// Three made-up layouts for the house room imported from the before plan, `room`: `good`, a floor lamp and a plant
    /// clear of every change, which passes in both rooms; `reading-corner`, an armchair where the added door swings,
    /// which repair moves; and `blocked-corner`, the same armchair locked, which repair cannot move.
    public static func sampleLayouts(for room: Room) -> [(name: String, layout: Layout)] {
        let minX = room.outline.map(\.x).min() ?? 0
        let maxX = room.outline.map(\.x).max() ?? 0
        let minZ = room.outline.map(\.z).min() ?? 0
        let created = Date(timeIntervalSince1970: 1_790_000_000)
        func layout(_ name: String, _ items: [PlacedItem]) -> (name: String, layout: Layout) {
            (
                name,
                Layout(
                    id: "\(room.id)-\(name)", roomID: room.id, name: name, items: items, zones: [],
                    provenance: LayoutProvenance(path: .handAuthored, createdAt: created))
            )
        }
        let lamp = PlacedItem(
            id: "floor-lamp-1", kind: .floorLamp, name: "Floor lamp",
            size: ItemSize(width: 0.35, depth: 0.35, height: 1.5), position: Vec2(x: minX + 2.0, z: minZ + 1.6),
            yawDegrees: 0, placedBy: .user)
        let plant = PlacedItem(
            id: "plant-1", kind: .plant, name: "Plant", size: ItemSize(width: 0.4, depth: 0.4, height: 1.0),
            position: Vec2(x: minX + 1.4, z: minZ + 3.6), yawDegrees: 0, placedBy: .user)
        func chair(locked: Bool) -> PlacedItem {
            PlacedItem(
                id: "armchair-1", kind: .armchair, name: "Armchair",
                size: ItemSize(width: 0.8, depth: 0.8, height: 0.95),
                position: Vec2(x: maxX - 0.55, z: minZ + addedDoorCenter), yawDegrees: 270, locked: locked,
                placedBy: .user)
        }
        return [
            layout("good", [lamp, plant]),
            layout("reading-corner", [lamp, chair(locked: false)]),
            layout("blocked-corner", [lamp, chair(locked: true)]),
        ]
    }
}
