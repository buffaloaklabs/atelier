import AtelierCore
import Foundation
import Testing
import USDKit

@testable import AtelierUSD

/// Pieces' models in the export (decision 312): an item whose piece has a model is drawn as the model, scaled to the
/// item's size; everything else as before.
@Suite(.usesUSD)
final class USDExporterPieceTests {
    private let directory: URL

    init() throws {
        directory = try temporaryDirectory()
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func goodWithHarbor() throws -> (Room, Layout) {
        let room = try catalog.room("living-rect")
        var layout = try catalog.layout(room: "living-rect", variant: "good")
        let index = try #require(layout.items.firstIndex { $0.id == "sofa-1" })
        layout.items[index].pieceID = "harbor-sofa"
        layout.items[index].size = ItemSize(width: 2.134, depth: 0.94, height: 0.838)
        return (room, layout)
    }

    private func export(_ room: Room, _ layout: Layout, models: [String: URL]) throws -> (URL, USDExportResult) {
        let url = directory.appendingPathComponent("\(UUID().uuidString).usdz")
        let result = try USDExporter.export(
            room: room, layout: layout, to: url, options: USDExportOptions(pieceModels: models))
        return (url, result)
    }

    /// The flattened text of a USD file, without the line the framework stamps with the file's own path.
    private func flattenedText(of url: URL) throws -> String {
        let stage = try USDStage.open(url)
        let flat = directory.appendingPathComponent("\(UUID().uuidString).flat.usda")
        try stage.exportFlattened(to: flat)
        return try String(contentsOf: flat, encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.contains("Generated from Composed Stage of root layer") }
            .joined(separator: "\n")
    }

    /// A referenced model travels inside the exported package: deleting the model's file leaves its faces in place,
    /// and no absolute path of this machine is left in the stage.
    @Test func aReferencedModelTravelsInThePackage() throws {
        let (room, layout) = try goodWithHarbor()
        let model = try TestModels.box(width: 2.0, depth: 0.9, height: 0.8)
        let (url, _) = try export(room, layout, models: ["harbor-sofa": model])
        try FileManager.default.removeItem(at: model.deletingLastPathComponent())
        let faces = try StageGeometry(url: url).meshFaces(under: USDLayer.Path("/Room/Items/sofa_1"))
        #expect(!faces.isEmpty)
        let text = try flattenedText(of: url)
        #expect(!text.contains("/Users/"))
        #expect(!text.contains(FileManager.default.temporaryDirectory.path))
    }

    @Test func anItemWithAModelIsDrawnAsTheModel() throws {
        let (room, layout) = try goodWithHarbor()
        let model = try TestModels.box(width: 2.0, depth: 0.9, height: 0.8)
        let (url, result) = try export(room, layout, models: ["harbor-sofa": model])
        #expect(result.notes.isEmpty)
        let stage = try USDStage.open(url)
        #expect(stage.prim(at: USDLayer.Path("/Room/Items/sofa_1/Model")).isValid)
        #expect(!stage.prim(at: USDLayer.Path("/Room/Items/sofa_1/Body")).isValid)
        let bounds = try StageGeometry(url: url).bounds(under: USDLayer.Path("/Room/Items/sofa_1"))
        let sofa = try #require(layout.item("sofa-1"))
        // Yaw 180: the footprint is the same box turned, so its axis-aligned bounds are the item's.
        var expected = Bounds3()
        for corner in sofa.footprint.corners {
            expected.add(Point3(x: corner.x, y: 0, z: corner.z))
            expected.add(Point3(x: corner.x, y: sofa.size.height, z: corner.z))
        }
        #expect(bounds.matches(expected, within: 0.01))
    }

    @Test func otherItemsAreUnchanged() throws {
        let (room, layout) = try goodWithHarbor()
        let model = try TestModels.box(width: 2.0, depth: 0.9, height: 0.8)
        let (with, _) = try export(room, layout, models: ["harbor-sofa": model])
        let (without, _) = try export(room, layout, models: [:])
        let a = try StageGeometry(url: with)
        let b = try StageGeometry(url: without)
        for item in layout.items where item.id != "sofa-1" {
            let path = USDLayer.Path("/Room/Items/\(item.id.replacingOccurrences(of: "-", with: "_"))")
            #expect(a.bounds(under: path).matches(b.bounds(under: path), within: 1e-9), "\(item.id)")
        }
    }

    @Test func anUnreadableModelFallsBackToTheBox() throws {
        let (room, layout) = try goodWithHarbor()
        let (url, result) = try export(room, layout, models: ["harbor-sofa": try TestModels.notUSD()])
        #expect(result.notes.count == 1)
        #expect(result.notes.first?.hasPrefix("sofa-1") == true)
        let stage = try USDStage.open(url)
        #expect(stage.prim(at: USDLayer.Path("/Room/Items/sofa_1/Body")).isValid)
    }

    @Test func aModelWithoutADefaultPrimUsesItsFirstRootPrim() throws {
        let (room, layout) = try goodWithHarbor()
        let model = try TestModels.box(width: 2.0, depth: 0.9, height: 0.8, withDefaultPrim: false)
        let (url, result) = try export(room, layout, models: ["harbor-sofa": model])
        #expect(result.notes.count == 1)
        #expect(result.notes.first?.contains("first root prim") == true)
        #expect(!(try StageGeometry(url: url).meshFaces(under: USDLayer.Path("/Room/Items/sofa_1"))).isEmpty)
    }

    /// The export with no models is the export from before pieces existed, saved as flattened text from the branch's
    /// starting point (the plan review's M12).
    @Test func withoutPieceModelsTheExportIsUnchanged() throws {
        let room = try catalog.room("living-rect")
        let layout = try catalog.layout(room: "living-rect", variant: "good")
        let url = directory.appendingPathComponent("plain.usdz")
        try USDExporter.export(room: room, layout: layout, to: url)
        let saved = try #require(
            Bundle.module.url(forResource: "living-rect-good", withExtension: "usda", subdirectory: "Resources"))
        #expect(try flattenedText(of: url) == String(contentsOf: saved, encoding: .utf8))
    }

