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

    /// Decision 1538: each place a layer may name a file besides its references and attributes' defaults.
    @Test(arguments: [
        (
            "a value clip", "", "clips = { dictionary default = { asset[] assetPaths = [@in.usda@, @../out.usda@] } }",
            ""
        ),
        ("a clip manifest", "", "clips = { dictionary default = { asset manifestAssetPath = @../out.usda@ } }", ""),
        (
            "a clip pattern", "",
            "clips = { dictionary default = { string templateAssetPath = \"../out.usda\"\nstring primPath = \"/A\" } }",
            ""
        ),
        ("an animated asset", "", "", "asset map.timeSamples = { 0: @in.png@, 1: @../out.usda@ }"),
        ("an animated array", "", "", "asset[] maps.timeSamples = { 0: [@in.png@, @../out.usda@] }"),
        ("a prim's assetInfo", "", "assetInfo = { asset identifier = @../out.usda@ }", ""),
        ("an attribute's assetInfo", "", "", "float x = 1 (\nassetInfo = { asset identifier = @../out.usda@ }\n)"),
        ("nested custom data", "", "customData = { dictionary a = { asset b = @../out.usda@ } }", ""),
        (
            "a variant's assetInfo", "", "prepend variantSets = \"look\"",
            "variantSet \"look\" = {\n\"a\" (\nassetInfo = { asset identifier = @../out.usda@ }\n) {\n}\n}"
        ),
        ("the layer's metadata", "customLayerData = { asset thumb = @../out.usda@ }", "", ""),
    ])
    func aFileNamedAnywhereInALayerIsFound(what: String, layer: String, prim: String, body: String) throws {
        let model = try modelLayer(layer: layer, prim: prim, body: body)
        defer { try? FileManager.default.removeItem(at: model.deletingLastPathComponent().deletingLastPathComponent()) }
        #expect(PieceModelCheck.outsideReferences(of: model) == ["../out.usda"], "\(what)")
    }

    /// Strings and files inside the model's folder refuse nothing.
    @Test func textThatLooksLikeAPathIsNotOne() throws {
        let model = try modelLayer(
            layer: "customLayerData = { string mail = \"me@example.com, /you@example.com\" }",
            prim: "doc = \"see @../out.usda@\"\nassetInfo = { asset identifier = @in.usda@\nstring name = \"../out\" }",
            body: "string note = \"@../out.usda@\"")
        defer { try? FileManager.default.removeItem(at: model.deletingLastPathComponent().deletingLastPathComponent()) }
        #expect(PieceModelCheck.outsideReferences(of: model).isEmpty)
    }

    /// A made-up `model.usda` in a folder of its own, with the given layer metadata, prim metadata and prim body.
    private func modelLayer(layer: String, prim: String, body: String) throws -> URL {
        let folder = try temporaryDirectory().appendingPathComponent("models")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let model = folder.appendingPathComponent("model.usda")
        try "#usda 1.0\n(\ndefaultPrim = \"Model\"\n\(layer)\n)\ndef Xform \"Model\" (\n\(prim)\n) {\n\(body)\n}\n"
            .write(to: model, atomically: true, encoding: .utf8)
        // The text parses: a layer that does not open would name nothing.
        _ = try USDLayer.open(model.path)
        return model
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
