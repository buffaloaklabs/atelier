import Foundation
import Testing

@testable import AtelierCore

struct CaptureAssemblyTests {
    @Test func wallIDMappingRequiresACounterclockwiseLoop() throws {
        let counterclockwise = rectangle(width: 5, depth: 4).vertices
        try CaptureAssembly.requireCounterclockwise(counterclockwise)
        #expect {
            try CaptureAssembly.requireCounterclockwise(Array(counterclockwise.reversed()))
        } throws: { error in
            guard case CaptureError.inconsistentOutline(let reason) = error else { return false }
            return reason.contains("clockwise")
        }
    }

    /// Room wall i runs from room vertex i to i + 1; when the room frame reverses the loop, that is the loop wall that
    /// ends at room vertex i, not the one that starts there.
    @Test func mapsRoomWallsToLoopWallsInEitherWinding() {
        #expect(CaptureAssembly.loopWallIndices(roomVertexOrder: [2, 3, 0, 1]) == [2, 3, 0, 1])
        // Loop vertices 0, 3, 2, 1: room wall 0 runs from loop vertex 0 to 3, which is loop wall 3 turned round.
        #expect(CaptureAssembly.loopWallIndices(roomVertexOrder: [0, 3, 2, 1]) == [3, 2, 1, 0])
        #expect(CaptureAssembly.loopWallIndices(roomVertexOrder: [2, 1, 0, 3]) == [1, 0, 3, 2])
    }

    /// An L-shaped room whose six walls all differ in length, counterclockwise from above: 4, 5, 2.5, 2, 1.5 and 3 m.
    static let lShape = [
        Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 5, z: 4), Vec2(x: 5, z: 1.5), Vec2(x: 3, z: 1.5), Vec2(x: 3, z: 0),
    ]

    /// One observation per wall of `lShape` except `missing`, named `w<index>`, each stopping 0.1 m short of its
    /// corners except those it shares with the missing wall, where the inferred wall starts and ends. With `clockwise`, every observation runs the other way round the room, so the builder chains the loop
    /// clockwise and has to reverse it.
    static func lShapeObservations(missing: Int, clockwise: Bool) -> [WallObservation] {
        let count = lShape.count
        return (0..<count).filter { $0 != missing }.map { index in
            let start = lShape[index]
            let end = lShape[(index + 1) % count]
            let direction = (end - start).normalized
            let a = start + direction * ((index + count - 1) % count == missing ? 0 : 0.1)
            let b = end - direction * ((index + 1) % count == missing ? 0 : 0.1)
            return WallObservation(
                segment: clockwise ? Segment(a: b, b: a) : Segment(a: a, b: b), height: 2.5, sourceIDs: ["w\(index)"])
        }
    }

    /// Each room wall names the observation that lies along it, and the inferred wall is the one no observation lies
    /// along, whichever way the observations wind.
    @Test(arguments: [false, true])
    func namesTheRightSourcesAndInferredWallInEitherWinding(clockwise: Bool) throws {
        let missing = 2
        let observations = Self.lShapeObservations(missing: missing, clockwise: clockwise)
        let loop = try WallLoopBuilder.build(observations)
        // The builder's own contract: wall i runs from outline vertex i to vertex i + 1 and names the observation
        // along it.
        let count = loop.outline.count
        #expect(count == 6)
        for (index, wall) in loop.walls.enumerated() {
            #expect(isClose(wall.segment.a, loop.outline[index], within: 1e-9))
            #expect(isClose(wall.segment.b, loop.outline[(index + 1) % count], within: 1e-9))
            let source = try #require(Int(wall.sourceIDs.first?.dropFirst() ?? "\(missing)"))
            let expected = Segment(a: Self.lShape[source], b: Self.lShape[(source + 1) % count])
            #expect(isClose(wall.segment.length, expected.length, within: 1e-9), "\(wall.sourceIDs)")
            #expect(expected.distance(to: wall.segment.midpoint) < 1e-9, "\(wall.sourceIDs)")
        }

        let assembly = CaptureAssembly(
            name: "L", source: .visionPro, capturedAt: Date(timeIntervalSince1970: 0), floorY: 0, ceilingHeight: 2.5,
            ceilingObserved: true, walls: observations, openings: [], log: [], tolerances: .standard)
        let extracted = try assembly.assemble()
        let room = extracted.room
        let inferred = extracted.log.warnings.filter { $0.message.hasPrefix("inferred") }
        #expect(inferred.count == 1)
        let inferredWall = try #require(room.wall(inferred.first?.subject ?? ""))
        #expect(isClose(inferredWall.length, 2.5, within: 1e-9))
        for wall in room.walls where wall.id != inferredWall.id {
            let entry = try #require(
                extracted.log.entries.first { $0.subject == wall.id && $0.message.hasPrefix("built from") })
            #expect(isClose(entry.value ?? 0, wall.length, within: 1e-9))
            let source = try #require(Int(entry.message.dropFirst("built from w".count)))
            let expected = Self.lShape[source].distance(to: Self.lShape[(source + 1) % count])
            #expect(isClose(wall.length, expected, within: 1e-9), "\(wall.id) \(entry.message)")
        }
    }
}
