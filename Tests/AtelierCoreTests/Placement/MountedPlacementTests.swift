import Foundation
import Testing

@testable import AtelierCore

/// `MountedPlacement`, in `living-rect` (4.27 × 4.88 m: `wall-1` along x = 0, `wall-2` along z = 4.88, `wall-3` along
/// x = 4.27, `wall-4` along z = 0) (decision 314).
struct MountedPlacementTests {
    private let room: Room
    private let layout: Layout

    init() throws {
        room = try fixtureCatalog.room("living-rect")
        layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
    }

    @Test func theWallsAreWhereTheTestsSay() {
        #expect(room.walls.map(\.id) == ["wall-1", "wall-2", "wall-3", "wall-4"])
        #expect(room.walls[0].start.x == 0 && room.walls[0].end.x == 0)
        #expect(room.walls[1].start.z == 4.88 && room.walls[1].end.z == 4.88)
    }

    @Test func theNearestWallIsChosen() {
        #expect(MountedPlacement.nearestWall(to: Vec2(x: 1.8, z: 4.8), in: room).id == "wall-2")
        #expect(MountedPlacement.nearestWall(to: Vec2(x: 4.2, z: 1.0), in: room).id == "wall-3")
    }

    @Test func aWallItemHangsOnTheWallFacingTheRoom() {
        let size = ItemSize(width: 0.95, depth: 0.035, height: 0.75)
        let pose = MountedPlacement.onWall(
            room.walls[1], near: Vec2(x: 1.8, z: 4.8), size: size, constants: .standard, in: room)
        #expect(abs(pose.position.x - 1.8) < 1e-9)
        #expect(abs(pose.position.z - 4.8425) < 1e-9)
        #expect(pose.yawDegrees == 180)
        #expect(abs(pose.elevation - 0.925) < 1e-9)
    }

    /// The point is nearer `wall-4`, which is why the wall is passed.
    @Test func aWallItemIsKeptOnItsWall() {
        let size = ItemSize(width: 0.95, depth: 0.035, height: 0.75)
        let pose = MountedPlacement.onWall(
            room.walls[0], near: Vec2(x: 0.3, z: 0.1), size: size, constants: .standard, in: room)
        #expect(abs(pose.position.z - 0.475) < 1e-9)
        #expect(abs(pose.position.x - 0.0375) < 1e-9)
    }

    @Test func theSupportIsTheHighestPieceUnderThePoint() {
        #expect(MountedPlacement.support(at: Vec2(x: 1.4, z: 3.2), among: layout.items)?.id == "coffee-table-1")
        #expect(MountedPlacement.support(at: Vec2(x: 2.0, z: 2.3), among: layout.items) == nil)
        #expect(MountedPlacement.support(at: Vec2(x: 3.2, z: 4.58), among: layout.items)?.id == "table-lamp-1")
    }

    @Test func aHandAddedCeilingLightHangsAtTheIdealDrop() {
        let typical = FurnitureKind.ceilingLight.typicalSize.height
        let low = MountedPlacement.ceilingLight(typicalHeight: typical, ceilingHeight: 2.44, constants: .standard)
        #expect(abs(low.elevation - 2.13) < 1e-9 && abs(low.height - 0.31) < 1e-9)
        let high = MountedPlacement.ceilingLight(typicalHeight: typical, ceilingHeight: 3.0, constants: .standard)
        #expect(abs(high.elevation - 2.13) < 1e-9 && abs(high.height - 0.35) < 1e-9)
        let flush = MountedPlacement.ceilingLight(typicalHeight: typical, ceilingHeight: 2.2, constants: .standard)
        #expect(abs(flush.elevation - 2.1) < 1e-9 && abs(flush.height - 0.1) < 1e-9)
    }
}
