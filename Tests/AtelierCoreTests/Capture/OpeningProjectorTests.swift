import Foundation
import Testing

@testable import AtelierCore

struct OpeningProjectorTests {
    /// A 5 × 4 room, counterclockwise from above: walls run +z, +x, −z and −x, so one of each orientation.
    private let room = try! makeRoom(outline: [
        Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 5, z: 4), Vec2(x: 5, z: 0),
    ]).validated()

    /// A door plane `width` wide and 2 m tall, one vertical edge `inset` meters inside `wall` at `hinge` meters from its
    /// start, standing at `degrees` to the wall's direction (0 runs toward the wall's end, 180 toward its start) and
    /// leaning into the room.
    private func leaf(on wall: Wall, hinge: Double, degrees: Double, width: Double = 0.8, inset: Double = 0.02)
        -> OpeningObservation
    {
        let direction = wall.segment.direction
        let inward = wall.inwardNormal
        let radians = degrees * .pi / 180
        let along = direction * cos(radians) + inward * sin(radians)
        let hingePoint = wall.segment.point(at: hinge) + inward * inset
        let middle = hingePoint + along * (width / 2)
        return OpeningObservation(
            kind: .door, center: (middle.x, 1.0, middle.z), width: width, height: 2.0,
            normal: Vec2(x: along.z, z: -along.x), sourceID: "leaf")
    }

    private func project(_ observation: OpeningObservation) -> (openings: [Opening], log: [ExtractionLog.Entry]) {
        OpeningProjector.project([observation], onto: room.walls)
    }

    /// Below 90° the leaf's projection falls toward the wall's end, so the doorway runs from the hinge toward the end
    /// and the hinge is at the door's start; above 90° the other way round. Near 15° and 165° the leaf faces the wall
    /// within the 20° snapping angle, and is still read as a leaf.
    @Test(arguments: [16.0, 30, 40, 75, 105, 140, 164])
    func placesADoorFromAnOpenLeafOnEveryWall(degrees: Double) throws {
        for wall in room.walls {
            let result = project(leaf(on: wall, hinge: 1.5, degrees: degrees))
            let door = try #require(result.openings.first, "\(wall.id) at \(degrees)°: \(result.log)")
            #expect(result.openings.count == 1)
            #expect(door.kind == .door)
            #expect(door.wallID == wall.id)
            let towardEnd = degrees < 90
            #expect(isClose(door.offset, towardEnd ? 1.5 : 0.7, within: 1e-9), "\(wall.id) at \(degrees)°")
            #expect(isClose(door.width, 0.8, within: 1e-9))
            #expect(isClose(door.sillHeight, 0, within: 1e-9) && isClose(door.height, 2, within: 1e-9))
            #expect(door.swing == nil)
            let warning = try #require(result.log.first { $0.level == .warning && $0.subject == "leaf" })
            #expect(warning.message.contains("open leaf"), "\(warning)")
            #expect(warning.message.contains(wall.id))
            #expect(warning.message.contains(String(format: "%.3f m", door.offset)), "\(warning)")
            #expect(
                warning.message.contains("nearer the wall's \(towardEnd ? "start" : "end") and swings into the room"),
                "\(warning)")
            #expect(warning.message.contains("set the door's style"))
            #expect(warning.message.contains("may not be the door at all"))
            #expect(warning.message.contains("0.800 m wide"), "\(warning)")
            #expect(isClose(warning.value ?? 0, 0.8, within: 1e-9))
        }
    }

    /// A leaf square to the wall projects onto neither side; the doorway is taken to run toward the farther end of the
    /// wall, and the warning says that is a guess.
    @Test func guessesTheSideOfALeafSquareToItsWall() throws {
        let wall = room.walls[1]
        let nearStart = project(leaf(on: wall, hinge: 1.1, degrees: 90))
        let door = try #require(nearStart.openings.first)
        #expect(isClose(door.offset, 1.1, within: 1e-9))
        #expect(door.swing == nil)
        #expect(nearStart.log.contains { $0.message.contains("nearer the wall's start") })
        #expect(nearStart.log.contains { $0.level == .warning && $0.message.contains("guess") })

        let nearEnd = try #require(project(leaf(on: wall, hinge: wall.length - 1.1, degrees: 90)).openings.first)
        #expect(isClose(nearEnd.offset, wall.length - 1.9, within: 1e-9))
        #expect(nearEnd.swing == nil)
    }

    /// A leaf standing outside the room is suggested to swing out, and the door gets no swing.
    @Test func readsALeafOutsideTheRoomAsSwingingOut() throws {
        let wall = room.walls[0]
        var observation = leaf(on: wall, hinge: 1.5, degrees: -40, inset: -0.02)
        observation.sourceID = "outside-leaf"
        let result = project(observation)
        let door = try #require(result.openings.first)
        #expect(door.swing == nil)
        #expect(result.log.contains { $0.message.contains("swings out of the room") })
    }

    /// A closed door, or one open less than 15°, snaps onto its wall as before, with no swing.
    @Test(arguments: [0.0, 10])
    func snapsAClosedDoorAsBefore(degrees: Double) throws {
        let wall = room.walls[2]
        let result = project(leaf(on: wall, hinge: 1.5, degrees: degrees, inset: 0))
        let door = try #require(result.openings.first)
        let centerAlong = 1.5 + 0.4 * cos(degrees * .pi / 180)
        #expect(isClose(door.offset, centerAlong - 0.4, within: 1e-9))
        #expect(door.swing == nil)
        #expect(!result.log.contains { $0.level == .warning })
    }

    /// A door plane whose edges are both far from every wall is still discarded, and the warning says what to do.
    @Test func discardsADoorPlaneFarFromEveryWall() throws {
        let wall = room.walls[0]
        let result = project(leaf(on: wall, hinge: 1.5, degrees: 40, inset: 0.6))
        #expect(result.openings.isEmpty)
        let warning = try #require(result.log.first { $0.level == .warning })
        #expect(warning.message.contains("discarded"))
        #expect(warning.message.contains("close the door and capture again, or add it by hand"), "\(warning)")
    }

    /// The same far-away door plane square to its nearest wall, which it faces but is too far from.
    @Test func discardsADoorPlaneThatFacesAWallTooFarAwayWithTheSameAdvice() throws {
        let wall = room.walls[0]
        let result = project(leaf(on: wall, hinge: 1.5, degrees: 0, inset: 0.6))
        #expect(result.openings.isEmpty)
        let warning = try #require(result.log.first { $0.level == .warning })
        #expect(warning.message.contains("close the door and capture again, or add it by hand"), "\(warning)")
    }

    // MARK: Fragments

    /// A window or door plane in the plane of `wall`, from `from` to `to` meters along it and `bottom` to `top` above
    /// the floor.
    private func flat(
        _ kind: Opening.Kind, _ id: String, on wall: Wall, from: Double, to: Double, bottom: Double, top: Double
    ) -> OpeningObservation {
        let middle = wall.segment.point(at: (from + to) / 2)
        return OpeningObservation(
            kind: kind, center: (middle.x, (bottom + top) / 2, middle.z), width: to - from, height: top - bottom,
            normal: wall.inwardNormal, sourceID: id)
    }

    /// Two fragments of one window that overlap along the wall, or lie closer than 0.10 m, become one window spanning
    /// both along the wall and vertically, whichever arrives first.
    @Test(arguments: [(1.5, false), (1.5, true), (1.65, false), (1.65, true)])
    func mergesFragmentsOfOneWindow(secondStart: Double, largerFirst: Bool) throws {
        let wall = room.walls[1]
        let small = flat(.window, "small", on: wall, from: 1.3, to: 1.6, bottom: 0.9, top: 2.0)
        let large = flat(.window, "large", on: wall, from: secondStart, to: secondStart + 0.5, bottom: 0.6, top: 1.5)
        let result = OpeningProjector.project(largerFirst ? [large, small] : [small, large], onto: room.walls)
        #expect(result.openings.count == 1, "\(result.log)")
        let window = try #require(result.openings.first)
        let width = secondStart + 0.5 - 1.3
        #expect(window.kind == .window && window.wallID == wall.id)
        #expect(isClose(window.offset, 1.3, within: 1e-9) && isClose(window.width, width, within: 1e-9))
        #expect(isClose(window.sillHeight, 0.6, within: 1e-9) && isClose(window.height, 1.4, within: 1e-9))
        let warning = try #require(result.log.first { $0.level == .warning && $0.message.contains("merged") })
        #expect(warning.message.contains("small") && warning.message.contains("large"), "\(warning)")
        #expect(
            warning.message.contains(String(format: "%.3f m wide", width))
                && warning.message.contains("1.400 m tall"), "\(warning)")
        #expect(warning.message.contains(wall.id))
        #expect(isClose(warning.value ?? 0, width, within: 1e-9))
    }

    @Test func marksSnappedAndMergedOpeningsDetected() throws {
        let wall = room.walls[2]
        let result = OpeningProjector.project(
            [
                flat(.window, "a", on: wall, from: 1.0, to: 1.5, bottom: 0.9, top: 2.1),
                flat(.window, "b", on: wall, from: 1.55, to: 2.05, bottom: 0.9, top: 2.1),
                flat(.door, "c", on: room.walls[0], from: 1.0, to: 1.9, bottom: 0, top: 2.0),
            ], onto: room.walls)
        #expect(result.openings.count == 2, "\(result.log)")
        #expect(result.openings.allSatisfy { $0.origin == .detected })
    }

    /// A door read from an open leaf is inferred, and so is a door merged from it and an observed fragment.
    @Test func marksADoorFromAnOpenLeafInferredAlsoWhenMerged() throws {
        let wall = room.walls[1]
        let alone = OpeningProjector.project([leaf(on: wall, hinge: 1.5, degrees: 40)], onto: room.walls)
        let door = try #require(alone.openings.first)
        #expect(door.origin == .inferred)

        let fragment = flat(.door, "fragment", on: wall, from: 2.2, to: 2.6, bottom: 0, top: 2.0)
        let merged = OpeningProjector.project(
            [leaf(on: wall, hinge: 1.5, degrees: 40), fragment], onto: room.walls)
        #expect(merged.openings.count == 1, "\(merged.log)")
        #expect(merged.openings.first?.origin == .inferred)
    }

    /// Fragments 0.05 m apart merge; the three pieces of one window merge into one.
    @Test func mergesFragmentsCloserThanTenCentimeters() throws {
        let wall = room.walls[2]
        let result = OpeningProjector.project(
            [
                flat(.window, "a", on: wall, from: 1.0, to: 1.5, bottom: 0.9, top: 2.1),
                flat(.window, "c", on: wall, from: 2.1, to: 2.6, bottom: 0.9, top: 2.1),
                flat(.window, "b", on: wall, from: 1.55, to: 2.05, bottom: 0.9, top: 2.1),
            ], onto: room.walls)
        #expect(result.openings.count == 1, "\(result.log)")
        let window = try #require(result.openings.first)
        #expect(isClose(window.offset, 1.0, within: 1e-9) && isClose(window.width, 1.6, within: 1e-9))
        #expect(result.log.filter { $0.message.contains("merged") }.count == 2)
    }

    /// Two windows 0.20 m apart stay two windows.
    @Test func keepsWindowsTwentyCentimetersApartSeparate() throws {
        let wall = room.walls[2]
        let result = OpeningProjector.project(
            [
                flat(.window, "left", on: wall, from: 1.0, to: 1.8, bottom: 0.9, top: 2.1),
                flat(.window, "right", on: wall, from: 2.0, to: 2.8, bottom: 0.9, top: 2.1),
            ], onto: room.walls)
        #expect(result.openings.count == 2)
        #expect(!result.log.contains { $0.level == .warning })
    }

    /// A door and a window that overlap are not merged: the larger is kept and the other discarded, in either order.
    @Test(arguments: [false, true])
    func keepsTheLargerOfADoorAndAWindowThatOverlap(windowFirst: Bool) throws {
        let wall = room.walls[3]
        let door = flat(.door, "door", on: wall, from: 1.0, to: 1.9, bottom: 0, top: 2.0)
        let window = flat(.window, "window", on: wall, from: 1.7, to: 2.5, bottom: 1.0, top: 2.0)
        let result = OpeningProjector.project(windowFirst ? [window, door] : [door, window], onto: room.walls)
        #expect(result.openings.count == 1)
        #expect(result.openings.first?.kind == .door)
        #expect(isClose(result.openings.first?.width ?? 0, 0.9, within: 1e-9))
        let warning = try #require(result.log.first { $0.level == .warning })
        #expect(warning.subject == "window")
        #expect(warning.message.contains("door") && warning.message.contains("discarded"), "\(warning)")
    }

    /// Two window fragments that merge into a window larger than the door they overlap: the door stays and the window
    /// goes, in every arrival order, with the same result and the same log.
    @Test func keepsADoorOverMergedWindowFragmentsInAnyOrder() throws {
        let wall = room.walls[3]
        let pieces = [
            flat(.door, "door", on: wall, from: 1.0, to: 1.9, bottom: 0, top: 2.0),
            flat(.window, "window-a", on: wall, from: 1.7, to: 2.25, bottom: 1.0, top: 2.0),
            flat(.window, "window-b", on: wall, from: 2.3, to: 3.8, bottom: 1.0, top: 2.0),
        ]
        let orders = [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]]
        let results = orders.map { order in OpeningProjector.project(order.map { pieces[$0] }, onto: room.walls) }
        for result in results {
            #expect(result.openings == results[0].openings)
            #expect(result.log.filter { $0.level == .warning } == results[0].log.filter { $0.level == .warning })
        }
        let openings = results[0].openings
        #expect(openings.count == 1, "\(results[0].log)")
        #expect(openings.first?.kind == .door && isClose(openings.first?.width ?? 0, 0.9, within: 1e-9))
        let dropped = try #require(results[0].log.first { $0.message.contains("discarded") })
        #expect(dropped.message.contains("window") && dropped.message.contains("door"), "\(dropped)")
    }

    /// A leaf whose doorway would run past its wall's end on the side it leans toward runs the other way from the
    /// hinge when that side fits, and the warning says so.
    @Test(arguments: [(0.3, 120.0), (3.7, 30.0)])
    func runsALeafTheOtherWayWhenItsSideDoesNotFit(hinge: Double, degrees: Double) throws {
        let wall = room.walls[0]
        let result = project(leaf(on: wall, hinge: hinge, degrees: degrees))
        let door = try #require(result.openings.first)
        #expect(isClose(door.width, 0.8, within: 1e-9))
        #expect(isClose(door.offset, degrees > 90 ? hinge : hinge - 0.8, within: 1e-9), "\(result.log)")
        #expect(
            result.log.contains {
                $0.message.contains("nearer the wall's \(degrees > 90 ? "start" : "end")")
            })
        #expect(!result.log.contains { $0.message.contains("clipped") && !$0.message.contains("open leaf") })
        #expect(result.log.contains { $0.message.contains("runs the other way from the hinge") })
    }

    /// A leaf hinged near a corner and open a little less than square faces the neighboring wall within the snapping
    /// angle, and reads as a leaf on either wall; the wall its hinge edge lies nearer to wins.
    @Test(arguments: [(false, 72.0), (true, 108.0)])
    func readsALeafNearACornerOnTheWallItHangsFrom(nearEnd: Bool, degrees: Double) throws {
        let wall = room.walls[1]
        let result = project(leaf(on: wall, hinge: nearEnd ? wall.length - 0.1 : 0.1, degrees: degrees))
        let door = try #require(result.openings.first)
        #expect(door.wallID == wall.id, "\(result.log)")
        #expect(result.log.contains { $0.message.contains("open leaf") && $0.message.contains(wall.id) })
    }
}
