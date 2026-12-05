import AtelierCore
import Foundation
import Testing
import USDKit

@testable import AtelierUSD

/// `PieceModelCheck`: a model's bounds in meters, Y up, against a piece's size (decision 312). Every model is made up
/// at run time with USDKit (`TestModels`).
struct PieceModelCheckTests {
    private let harbor = ItemSize(width: 2.134, depth: 0.94, height: 0.838)

    private func isClose(_ a: ItemSize, _ b: ItemSize, within tolerance: Double = 1e-4) -> Bool {
        abs(a.width - b.width) <= tolerance && abs(a.depth - b.depth) <= tolerance
            && abs(a.height - b.height) <= tolerance
    }

    @Test func aModelOfThePiecesSizeIsNotFlagged() throws {
        let model = try TestModels.box(width: 2.134, depth: 0.94, height: 0.838)
        let check = try PieceModelCheck.check(modelAt: model, against: harbor)
        #expect(!check.isFlagged)
        #expect(isClose(check.bounds, harbor))
        #expect(!check.convertedFromZUp)
    }

    @Test func oneCentimeterOffIsNotFlagged() throws {
        let model = try TestModels.box(width: 2.144, depth: 0.95, height: 0.828)
        #expect(!(try PieceModelCheck.check(modelAt: model, against: harbor)).isFlagged)
    }

    @Test func threeCentimetersOffInDepthIsFlagged() throws {
        let model = try TestModels.box(width: 2.134, depth: 0.97, height: 0.838)
        let check = try PieceModelCheck.check(modelAt: model, against: harbor)
        #expect(check.differences.count == 1)
        #expect(check.differences.first?.hasPrefix("depth") == true)
        #expect(check.differences.first?.contains("deeper") == true)
    }

    @Test func aModelInCentimetersIsRead() throws {
        let model = try TestModels.box(width: 2.134, depth: 0.94, height: 0.838, metersPerUnit: 0.01)
        let check = try PieceModelCheck.check(modelAt: model, against: harbor)
        #expect(isClose(check.bounds, harbor))
        #expect(!check.isFlagged)
    }

    @Test func aZUpModelIsTurned() throws {
        let model = try TestModels.box(width: 2.134, depth: 0.94, height: 0.838, upAxis: "Z")
        let check = try PieceModelCheck.check(modelAt: model, against: harbor)
        #expect(check.convertedFromZUp)
        #expect(isClose(check.bounds, harbor))
    }

    @Test func aScaledAndTranslatedModelIsRead() throws {
        let model = try TestModels.box(
            width: 2.134, depth: 0.94, height: 0.838, scale: 2, translate: SIMD3(1, 0.5, -2))
        let check = try PieceModelCheck.check(modelAt: model, against: harbor)
        #expect(isClose(check.bounds, harbor))
        #expect(!check.isFlagged)
    }

    @Test func aModelWithNoMeshIsRefused() throws {
        let stage = USDStage()
        stage.defaultPrim = stage.definePrim(at: USDLayer.Path("/Model"), type: USDToken("Xform"))
        let url = try temporaryDirectory().appendingPathComponent("empty.usdz")
        try stage.exportPackage(to: url)
        #expect(throws: PieceModelError.noMeshes) { try PieceModelCheck.check(modelAt: url, against: harbor) }
    }

    @Test func aFileThatIsNoModelIsUnreadable() throws {
        #expect {
            try PieceModelCheck.check(modelAt: try TestModels.notUSD(), against: harbor)
        } throws: { error in
            guard case PieceModelError.unreadable = error else { return false }
            return true
        }
    }
}
