import Foundation
import Testing

@testable import AtelierCore

/// Plan walls slid onto the walls a headset sees, and the paint's panels a depth in front of them (decision 841).
struct WallSnapTests {
    static let truth = AlignmentTransform(yawDegrees: 30, translation: Vec2(x: 2, z: -1))

    private func room(_ name: String) throws -> Room {
        try FixtureCatalog(root: fixturesRoot).room(name).validated()
    }

    /// The whole of `wallID` as the headset would see it, moved `inward` meters into the room, `length` long (the
    /// whole wall when nil) about its middle, turned `degrees`, and reversed when asked.
    private func seen(
        _ wallID: String, in room: Room, inward: Double = 0, length: Double? = nil, degrees: Double = 0,
        reversed: Bool = false
    ) throws -> DetectedWall {
        let wall = try #require(room.wall(wallID))
        let middle = wall.segment.midpoint + wall.inwardNormal * inward
        let half = wall.segment.direction.rotated(byDegrees: degrees) * ((length ?? wall.length) / 2)
        let segment =
            reversed ? Segment(a: middle + half, b: middle - half) : Segment(a: middle - half, b: middle + half)
        return DetectedWall(segment: Self.truth.apply(segment))
    }

    private func all(_ room: Room, except: Set<String> = []) throws -> [DetectedWall] {
        try room.walls.filter { !except.contains($0.id) }.map { try seen($0.id, in: room) }
    }

    @Test(arguments: ["living-rect", "living-l-shaped"])
    func exactWallsSlideNothing(name: String) throws {
        let room = try room(name)
        let snaps = WallSnap.snap(room: room, transform: Self.truth, detected: try all(room))
        #expect(snaps.map(\.wallID) == room.walls.map(\.id))
        for snap in snaps {
            #expect(snap.snapped)
            #expect(abs(snap.slide) < 1e-9)
        }
    }

    @Test func aWallEightCentimetersInIsFollowed() throws {
        let room = try room("living-rect")
        var detected = try all(room, except: ["wall-2"])
        let inward = WallSnap.snap(
            room: room, transform: Self.truth, detected: detected + [try seen("wall-2", in: room, inward: 0.08)])
        #expect(isClose(try #require(inward.first { $0.wallID == "wall-2" }).slide, 0.08))
        detected.append(try seen("wall-2", in: room, inward: -0.08))
        let outward = WallSnap.snap(room: room, transform: Self.truth, detected: detected)
        #expect(isClose(try #require(outward.first { $0.wallID == "wall-2" }).slide, -0.08))
    }

