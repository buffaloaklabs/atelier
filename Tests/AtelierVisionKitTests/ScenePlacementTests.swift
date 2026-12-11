import AtelierCore
import DrawingRoomLink
import Foundation
import Testing
import simd

@testable import AtelierVisionKit

/// A received scene's pieces and the room's pose in the world (decision 528).
struct ScenePlacementTests {
    @Test func piecesTakeCoresPoses() throws {
        let scene = try goodScene()
        let pieces = ScenePlacement.pieces(of: scene, modelFiles: [:])
        #expect(pieces.map(\.itemID) == scene.layout.items.map(\.id))
        for (piece, item) in zip(pieces, scene.layout.items) {
            #expect(piece.pose == ItemPose(item: item))
            #expect(piece.size == item.size)
            #expect(piece.kind == item.kind)
            #expect(piece.model == nil)
        }
    }

    @Test func anItemWithAModelNamesItsFile() throws {
        let file = URL(fileURLWithPath: "/tmp/made-up.usdz")
        let pieces = ScenePlacement.pieces(of: try goodScene(), modelFiles: ["armchair-1": file])
        #expect(pieces.first { $0.itemID == "armchair-1" }?.model == file)
        #expect(pieces.filter { $0.model != nil }.count == 1)
    }

    @Test func anchorPoseMapsRoomPointsAsTheTransformDoes() {
        let transforms = [
            AlignmentTransform.identity, AlignmentTransform(yawDegrees: 90, translation: Vec2(x: 1, z: -2)),
            AlignmentTransform(yawDegrees: 33.5, translation: Vec2(x: -4.25, z: 0.7)),
        ]
        let points = [Vec2(x: 0, z: 0), Vec2(x: 1, z: 0), Vec2(x: 0, z: 1), Vec2(x: 3.2, z: -1.7)]
        for transform in transforms {
            let matrix = AnchorPose.matrix(transform, floorHeight: -1.4)
            for point in points {
                let world = matrix * SIMD4(point.x, 0, point.z, 1)
                let expected = transform.apply(point)
                #expect(abs(world.x - expected.x) < 1e-12)
                #expect(abs(world.y - -1.4) < 1e-12)
                #expect(abs(world.z - expected.z) < 1e-12)
            }
        }
    }
}
