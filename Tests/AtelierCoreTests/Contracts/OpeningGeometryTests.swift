import Testing

@testable import AtelierCore

struct OpeningGeometryTests {
    private func livingRect() throws -> (room: Room, door: Opening) {
        let room = try FixtureCatalog(root: fixturesRoot).room("living-rect")
        let door = try #require(room.openings.first { $0.kind == .door })
        return (room, door)
    }

    @Test func swingSectorRadiusIsTheDoorWidthAndLiesInsideTheRoom() throws {
        let (room, door) = try livingRect()
        let sectors = try #require(door.swingSectors(in: room))
        #expect(sectors.count == 1)
        let sector = try #require(sectors.first)
        #expect(isClose(sector.radius, door.width))
        #expect(abs(sector.sweepDegrees) == 90)
        #expect(room.outlinePolygon.contains(sector.shape(), tolerance: 0.01))
    }

    @Test func swingSectorIsHingedAtTheAnnotatedEnd() throws {
        let (room, door) = try livingRect()
        let span = try #require(door.segment(in: room))
        let hinge = door.swing?.hinge == .nearEnd ? span.b : span.a
        #expect(isClose(try #require(door.swingSectors(in: room)?.first).center, hinge))
    }

    @Test func approachZoneIsWidthByDepthAndInsideTheRoom() throws {
        let (room, door) = try livingRect()
        let zone = try #require(door.approachZone(in: room, depth: 0.76))
        #expect(isClose(zone.area, door.width * 0.76))
        #expect(room.outlinePolygon.contains(zone, tolerance: 0.01))
    }

    @Test func unannotatedHingedDoorYieldsTwoSectors() throws {
        let (room, original) = try livingRect()
        var door = original
        door.swing = nil
        let sectors = try #require(door.swingSectors(in: room))
        #expect(sectors.count == 2)
        let span = try #require(door.segment(in: room))
        #expect(Set(sectors.map(\.center)) == Set([span.a, span.b]))
        for sector in sectors {
            #expect(room.outlinePolygon.contains(sector.shape(), tolerance: 0.01))
        }
    }

    @Test func outwardAndSlidingDoorsHaveNoSwingSector() throws {
        let (room, original) = try livingRect()
        var door = original
        door.swing = DoorSwing(style: .hinged, hinge: .nearStart, direction: .outward)
        #expect(door.swingSectors(in: room) == [])
        door.swing = DoorSwing(style: .sliding, hinge: .nearStart, direction: .inward)
        #expect(door.swingSectors(in: room) == [])
    }

    @Test func segmentInwardNormalAndInteriorPoint() throws {
        let (room, door) = try livingRect()
        let span = try #require(door.segment(in: room))
        #expect(isClose(span.length, door.width))
        let normal = try #require(door.inwardNormal(in: room))
        #expect(isClose(normal.length, 1))
        let interior = try #require(door.interiorPoint(in: room))
        #expect(isClose(interior, span.midpoint + normal * 0.3))
        #expect(room.outlinePolygon.contains(interior))
    }

    @Test func windowsAndPassagesHaveNoSwingSector() throws {
        let room = try FixtureCatalog(root: fixturesRoot).room("living-rect")
        for opening in room.openings where opening.kind != .door {
            #expect(opening.swingSectors(in: room) == [])
        }
    }

    @Test func openingOnAnUnknownWallHasNoGeometry() throws {
        let (room, original) = try livingRect()
        var door = original
        door.wallID = "wall-9"
        #expect(door.segment(in: room) == nil)
        #expect(door.inwardNormal(in: room) == nil)
        #expect(door.swingSectors(in: room) == nil)
        #expect(door.approachZone(in: room, depth: 0.76) == nil)
        #expect(door.interiorPoint(in: room) == nil)
    }
}
