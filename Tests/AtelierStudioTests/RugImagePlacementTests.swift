import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Where a rug's image lies on the plan (decision 828): its top at the rug's back, its left at the rug's left, turned
/// with the rug and by its own quarter turns.
struct RugImagePlacementTests {
    private func rug(yaw: Double = 0) throws -> (PlacedItem, PlanFrame) {
        let room = try fixtureCatalog.room("living-rect")
        var item = try #require(try fixtureCatalog.layout(room: "living-rect", variant: "good").item("rug-1"))
        item.position = Vec2(x: 2, z: 3)
        item.size = ItemSize(width: 2, depth: 1, height: 0.01)
        item.yawDegrees = yaw
        return (item, PlanFrame(room: room, options: PlanOptions()))
    }

    private func expectNear(_ point: PlanScene.Point, _ room: Vec2, _ frame: PlanFrame) {
        let expected = frame.scenePoint(room)
        #expect(abs(point.x - expected.x) < 1e-6 && abs(point.y - expected.y) < 1e-6, "\(point) is not \(expected)")
    }

    @Test func cornersOfAnUnturnedRug() throws {
        let (item, frame) = try rug()
        let corners = RugImagePlacement.corners(of: item, quarterTurns: 0, in: frame)
        expectNear(corners.topLeft, Vec2(x: 1, z: 2.5), frame)
        expectNear(corners.topRight, Vec2(x: 3, z: 2.5), frame)
        expectNear(corners.bottomLeft, Vec2(x: 1, z: 3.5), frame)
    }

    @Test func oneTurnPutsTheTopLeftAtTheBackRight() throws {
        let (item, frame) = try rug()
        let corners = RugImagePlacement.corners(of: item, quarterTurns: 1, in: frame)
        expectNear(corners.topLeft, Vec2(x: 3, z: 2.5), frame)
        expectNear(corners.topRight, Vec2(x: 3, z: 3.5), frame)
        expectNear(corners.bottomLeft, Vec2(x: 1, z: 2.5), frame)
        // Four turns are none.
        let four = RugImagePlacement.corners(of: item, quarterTurns: 4, in: frame)
        expectNear(four.topLeft, Vec2(x: 1, z: 2.5), frame)
    }

    @Test func aTurnedRugTurnsItsImage() throws {
        let (item, frame) = try rug(yaw: 90)
        let corners = RugImagePlacement.corners(of: item, quarterTurns: 0, in: frame)
        expectNear(corners.topLeft, Vec2(x: 2 - 0.5, z: 3 + 1), frame)
        expectNear(corners.topRight, Vec2(x: 2 - 0.5, z: 3 - 1), frame)
        expectNear(corners.bottomLeft, Vec2(x: 2 + 0.5, z: 3 + 1), frame)
    }
}
