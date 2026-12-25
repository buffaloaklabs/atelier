import AtelierCore
import Foundation
import Testing
import USDKit

@testable import AtelierUSD

/// A room's closets in the exported stage (decision 1437): their floors, walls and ceilings, and the room's wall as deep
/// as the gap in front of each. Every stage is measured by its meshes. The rooms are made up.
@Suite(.usesUSD)
final class USDExporterClosetTests {
    private let directory: URL

    init() throws {
        directory = try temporaryDirectory()
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Setup

    private typealias Point = (Double, Double, Double)

    private func stage(
        _ room: Room, _ layout: Layout? = nil, options: USDExportOptions = .standard
    ) throws -> StageGeometry {
        let url = directory.appendingPathComponent("\(UUID().uuidString).usdz")
        try USDExporter.export(room: room, layout: layout, to: url, options: options)
        return try StageGeometry(url: url)
    }

    private func bedroom() throws -> Room { try catalog.room("bedroom-closets") }

    private func bedroomStage(options: USDExportOptions = .standard) throws -> StageGeometry {
        try stage(
            bedroom(), catalog.layout(room: "bedroom-closets", variant: "dresser-in-walk-in"), options: options)
    }

    // MARK: What is built into a closet (decision 1812)

    @Test func aClosetsBuiltInsStandInIt() throws {
        let room = try catalog.room("bedroom-closet-shelves")
        let geometry = try stage(room, catalog.layout(room: room.id, variant: "good"))
        #expect(
            childNames(geometry, "/Room/Closets/closet_2/Features")
                == ["shelving_2", "shelving_3", "baseCabinet_1", "wallCabinet_1"])
        #expect(childNames(geometry, "/Room/Closets/closet_1/Features") == ["shelving_1"])
        expectBounds(
            bounds(geometry, "/Room/Closets/closet_2/Features/wallCabinet_1"), x: 1.86...2.2, y: 1.4...2.1,
            z: -1.7...(-0.8))
        expectBounds(
            bounds(geometry, "/Room/Closets/closet_2/Features/shelving_2"), x: 0...1.1, y: 0...2.1,
            z: -2.114...(-1.764))
        // The room has none of its own.
        #expect(!childNames(geometry, "/Room").contains("Features"))
    }

    @Test func aClosetsBuiltInTakesItsFinish() throws {
        var room = try catalog.room("bedroom-closet-shelves")
        func material(_ stage: StageGeometry, _ name: String) -> String? {
            binding(stage.stage, "/Room/Closets/closet_2/Features/\(name)")
        }
        #expect(material(try stage(room, nil), "baseCabinet_1") == "/Room/Looks/Feature")
        let green = SurfaceFinish(
            kind: .paint, color: LabColor(l: 40, a: -20, b: 10), name: "Made-up Green", source: .lab)
        room = try room.answering(
            .featureFinishes(featureIDs: ["baseCabinet-1"], body: .set(green), counter: .keep))
        let finished = try stage(room, nil)
        #expect(material(finished, "baseCabinet_1") == "/Room/Looks/FeatureFinish")
        #expect(material(finished, "wallCabinet_1") == "/Room/Looks/Feature")
    }

    private func bounds(_ geometry: StageGeometry, _ path: String) -> Bounds3 {
        geometry.bounds(under: USDLayer.Path(path))
    }

    private func expectBounds(
        _ actual: Bounds3, x: ClosedRange<Double>, y: ClosedRange<Double>, z: ClosedRange<Double>,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        var expected = Bounds3()
        expected.add(Point3(x: x.lowerBound, y: y.lowerBound, z: z.lowerBound))
        expected.add(Point3(x: x.upperBound, y: y.upperBound, z: z.upperBound))
        #expect(actual.matches(expected, within: 1e-6), "\(actual)", sourceLocation: sourceLocation)
    }

    private func childNames(_ geometry: StageGeometry, _ path: String) -> [String] {
        geometry.stage.prim(at: USDLayer.Path(path)).children.compactMap {
            "\($0.path)".split(separator: "/").last.map(String.init)
        }
    }

    /// Whether the segment meets a wall of the room or anything of a closet, so no item is in a ray's way.
    private func hits(_ geometry: StageGeometry, from start: Point, to end: Point) -> Bool {
        let triangles =
            geometry.triangles(under: USDLayer.Path("/Room/Walls"))
            + geometry.triangles(under: USDLayer.Path("/Room/Closets"))
        return geometry.segmentHits(
            from: Point3(x: start.0, y: start.1, z: start.2), to: Point3(x: end.0, y: end.1, z: end.2),
            triangles: triangles)
    }

    /// Whether a ray straight down through the walls' tops at a plan point meets anything above 1 m.
    private func isCovered(_ geometry: StageGeometry, x: Double, z: Double) -> Bool {
        hits(geometry, from: (x, 3, z), to: (x, 1, z))
    }

    /// The plan points of the drawn walls, the room's and the closets', that lie inside the room or a closet by more
    /// than 1e-6 m, read along every side and diagonal of every face.
    private func wallPointsInside(_ room: Room, _ geometry: StageGeometry) -> [Vec2] {
        let room = (try? room.validated()) ?? room
        let polygons = [room.outlinePolygon] + (room.closets ?? []).map(\.polygon)
        let walls = geometry.meshFaces().filter { "\($0.path)".contains("/Walls/") }
        #expect(!walls.isEmpty)
        var inside: [Vec2] = []
        for corners in walls.flatMap(\.faces).map(\.points) {
            for first in corners.indices {
                for second in corners.indices where second > first {
                    let a = Vec2(x: corners[first].x, z: corners[first].z)
                    let b = Vec2(x: corners[second].x, z: corners[second].z)
                    for step in 0...40 {
                        let point = a + (b - a) * (Double(step) / 40)
                        if polygons.contains(where: {
                            $0.contains(point) && $0.distanceToBoundary(from: point) > 1e-6
                        }) {
                            inside.append(point)
                        }
                    }
                }
            }
        }
        return inside
    }

    /// A made-up room 2.44 m high with these openings and closets, its walls `wall-1` on around the outline.
    private func room(_ outline: [Vec2], openings: [Opening], closets: [Closet]) throws -> Room {
        let walls = outline.indices.map { index in
            Wall(
                id: "wall-\(index + 1)", start: outline[index], end: outline[(index + 1) % outline.count], height: 2.44)
        }
        return try Room(
            id: "hall", name: "Made-up Hall", roomType: .other, outline: outline, ceilingHeight: 2.44, walls: walls,
            openings: openings, fixedFeatures: [], provenance: bedroom().provenance, closets: closets
        ).validated()
    }

    /// The outline of a 6 m × 3 m hall: `wall-2` is its east wall, from z = 3 to 0, and `wall-3` its north, from x = 6.
    private let hall = [Vec2(x: 0, z: 3), Vec2(x: 6, z: 3), Vec2(x: 6, z: 0), Vec2(x: 0, z: 0)]

    private func closetDoor(_ id: String, wall: String, offset: Double, width: Double) -> Opening {
        Opening(
            id: id, kind: .closetDoor, wallID: wall, offset: offset, width: width, sillHeight: 0, height: 2.03,
            swing: DoorSwing(style: .sliding))
    }

