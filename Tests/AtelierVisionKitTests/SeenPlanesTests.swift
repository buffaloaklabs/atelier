import AtelierCore
import Foundation
import Testing

@testable import AtelierVisionKit

/// The walls and floors ARKit has named so far, over made-up planes (decision 1635).
struct SeenPlanesTests {
    static let wall = DetectedWall(segment: Segment(a: Vec2(x: 0, z: 0), b: Vec2(x: 3, z: 0)))

    @Test func aWallThatTurnsOutToBeSomethingElseIsForgotten() {
        var planes = SeenPlanes()
        let id = UUID()
        planes.saw(id, as: .wall(Self.wall))
        #expect(planes.walls == [Self.wall])
        planes.saw(id, as: .other)
        #expect(planes.walls.isEmpty)
        // One too short to fit a line to is no wall either.
        planes.saw(id, as: .wall(Self.wall))
        planes.saw(id, as: .wall(nil))
        #expect(planes.walls.isEmpty)
    }

    @Test func theFloorIsTheLargestPlaneStillAFloor() {
        var planes = SeenPlanes()
        let (table, floor) = (UUID(), UUID())
        #expect(planes.floorHeight == nil)
        planes.saw(table, as: .floor(area: 4, height: 0.7))
        planes.saw(floor, as: .floor(area: 2, height: 0.01))
        #expect(planes.floorHeight == 0.7)
        planes.saw(table, as: .other)
        #expect(planes.floorHeight == 0.01)
        planes.saw(floor, as: .wall(Self.wall))
        #expect(planes.floorHeight == nil)
        #expect(planes.walls == [Self.wall])
    }

    @Test func aRemovedPlaneIsForgotten() {
        var planes = SeenPlanes()
        let (wall, floor) = (UUID(), UUID())
        planes.saw(wall, as: .wall(Self.wall))
        planes.saw(floor, as: .floor(area: 2, height: 0))
        planes.removed(wall)
        planes.removed(floor)
        #expect(planes.walls.isEmpty)
        #expect(planes.floorHeight == nil)
    }
}
