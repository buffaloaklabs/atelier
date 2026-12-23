import AtelierCore
import Foundation

@testable import AtelierStudio

/// The closets design's made-up hall and its closet, as `AtelierCoreTests`' own `ClosetSamples` has them.
enum ClosetSamples {
    /// 6 m × 3 m, ceiling 2.44, counterclockwise, wall-2 its east wall (x = 6), door-6 and door-7 on wall-2, door-1 on
    /// the west wall as the way in.
    static func hall() -> Room {
        let outline = [Vec2(x: 0, z: 3), Vec2(x: 6, z: 3), Vec2(x: 6, z: 0), Vec2(x: 0, z: 0)]
        let walls = outline.indices.map { index in
            Wall(
                id: "wall-\(index + 1)", start: outline[index], end: outline[(index + 1) % outline.count],
                height: 2.44)
        }
        let door = { (id: String, wallID: String, offset: Double, width: Double) in
            Opening(id: id, kind: .door, wallID: wallID, offset: offset, width: width, sillHeight: 0, height: 2.03)
        }
        return Room(
            id: "hall", name: "Made-up Hall", roomType: .other, outline: outline, ceilingHeight: 2.44, walls: walls,
            openings: [
                door("door-1", "wall-4", 1.0, 0.9), door("door-6", "wall-2", 0.2, 1.2),
                door("door-7", "wall-2", 1.6, 1.2),
            ],
            fixedFeatures: [],
            provenance: CaptureProvenance(
                source: .handAuthored, capturedAt: Date(timeIntervalSince1970: 1_790_000_000), notes: "Made up."))
    }

    /// Behind wall-2, 0.12 m from it, 3 m along it and 2 m deep, through door-6 and door-7.
    static func hallCloset(name: String? = nil) -> Closet {
        Closet(
            id: "closet-1", name: name,
            outline: [Vec2(x: 6.12, z: 0), Vec2(x: 8.12, z: 0), Vec2(x: 8.12, z: 3), Vec2(x: 6.12, z: 3)],
            ceilingHeight: 2.44, openingIDs: ["door-6", "door-7"])
    }

    /// The hall with that closet attached, its two doors now closet doors.
    static func hallWithCloset() throws -> Room {
        try hall().answering(.addCloset(hallCloset(), door: nil))
    }

    static let eastDoors = [(uid: "east-1", u: 0.8 / 3), (uid: "east-2", u: 2.2 / 3)]

    /// A made-up floor whose uids stay the same from plan to plan: a hall 3 m deep, `west` meters longer to the west than
    /// 6 m, with `eastDoors` in its east wall and `others` elsewhere, and behind the east wall a room 3 m along it and
    /// `depth` deep, `gap` from it, unless `hasCloset` is false.
    static func hallPlan(
        west: Double = 0, eastDoors: [(uid: String, u: Double)] = eastDoors,
        others: [(uid: String, wall: Int)] = [("front", 0)], neighbor: (type: String, label: String?) = ("Closet", nil),
        neighborCeiling: Double? = 2.4, depth: Double = 2, gap: Double = 0.12, hasCloset: Bool = true
    ) -> SyntheticMagicPlanExport {
        typealias Export = SyntheticMagicPlanExport
        func rectangle(_ width: Double) -> [Vec2] {
            [Vec2(x: 0, z: 0), Vec2(x: width, z: 0), Vec2(x: width, z: 3), Vec2(x: 0, z: 3)]
        }
        func door(_ uid: String, wall: Int, u: Double) -> Export.ItemSpec {
            Export.ItemSpec(element: .door, symbolID: "doorhinged", wallIndex: wall, u: u, width: 0.8, uid: uid)
        }
        let hall = Export.RoomSpec(
            type: "Hall", label: "Made-up Hall", origin: Vec2(x: -west, z: 0), points: rectangle(6 + west),
            ceilingHeight: 2.5,
            items: others.map { door($0.uid, wall: $0.wall, u: 0.3) }
                + eastDoors.map { door($0.uid, wall: 1, u: $0.u) },
            uid: "made-up-hall")
        let closet = Export.RoomSpec(
            type: neighbor.type, label: neighbor.label, origin: Vec2(x: 6 + gap, z: 0), points: rectangle(depth),
            ceilingHeight: neighborCeiling, uid: "made-up-closet")
        return Export(floors: [.init(floorType: 0, ceilingHeight: 2.5, rooms: hasCloset ? [hall, closet] : [hall])])
    }

    /// `hallPlan` whose closet, "Made-up Closet", holds three base cabinets and a wall shelf, one cabinet lying outside
    /// it, and what is said of them (decision 1380).
    static func cabinetPlan() -> SyntheticMagicPlanExport {
        var export = hallPlan(neighbor: ("Closet", "Made-up Closet"))
        export.floors[0].rooms[1].furniture =
            [0.3, 0.9, 40].enumerated().map { index, x in
                .plain(
                    "basecabinet", width: 0.6, depth: 0.6, height: 0.9, at: Vec2(x: x, z: 2.7),
                    uid: "mu-inside-\(index + 1)")
            } + [
                .plain(
                    "furniture-5bbc6918-1cd7-43b3-9bce-7023fa57b60d", width: 0.6, depth: 0.3, height: 0.3,
                    at: Vec2(x: 1, z: 0.15), uid: "mu-shelf")
            ]
        return export
    }

    static let cabinetsLeft =
        "Made-up Closet has 3 base cabinets and 1 set of built-in shelves in its plan. A closet can't hold built-ins, so "
        + "they are not brought in."
}
