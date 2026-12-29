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
/// - a sofa and an armchair, for the catalog;
/// - the floor type Hardwood in place of Tile, except with `cabinets` (decision 1390).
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
        if !cabinets {
            before.floorType = "Tile"
            after.floorType = "Hardwood"
        } else {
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

    /// The names of `severalRooms(of:)`'s rooms, in the plans' order.
    public static let severalNames = ["Made-up Living", "Made-up Den", "Made-up Office", "Made-up Studio"]

    /// The before and after plans of a floor of four rooms, each laid out as `room` is, for a turn through a plan's
    /// updates (decision 2090): three change as `pair(of:)`'s does and the third, "Made-up Office", stays as it is. The
    /// uids are made up, one set a room, and the same in both plans.
    public static func severalRooms(of room: Room) throws(PairError) -> (
        before: SyntheticMagicPlanExport, after: SyntheticMagicPlanExport
    ) {
        let one = try pair(of: room)
        func spec(_ index: Int, of plan: SyntheticMagicPlanExport) -> SyntheticMagicPlanExport.RoomSpec {
            var spec = plan.floors[0].rooms[0]
            func own(_ uid: String?) -> String? { uid.map { "a\(index + 2)" + $0.dropFirst(2) } }
            spec.label = severalNames[index]
            spec.origin.x += Double(index) * 12
            spec.uid = own(spec.uid)
            for item in spec.items.indices { spec.items[item].uid = own(spec.items[item].uid) }
            for piece in spec.furniture.indices { spec.furniture[piece].uid = own(spec.furniture[piece].uid) }
            return spec
        }
        var before = one.before
        var after = one.after
        before.floors[0].rooms = severalNames.indices.map { spec($0, of: one.before) }
        after.floors[0].rooms = severalNames.indices.map { spec($0, of: $0 == 2 ? one.before : one.after) }
        return (before, after)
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

// MARK: - Closets (decision 1464)

extension SyntheticMagicPlanUpdate {
    /// The made-up suite's `floorRoom` uid in both plans.
    public static let closetSuiteUID = "a17e1000.00001000"

    /// A closet behind the suite's north wall: where it is along that wall and how deep, in the suite's frame, with its
    /// uids. Its door, 0.8 m wide, is at its middle.
    private struct SuiteCloset {
        var label: String
        var x: ClosedRange<Double>
        var depth: Double
        var uid: String
        var doorUID: String
        var furniture: [SyntheticMagicPlanExport.FurnitureSpec] = []

        var middle: Double { (x.lowerBound + x.upperBound) / 2 }
    }

    private static let suite = (width: 8.0, depth: 4.0, ceiling: 2.5)
    private static let closetDoorWidth = 0.8

    /// The before and after plans of a made-up suite with closets: a room 8 m by 4 m, its way in on the south wall and
    /// its closets behind the north one. In the after plan "Made-up Linen Closet" has moved 0.2 m east with its door,
    /// "Made-up Walk-in" is 0.4 m deeper, "Made-up Coat Closet" is gone though its door is not, and "Made-up Pantry" is
    /// new. The suite's uid, and those of each closet and door in both, are the same.
    ///
    /// With `cabinets`, the closets have built-ins, placed from their own northwest corners. In the walk-in one base
    /// cabinet stays, one moves, one goes, a wall shelf is new and a column drawn past its east wall is in
    /// both; the linen closet's cabinet moves with it (decision 1819).
    public static func closetPair(
        cabinets: Bool = false
    ) -> (before: SyntheticMagicPlanExport, after: SyntheticMagicPlanExport) {
        func cabinet(
            _ symbol: String, x: Double, width: Double = 0.6, depth: Double = 0.6, height: Double, uid: String
        ) -> SyntheticMagicPlanExport.FurnitureSpec {
            .plain(symbol, width: width, depth: depth, height: height, at: Vec2(x: x, z: depth / 2), uid: uid)
        }
        var linen = SuiteCloset(
            label: "Made-up Linen Closet", x: 0.4...1.6, depth: 0.61, uid: "a17e1001.00001001",
            doorUID: "a17e1011.00001011")
        var walkIn = SuiteCloset(
            label: "Made-up Walk-in", x: 2.0...4.6, depth: 1.6, uid: "a17e1002.00001002", doorUID: "a17e1012.00001012")
        let coats = SuiteCloset(
            label: "Made-up Coat Closet", x: 4.9...6.1, depth: 0.61, uid: "a17e1003.00001003",
            doorUID: "a17e1013.00001013")
        let pantry = SuiteCloset(
            label: "Made-up Pantry", x: 6.5...7.7, depth: 0.61, uid: "a17e1004.00001004", doorUID: "a17e1014.00001014")
        if cabinets {
            linen.furniture = [
                cabinet("basecabinet", x: 0.3, width: 0.5, depth: 0.5, height: 0.9, uid: "a17e1021.00001021")
            ]
            walkIn.furniture = [
                cabinet("basecabinet", x: 1.1, height: 0.9, uid: "a17e1022.00001022"),
                cabinet("basecabinet", x: 1.7, height: 0.9, uid: "a17e1023.00001023"),
                cabinet("basecabinet", x: 2.3, height: 0.9, uid: "a17e1024.00001024"),
                cabinet("column", x: 3.6, width: 0.3, depth: 0.3, height: 2.4, uid: "a17e1025.00001025"),
            ]
        }
        var movedLinen = linen
        movedLinen.x = 0.6...1.8
        var deeperWalkIn = walkIn
        deeperWalkIn.depth = 2.0
        if cabinets {
            deeperWalkIn.furniture = [
                walkIn.furniture[0], cabinet("basecabinet", x: 2.3, height: 0.9, uid: "a17e1023.00001023"),
                walkIn.furniture[3],
                cabinet(
                    "furniture-5bbc6918-1cd7-43b3-9bce-7023fa57b60d", x: 1.7, depth: 0.3, height: 0.3,
                    uid: "a17e1026.00001026"),
            ]
        }
        return (
            suitePlan(doors: [linen, walkIn, coats], closets: [linen, walkIn, coats]),
            suitePlan(doors: [movedLinen, deeperWalkIn, coats, pantry], closets: [movedLinen, deeperWalkIn, pantry])
        )
    }

    /// The suite with a door to each of `doors`, and behind it `closets`, each listing its door as MagicPlan does, as an
    /// automatic twin.
    private static func suitePlan(doors: [SuiteCloset], closets: [SuiteCloset]) -> SyntheticMagicPlanExport {
        func rectangle(_ width: Double, _ depth: Double) -> [Vec2] {
            [Vec2(x: 0, z: 0), Vec2(x: width, z: 0), Vec2(x: width, z: depth), Vec2(x: 0, z: depth)]
        }
        // The first wall is the north one, from its west end; the third is the south one.
        let wayIn = SyntheticMagicPlanExport.ItemSpec(
            element: .door, symbolID: "doorhinged", wallIndex: 2, u: 0.5, width: 0.9, uid: "a17e1010.00001010")
        let room = SyntheticMagicPlanExport.RoomSpec(
            type: "Bedroom", label: "Made-up Suite", origin: Vec2(x: 0, z: 0),
            points: rectangle(suite.width, suite.depth),
            ceilingHeight: suite.ceiling,
            items: [wayIn]
                + doors.map {
                    .init(
                        element: .door, symbolID: "doorhinged", wallIndex: 0, u: $0.middle / suite.width,
                        width: closetDoorWidth, uid: $0.doorUID)
                }, uid: closetSuiteUID)
        let behind = closets.map { closet in
            SyntheticMagicPlanExport.RoomSpec(
                type: "Closet", label: closet.label,
                origin: Vec2(x: closet.x.lowerBound, z: -SyntheticMagicPlanExport.interiorWallWidth - closet.depth),
                points: rectangle(closet.x.upperBound - closet.x.lowerBound, closet.depth),
                ceilingHeight: suite.ceiling,
                items: [
                    .init(
                        element: .door, symbolID: "doorhinged", wallIndex: 2, u: 0.5, width: closetDoorWidth,
                        autoCreated: true)
                ], furniture: closet.furniture, uid: closet.uid)
        }
        return SyntheticMagicPlanExport(floors: [
            .init(floorType: 0, floorName: "Made-up Floor", rooms: [room] + behind)
        ])
    }

    /// The answer that adds a closet the owner drew to `room`, the suite imported from a plan of `closetPair()`:
    /// "Made-up Cedar Closet", 1.4 m by 0.61 m behind the east wall, with a new door. No plan has either.
    public static func drawnCloset(in room: Room) -> RoomAnswer {
        let east = room.outline.map(\.x).max() ?? 0
        let north = room.outline.map(\.z).min() ?? 0
        let wall = room.walls.first { abs($0.start.x - east) < 1e-6 && abs($0.end.x - east) < 1e-6 }
        let near = east + SyntheticMagicPlanExport.interiorWallWidth
        let far = near + 0.61
        let along = (north + 1.0)...(north + 2.4)
        let middle = (along.lowerBound + along.upperBound) / 2
        let closet = Closet(
            id: "closet", name: "Made-up Cedar Closet",
            outline: [
                Vec2(x: near, z: along.lowerBound), Vec2(x: near, z: along.upperBound),
                Vec2(x: far, z: along.upperBound), Vec2(x: far, z: along.lowerBound),
            ], ceilingHeight: room.ceilingHeight, openingIDs: [], origin: .annotated)
        return .addCloset(
            closet,
            door: NewClosetDoor(
                wallID: wall?.id ?? "", offset: abs((wall?.start.z ?? 0) - middle) - closetDoorWidth / 2,
                width: closetDoorWidth, height: MagicPlanDefaults.doorHeight))
    }

    /// Two made-up layouts for the suite imported from the before plan with its closets, `room`: `good`, a dresser
    /// against the walk-in's west wall, which stays inside when the walk-in grows; and `coats`, a shallow
    /// bookcase against the west wall of the coat closet the after plan no longer has, beside its door's swing. Both pass
    /// the hard rules.
    public static func closetLayouts(for room: Room) -> [(name: String, layout: Layout)] {
        /// The corners of least x and z, and of greatest, of the closet named `name`.
        func corners(_ name: String) -> (low: Vec2, high: Vec2)? {
            guard let outline = room.closets?.first(where: { $0.name == name })?.outline, let first = outline.first
            else { return nil }
            return outline.reduce((first, first)) { corners, corner in
                (
                    Vec2(x: min(corners.0.x, corner.x), z: min(corners.0.z, corner.z)),
                    Vec2(x: max(corners.1.x, corner.x), z: max(corners.1.z, corner.z))
                )
            }
        }
        let dresser = corners("Made-up Walk-in").map { walkIn in
            PlacedItem(
                id: "dresser-1", kind: .dresser, name: "Dresser", size: ItemSize(width: 1.2, depth: 0.5, height: 0.9),
                position: Vec2(x: walkIn.low.x + 0.25, z: walkIn.high.z - 0.9), yawDegrees: 90, placedBy: .user)
        }
        let bookshelf = corners("Made-up Coat Closet").map { coats in
            PlacedItem(
                id: "bookshelf-1", kind: .bookshelf, name: "Bookcase",
                size: ItemSize(width: 0.55, depth: 0.18, height: 1.8),
                position: Vec2(x: coats.low.x + 0.09, z: coats.low.z + 0.3), yawDegrees: 90,
                placedBy: .user)
        }
        return [("good", dresser), ("coats", bookshelf)].map { name, item in
            (
                name,
                Layout(
                    id: "\(room.id)-\(name)", roomID: room.id, name: name, items: item.map { [$0] } ?? [], zones: [],
                    provenance: LayoutProvenance(
                        path: .handAuthored, createdAt: Date(timeIntervalSince1970: 1_790_000_000)))
            )
        }
    }
}
