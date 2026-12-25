import AtelierCore
import Foundation
import Testing
import USDKit

@testable import AtelierUSD

/// A fixed feature drawn from its elevation up, in its body's finish (decision 1369). Every file is read back with
/// USDKit.
@Suite(.usesUSD)
final class USDExporterCabinetryTests {
    private let directory: URL

    init() throws {
        directory = try temporaryDirectory()
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    static let green = SurfaceFinish(kind: .paint, color: LabColor(l: 55, a: -20, b: 15), source: .hex)

    private func export(_ room: Room, options: USDExportOptions = .standard) throws -> (URL, USDStage, [String]) {
        let url = directory.appendingPathComponent("\(UUID().uuidString).usdz")
        let result = try USDExporter.export(room: room, layout: nil, to: url, options: options)
        return (url, try USDStage.open(url), result.notes)
    }

    /// The lowest and highest y of a feature's mesh.
    private func heights(_ stage: USDStage, _ feature: String) throws -> (low: Double, high: Double) {
        let ys = try faces(stage, "/Room/Features/\(feature)").points.joined().map(\.y)
        return (try #require(ys.min()), try #require(ys.max()))
    }

    private func has(_ stage: USDStage, _ material: String) -> Bool {
        stage.prim(at: USDLayer.Path("/Room/Looks/\(material)")).isValid
    }

    private func expectLook(_ stage: USDStage, _ material: String, of finish: SurfaceFinish) throws {
        let surface = stage.prim(at: USDLayer.Path("/Room/Looks/\(material)/Surface"))
        // Reading an attribute of a missing prim ends the process.
        try #require(surface.isValid, "\(material)")
        let color: USDValue.Vec3f = try #require(surface.attribute(named: USDToken("inputs:diffuseColor")).value())
        let linear = finish.shownColor.linearSRGB
        #expect(abs(Double(color.x) - linear.red) < 1e-6)
        #expect(abs(Double(color.y) - linear.green) < 1e-6)
        #expect(abs(Double(color.z) - linear.blue) < 1e-6)
        let roughness: Float = try #require(surface.attribute(named: USDToken("inputs:roughness")).value())
        #expect(abs(Double(roughness) - finish.kind.roughness) < 1e-6)
        let opacity: Float = try #require(surface.attribute(named: USDToken("inputs:opacity")).value())
        #expect(opacity == 1)
    }

    @Test func aWallCabinetsBoxStartsAtItsElevation() throws {
        let (_, stage, _) = try export(try catalog.room("dining-cabinets"))
        let hung = try heights(stage, "wallCabinet_2")
        #expect(abs(hung.low - 1.372) < 1e-5)
        #expect(abs(hung.high - 2.134) < 1e-5)
        let standing = try heights(stage, "baseCabinet_1")
        #expect(standing.low == 0)
        #expect(abs(standing.high - 0.914) < 1e-5)
    }

    @Test func aFinishedFeatureIsBoundToItsFinishsColor() throws {
        let room = try catalog.room("dining-cabinets")
        let (url, stage, notes) = try export(room, options: USDExportOptions(wallOpacity: 0.4))
        #expect(notes.isEmpty)
        #expect(binding(stage, "/Room/Features/baseCabinet_1") == "/Room/Looks/FeatureFinish")
        #expect(binding(stage, "/Room/Features/island_1") == "/Room/Looks/FeatureFinish_2")
        try expectLook(stage, "FeatureFinish", of: try #require(room.fixedFeature("baseCabinet-1")?.bodyFinish))
        try expectLook(stage, "FeatureFinish_2", of: try #require(room.fixedFeature("island-1")?.bodyFinish))
        let result = try ModelConverter.run(
            "usdchecker", ["--arkit", url.path], in: directory, names: [url], allowFailure: true)
        #expect(result.status == 0, "\(result.output)")
    }

    @Test func featuresWithOneFinishShareOneMaterial() throws {
        let (_, stage, _) = try export(try catalog.room("dining-cabinets"))
        for index in 1...4 {
            #expect(binding(stage, "/Room/Features/baseCabinet_\(index)") == "/Room/Looks/FeatureFinish")
        }
        #expect(!has(stage, "FeatureFinish_3"))
    }

    @Test func anUnfinishedFeatureKeepsTheNeutralMaterial() throws {
        var room = try catalog.room("dining-cabinets")
        let (_, stage, _) = try export(room)
        for feature in ["wallCabinet_1", "tallCabinet_1"] {
            #expect(binding(stage, "/Room/Features/\(feature)") == "/Room/Looks/Feature")
        }
        #expect(has(stage, "Feature"))
        // A counter's finish is not drawn.
        let tall = try #require(room.fixedFeatures.firstIndex { $0.id == "tallCabinet-1" })
        room.fixedFeatures[tall].counterFinish = Self.green
        let (_, counter, _) = try export(room)
        #expect(binding(counter, "/Room/Features/tallCabinet_1") == "/Room/Looks/Feature")
        #expect(!has(counter, "FeatureFinish_3"))
        // With every feature finished, nothing uses the neutral material.
        for index in room.fixedFeatures.indices { room.fixedFeatures[index].bodyFinish = Self.green }
        let (_, finished, _) = try export(room)
        #expect(!has(finished, "Feature"))
        #expect(has(finished, "FeatureFinish"))
        #expect(!has(finished, "FeatureFinish_2"))
    }

    @Test func aRoomWithTodaysFeaturesExportsAsBefore() throws {
        var checked = 0
        for name in catalog.rooms() {
            let room = try catalog.room(name).validated()
            guard !room.allFixedFeatures.contains(where: \.needsCabinetryVersion) else { continue }
            let (_, stage, notes) = try export(room)
            #expect(notes.isEmpty)
            #expect(has(stage, "Feature") == !room.fixedFeatures.isEmpty, "\(name)")
            #expect(!has(stage, "FeatureFinish"), "\(name)")
            for (feature, prim) in zip(room.fixedFeatures, USDNames.primNames(for: room.fixedFeatures.map(\.id))) {
                #expect(binding(stage, "/Room/Features/\(prim)") == "/Room/Looks/Feature")
                var box = MeshData()
                box.addPrism(Prism(feature.footprint, bottom: 0, top: feature.height))
                let points: USDArray<USDValue.Vec3f> = try #require(
                    stage.prim(at: USDLayer.Path("/Room/Features/\(prim)")).attribute(named: USDToken("points"))
                        .value())
                #expect(
                    Array(points) == box.points.map { USDValue.Vec3f(Float($0.x), Float($0.y), Float($0.z)) },
                    "\(name) \(feature.id)")
                checked += 1
            }
        }
        #expect(checked > 0)
    }

    @Test func aTiledFinishIsDrawnInItsColorWithANote() throws {
        let (image, url) = try storedSurfaceImage(in: directory, tile: madeUpTile(width: 0.3, height: 0.3))
        var room = try catalog.room("dining-cabinets")
        for index in room.fixedFeatures.indices { room.fixedFeatures[index].bodyFinish = nil }
        let colored = SurfaceFinish(kind: .tile, color: LabColor(l: 70, a: 2, b: 8), source: .photo, image: image)
        // With no color of its own, it is drawn in its kind's, as a wall's is.
        let imageOnly = SurfaceFinish(kind: .wood, source: .image, image: image)
        room.fixedFeatures[0].bodyFinish = colored
        room.fixedFeatures[1].bodyFinish = imageOnly
        let (_, stage, notes) = try export(room, options: USDExportOptions(imageFiles: [image.fileName: url]))
        #expect(
            notes == [
                "baseCabinet-1: its image is not drawn on a built-in yet.",
                "baseCabinet-2: its image is not drawn on a built-in yet.",
            ])
        try expectLook(stage, "FeatureFinish", of: colored)
        try expectLook(stage, "FeatureFinish_2", of: imageOnly)
        #expect(imageOnly.shownColor == SurfaceKind.wood.defaultColor)
        #expect(!has(stage, "TiledImage"))
        #expect(subsetIndices(stage, "/Room/Features/baseCabinet_1/ImageFaces") == nil)
    }
}