    private func closet(
        _ id: String, x: ClosedRange<Double>, z: ClosedRange<Double>, ceiling: Double = 2.44, doors: [String]
    ) -> Closet {
        Closet(
            id: id,
            outline: [
                Vec2(x: x.lowerBound, z: z.lowerBound), Vec2(x: x.upperBound, z: z.lowerBound),
                Vec2(x: x.upperBound, z: z.upperBound), Vec2(x: x.lowerBound, z: z.upperBound),
            ], ceilingHeight: ceiling, openingIDs: doors)
    }

    private func finish(_ lightness: Double, image: SurfaceImage? = nil) -> SurfaceFinish {
        SurfaceFinish(kind: .paint, color: LabColor(l: lightness, a: 5, b: 5), source: .lab, image: image)
    }

    // MARK: Made-up layouts

    /// The hall whose closet's face runs from 0.38 m behind the wall at z = 3 to 0.12 m at z = 0.
    private func skewedRoom() throws -> Room {
        var skewed = closet("closet-1", x: 6.12...8.12, z: 0...3, doors: ["door-6"])
        skewed.outline = [Vec2(x: 6.38, z: 3), Vec2(x: 6.12, z: 0), Vec2(x: 8.12, z: 0), Vec2(x: 8.12, z: 3)]
        return try room(
            hall, openings: [closetDoor("door-6", wall: "wall-2", offset: 0.2, width: 1.2)], closets: [skewed])
    }

    /// The bedroom whose walk-in is `gap` behind the wall and runs from `left` to x = 1.6; the room's corner is x = 0.
    private func bedroom(walkInBehind gap: Double, from left: Double) throws -> Room {
        var room = try bedroom()
        room.closets?[1].outline = [
            Vec2(x: left, z: -gap), Vec2(x: 1.6, z: -gap), Vec2(x: 1.6, z: -1.9), Vec2(x: left, z: -1.9),
        ]
        return try room.validated()
    }

    /// Around the hall's corner at (6, 0), with a door on each of the two walls that meet there.
    private func aroundTheCorner() throws -> Room {
        var around = closet("closet-1", x: 4...7.5, z: -1.5...2, doors: ["door-6", "door-7"])
        around.outline = [
            Vec2(x: 6.12, z: 2), Vec2(x: 6.12, z: -0.12), Vec2(x: 4, z: -0.12), Vec2(x: 4, z: -1.5),
            Vec2(x: 7.5, z: -1.5), Vec2(x: 7.5, z: 2),
        ]
        return try room(
            hall,
            openings: [
                closetDoor("door-6", wall: "wall-2", offset: 1.7, width: 0.8),
                closetDoor("door-7", wall: "wall-3", offset: 0.8, width: 0.8),
            ], closets: [around])
    }

    /// Two closets, one behind each of the walls that meet at the hall's corner (6, 0), both ending at that corner.
    private func behindBothWalls(eastGap: Double, northGap: Double) throws -> Room {
        try room(
            hall,
            openings: [
                closetDoor("door-6", wall: "wall-2", offset: 1.5, width: 0.8),
                closetDoor("door-7", wall: "wall-3", offset: 1, width: 0.8),
            ],
            closets: [
                closet("closet-1", x: (6 + eastGap)...6.75, z: 0...2, doors: ["door-6"]),
                closet("closet-2", x: 3...6, z: -0.8...(-northGap), doors: ["door-7"]),
            ])
    }

    /// The hall with its north end slanted, so its walls turn by only `turn` degrees at (6, 0), and a closet behind each
    /// wall there, each ending `before` that corner.
    private func behindBothWallsOfAWideCorner(
        turn: Double, eastGap: Double, northGap: Double, before: Double = 0.05
    ) throws -> Room {
        let corner = Vec2(x: 6, z: 0)
        let along = Vec2(x: -sin(turn * .pi / 180), z: -cos(turn * .pi / 180))
        let outward = Vec2(x: -along.z, z: along.x)
        let end = corner + along * 3
        var north = closet("closet-2", x: 0...1, z: 0...1, doors: ["door-7"])
        north.outline = [
            corner + along * before + outward * northGap, corner + along * 2 + outward * northGap,
            corner + along * 2 + outward * (northGap + 0.7), corner + along * before + outward * (northGap + 0.7),
        ]
        return try room(
            [Vec2(x: 0, z: 3), Vec2(x: 6, z: 3), corner, end, Vec2(x: 0, z: end.z)],
            openings: [
                closetDoor("door-6", wall: "wall-2", offset: 1.5, width: 0.8),
                closetDoor("door-7", wall: "wall-3", offset: 0.6, width: 0.8),
            ],
            closets: [
                closet("closet-1", x: (6 + eastGap)...(6.7 + eastGap), z: before...2, doors: ["door-6"]), north,
            ])
    }

    /// Two closets behind one wall, 0.12 m and `secondGap` from it, the second ending `between` before the first, which
    /// starts at z = 1.5. The second's door starts 0.01 m from its side.
    private func sideBySide(secondGap: Double, between: Double = 0.05) throws -> Room {
        try room(
            hall,
            openings: [
                closetDoor("door-6", wall: "wall-2", offset: 0.4, width: 0.8),
                closetDoor("door-7", wall: "wall-2", offset: 1.51 + between, width: 0.7),
            ],
            closets: [
                closet("closet-1", x: 6.12...6.9, z: 1.5...3, doors: ["door-6"]),
                closet("closet-2", x: (6 + secondGap)...6.9, z: 0...(1.5 - between), doors: ["door-7"]),
            ])
    }