    @Test func aWallTwentyCentimetersOffIsNotSnapped() throws {
        let room = try room("living-rect")
        let detected = try all(room, except: ["wall-2"]) + [try seen("wall-2", in: room, inward: 0.20)]
        let snap = try #require(
            WallSnap.snap(room: room, transform: Self.truth, detected: detected).first { $0.wallID == "wall-2" })
        #expect(snap == SnappedWall(wallID: "wall-2", slide: 0, snapped: false))
    }

    @Test func aBookcaseFrontIsNeverTheWall() throws {
        let room = try room("living-rect")
        let detected = try all(room, except: ["wall-2"]) + [try seen("wall-2", in: room, inward: 0.30, length: 1.8)]
        let snap = try #require(
            WallSnap.snap(room: room, transform: Self.truth, detected: detected).first { $0.wallID == "wall-2" })
        #expect(!snap.snapped)
        #expect(snap.slide == 0)
        // Seen beside the real wall, the bookcase is still not taken for it.
        let both = detected + [try seen("wall-2", in: room, length: 0.6)]
        let wall = try #require(
            WallSnap.snap(room: room, transform: Self.truth, detected: both).first { $0.wallID == "wall-2" })
        #expect(wall.snapped)
        #expect(abs(wall.slide) < 1e-9)
    }

    @Test func halfAMeterSeenAboveASofaIsEnough() throws {
        let room = try room("living-rect")
        func snap(_ wall: DetectedWall) -> SnappedWall? {
            WallSnap.snap(room: room, transform: Self.truth, detected: [wall]).first { $0.wallID == "wall-2" }
        }
        #expect(snap(try seen("wall-2", in: room, inward: 0.05, length: 0.5))?.snapped == true)
        #expect(snap(try seen("wall-2", in: room, inward: 0.05, length: 0.4))?.snapped == false)
        #expect(snap(try seen("wall-2", in: room, inward: 0.05, length: 1, degrees: 4))?.snapped == false)
        #expect(snap(try seen("wall-2", in: room, inward: 0.05, length: 1, degrees: 2.5))?.snapped == true)
        let reversed = snap(try seen("wall-2", in: room, inward: 0.05, length: 1, reversed: true))
        #expect(reversed?.snapped == true)
        #expect(isClose(reversed?.slide ?? 0, 0.05))
    }

    @Test func theLongestOverlapWins() throws {
        let room = try room("living-rect")
        let detected = [
            try seen("wall-2", in: room, inward: 0.04, length: 0.8),
            try seen("wall-2", in: room, inward: -0.02, length: 2.0),
        ]
        let snap = try #require(
            WallSnap.snap(room: room, transform: Self.truth, detected: detected).first { $0.wallID == "wall-2" })
        #expect(isClose(snap.slide, -0.02))
    }

    @Test func aWallNeverSeenKeepsThePlan() throws {
        let room = try room("living-rect")
        let snaps = WallSnap.snap(room: room, transform: Self.truth, detected: try all(room, except: ["wall-3"]))
        #expect(snaps.first { $0.wallID == "wall-3" } == SnappedWall(wallID: "wall-3", slide: 0, snapped: false))
        #expect(snaps.filter(\.snapped).count == 3)
    }

    @Test func aSnapWithinACentimeterIsHeld() throws {
        let room = try room("living-rect")
        let previous = [SnappedWall(wallID: "wall-2", slide: 0.050, snapped: true)]
        func slide(_ inward: Double) throws -> Double? {
            WallSnap.snap(
                room: room, transform: Self.truth, detected: [try seen("wall-2", in: room, inward: inward)],
                previous: previous
            ).first { $0.wallID == "wall-2" }?.slide
        }
        #expect(try slide(0.057) == 0.050)
        #expect(isClose(try #require(try slide(0.065)), 0.065))
    }

    /// Where two panels' lines meet, from the panels' own ends.
    private func expectMeets(_ panels: [WallPanel], sourceLocation: SourceLocation = #_sourceLocation) {
        for (index, panel) in panels.enumerated() {
            let next = panels[(index + 1) % panels.count]
            let end = panel.origin + panel.direction * panel.along.upperBound
            let start = next.origin + next.direction * next.along.lowerBound
            #expect(isClose(end, start, within: 1e-9), "\(panel.wallID)", sourceLocation: sourceLocation)
        }
    }

    @Test(arguments: ["living-rect", "living-l-shaped"])
    func panelsMeetInTheCorners(name: String) throws {
        let room = try room(name)
        let snaps = room.walls.map { SnappedWall(wallID: $0.id, slide: 0, snapped: true) }
        let panels = WallSnap.panels(snaps, room: room, depth: 0.06)
        #expect(panels.map(\.wallID) == room.walls.map(\.id))
        expectMeets(panels)
        for (index, panel) in panels.enumerated() {
            let wall = room.walls[index]
            let next = room.walls[(index + 1) % room.walls.count]
            let end = panel.origin + panel.direction * panel.along.upperBound
            #expect(isClose((end - wall.start).dot(wall.inwardNormal), 0.06))
            #expect(isClose((end - next.start).dot(next.inwardNormal), 0.06))
            let middle = panel.origin + panel.direction * ((panel.along.lowerBound + panel.along.upperBound) / 2)
            #expect(room.outlinePolygon.contains(middle), "\(panel.wallID)")
        }
        if name == "living-l-shaped" {
            // The reflex corner: the panels run past the plan's corner to meet.
            let reflex = zip(panels, room.walls).contains { panel, wall in panel.along.upperBound > wall.length + 0.05 }
            #expect(reflex)
        }
    }

    @Test func anUnevenSnapStillMeets() throws {
        let room = try room("living-rect")
        let snaps = room.walls.map { SnappedWall(wallID: $0.id, slide: $0.id == "wall-2" ? 0.08 : 0, snapped: true) }
        let panels = WallSnap.panels(snaps, room: room, depth: 0.06)
        expectMeets(panels)
        let plain = WallSnap.panels(
            room.walls.map { SnappedWall(wallID: $0.id, slide: 0, snapped: true) }, room: room, depth: 0.06)
        #expect(isClose(panels[0].along.upperBound, plain[0].along.upperBound - 0.08))
        #expect(isClose(panels[2].along.lowerBound, plain[2].along.lowerBound + 0.08))
    }

    @Test func nearlyParallelNeighborsKeepThePlansEnd() throws {
        let bend = 2 * tan(10 * Double.pi / 180)
        let room = try makeRoom(outline: [
            Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 2, z: 4), Vec2(x: 4, z: 4 - bend), Vec2(x: 4, z: 0),
        ]).validated()
        let snaps = room.walls.map { SnappedWall(wallID: $0.id, slide: 0.05, snapped: true) }
        let panels = WallSnap.panels(snaps, room: room, depth: 0.06)
        for (panel, wall) in zip(panels, room.walls) {
            #expect(panel.along.lowerBound.isFinite && panel.along.upperBound.isFinite)
            #expect(abs(panel.along.lowerBound) <= 0.3)
            #expect(abs(panel.along.upperBound - wall.length) <= 0.3)
        }
        let bent = try #require(panels.firstIndex { $0.wallID == room.walls[1].id })
        #expect(isClose(panels[bent].along.upperBound, room.walls[1].length))
    }
}
