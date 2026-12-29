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

    /// A small rug over a larger one lies on it, whether each is drawn as its box or its model, and a rug clear of the
    /// others stays on the floor (decision 1601).
    @Test func aRugOverAnotherLiesOnIt() throws {
        let room = try catalog.room("living-rect")
        var layout = try catalog.layout(room: "living-rect", variant: "good")
        var rug = try #require(layout.item("rug-1"))
        rug.zoneID = nil
        func placed(_ id: String, _ width: Double, _ depth: Double, _ x: Double, _ z: Double, piece: String? = nil)
            -> PlacedItem
        {
            var copy = rug
            copy.id = id
            copy.size = ItemSize(width: width, depth: depth, height: 0.02)
            copy.position = Vec2(x: x, z: z)
            copy.pieceID = piece
            return copy
        }
        layout.items = [
            placed("rug-1", 3, 2, 2, 2), placed("rug-2", 1.5, 1, 2.7, 2.3), placed("rug-3", 1, 0.6, 2.7, 2.3),
            placed("rug-4", 1, 0.6, 1, 4),
        ]
        layout.zones = []
        func tops(_ models: [String: URL] = [:]) throws -> [Double] {
            let geometry = try StageGeometry(url: export(room, layout, models: models).0)
            return (1...4).map { rug in
                let bounds = geometry.bounds(under: USDLayer.Path("/Room/Items/rug_\(rug)"))
                // A box reaches down to the floor, so none of it floats where it overhangs (decision 1607).
                #expect(abs(bounds.min.y) < 1e-6, "rug-\(rug)")
                return bounds.max.y
            }
        }
        let boxes = try tops()
        #expect(zip(boxes, [0.01, 0.012, 0.014, 0.01]).allSatisfy { abs($0 - $1) < 1e-6 }, "\(boxes)")
        // The middle one drawn as a model 2 cm high, the item's own height.
        layout.items[1].pieceID = "made-up-rug"
        let model = try TestModels.box(width: 1.5, depth: 1, height: 0.02)
        let mixed = try tops(["made-up-rug": model])
        #expect(zip(mixed, [0.01, 0.02, 0.022, 0.01]).allSatisfy { abs($0 - $1) < 1e-6 }, "\(mixed)")
        // Over a rug 4 cm high, the model is moved up, and a second copy of it reaches from the floor into it, inside
        // its sides (decision 1783).
        layout.items[0].pieceID = "made-up-thick-rug"
        layout.items[0].size.height = 0.04
        let thick = try TestModels.box(width: 3, depth: 2, height: 0.04)
        let models = ["made-up-rug": model, "made-up-thick-rug": thick]
        let raised = try tops(models)
        #expect(zip(raised, [0.04, 0.042, 0.044, 0.01]).allSatisfy { abs($0 - $1) < 1e-6 }, "\(raised)")
        let geometry = try StageGeometry(url: export(room, layout, models: models).0)
        let upper = geometry.bounds(under: USDLayer.Path("/Room/Items/rug_2/Model"))
        let under = geometry.bounds(under: USDLayer.Path("/Room/Items/rug_2/Underlay"))
        #expect(abs(upper.min.y - 0.022) < 1e-6 && abs(under.min.y) < 1e-6 && abs(under.max.y - 0.032) < 1e-6)
        #expect(under.min.x > upper.min.x && under.max.x < upper.max.x)
        #expect(under.min.z > upper.min.z && under.max.z < upper.max.z)
        // A rug on the floor needs none.
        let stage = try USDStage.open(try export(room, layout, models: models).0)
        #expect(!stage.prim(at: USDLayer.Path("/Room/Items/rug_1/Underlay")).isValid)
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

    /// Items of one piece, and a rug's second copy under it, read their model's file once for the export, and a model
    /// that cannot be drawn is tried once and noted for each item (decision 2039).
    @Test func eachModelFileIsReadOnce() throws {
        let room = try catalog.room("living-rect")
        var layout = try catalog.layout(room: "living-rect", variant: "good")
        layout.items = try ["armchair-1", "sofa-1", "coffee-table-1", "rug-1"].map { try #require(layout.item($0)) }
        layout.items[0].pieceID = "made-up-box"
        layout.items[1].pieceID = "made-up-box"
        layout.items[2].pieceID = "missing"
        layout.items[3].pieceID = "missing"
        let models = [
            "made-up-box": try TestModels.box(width: 2, depth: 0.9, height: 0.8),
            "missing": directory.appendingPathComponent("missing.usdz"),
        ]
        USDWork.begin()
        defer { USDWork.end() }
        let read = ExportedModels()
        var notes: [String] = []
        let stage = try USDExporter.makeStage(
            room: room, layout: layout, options: USDExportOptions(pieceModels: models), notes: &notes, models: read)
        #expect(read.readCount == 2)
        #expect(notes.count == 2)
        for name in ["armchair_1", "sofa_1"] {
            #expect(stage.prim(at: USDLayer.Path("/Room/Items/\(name)/Model/Asset")).isValid)
        }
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