    /// In the notch of an L-shaped room, one side 0.04 m from the room's other wall, running on past that wall's corner.
    private func inTheNotch() throws -> Room {
        try room(
            [
                Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 5, z: 4), Vec2(x: 5, z: 2), Vec2(x: 2.5, z: 2),
                Vec2(x: 2.5, z: 0),
            ], openings: [closetDoor("door-1", wall: "wall-4", offset: 1, width: 0.8)],
            closets: [closet("closet-1", x: 2.54...4.5, z: -0.5...1.88, doors: ["door-1"])])
    }

    /// Between the two arms of a U-shaped room, 0.9 m apart: 0.5 m behind one arm's wall and 0.3 m deep.
    private func betweenTheArms() throws -> Room {
        try room(
            [
                Vec2(x: 0, z: 0), Vec2(x: 0, z: 5), Vec2(x: 6, z: 5), Vec2(x: 6, z: 2.9), Vec2(x: 1, z: 2.9),
                Vec2(x: 1, z: 2), Vec2(x: 6, z: 2), Vec2(x: 6, z: 0),
            ], openings: [closetDoor("door-1", wall: "wall-4", offset: 1.5, width: 1)],
            closets: [closet("closet-1", x: 3...5, z: 2.1...2.4, doors: ["door-1"])])
    }

    private func touchingTheWall() throws -> Room {
        try room(
            hall, openings: [closetDoor("door-6", wall: "wall-2", offset: 1, width: 0.8)],
            closets: [closet("closet-1", x: 6...6.8, z: 0.5...2.5, doors: ["door-6"])])
    }

    /// A wall mesh's faces, one list per prism: each starts with its top, the one face that looks up.
    private func prisms(_ faces: [StageGeometry.Face]) -> [ArraySlice<StageGeometry.Face>] {
        let starts = faces.indices.filter { faces[$0].normal.y > 0.5 } + [faces.count]
        return zip(starts, starts.dropFirst()).map { faces[$0..<$1] }
    }

    /// The drawn wall pieces that share space, the room's and the closets': where two do, their tops lie on one plane
    /// and flicker, and so may their sides.
    private func sharedSpace(_ geometry: StageGeometry) -> [String] {
        let pieces = geometry.meshFaces().filter { "\($0.path)".contains("/Walls/") }.flatMap { mesh in
            prisms(mesh.faces).map { faces in
                let heights = faces.flatMap(\.points).map(\.y)
                return (
                    name: "\(mesh.path)",
                    base: ConvexShape(vertices: faces[faces.startIndex].points.map { Vec2(x: $0.x, z: $0.z) }),
                    bottom: heights.min() ?? 0, top: heights.max() ?? 0
                )
            }
        }
        #expect(pieces.count > 3)
        return pieces.indices.flatMap { index in
            pieces[(index + 1)...].filter { other in
                min(pieces[index].top, other.top) - max(pieces[index].bottom, other.bottom) > 1e-5
                    && pieces[index].base.overlaps(other.base, tolerance: 1e-5)
            }.map { "\(pieces[index].name) and \($0.name) at \($0.base.centroid)" }
        }
    }

    /// Where two drawn walls of different prims lie on one plane, overlap and face the same way, where a person could
    /// see them: the two prims and the plane. Walls of different looks would flicker there. The walls' tops are left out.
    private func flickers(_ geometry: StageGeometry) -> Set<String> {
        struct Side {
            var name: String
            var a: Vec2
            var b: Vec2
            var normal: Vec2
            var bottom: Double
            var top: Double
        }
        var boxes: [(base: Polygon, top: Double)] = []
        var sides: [Side] = []
        for mesh in geometry.meshFaces() {
            let path = "\(mesh.path)"
            guard path.contains("/Walls/") else { continue }
            // A closet's walls all have one look.
            let name = path.contains("/Closets/") ? "closets" : path
            for box in prisms(mesh.faces) {
                let heights = box.flatMap(\.points).map(\.y)
                boxes.append(
                    (Polygon(vertices: box[box.startIndex].points.map { Vec2(x: $0.x, z: $0.z) }), heights.max() ?? 0))
                for face in box where abs(face.normal.y) < 0.5 {
                    let plan = face.points.map { Vec2(x: $0.x, z: $0.z) }
                    let far = plan.max { $0.distance(to: plan[0]) < $1.distance(to: plan[0]) } ?? plan[0]
                    let ys = face.points.map(\.y)
                    sides.append(
                        Side(
                            name: name, a: plan[0], b: far, normal: Vec2(x: face.normal.x, z: face.normal.z),
                            bottom: ys.min() ?? 0, top: ys.max() ?? 0))
                }
            }
        }
        func isBuried(_ point: Vec2, _ y: Double) -> Bool {
            boxes.contains { box in
                y < box.top && box.base.contains(point) && box.base.distanceToBoundary(from: point) > 1e-6
            }
        }
        var found: Set<String> = []
        for (index, first) in sides.enumerated() {
            for second in sides[(index + 1)...] where second.name != first.name {
                guard first.normal.dot(second.normal) > 1 - 1e-9,
                    abs((second.a - first.a).dot(first.normal)) < 2e-6
                else { continue }
                let direction = (first.b - first.a).normalized
                let firstEnds = [0, (first.b - first.a).dot(direction)]
                let secondEnds = [second.a, second.b].map { ($0 - first.a).dot(direction) }.sorted()
                let from = max(firstEnds[0], secondEnds[0])
                let to = min(firstEnds[1], secondEnds[1])
                let bottom = max(first.bottom, second.bottom)
                let top = min(first.top, second.top)
                guard to - from > 1e-4, top - bottom > 1e-4 else { continue }
                let isSeen = (0..<20).contains { step in
                    let along = from + (to - from) * (Double(step) + 0.5) / 20
                    let point = first.a + direction * along + first.normal * 1e-4
                    return !isBuried(point, (bottom + top) / 2)
                }
                if isSeen {
                    let plane = String(format: "%.3f", first.a.dot(first.normal) + 0)
                    let facing = String(format: "(%.2f, %.2f)", first.normal.x + 0, first.normal.z + 0)
                    found.insert("\([first.name, second.name].sorted()) at \(plane) facing \(facing)")
                }
            }
        }
        return found
    }

    private func madeUpLayouts() throws -> [(String, Room)] {
        var low = try bedroom()
        low.closets?[0].ceilingHeight = 1.93
        return [
            ("the fixture", try bedroom()), ("skewed", try skewedRoom()), ("low", low),
            ("past the corner", try bedroom(walkInBehind: 0.114, from: -0.8)),
            ("close and past the corner", try bedroom(walkInBehind: 0.05, from: -0.8)),
            ("at the wall line and past the corner", try bedroom(walkInBehind: 0.1, from: -0.8)),
            ("close and ending at the corner", try bedroom(walkInBehind: 0.05, from: 0)),
            ("far and ending at the corner", try bedroom(walkInBehind: 0.3, from: 0)),
            ("ending 3 cm before the corner", try bedroom(walkInBehind: 0.114, from: 0.03)),
            ("around the corner", try aroundTheCorner()),
            ("behind both walls, 0.05 and 0.114", try behindBothWalls(eastGap: 0.05, northGap: 0.114)),
            ("behind both walls, 0.114 and 0.05", try behindBothWalls(eastGap: 0.114, northGap: 0.05)),
            ("behind both walls, 0.05 and 0.06", try behindBothWalls(eastGap: 0.05, northGap: 0.06)),
            ("behind both walls, 0.114 each", try behindBothWalls(eastGap: 0.114, northGap: 0.114)),
            (
                "behind both walls of a wide corner, 0.3 and 0.05",
                try behindBothWallsOfAWideCorner(turn: 40, eastGap: 0.3, northGap: 0.05)
            ),
            (
                "behind both walls of a wide corner, 0.05 and 0.3",
                try behindBothWallsOfAWideCorner(turn: 40, eastGap: 0.05, northGap: 0.3)
            ),
            (
                "behind both walls of a wide corner, 0.4 and 0.2",
                try behindBothWallsOfAWideCorner(turn: 40, eastGap: 0.4, northGap: 0.2)
            ),
            ("side by side, 0.12", try sideBySide(secondGap: 0.12)),
            ("side by side, 0.15", try sideBySide(secondGap: 0.15)),
            ("side by side, 0.30", try sideBySide(secondGap: 0.30)),
            ("side by side, 0.15 m apart", try sideBySide(secondGap: 0.30, between: 0.15)),
            ("in the notch", try inTheNotch()), ("between the arms", try betweenTheArms()),
            ("touching the wall", try touchingTheWall()),
        ]
    }

    /// No two pieces of wall share any space, so nothing flickers where they meet, their tops included (decision 1510).
    @Test func noTwoPiecesOfWallShareSpace() throws {
        for (name, room) in try madeUpLayouts() {
            #expect(try sharedSpace(stage(room)) == [], "\(name)")
        }
        for name in ["living-rect", "living-l-shaped", "dining-french"] {
            #expect(try sharedSpace(stage(catalog.room(name))) == [], "\(name)")
        }
    }

    /// Between closets behind both walls of a corner no daylight shows from above (decision 1511).
    @Test(arguments: [(0.05, 0.114), (0.114, 0.05), (0.05, 0.06), (0.114, 0.114), (0.3, 0.3), (0.3, 0.05)])
    func theCornerBetweenTwoClosetsIsFilled(eastGap: Double, northGap: Double) throws {
        let room = try behindBothWalls(eastGap: eastGap, northGap: northGap)
        let geometry = try stage(room)
        #expect(wallPointsInside(room, geometry) == [])
        for x in stride(from: 6.003, to: 6 + max(0.1, eastGap), by: 0.006) {
            for z in stride(from: 0.003, to: max(0.1, northGap), by: 0.006) {
                #expect(isCovered(geometry, x: x, z: -z), "daylight at (\(x), \(-z))")
            }
        }
    }

    /// Nor at a corner far from square whose walls differ much in depth: it is filled as deep as the shallower wall, up
    /// to the deeper wall's end (decision 1800).
    @Test(arguments: [
        (45, 0.5, 0.2, 0.09), (45, 0.2, 0.5, 0.09), (60, 0.5, 0.2, 0.05), (60, 0.2, 0.5, 0.05), (60, 0.5, 0.2, 0),
        (30, 0.5, 0.2, 0.09), (45, 0.3, 0.05, 0.09),
    ])
    func aWideCornerBetweenTwoClosetsIsFilled(
        turn: Double, eastGap: Double, northGap: Double, before: Double
    ) throws {
        let room = try behindBothWallsOfAWideCorner(
            turn: turn, eastGap: eastGap, northGap: northGap, before: before)
        let geometry = try stage(room)
        #expect(wallPointsInside(room, geometry) == [])
        let depths = (max(0.1, eastGap), max(0.1, northGap))
        var open: [String] = []
        for degrees in stride(from: 1.0, to: turn, by: 1) {
            // From straight out of the east wall round to straight out of the slanted one.
            let angle = degrees * .pi / 180
            let way = Vec2(x: cos(angle), z: -sin(angle))
            let reach = min(depths.0 / cos(angle), depths.1 / cos(turn * .pi / 180 - angle))
            for distance in stride(from: 0.004, to: reach - 0.002, by: 0.006) {
                let point = Vec2(x: 6, z: 0) + way * distance
                if !isCovered(geometry, x: point.x, z: point.z) { open.append("\(degrees)° at \(distance)") }
            }
        }
        #expect(open == [])
    }

    /// A door that ends at the room's corner has a jamb there as deep as the gap before its closet, which runs on past
    /// the corner (decision 1511).
    @Test func aDoorAtTheCornerHasAWholeJamb() throws {
        let room = try room(
            hall, openings: [closetDoor("door-6", wall: "wall-2", offset: 2, width: 1)],
            closets: [closet("closet-1", x: 6.3...7, z: -0.8...2, doors: ["door-6"])])
        let geometry = try stage(room)
        #expect(wallPointsInside(room, geometry) == [])
        #expect(!hits(geometry, from: (5.5, 1, 0.5), to: (6.9, 1, 0.5)))
        for x in stride(from: 6.005, to: 6.3, by: 0.01) {
            #expect(hits(geometry, from: (x, 1, 0.5), to: (x, 1, -0.6)), "open at x = \(x)")
        }
    }

    /// In every layout these tests build, no two walls of different looks lie on one plane.
    @Test func noWallsOfDifferentLooksLieOnOnePlane() throws {
        for (name, room) in try madeUpLayouts() {
            #expect(try flickers(stage(room)) == [], "\(name)")
        }
    }

    // MARK: The fixture's closets

    @Test func eachClosetHasAFloorAndWallsButNoneAtItsFace() throws {
        let geometry = try bedroomStage()
        #expect(childNames(geometry, "/Room/Closets") == ["closet_1", "closet_2"])
        #expect(geometry.stage.prim(at: USDLayer.Path("/Room/Closets/closet_1")).displayName == "closet-1")
        expectBounds(bounds(geometry, "/Room/Closets/closet_1/Floor"), x: 3.774...4.384, y: 0...0, z: 1.99...3.81)
        expectBounds(bounds(geometry, "/Room/Closets/closet_2/Floor"), x: 0...1.6, y: 0...0, z: -1.914...(-0.114))
        // Four edges each, one a face.
        #expect(childNames(geometry, "/Room/Closets/closet_1/Walls").count == 3)
        #expect(childNames(geometry, "/Room/Closets/closet_2/Walls").count == 3)
        #expect(!geometry.stage.prim(at: USDLayer.Path("/Room/Closets/closet_1/Ceiling")).isValid)
    }

    @Test func theRoomsWallIsAsDeepAsTheGapInFrontOfACloset() throws {
        let geometry = try bedroomStage()
        #expect(abs(bounds(geometry, "/Room/Walls/wall_3").max.x - 3.774) < 1e-6)
        // Elsewhere it is as thick as ever: nothing at 3.77 past the closet's end, wall at 3.75.
        #expect(!isCovered(geometry, x: 3.77, z: 1.0))
        #expect(isCovered(geometry, x: 3.75, z: 1.0))
        // Straight down through the strip between the wall and the closet: no daylight.
        #expect(isCovered(geometry, x: 3.77, z: 2.05))
        // Level at 1 m: open through the doorway, wall beside it within the closet's span.
        #expect(!hits(geometry, from: (3.5, 1, 2.9), to: (4, 1, 2.9)))
        #expect(hits(geometry, from: (3.5, 1, 2.05), to: (4, 1, 2.05)))
    }

    @Test func theThickenedWallMeetsTheClosetsSideWalls() throws {
        let geometry = try bedroomStage()
        #expect(isCovered(geometry, x: 3.77, z: 1.95))
        #expect(isCovered(geometry, x: 3.77, z: 3.85))
        #expect(isCovered(geometry, x: 1.65, z: -0.11))
    }

    @Test func closetWallsStayOutsideTheClosetAndTheRoom() throws {
        #expect(try wallPointsInside(bedroom(), bedroomStage()) == [])
    }

    @Test func theStageHoldsTheClosets() throws {
        let all = try bedroomStage().bounds()
        #expect(abs(all.max.x - (4.384 + 0.10)) < 1e-6)
        #expect(abs(all.min.z - (-1.914 - 0.10)) < 1e-6)
    }

    @Test func aCeilingClosesEachClosetAtItsOwnHeight() throws {
        var room = try bedroom()
        room.closets?[0].ceilingHeight = 2.2
        let geometry = try stage(room, options: USDExportOptions(includeCeiling: true))
        expectBounds(
            bounds(geometry, "/Room/Closets/closet_1/Ceiling"), x: 3.774...4.384, y: 2.2...2.2, z: 1.99...3.81)
        #expect(abs(bounds(geometry, "/Room/Closets/closet_1/Walls").max.y - 2.2) < 1e-6)
        #expect(abs(bounds(geometry, "/Room/Closets/closet_2/Ceiling").min.y - 2.44) < 1e-6)
        let faces = geometry.meshFaces(under: USDLayer.Path("/Room/Closets/closet_1/Ceiling")).flatMap(\.faces)
        #expect(!faces.isEmpty && faces.allSatisfy { $0.normal == Point3(x: 0, y: -1, z: 0) })
        #expect(binding(geometry.stage, "/Room/Closets/closet_1/Ceiling") == "/Room/Looks/Ceiling")
    }

    @Test func theDresserStandsInsideItsCloset() throws {
        let geometry = try bedroomStage()
        let dresser = bounds(geometry, "/Room/Items/dresser_2")
        let floor = bounds(geometry, "/Room/Closets/closet_2/Floor")
        #expect(dresser.min.x >= floor.min.x && dresser.max.x <= floor.max.x)
        #expect(dresser.min.z >= floor.min.z && dresser.max.z <= floor.max.z)
    }

    @Test func aRoomWithoutClosetsHasNoClosetsPrim() throws {
        let geometry = try stage(catalog.room("living-rect"))
        #expect(!geometry.stage.prim(at: USDLayer.Path("/Room/Closets")).isValid)
    }

    // MARK: The floor through a doorway

    /// Whether a ray straight down from 1 m, under every door's head, meets a floor or wall.
    private func hasFloor(_ geometry: StageGeometry, x: Double, z: Double) -> Bool {
        hits(geometry, from: (x, 1, z), to: (x, -1, z))
    }

    @Test func theFloorRunsThroughEachDoorway() throws {
        let geometry = try bedroomStage()
        expectBounds(
            bounds(geometry, "/Room/Closets/closet_1/Threshold_1"), x: 3.66...3.774, y: 0...0, z: 2.14...3.66)
        expectBounds(
            bounds(geometry, "/Room/Closets/closet_2/Threshold_1"), x: 0.2...0.96, y: 0...0, z: -0.114...0)
        #expect(hasFloor(geometry, x: 3.717, z: 2.9))
        #expect(hasFloor(geometry, x: 0.58, z: -0.057))
        #expect(binding(geometry.stage, "/Room/Closets/closet_1/Threshold_1") == "/Room/Looks/Floor")
        #expect(!childNames(geometry, "/Room/Closets/closet_1").contains("Threshold_2"))
    }

    // MARK: Cabinets beside a closet

    /// Cabinets on both walls that a closet stands behind, one over the end of closet-1, where wall-3 changes its
    /// thickness, and one hung there: each has its back on the wall's face, and no wall, closet or floor changes for them.
    @Test func cabinetsBesideAClosetStandAgainstTheirWalls() throws {
        let plain = try bedroom()
        var room = plain
        func cabinet(
            _ id: String, _ kind: FixedFeature.Kind, _ center: Vec2, yaw: Double, elevation: Double? = nil
        ) -> FixedFeature {
            FixedFeature(
                id: id, kind: kind,
                footprint: OrientedBox(center: center, width: 0.5, depth: 0.6, yawDegrees: yaw), height: 0.7,
                blocksFloor: elevation == nil, elevation: elevation,
                bodyFinish: USDExporterCabinetryTests.green)
        }
        // wall-3 runs along x = 3.66 with closet-1 behind it from z = 1.99, its door from 2.14; wall-4 along z = 0 with
        // closet-2's door from x = 0.2 to 0.96.
        room.fixedFeatures = [
            cabinet("baseCabinet-1", .baseCabinet, Vec2(x: 3.36, z: 1.88), yaw: 270),
            cabinet("wallCabinet-1", .wallCabinet, Vec2(x: 3.36, z: 1.88), yaw: 270, elevation: 1.4),
            cabinet("baseCabinet-2", .baseCabinet, Vec2(x: 1.22, z: 0.3), yaw: 0),
        ]
        room.schemaVersion = room.lowestSchemaVersion
        room = try room.validated()
        #expect(room.closets == plain.closets)
        let geometry = try stage(room)
        expectBounds(bounds(geometry, "/Room/Features/baseCabinet_1"), x: 3.06...3.66, y: 0...0.7, z: 1.63...2.13)
        expectBounds(bounds(geometry, "/Room/Features/wallCabinet_1"), x: 3.06...3.66, y: 1.4...2.1, z: 1.63...2.13)
        expectBounds(bounds(geometry, "/Room/Features/baseCabinet_2"), x: 0.97...1.47, y: 0...0.7, z: 0...0.6)
        #expect(abs(bounds(geometry, "/Room/Walls/wall_3").min.x - 3.66) < 1e-6)
        #expect(abs(bounds(geometry, "/Room/Walls/wall_4").max.z) < 1e-6)
        #expect(wallPointsInside(room, geometry).isEmpty)

        let before = try stage(plain)
        for path in ["/Room/Walls", "/Room/Closets", "/Room/Floor"] {
            #expect(
                geometry.meshFaces(under: USDLayer.Path(path)).map { $0.faces.map(\.points) }
                    == before.meshFaces(under: USDLayer.Path(path)).map { $0.faces.map(\.points) }, "\(path)")
        }
        // The doorway's floor stops at the wall's face, where the cabinet beside it stops too.
        #expect(abs(bounds(geometry, "/Room/Closets/closet_2/Threshold_1").max.z) < 1e-6)
        #expect(binding(geometry.stage, "/Room/Closets/closet_1/Threshold_1") == "/Room/Looks/Floor")
        let wall = childNames(geometry, "/Room/Closets/closet_1/Walls")[0]
        #expect(binding(geometry.stage, "/Room/Closets/closet_1/Walls/\(wall)") == "/Room/Looks/Wall")
        let finished = binding(geometry.stage, "/Room/Features/baseCabinet_1")
        #expect(finished != nil && finished != "/Room/Looks/Wall")
        #expect(finished == binding(geometry.stage, "/Room/Features/baseCabinet_2"))
    }

    @Test func aPassageWithASillHasNoFloorThroughIt() throws {
        // The first door has a sill, so the second's floor is the only one, and keeps its number.
        var raised = closetDoor("door-6", wall: "wall-2", offset: 0.4, width: 0.8)
        raised.kind = .passage
        raised.swing = nil
        raised.sillHeight = 0.9
        raised.height = 1.1
        let room = try room(
            hall, openings: [raised, closetDoor("door-7", wall: "wall-2", offset: 1.9, width: 0.7)],
            closets: [closet("closet-1", x: 6.12...6.9, z: 0...3, doors: ["door-6", "door-7"])])
        let names = childNames(try stage(room), "/Room/Closets/closet_1")
        #expect(names.filter { $0.hasPrefix("Threshold") } == ["Threshold_2"])
    }

    // MARK: Looks and images

    @Test func closetWallsTakeTheRoomsDefaultWallLook() throws {
        let plain = try bedroomStage()
        for wall in childNames(plain, "/Room/Closets/closet_1/Walls") {
            #expect(binding(plain.stage, "/Room/Closets/closet_1/Walls/\(wall)") == "/Room/Looks/Wall")
        }
        #expect(binding(plain.stage, "/Room/Closets/closet_1/Floor") == "/Room/Looks/Floor")
        #expect(!plain.stage.prim(at: USDLayer.Path("/Room/Looks/Wall_2")).isValid)

        // Every wall has a finish of its own, so the default's look comes after theirs.
        var room = try bedroom()
        room.surfaces = RoomSurfaces(
            walls: finish(90),
            wallFinishes: room.walls.enumerated().map {
                WallFinish(wallID: $0.element.id, finish: finish(20 + Double($0.offset) * 10))
            })
        var bare = room
        bare.closets = nil
        let finished = try stage(room)
        let without = try stage(bare)
        for wall in childNames(finished, "/Room/Walls") {
            let path = "/Room/Walls/\(wall)"
            #expect(binding(finished.stage, path) == binding(without.stage, path))
        }
        for wall in childNames(finished, "/Room/Closets/closet_2/Walls") {
            #expect(binding(finished.stage, "/Room/Closets/closet_2/Walls/\(wall)") == "/Room/Looks/Wall_5")
        }
        #expect(finished.stage.prim(at: USDLayer.Path("/Room/Looks/Wall_5")).isValid)
        var shared = bare
        shared.surfaces = RoomSurfaces(walls: finish(90))
        #expect(diffuse(finished.stage, "Wall_5") == diffuse(try stage(shared).stage, "Wall"))
        #expect(!without.stage.prim(at: USDLayer.Path("/Room/Looks/Wall_5")).isValid)
    }

    /// The color of the material `/Room/Looks/<name>`.
    private func diffuse(_ stage: USDStage, _ name: String) -> [Float]? {
        let shader = stage.prim(at: USDLayer.Path("/Room/Looks/\(name)/Surface"))
        guard shader.isValid else { return nil }
        let color: USDValue.Vec3f? = shader.attribute(named: USDToken("inputs:diffuseColor")).value()
        return color.map { [$0.x, $0.y, $0.z] }
    }

    /// With one finish for every wall, the closets' walls take it too (decision 1600), the layout's before the room's.
    @Test func closetWallsTakeTheOneFinishTheRoomsWallsShare() throws {
        var room = try bedroom()
        room.surfaces = RoomSurfaces(walls: finish(20))
        let recorded = try stage(room)
        var layout = try catalog.layout(room: "bedroom-closets", variant: "dresser-in-walk-in")
        layout.proposedSurfaces = RoomSurfaces(walls: finish(60))
        let proposed = try stage(room, layout)
        for geometry in [recorded, proposed] {
            for closet in ["closet_1", "closet_2"] {
                let walls = childNames(geometry, "/Room/Closets/\(closet)/Walls")
                #expect(!walls.isEmpty)
                for wall in walls {
                    #expect(binding(geometry.stage, "/Room/Closets/\(closet)/Walls/\(wall)") == "/Room/Looks/Wall")
                }
            }
            #expect(!geometry.stage.prim(at: USDLayer.Path("/Room/Looks/Wall_2")).isValid)
        }
        #expect(diffuse(recorded.stage, "Wall") != nil)
        #expect(diffuse(recorded.stage, "Wall") != diffuse(proposed.stage, "Wall"))
    }

    @Test func aTiledFloorRunsOnIntoTheCloset() throws {
        let (image, url) = try storedSurfaceImage(in: directory, tile: madeUpTile(width: 0.3, height: 0.6))
        var room = try bedroom()
        room.surfaces = RoomSurfaces(floor: finish(50, image: image))
        let geometry = try stage(room, options: USDExportOptions(imageFiles: [image.fileName: url]))
        let path = "/Room/Closets/closet_1/Floor"
        let mesh = try faces(geometry.stage, path)
        #expect(subsetIndices(geometry.stage, "\(path)/ImageFaces") == Array(mesh.points.indices))
        #expect(binding(geometry.stage, "\(path)/ImageFaces") == "/Room/Looks/TiledImage")
        let threshold = try faces(geometry.stage, "/Room/Closets/closet_1/Threshold_1")
        #expect(
            subsetIndices(geometry.stage, "/Room/Closets/closet_1/Threshold_1/ImageFaces")
                == Array(threshold.points.indices))
        // The room's own coordinates, carried on through the doorway, so the wall line and the closet's face, which the
        // doorway's floor shares with the room's and the closet's, are no seam.
        let tile = try #require(image.tile)
        let degrees = SurfaceTile.floorDirection(of: try room.validated())
        let roomFloor = try faces(geometry.stage, "/Room/Floor")
        for mesh in [roomFloor, threshold, mesh] {
            for (point, st) in zip(mesh.points.joined(), mesh.coordinates.joined()) {
                let expected = SurfaceTexture.tiledFloor(
                    Vec2(x: point.x, z: point.z), tile: tile, directionDegrees: degrees)
                #expect(abs(st.x - expected.s) < 1e-5 && abs(st.y - expected.t) < 1e-5)
            }
        }
        let xs = threshold.points.joined().map(\.x)
        #expect(xs.contains { abs($0 - 3.66) < 1e-6 } && xs.contains { abs($0 - 3.774) < 1e-6 })
    }

    @Test func aStretchedFloorImageStopsAtTheDoor() throws {
        let (image, file) = try storedSurfaceImage(in: directory)
        var room = try bedroom()
        room.surfaces = RoomSurfaces(floor: finish(50, image: image))
        let url = directory.appendingPathComponent("stretched.usdz")
        let result = try USDExporter.export(
            room: room, layout: nil, to: url, options: USDExportOptions(imageFiles: [image.fileName: file]))
        let stage = try USDStage.open(url)
        #expect(result.notes == [])
        #expect(subsetIndices(stage, "/Room/Floor/ImageFaces") != nil)
        #expect(subsetIndices(stage, "/Room/Closets/closet_1/Floor/ImageFaces") == nil)
        #expect(subsetIndices(stage, "/Room/Closets/closet_1/Threshold_1/ImageFaces") == nil)
        #expect(binding(stage, "/Room/Closets/closet_1/Floor") == "/Room/Looks/Floor")
    }

    @Test func aWallWithAnImageKeepsItBehindWhichAClosetStands() throws {
        let (image, url) = try storedSurfaceImage(in: directory)
        var room = try bedroom()
        room.surfaces = RoomSurfaces(walls: finish(50, image: image))
        let geometry = try stage(room, options: USDExportOptions(imageFiles: [image.fileName: url]))
        let mesh = try faces(geometry.stage, "/Room/Walls/wall_3")
        let indices = try #require(subsetIndices(geometry.stage, "/Room/Walls/wall_3/ImageFaces"))
        #expect(!indices.isEmpty)
        #expect(indices.flatMap { mesh.points[$0] }.allSatisfy { abs($0.x - 3.66) < 1e-6 })
        // The thickened wall keeps its shape under the image, and a closet's walls carry none.
        #expect(abs(bounds(geometry, "/Room/Walls/wall_3").max.x - 3.774) < 1e-6)
        #expect(isCovered(geometry, x: 3.77, z: 2.05))
        for wall in childNames(geometry, "/Room/Closets/closet_1/Walls") {
            #expect(subsetIndices(geometry.stage, "/Room/Closets/closet_1/Walls/\(wall)/ImageFaces") == nil)
        }
    }

    // MARK: Thin partitions

    /// A 4 m × 3 m room whose outline runs around a stub partition 1.5 m long, `thickness` thick at its end and
    /// `atWall` where it meets the wall at z = 3: `wall-2` is its west side, `wall-4` its east side.
    private func partitioned(_ thickness: Double, atWall: Double? = nil) throws -> Room {
        let base = (atWall ?? thickness) / 2
        return try room(
            [
                Vec2(x: 0, z: 3), Vec2(x: 2 - base, z: 3), Vec2(x: 2 - thickness / 2, z: 1.5),
                Vec2(x: 2 + thickness / 2, z: 1.5), Vec2(x: 2 + base, z: 3), Vec2(x: 4, z: 3), Vec2(x: 4, z: 0),
                Vec2(x: 0, z: 0),
            ], openings: [], closets: [])
    }

    /// A partition's two walls keep inside it, share no space and each show their image to the room (decision 1602).
    @Test(arguments: [0.02, 0.05, 0.08, 0.10, 0.15, 0.25])
    func aThinPartitionStaysBetweenItsFaces(thickness: Double) throws {
        let (image, url) = try storedSurfaceImage(in: directory)
        var room = try partitioned(thickness)
        room.surfaces = RoomSurfaces(walls: finish(50, image: image))
        let geometry = try stage(room, options: USDExportOptions(imageFiles: [image.fileName: url]))
        #expect(wallPointsInside(room, geometry) == [])
        #expect(sharedSpace(geometry) == [])
        for (wall, side) in [("wall_2", -1.0), ("wall_4", 1.0)] {
            let face = 2 + side * thickness / 2
            let indices = try #require(subsetIndices(geometry.stage, "/Room/Walls/\(wall)/ImageFaces"))
            let points = try faces(geometry.stage, "/Room/Walls/\(wall)")
            let zs = indices.flatMap { points.points[$0] }.map(\.z)
            #expect(abs((zs.min() ?? 0) - 1.5) < 1e-5 && abs((zs.max() ?? 0) - 3) < 1e-5)
            // Nothing stands before the face, and the face is there.
            for z in [1.55, 2.2, 2.95] {
                let start = (face + side * 0.2, 1.2, z)
                #expect(!hits(geometry, from: start, to: (face + side * 0.001, 1.2, z)))
                #expect(hits(geometry, from: start, to: (face - side * 0.001, 1.2, z)))
            }
        }
        // The partition is closed from above, but for the space inside one thicker than both its walls.
        if thickness < 0.2 {
            #expect(isCovered(geometry, x: 2.001, z: 2.2) && isCovered(geometry, x: 1.999, z: 2.2))
        }
    }

    /// One that thins toward its end stays inside it too, and has no gap where its depth starts to be limited.
    @Test func aTaperedPartitionStaysBetweenItsFaces() throws {
        let room = try partitioned(0.04, atWall: 0.3)
        let geometry = try stage(room)
        #expect(wallPointsInside(room, geometry) == [])
        #expect(sharedSpace(geometry) == [])
        for step in 0...28 {
            let z = 1.55 + Double(step) * 0.05
            // 4 mm behind each face.
            let inside = 0.02 + 0.13 * (z - 1.5) / 1.5 - 0.004
            #expect(isCovered(geometry, x: 2 - inside, z: z) && isCovered(geometry, x: 2 + inside, z: z), "\(z)")
        }
    }

    /// Where the room's other arm lies within a wall's thickness past a corner, the wall's run there stops short of it.
    @Test func aCornerBesideAnotherArmStaysOutOfIt() throws {
        let room = try room(
            [
                Vec2(x: 0, z: 3), Vec2(x: 2, z: 3), Vec2(x: 2, z: 1), Vec2(x: 2.08, z: 1), Vec2(x: 2.08, z: 4),
                Vec2(x: 4, z: 4), Vec2(x: 4, z: 0), Vec2(x: 0, z: 0),
            ], openings: [], closets: [])
        let geometry = try stage(room)
        #expect(wallPointsInside(room, geometry) == [])
        #expect(sharedSpace(geometry) == [])
    }

    // MARK: Closets of other shapes

    @Test func aSkewedFaceIsMetAlongItsWholeLength() throws {
        let room = try skewedRoom()
        let geometry = try stage(room)
        for z in [0.1, 1.5, 2.95] {
            let face = 6.12 + 0.26 * z / 3
            #expect(isCovered(geometry, x: face - 0.004, z: z), "open at z = \(z)")
            #expect(!isCovered(geometry, x: face + 0.004, z: z), "the wall enters the closet at z = \(z)")
        }
        // The doorway runs from z = 1.6 to 2.8: its floor reaches the wall line and the face at both ends.
        for z in [1.62, 2.2, 2.78] {
            for x in [6.002, 6.06 + 0.13 * z / 3, 6.12 + 0.26 * z / 3 - 0.002] {
                #expect(hasFloor(geometry, x: x, z: z), "no floor at (\(x), \(z))")
            }
        }
        #expect(wallPointsInside(room, geometry) == [])
    }

    @Test func aClosetPastTheCornerIsClosedThere() throws {
        // 1.0 m to the left of closetDoor-2, which starts at x = 0.2: the closet runs on 0.8 m past the room's corner.
        let room = try bedroom(walkInBehind: 0.114, from: -0.8)
        let geometry = try stage(room)
        for x in [-0.75, -0.4, -0.15, -0.05] {
            #expect(hits(geometry, from: (x, 1, 0.5), to: (x, 1, -1)), "open at x = \(x)")
        }
        #expect(childNames(geometry, "/Room/Closets/closet_2/Walls").count == 4)
        #expect(!hits(geometry, from: (0.6, 1, 0.5), to: (0.6, 1, -1)))
        #expect(wallPointsInside(room, geometry) == [])
    }

    @Test func anLShapedClosetHasNoBoxAtEitherDoor() throws {
        let room = try aroundTheCorner()
        let geometry = try stage(room)
        #expect(!hits(geometry, from: (5.5, 1, 0.9), to: (7, 1, 0.9)))
        #expect(!hits(geometry, from: (4.8, 1, 0.5), to: (4.8, 1, -1)))
        // The corner between the two doors is wall.
        #expect(hits(geometry, from: (5.9, 1, 0.1), to: (6.3, 1, -0.3)))
        #expect(wallPointsInside(room, geometry) == [])
    }

    /// Two closets behind one wall, 0.05 m apart: nothing drawn for one enters the other, and the gap is closed. The
    /// second's face is farther from the wall, and each stretch of wall is drawn to the face it stands before.
    @Test(arguments: [0.15, 0.12, 0.30])
    func closetsCloserThanAWallsThicknessShareTheGap(secondGap: Double) throws {
        let room = try sideBySide(secondGap: secondGap)
        let geometry = try stage(room)
        #expect(wallPointsInside(room, geometry) == [])
        // The second's door, 0.01 m from its side, is open there: the first closet's wall stops short of it.
        #expect(!hits(geometry, from: (5.5, 1, 1.435), to: (6.5, 1, 1.435)))
        // From one closet into the other, level: a wall between them, near the room's wall and at the back.
        for x in [6 + secondGap + 0.01, 6.5, 6.89] {
            #expect(hits(geometry, from: (x, 1, 1.7), to: (x, 1, 1.3)), "open at x = \(x)")
        }
        // Down through the gap, all the way across.
        for x in [6.05, 6.119, 6.13, 6.5] {
            #expect(isCovered(geometry, x: x, z: 1.475), "daylight at x = \(x)")
        }
        // From the first closet toward the second, level, through the strip before the second's face.
        for x in stride(from: 6.125, to: 6.89, by: 0.02) {
            #expect(hits(geometry, from: (x, 1, 1.52), to: (x, 1, 1.46)), "open at x = \(x)")
        }
        // Before each closet the wall reaches the closet's own face.
        #expect(isCovered(geometry, x: 6.119, z: 1.52) && !isCovered(geometry, x: 6.121, z: 1.52))
        #expect(isCovered(geometry, x: 6 + secondGap - 0.001, z: 1.43))
        #expect(!isCovered(geometry, x: 6 + secondGap + 0.001, z: 1.43))
    }

    /// The closet runs past the room's corner 0.05 m behind the wall, where the next wall's band would run on into it.
    @Test func aWallsCornerStopsAtAClosetPastIt() throws {
        let room = try bedroom(walkInBehind: 0.05, from: -0.8)
        let geometry = try stage(room)
        #expect(wallPointsInside(room, geometry) == [])
        for x in [-0.4, -0.05, -0.01] {
            #expect(hits(geometry, from: (x, 1, 0.5), to: (x, 1, -1)), "open at x = \(x)")
        }
        #expect(hits(geometry, from: (0.1, 1, 0.1), to: (-0.2, 1, -0.2)))
    }

    /// In the notch of an L-shaped room, one side 0.04 m from the room's other wall, running on past that wall's corner.
    @Test func aClosetBesideARoomWallSharesTheGapWithIt() throws {
        let room = try inTheNotch()
        let geometry = try stage(room)
        #expect(wallPointsInside(room, geometry) == [])
        for z in [-0.4, 0.5, 1.87] {
            #expect(hits(geometry, from: (3, 1, z), to: (2.4, 1, z)), "open at z = \(z)")
        }
        // The two walls meet in the middle of the gap, so neither's outer face lies on the other's inner one.
        let roomWall = geometry.triangles(under: USDLayer.Path("/Room/Walls/wall_5"))
        for (x, isDrawn) in [(2.519, true), (2.521, false)] {
            let isHit = geometry.segmentHits(
                from: Point3(x: x, y: 3, z: 1), to: Point3(x: x, y: 1, z: 1), triangles: roomWall)
            #expect(isHit == isDrawn, "at x = \(x)")
        }
    }

    /// Another wall of the room beyond the closet does not thin the wall before its face.
    @Test func aWallBeyondTheClosetDoesNotThinTheOneBeforeIt() throws {
        let room = try betweenTheArms()
        let geometry = try stage(room)
        #expect(wallPointsInside(room, geometry) == [])
        // The closet's face is z = 2.4, and spans x = 3 to 5.
        for x in [2.95, 3.2, 4.8, 5.05] {
            #expect(isCovered(geometry, x: x, z: 2.404), "a slot before the face at x = \(x)")
        }
        #expect(!isCovered(geometry, x: 3.2, z: 2.396))
    }

    /// A closet that ends at the room's corner is closed there, whatever its distance from the wall.
    @Test(arguments: [0.05, 0.114, 0.3])
    func aClosetEndingAtTheCornerIsClosedThere(gap: Double) throws {
        let room = try bedroom(walkInBehind: gap, from: 0)
        let geometry = try stage(room)
        #expect(wallPointsInside(room, geometry) == [])
        for z in stride(from: -gap - 0.003, to: -1.9, by: -0.02) {
            #expect(hits(geometry, from: (0.05, 1, z), to: (-0.3, 1, z)), "open at z = \(z)")
        }
    }

    /// Closets behind both walls that meet at a corner are each closed there.
    @Test(arguments: [(0.05, 0.114), (0.114, 0.05), (0.05, 0.06), (0.114, 0.114)])
    func closetsBehindBothWallsOfACornerAreClosedThere(eastGap: Double, northGap: Double) throws {
        let room = try behindBothWalls(eastGap: eastGap, northGap: northGap)
        let geometry = try stage(room)
        #expect(wallPointsInside(room, geometry) == [])
        // Each ray stops 0.04 m past the wall line, nearer than either gap, so the other closet's side cannot stand in
        // for the one meant to close this wall.
        for x in stride(from: 6 + eastGap + 0.003, to: 6.75, by: 0.01) {
            #expect(hits(geometry, from: (x, 1, 0.01), to: (x, 1, -0.04)), "open at x = \(x)")
        }
        for z in stride(from: -northGap - 0.003, to: -0.8, by: -0.01) {
            #expect(hits(geometry, from: (5.99, 1, z), to: (6.04, 1, z)), "open at z = \(z)")
        }
    }

    /// A skewed face whose doorway starts on the wall line, or a little before it as validation allows, still has floor
    /// in front of the rest.
    @Test(arguments: [6, 5.995])
    func aDoorwayWithAGapAtOneEndHasAFloor(near: Double) throws {
        // The face runs from x = `near` at z = 0.5 to x = 6.15 at z = 2.5, and the closet's corner cuts the doorway there.
        var skewed = closet("closet-1", x: 6...6.8, z: 0.5...2.5, doors: ["door-6"])
        skewed.outline = [
            Vec2(x: near, z: 0.5), Vec2(x: 6.8, z: 0.5), Vec2(x: 6.8, z: 2.5), Vec2(x: 6.15, z: 2.5),
        ]
        let room = try room(
            hall, openings: [closetDoor("door-6", wall: "wall-2", offset: 1.505, width: 1)], closets: [skewed])
        let doorway = try #require(room.closets?.first?.doorways(in: room)?.first)
        #expect(min(doorway.wallStart.z, doorway.wallEnd.z) == 0.5)
        let geometry = try stage(room)
        for z in [0.8, 1.1, 1.4] {
            let face = near + (6.15 - near) * (z - 0.5) / 2
            for x in [6.002, face - 0.002] {
                #expect(hasFloor(geometry, x: x, z: z), "no floor at (\(x), \(z))")
            }
        }
        // Nothing of it lies before the wall line, in the room.
        let far = max(doorway.wallStart.z, doorway.wallEnd.z)
        expectBounds(
            bounds(geometry, "/Room/Closets/closet_1/Threshold_1"), x: 6...(near + (6.15 - near) * (far - 0.5) / 2),
            y: 0...0, z: 0.5...far)
    }

    /// A closet drawn right at the wall line still has a wall in front of it, 1 cm deep.
    @Test func aClosetTouchingTheWallKeepsAThinWall() throws {
        let room = try touchingTheWall()
        let geometry = try stage(room)
        #expect(isCovered(geometry, x: 6.009, z: 1) && !isCovered(geometry, x: 6.011, z: 1))
        #expect(hits(geometry, from: (5.5, 1, 1), to: (6.5, 1, 1)))
        #expect(!hits(geometry, from: (5.5, 1, 1.6), to: (6.5, 1, 1.6)))
        #expect(!childNames(geometry, "/Room/Closets/closet_1").contains("Threshold_1"))
    }

    // MARK: Closets validation lets through

    /// A closet stored lower than its door (decision 1430) exports with its walls and ceiling at its own height.
    @Test func aClosetLowerThanItsDoorExports() throws {
        var room = try bedroom()
        room.closets?[0].ceilingHeight = 1.93
        let geometry = try stage(room, options: USDExportOptions(includeCeiling: true))
        #expect(abs(bounds(geometry, "/Room/Closets/closet_1/Walls").max.y - 1.93) < 1e-6)
        #expect(abs(bounds(geometry, "/Room/Closets/closet_1/Ceiling").min.y - 1.93) < 1e-6)
        // The door stays open to its own head, so over the closet's ceiling a level look goes out.
        #expect(!hits(geometry, from: (3.5, 1.98, 2.9), to: (5, 1.98, 2.9)))
        #expect(hits(geometry, from: (3.5, 1.9, 2.9), to: (5, 1.9, 2.9)))
    }

    /// A closet whose doorway cannot be read is drawn closed, and the room's wall in front of it as thick as ever.
    @Test func aClosetWhoseDoorwayCannotBeReadIsDrawnClosed() throws {
        var room = try bedroom().validated()
        room.closets?[0].openingIDs = ["door-1"]
        let stage = try USDExporter.makeStage(room: room, layout: nil, options: .standard)
        #expect(stage.prim(at: USDLayer.Path("/Room/Closets/closet_1/Walls")).children.count == 4)
        #expect(!stage.prim(at: USDLayer.Path("/Room/Closets/closet_1/Threshold_1")).isValid)
        // Every piece of the wall reaches 3.76, those in front of the closet too, and none goes on to its face.
        let mesh = try faces(stage, "/Room/Walls/wall_3")
        let tops = mesh.normals.indices.filter { mesh.normals[$0].y > 0.5 }
        #expect(!tops.isEmpty)
        for top in tops {
            let depth = mesh.points[top].map(\.x).max() ?? 0
            #expect(abs(depth - 3.76) < 1e-6)
        }
    }
}
