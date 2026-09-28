import Foundation
import Testing

@testable import AtelierCore

struct RoomFrameTests {
    /// Applies a rigid motion on the floor plane: rotate by `degrees` about the origin, then shift by `offset`.
    private func moved(_ points: [Vec2], degrees: Double, offset: Vec2) -> [Vec2] {
        points.map { $0.rotated(byDegrees: degrees) + offset }
    }

    @Test func roomFrameAlignsLongestWallWithX() {
        // A 3 × 6 rectangle whose long walls run along world z, turned 20° and moved far from the origin.
        let outline = moved(rectangle(width: 3, depth: 6).vertices, degrees: 20, offset: Vec2(x: 12, z: -7))
        let frame = RoomFrame.choose(outlineInWorld: outline, floorY: 0.4)
        let room = frame.roomOutline(fromWorld: outline).outline

        let edges = Polygon(vertices: room).edges
        let longest = edges.max { $0.length < $1.length }!
        #expect(isClose(longest.length, 6))
        #expect(isClose(abs(longest.direction.x), 1))
        #expect(Polygon(vertices: room).isCounterclockwiseFromAbove)
        // The origin sits at the outline's minimum corner, so every coordinate is zero or more.
        #expect(room.allSatisfy { $0.x >= -1e-9 && $0.z >= -1e-9 })
        #expect(isClose(room.map(\.x).min()!, 0) && isClose(room.map(\.z).min()!, 0))
        #expect(isClose(room[0], .zero))
    }

    @Test func roomFrameIsInvariantUnderRigidTransform() throws {
        let catalog = FixtureCatalog(root: fixturesRoot)
        for name in catalog.rooms() {
            let outline = try catalog.room(name).outline
            let original = RoomFrame.choose(outlineInWorld: outline, floorY: 0).roomOutline(fromWorld: outline).outline
            let shifted = moved(outline, degrees: 33, offset: Vec2(x: 40, z: -12))
            let again = RoomFrame.choose(outlineInWorld: shifted, floorY: 1.2).roomOutline(fromWorld: shifted).outline
            #expect(original.count == again.count, "\(name)")
            for (a, b) in zip(original, again) {
                #expect(isClose(a, b), "\(name): \(a) vs \(b)")
            }
        }
    }

    @Test func roomOutlineRunsCounterclockwiseEvenFromAClockwiseInput() {
        let clockwise = Array(rectangle(width: 5, depth: 4).vertices.reversed())
        let frame = RoomFrame.choose(outlineInWorld: clockwise, floorY: 0)
        let (outline, order) = frame.roomOutline(fromWorld: clockwise)
        #expect(Polygon(vertices: outline).isCounterclockwiseFromAbove)
        for (roomPoint, worldIndex) in zip(outline, order) {
            #expect(isClose(frame.toWorld(roomPoint), clockwise[worldIndex]))
        }
    }

    @Test func worldFromRoomRoundTripsPoints() {
        let outline = moved(lShapedOutline.vertices, degrees: -71, offset: Vec2(x: -25, z: 31))
        let frame = RoomFrame.choose(outlineInWorld: outline, floorY: -1.3)
        let matrix = frame.worldFromRoom
        #expect(matrix.count == 16)
        // Column-major: the last column is the translation, and the bottom row is (0, 0, 0, 1).
        #expect(matrix[3] == 0 && matrix[7] == 0 && matrix[11] == 0 && matrix[15] == 1)
        #expect(isClose(matrix[13], -1.3))

        for point in [(x: 0.0, y: 0.0, z: 0.0), (x: 1.5, y: 2.0, z: -3.25), (x: -4.0, y: 0.7, z: 8.0)] {
            let world = frame.toWorld(point)
            // The matrix applied by hand agrees with `toWorld`.
            let byMatrix = (
                x: matrix[0] * point.x + matrix[4] * point.y + matrix[8] * point.z + matrix[12],
                y: matrix[1] * point.x + matrix[5] * point.y + matrix[9] * point.z + matrix[13],
                z: matrix[2] * point.x + matrix[6] * point.y + matrix[10] * point.z + matrix[14]
            )
            #expect(isClose(world.x, byMatrix.x) && isClose(world.y, byMatrix.y) && isClose(world.z, byMatrix.z))
            let back = frame.toRoom(world)
            #expect(isClose(back.x, point.x) && isClose(back.y, point.y) && isClose(back.z, point.z))
        }
        // The frame is a rotation about +Y with no mirroring: its 3 × 3 part has determinant +1.
        let determinant =
            matrix[0] * (matrix[5] * matrix[10] - matrix[9] * matrix[6])
            - matrix[4] * (matrix[1] * matrix[10] - matrix[9] * matrix[2])
            + matrix[8] * (matrix[1] * matrix[6] - matrix[5] * matrix[2])
        #expect(isClose(determinant, 1))
    }

    @Test func fixturesStillValidateWithOptionalWorldFromRoom() throws {
        let catalog = FixtureCatalog(root: fixturesRoot)
        for name in catalog.rooms() {
            let room = try catalog.room(name)
            #expect(room.provenance.worldFromRoom == nil, "\(name)")
            let data = try Data(contentsOf: catalog.roomURL(name))
            let issues = JSONSchemaValidator.validate(
                data, against: Room.jsonSchema, definitions: ContractSchemas.definitions)
            #expect(issues == [], "\(name)")
        }

        var room = try catalog.room("living-rect")
        let frame = RoomFrame.choose(outlineInWorld: room.outline, floorY: 0)
        room.provenance.worldFromRoom = frame.worldFromRoom
        let data = try ContractCoding.encoder.encode(room)
        #expect(
            JSONSchemaValidator.validate(data, against: Room.jsonSchema, definitions: ContractSchemas.definitions)
                == [])
        let decoded = try ContractCoding.decoder.decode(Room.self, from: data)
        #expect(decoded == room)
        #expect(try decoded.validated() == room)
    }

    @Test func schemaRequiresExactlySixteenWorldFromRoomValues() throws {
        var room = try FixtureCatalog(root: fixturesRoot).room("living-rect")
        func issues(_ count: Int) throws -> [ValidationIssue] {
            room.provenance.worldFromRoom = Array(repeating: 0, count: count)
            return JSONSchemaValidator.validate(
                try ContractCoding.encoder.encode(room), against: Room.jsonSchema,
                definitions: ContractSchemas.definitions)
        }
        #expect(try issues(16) == [])
        #expect(try issues(15).contains { $0.path == "/provenance/worldFromRoom" })
        #expect(try issues(17).contains { $0.path == "/provenance/worldFromRoom" && $0.problem.contains("at most 16") })
        let schema = String(decoding: Room.jsonSchema.encoded(definitions: ContractSchemas.definitions), as: UTF8.self)
        #expect(schema.contains("\"maxItems\" : 16"))
    }

    @Test func malformedWorldFromRoomIsReported() throws {
        var room = try FixtureCatalog(root: fixturesRoot).room("living-rect")
        room.provenance.worldFromRoom = [1, 0, 0]
        #expect(throws: ValidationError.self) { try room.validated() }
        room.provenance.worldFromRoom = Array(repeating: 0, count: 15) + [.nan]
        #expect(throws: ValidationError.self) { try room.validated() }
    }
}
