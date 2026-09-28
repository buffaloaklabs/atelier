import Foundation
import Testing

@testable import AtelierCore

struct WallLoopBuilderTests {
    private func observation(_ a: (Double, Double), _ b: (Double, Double), _ id: String) -> WallObservation {
        WallObservation(
            segment: Segment(a: Vec2(x: a.0, z: a.1), b: Vec2(x: b.0, z: b.1)), height: 2.4, sourceIDs: [id])
    }

    /// The four walls of a 5 × 4 rectangle with its corners at (0, 0) and (5, 4), each running from `start` to `end`
    /// meters along its edge, in no particular order or direction.
    private func rectangleWalls(start: Double = 0, end: Double = 0) -> [WallObservation] {
        [
            observation((0, start), (0, 4 - end), "west"),
            observation((5 - start, 4), (end, 4), "south"),
            observation((5, start), (5, 4 - end), "east"),
            observation((start, 0), (5 - end, 0), "north"),
        ]
    }

    private func expectRectangle(_ outline: [Vec2], sourceLocation: SourceLocation = #_sourceLocation) {
        let expected = [Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 5, z: 4), Vec2(x: 5, z: 0)]
        #expect(outline.count == 4, sourceLocation: sourceLocation)
        #expect(Polygon(vertices: outline).isCounterclockwiseFromAbove, sourceLocation: sourceLocation)
        for corner in expected {
            #expect(outline.contains { isClose($0, corner, within: 1e-9) }, "\(corner)", sourceLocation: sourceLocation)
        }
    }

    @Test func closesCornersWhereWallsStopShortOrOvershoot() throws {
        let short = try WallLoopBuilder.build(rectangleWalls(start: 0.2, end: 0.3))
        expectRectangle(short.outline)
        let corners = short.log.filter { $0.message.contains("meet at a corner") }
        #expect(corners.count == 4)
        // Each wall stops 0.2 m short of one corner and 0.3 m short of the other; each corner logs the larger of its
        // two walls' shortfalls, which is 0.3 m except where two 0.2 m ends meet.
        let values = corners.compactMap(\.value).sorted()
        #expect(corners.allSatisfy { $0.level == .info })
        #expect(values.count == 4 && isClose(values[0], 0.2) && values.dropFirst().allSatisfy { isClose($0, 0.3) })

        let overshooting = try WallLoopBuilder.build(rectangleWalls(start: -0.15, end: -0.1))
        expectRectangle(overshooting.outline)
        #expect(overshooting.log.filter { $0.message.contains("meet at a corner") }.count == 4)
        #expect(overshooting.log.allSatisfy { $0.level == .info })
    }

    @Test func warnsWhenACornerGapIsWiderThanHalfAMeter() throws {
        var walls = rectangleWalls(start: 0.1, end: 0.1)
        walls[0] = observation((0, 0.1), (0, 3.3), "west")
        let result = try WallLoopBuilder.build(walls)
        expectRectangle(result.outline)
        let warning = try #require(result.log.first { $0.level == .warning })
        #expect(warning.subject.contains("west"))
        #expect(isClose(warning.value ?? 0, 0.7))
    }

    @Test func mergesAWallSeenAsSeveralPlanes() throws {
        var walls = rectangleWalls(start: 0.1, end: 0.1)
        // The south wall as three overlapping planes, two of them turned 2° about their own middles.
        walls[1] = observation((4.9, 4), (3, 4), "south-1")
        let turned = { (from: Double, to: Double, id: String) -> WallObservation in
            let middle = Vec2(x: (from + to) / 2, z: 4)
            let half = Vec2(x: (to - from) / 2, z: 0).rotated(byDegrees: 2)
            return WallObservation(segment: Segment(a: middle - half, b: middle + half), height: 2.4, sourceIDs: [id])
        }
        walls.append(turned(3.2, 1.5, "south-2"))
        walls.append(turned(0.1, 1.6, "south-3"))
        let result = try WallLoopBuilder.build(walls)
        #expect(result.walls.count == 4)
        let south = try #require(result.walls.first { $0.sourceIDs.contains("south-1") })
        #expect(Set(south.sourceIDs) == ["south-1", "south-2", "south-3"])
        #expect(result.log.filter { $0.message.contains("merged") }.count == 2)
        // The 2° turns average out across the pieces; the corners stay within a few centimeters.
        #expect(abs(south.segment.length - 5) < 0.05)
    }

    @Test func joinsPiecesOfOneWallAcrossADoorway() throws {
        var walls = rectangleWalls(start: 0.1, end: 0.1)
        walls[3] = observation((0.1, 0), (1.2, 0), "north-left")
        walls.append(observation((2.1, 0), (4.9, 0), "north-right"))
        let result = try WallLoopBuilder.build(walls)
        expectRectangle(result.outline)
        let north = try #require(result.walls.first { $0.sourceIDs.contains("north-left") })
        #expect(Set(north.sourceIDs) == ["north-left", "north-right"])
        let joined = try #require(result.log.first { $0.message.contains("joined two pieces") })
        #expect(isClose(joined.value ?? 0, 0.9))
    }

    @Test func joinsATurnedPieceAcrossAGap() throws {
        // The north wall as two planes 0.1 m apart, the left one turned 2.5° about its middle: 10.7 cm off the right
        // one's line at the right one's middle, but within 4 cm where the two come closest.
        var walls = rectangleWalls(start: 0.1, end: 0.1)
        let middle = Vec2(x: 1.0, z: 0)
        let half = Vec2(x: 0.9, z: 0).rotated(byDegrees: 2.5)
        walls[3] = WallObservation(segment: Segment(a: middle - half, b: middle + half), height: 2.4, sourceIDs: ["n1"])
        walls.append(observation((2.0, 0), (4.9, 0), "n2"))
        let result = try WallLoopBuilder.build(walls)
        #expect(result.walls.count == 4)
        #expect(!result.walls.contains { $0.sourceIDs.isEmpty })
        #expect(result.walls.contains { Set($0.sourceIDs) == ["n1", "n2"] })
    }

    @Test func keepsCollinearWallsApartWhenAnotherWallLiesBetweenThem() throws {
        // bedroom-bay's two short walls either side of the bay lie on one line, 2 m apart.
        let bay = try fixtureRoom("bedroom-bay")
        let walls = bay.walls.map { wall in
            let direction = wall.segment.direction
            let inset = min(0.1, wall.length / 4)
            return WallObservation(
                segment: Segment(a: wall.start + direction * inset, b: wall.end - direction * inset), height: 2.44,
                sourceIDs: [wall.id])
        }
        let result = try WallLoopBuilder.build(walls)
        #expect(result.walls.count == 8)
        #expect(result.walls.allSatisfy { $0.sourceIDs.count == 1 })
        for (index, wall) in bay.walls.enumerated() {
            let extracted = try #require(result.walls.first { $0.sourceIDs == [wall.id] })
            #expect(isClose(extracted.segment.length, wall.length, within: 1e-9), "\(index)")
        }
    }

    @Test func closesAMissingWallWithAnInferredOne() throws {
        let lShaped = lShapedOutline.edges.enumerated().map { index, edge in
            WallObservation(
                segment: Segment(a: edge.point(at: 0.1), b: edge.point(at: edge.length - 0.1)), height: 2.4,
                sourceIDs: ["wall-\(index + 1)"])
        }
        var walls = lShaped
        walls.remove(at: 3)  // (6, 2) → (3.5, 2), next to the concave corner.
        let result = try WallLoopBuilder.build(walls)
        #expect(result.outline.count == 6)
        // Corners between observed walls are exact; the inferred wall can only join its neighbors' observed ends,
        // each 0.1 m short of the missing wall.
        let expected = [
            Vec2(x: 0, z: 0), Vec2(x: 0, z: 5), Vec2(x: 6, z: 5), Vec2(x: 6, z: 2.1), Vec2(x: 3.5, z: 1.9),
            Vec2(x: 3.5, z: 0),
        ]
        for corner in expected {
            #expect(result.outline.contains { isClose($0, corner, within: 1e-9) }, "\(corner)")
        }
        let inferred = result.walls.filter(\.sourceIDs.isEmpty)
        #expect(inferred.count == 1)
        let inferredLength = (2.5 * 2.5 + 0.2 * 0.2).squareRoot()
        #expect(isClose(inferred[0].segment.length, inferredLength, within: 1e-9))
        let warning = try #require(result.log.first { $0.subject == "outline" })
        #expect(warning.level == .warning)
        #expect(isClose(warning.value ?? 0, inferredLength, within: 1e-9))
    }

    @Test func failsListingWhatWasFoundWhenNoOutlineCanBeFormed() {
        let walls = [observation((0, 0), (0, 4), "only-west"), observation((0.2, 4), (5, 4), "only-south")]
        #expect {
            try WallLoopBuilder.build(walls)
        } throws: { error in
            guard case CaptureError.noClosedOutline(let found) = error else { return false }
            return found.contains("only-west") && found.contains("only-south")
        }
    }

    /// The rectangle's walls, each turned by `degrees[i]` about its middle.
    private func turnedRectangle(_ degrees: [Double]) -> [WallObservation] {
        zip(rectangleWalls(start: 0.1, end: 0.1), degrees).map { wall, turn in
            let middle = wall.segment.midpoint
            let half = (wall.segment.b - middle).rotated(byDegrees: turn)
            return WallObservation(
                segment: Segment(a: middle - half, b: middle + half), height: 2.4, sourceIDs: wall.sourceIDs)
        }
    }

    /// The angle between each outline edge and the next, in degrees.
    private func cornerAngles(_ outline: [Vec2]) -> [Double] {
        let edges = Polygon(vertices: outline).edges
        return zip(edges, edges.dropFirst() + edges.prefix(1)).map { first, second in
            acos(max(-1, min(1, first.direction.dot(second.direction)))) * 180 / .pi
        }
    }

    /// `observations` under a rigid motion: turned by `degrees` about the origin, then moved by `offset`.
    private func moved(_ observations: [WallObservation], degrees: Double, offset: Vec2) -> [WallObservation] {
        observations.map {
            WallObservation(
                segment: Segment(
                    a: $0.segment.a.rotated(byDegrees: degrees) + offset,
                    b: $0.segment.b.rotated(byDegrees: degrees) + offset),
                height: $0.height, sourceIDs: $0.sourceIDs)
        }
    }

    private let placements: [(degrees: Double, offset: Vec2)] = [
        (0, .zero), (33, Vec2(x: 40, z: -12)), (-147.5, Vec2(x: -63, z: 88)),
    ]

    @Test func squaresWallsWithinTwoDegreesAndLogsEachTurn() throws {
        // Walls 3.8, 4.8, 3.8 and 4.8 m long, turned 1.5°, −1°, 0.5° and −1.8° about their middles.
        let result = try WallLoopBuilder.build(turnedRectangle([1.5, -1, 0.5, -1.8]))
        let turns = result.log.filter { $0.message.contains("to square it") }
        #expect(turns.count == 4)
        #expect(result.squaring.turnedWalls == 4)
        #expect(!result.log.contains { $0.message.contains("left as measured") })
        // Every wall turns onto one grid, so every corner is square again.
        #expect(
            cornerAngles(result.outline).allSatisfy { isClose($0, 90, within: 0.01) }, "\(cornerAngles(result.outline))"
        )
    }

    @Test func squaresAlternatingNoiseTheSameWayUnderAnyRigidMotion() throws {
        // A 4 × 4 room whose walls are turned +0.9°, −0.9°, +0.9°, −0.9°: the grid is their mean, so each turns 0.9°.
        let square: [WallObservation] = [
            observation((0, 0.1), (0, 3.9), "west"), observation((3.9, 4), (0.1, 4), "south"),
            observation((4, 0.1), (4, 3.9), "east"), observation((0.1, 0), (3.9, 0), "north"),
        ]
        let turned = zip(square, [0.9, -0.9, 0.9, -0.9]).map { wall, turn in
            let middle = wall.segment.midpoint
            let half = (wall.segment.b - middle).rotated(byDegrees: turn)
            return WallObservation(
                segment: Segment(a: middle - half, b: middle + half), height: 2.4, sourceIDs: wall.sourceIDs)
        }
        let results = try placements.map {
            try WallLoopBuilder.build(moved(turned, degrees: $0.degrees, offset: $0.offset))
        }
        for (placement, result) in zip(placements, results) {
            #expect(result.squaring.turnedWalls == 4)
            #expect(isClose(result.squaring.largestTurnDegrees, 0.9, within: 0.1), "\(result.squaring)")
            #expect(result.log.allSatisfy { $0.level == .info }, "\(result.log.filter { $0.level == .warning })")
            #expect(cornerAngles(result.outline).allSatisfy { isClose($0, 90, within: 0.01) })
            // Mapped back to the first placement's frame, the outline is the same.
            let back = result.outline.map { ($0 - placement.offset).rotated(byDegrees: -placement.degrees) }
            for corner in results[0].outline {
                #expect(back.contains { isClose($0, corner, within: 1e-6) }, "\(placement.degrees)°: \(corner)")
            }
        }
    }

    @Test func squaresNothingWhenWallsSplitBetweenTwoGrids() throws {
        // An octagon with 2 m sides at 0°, 30°, 90°, 120°, 180°, 210°, 270° and 300°: half its wall length on a
        // 0°/90° grid and half on a 30°/120° grid, so there is no dominant direction.
        var corner = Vec2.zero
        var outline: [Vec2] = []
        for degrees in [0.0, 30, 90, 120, 180, 210, 270, 300] {
            outline.append(corner)
            let radians = degrees * .pi / 180
            corner = corner + Vec2(x: cos(radians), z: sin(radians)) * 2
        }
        let octagon = Polygon(vertices: outline).edges.enumerated().map { index, edge in
            WallObservation(
                segment: Segment(a: edge.point(at: 0.1), b: edge.point(at: edge.length - 0.1)), height: 2.4,
                sourceIDs: ["w\(index + 1)"])
        }
        for placement in placements {
            let result = try WallLoopBuilder.build(moved(octagon, degrees: placement.degrees, offset: placement.offset))
            #expect(result.walls.count == 8)
            #expect(result.squaring.turnedWalls == 0)
            #expect(result.squaring.foundDominantDirection == false)
            #expect(!result.log.contains { $0.message.contains("to square it") })
            let entry = try #require(result.log.first { $0.subject == "squaring" })
            #expect(entry.level == .info && entry.message.contains("no dominant direction"), "\(entry)")
            #expect(isClose(result.walls.map(\.segment.length).reduce(0, +), 16, within: 1e-6))
        }
    }

    @Test func leavesAWallFarOutOfSquareAsMeasured() throws {
        let result = try WallLoopBuilder.build(turnedRectangle([0, 0, 6, 0]))
        let turns = result.log.filter { $0.message.contains("to square it") }
        #expect(turns.isEmpty)
        let east = try #require(result.walls.first { $0.sourceIDs == ["east"] })
        #expect(abs(abs(east.segment.direction.x) - sin(6 * Double.pi / 180)) < 1e-9)
        let entry = try #require(result.log.first { $0.subject == "east" && $0.message.contains("left as measured") })
        #expect(entry.level == .info)
        #expect(isClose(entry.value ?? 0, 6, within: 1e-6))
    }

    @Test func squaresTheSquareWallsWhenOneLongWallIsFarOff() throws {
        // Walls 3.8, 4.8, 3.8 and 4.8 m long; the east wall is 14° off, 22% of the wall length, which pulls the
        // all-wall mean more than 2° from every other wall. The other three are turned by small amounts.
        let walls = turnedRectangle([-0.3, -0.5, 14, -0.2])
        for placement in placements {
            let result = try WallLoopBuilder.build(moved(walls, degrees: placement.degrees, offset: placement.offset))
            #expect(result.squaring.turnedWalls == 3, "\(placement.degrees)°: \(result.squaring)")
            #expect(result.squaring.foundDominantDirection == true)
            let turned = result.log.filter { $0.message.contains("to square it") }.map(\.subject)
            #expect(Set(turned) == ["west", "south", "north"], "\(turned)")
            let left = try #require(
                result.log.first { $0.subject == "east" && $0.message.contains("left as measured") })
            #expect(isClose(left.value ?? 0, 14, within: 0.5), "\(left)")
            // The three squared walls are square with one another.
            let south = try #require(result.walls.first { $0.sourceIDs == ["south"] })
            let west = try #require(result.walls.first { $0.sourceIDs == ["west"] })
            let north = try #require(result.walls.first { $0.sourceIDs == ["north"] })
            #expect(abs(south.segment.direction.dot(west.segment.direction)) < 1e-9)
            #expect(abs(north.segment.direction.dot(west.segment.direction)) < 1e-9)
        }
    }

    @Test func squaresTheRestWhenAThirtyDegreeWallIsThirtyPercentOfTheLength() throws {
        // A rectangle with one corner cut by a wall at 30° to the others: walls 2, 6.1, 0.95, 7.28 and 4 m, so the cut
        // is 30% of the wall length. The four square walls are turned a little.
        let cut = 6.1
        let corner = Vec2(x: 2, z: 0) + Vec2(x: cos(Double.pi / 6), z: sin(Double.pi / 6)) * cut
        let outline = [Vec2(x: 0, z: 0), Vec2(x: 2, z: 0), corner, Vec2(x: corner.x, z: 4), Vec2(x: 0, z: 4)]
        let turns = [0.4, 0, -0.5, 0.3, -0.2]
        let walls = Polygon(vertices: outline).edges.enumerated().map { index, edge in
            let inset = min(0.1, edge.length / 4)
            let middle = edge.midpoint
            let half = (edge.point(at: edge.length - inset) - middle).rotated(byDegrees: turns[index])
            return WallObservation(
                segment: Segment(a: middle - half, b: middle + half), height: 2.4, sourceIDs: ["w\(index + 1)"])
        }
        for placement in placements {
            let result = try WallLoopBuilder.build(moved(walls, degrees: placement.degrees, offset: placement.offset))
            #expect(result.walls.count == 5)
            #expect(result.squaring.turnedWalls == 4, "\(placement.degrees)°: \(result.squaring)")
            #expect(result.log.contains { $0.subject == "w2" && $0.message.contains("left as measured") })
        }
    }

    @Test func squaringCanBeTurnedOff() throws {
        var tolerances = WallLoopBuilder.Tolerances.standard
        tolerances.squaringAngleDegrees = 0
        let result = try WallLoopBuilder.build(turnedRectangle([1.5, -1, 0.5, -1.8]), tolerances: tolerances)
        #expect(!result.log.contains { $0.message.contains("to square it") })
    }

    @Test func discardsAnObservationThatJoinsNothing() throws {
        var walls = rectangleWalls(start: 0.1, end: 0.1)
        walls.append(observation((2, 1.5), (3, 2.5), "cabinet"))
        let result = try WallLoopBuilder.build(walls)
        expectRectangle(result.outline)
        let entry = try #require(result.log.first { $0.subject == "cabinet" })
        #expect(entry.level == .warning)
        #expect(entry.message.contains("discarded"))
    }
}