    /// A model referring outside its folder is drawn as the box, with the reason, and the package carries nothing of
    /// it: only the root layer (decision 315).
    @Test func aModelReferringOutsideIsDrawnAsABoxAndNothingOutsideIsPackaged() throws {
        let (room, layout) = try goodWithHarbor()
        let (model, root) = try TestModels.referringOutside()
        defer { try? FileManager.default.removeItem(at: root) }
        let (url, result) = try export(room, layout, models: ["harbor-sofa": model])
        #expect(result.notes.count == 1)
        #expect(result.notes.first?.contains("refers to files outside it") == true)
        let stage = try USDStage.open(url)
        #expect(stage.prim(at: USDLayer.Path("/Room/Items/sofa_1/Body")).isValid)
        #expect(!stage.prim(at: USDLayer.Path("/Room/Items/sofa_1/Model")).isValid)
        let entries = try packageEntries(url)
        #expect(entries.count == 1, "\(entries)")
        #expect(entries.allSatisfy { $0.hasSuffix(".usdc") || $0.hasSuffix(".usda") })
    }

    /// A model of the catalog's own kind travels as one nested package beside the root layer, and nothing else.
    @Test func aCleanModelPackagesOnlyItself() throws {
        let (room, layout) = try goodWithHarbor()
        let (url, _) = try export(
            room, layout, models: ["harbor-sofa": try TestModels.box(width: 2, depth: 0.9, height: 0.8)])
        let entries = try packageEntries(url)
        #expect(entries.count == 2, "\(entries)")
        #expect(entries.contains { $0.hasSuffix("/model.usdz") })
    }

    /// The names inside a USDZ, which is a zip archive, through `unzip -Z1`.
    private func packageEntries(_ url: URL) throws -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-Z1", url.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        // USD may be starting in another test, and its start writes the environment a launch reads (decision 651).
        USDEnvironment.prepare()
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    }
}
