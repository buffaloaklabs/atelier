import AtelierCore
import Foundation
import Testing
import USDKit

@testable import AtelierUSD

/// `PieceModelCheck`: a model's bounds in meters, Y up, against a piece's size (decision 312). Every model is made up
/// at run time with USDKit (`TestModels`).
@Suite(.usesUSD)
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

    /// A model referring to files outside its folder is refused, naming each path (decision 315).
    @Test func aModelReferringOutsideIsRefused() throws {
        let (model, root) = try TestModels.referringOutside()
        defer { try? FileManager.default.removeItem(at: root) }
        let outside = TestModels.outsidePaths(root)
        #expect(Set(PieceModelCheck.outsideReferences(of: model)) == Set(outside))
        #expect {
            try PieceModelCheck.check(modelAt: model, against: harbor)
        } throws: { error in
            guard case PieceModelError.referencesOutside(let paths) = error else { return false }
            return Set(paths) == Set(outside)
        }
    }

    @Test func aPackagedModelReferringOnlyInsideItselfIsUsed() throws {
        let model = try TestModels.box(width: 2.134, depth: 0.94, height: 0.838)
        #expect(PieceModelCheck.outsideReferences(of: model).isEmpty)
    }

    /// The check compares a measurement with whatever size it is given, so a kept measurement follows a size edit.
    @Test func aMeasurementIsComparedWithTheSizeGiven() throws {
        let measurement = try PieceModelCheck.measurement(
            modelAt: try TestModels.box(width: 2.134, depth: 0.94, height: 0.838))
        #expect(!PieceModelCheck(measurement, against: harbor).isFlagged)
        var wider = harbor
        wider.width = 2.434
        #expect(PieceModelCheck(measurement, against: wider).differences.first?.hasPrefix("width") == true)
    }
}
