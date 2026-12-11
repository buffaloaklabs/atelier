import Foundation
import Testing

@testable import AtelierCore

/// One placement of an item and its piece's model, for the exporter and the headset (decision 522).
struct ModelFitTests {
    @Test func fillScalesBoundsToTheItem() throws {
        let fit = try #require(
            ModelFit.fill(
                size: ItemSize(width: 2, depth: 1, height: 0.8), min: SIMD3(-0.5, 0.1, -0.25),
                max: SIMD3(0.5, 0.5, 0.25)))
        #expect(fit.scale == SIMD3(2, 2, 2))
        #expect(fit.translation == SIMD3(0, -0.2, 0))
    }

    @Test func fillCentersAnOffCenterModel() throws {
        let fit = try #require(
            ModelFit.fill(size: ItemSize(width: 1, depth: 1, height: 1), min: SIMD3(1, 0, 2), max: SIMD3(2, 1, 3)))
        #expect(fit.scale == SIMD3(1, 1, 1))
        #expect(fit.translation == SIMD3(-1.5, 0, -2.5))
        // The model's bounds land on the item's box: centered, from y = 0 up.
        let low = fit.scale * SIMD3(1, 0, 2) + fit.translation
        let high = fit.scale * SIMD3(2, 1, 3) + fit.translation
        #expect(low == SIMD3(-0.5, 0, -0.5) && high == SIMD3(0.5, 1, 0.5))
    }

    @Test func flatOrBrokenBoundsAreRefused() {
        let size = ItemSize(width: 1, depth: 1, height: 1)
        let low = SIMD3<Double>(0, 0, 0)
        #expect(ModelFit.fill(size: size, min: low, max: SIMD3(1, 0, 1)) == nil)
        #expect(ModelFit.fill(size: size, min: low, max: SIMD3(0, 1, 1)) == nil)
        #expect(ModelFit.fill(size: size, min: low, max: SIMD3(1, 1, 0)) == nil)
        #expect(ModelFit.fill(size: size, min: SIMD3(1, 1, 1), max: low) == nil)
        #expect(ModelFit.fill(size: size, min: low, max: SIMD3(.nan, 1, 1)) == nil)
        #expect(ModelFit.fill(size: size, min: low, max: SIMD3(1, .infinity, 1)) == nil)
    }

    @Test func itemPoseIsPositionElevationAndYaw() {
        var art = makeItem(id: "art-1", kind: .wallArt, position: Vec2(x: 1.2, z: 0.3), yawDegrees: 270)
        art.elevation = 1.6
        let pose = ItemPose(item: art)
        #expect(pose.translation == SIMD3(1.2, 1.6, 0.3))
        #expect(pose.yawDegrees == 270)
        #expect(pose.boxHeight == art.size.height)
    }

    @Test func aRugIsOneCentimeterHigh() {
        var rug = makeItem(id: "rug-1", kind: .rug)
        rug.size.height = 0.02
        #expect(ItemPose(item: rug).boxHeight == 0.01)
        #expect(ItemPose.rugHeight == 0.01)
    }
}
