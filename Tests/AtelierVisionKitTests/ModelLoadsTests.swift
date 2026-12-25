import AtelierCore
import Foundation
import Testing

@testable import AtelierVisionKit

/// Which model files a scene's pieces need loaded (decision 1634).
struct ModelLoadsTests {
    static let chair = URL(filePath: "/made-up/chair.usdz")
    static let sofa = URL(filePath: "/made-up/sofa.usdz")

    static func piece(_ id: String, _ model: URL?, x: Double = 0) -> PlacedPiece {
        let item = placementItem(id, .diningChair, width: 0.5, depth: 0.5, x: x, z: 0)
        return PlacedPiece(itemID: id, kind: item.kind, size: item.size, pose: ItemPose(item: item), model: model)
    }

    @Test func oneFileIsLoadedOnce() {
        let chairs = (1...6).map { Self.piece("dining-chair-\($0)", Self.chair) }
        let pieces = chairs + [Self.piece("sofa-1", Self.sofa), Self.piece("plant-1", nil)]
        #expect(ModelLoads(for: pieces, loaded: []) == ModelLoads(needed: [Self.chair, Self.sofa], stale: []))
    }

    @Test func aMovedPieceLoadsNothing() {
        let moved = [Self.piece("dining-chair-1", Self.chair, x: 2)]
        #expect(ModelLoads(for: moved, loaded: [Self.chair]) == ModelLoads(needed: [], stale: []))
    }

    @Test func aModelTheSceneNoLongerNamesGoes() {
        let loads = ModelLoads(for: [Self.piece("sofa-1", Self.sofa)], loaded: [Self.chair])
        #expect(loads == ModelLoads(needed: [Self.sofa], stale: [Self.chair]))
    }
}
