import AtelierCore
import Foundation
import Testing
import USDKit

@testable import AtelierUSD

/// A normalized model scaled per axis to a piece's size (decision 439), over a made-up model in Tripo's frame: front
/// along +x, centered, longest side 1.
@Suite(.serialized, .usesUSD)
struct PieceModelScalingTests {
    private static func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// The made-up chair as Tripo would return it, converted to USDZ.
    private static func tripoChair(in folder: URL) throws -> URL {
        let glb = folder.appending(path: "tripo.glb")
        try SyntheticGLB.write(SyntheticPieceModel.chair, frontAlongX: true, to: glb)
        let usdz = folder.appending(path: "tripo.usdz")
        try ModelConverter.convert(glb, to: usdz)
        return usdz
    }

    @Test func scalesPerAxisToTheSize() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let output = folder.appending(path: "piece.usdz")
        let size = ItemSize(width: 0.84, depth: 0.97, height: 0.82)
        let measurement = try PieceModelNormalizer.write(
            modelAt: try Self.tripoChair(in: folder), turnedBy: 270, scaledTo: size, to: output)
        let measured = try PieceModelCheck.measure(modelAt: output)
        #expect(abs(measured.bounds.width - 0.84) < 0.001)
        #expect(abs(measured.bounds.depth - 0.97) < 0.001)
        #expect(abs(measured.bounds.height - 0.82) < 0.001)
        #expect(abs(measured.min.y) < 0.001)
        #expect(abs(measured.min.x + measured.max.x) < 0.001)
        #expect(abs(measured.min.z + measured.max.z) < 0.001)
        #expect(measurement.bounds == measured.bounds)
        // The chair's back, its highest points, lies toward −z, so its front faces +z.
        let stage = try USDStage.open(output)
        var highest: [Double] = []
        _ = try PieceModelCheck.eachMesh(in: stage, under: USDLayer.Path("/Piece")) { points, _, _ in
            highest += points.filter { $0.y > 0.81 }.map(\.z)
        }
        #expect(!highest.isEmpty && highest.allSatisfy { $0 < 0 })
    }

    /// A size far from the model's own proportions is refused, nothing written; one far from its scale alone is not
    /// (decision 454).
    @Test func aDistortingSizeIsRefused() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chair = try Self.tripoChair(in: folder)
        let output = folder.appending(path: "piece.usdz")
        do {
            _ = try PieceModelNormalizer.write(
                modelAt: chair, turnedBy: 270, scaledTo: ItemSize(width: 2.6, depth: 0.97, height: 0.82), to: output)
            Issue.record("expected the stretch to be refused")
        } catch {
            guard case .distorted(let stretch) = error else {
                Issue.record("expected a distortion, got \(error)")
                return
            }
            #expect(stretch.ratio > PieceModelNormalizer.maximumStretch)
            #expect(error.description.contains("as wide against its"))
        }
        #expect(!FileManager.default.fileExists(atPath: output.path))
        // Ten times the size on every axis keeps the proportions: written.
        _ = try PieceModelNormalizer.write(
            modelAt: chair, turnedBy: 270, scaledTo: ItemSize(width: 8.4, depth: 9.7, height: 8.2), to: output)
        #expect(abs(try PieceModelCheck.measure(modelAt: output).bounds.width - 8.4) < 0.01)
    }

    /// The largest axis scale against the smallest is bounded at 2, the uniform part free (the re-review's R2).
    @Test func stretchIsBoundedLargestAgainstSmallest() {
        #expect(PieceModelNormalizer.stretch(of: SIMD3(1, 1, 1)) == nil)
        #expect(PieceModelNormalizer.stretch(of: SIMD3(100, 100, 100)) == nil)
        #expect(PieceModelNormalizer.stretch(of: SIMD3(1.03, 1, 0.98)) == nil)
        #expect(PieceModelNormalizer.stretch(of: SIMD3(1.9, 1, 1)) == nil)
        // A width and depth swapped on a long sofa: 4.9.
        #expect(PieceModelNormalizer.stretch(of: SIMD3(0.375, 1, 2.67)) != nil)
        // The bench's 60″ × 16″ given to an 84″ × 38″ × 34″ sofa at the sofa's height: depth squashed 2.4 times
        // against height, which a bound against the geometric mean let through. With a bench's 18″ height as well,
        // every axis shrinks and the worst pair is 1.7, within the bound.
        let sofa = SIMD3(84.0, 34, 38)
        #expect(PieceModelNormalizer.stretch(of: SIMD3(60, 34, 16) / sofa)?.ratio ?? 0 > 2.3)
        #expect(PieceModelNormalizer.stretch(of: SIMD3(60, 18, 16) / sofa) == nil)
    }

    @Test func withoutASizeNothingChanges() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appending(path: "chair.usdz")
        try SyntheticPieceModel.write(
            SyntheticPieceModel.chair, turnedBy: 90, movedBy: SIMD3(0.4, 0.05, -0.3), to: source)
        let plain = folder.appending(path: "plain.usdz")
        try PieceModelNormalizer.write(modelAt: source, turnedBy: 270, to: plain)
        let stage = try USDStage.open(plain)
        #expect(!stage.prim(at: USDLayer.Path("/Piece/Turned")).isValid)
        #expect(stage.prim(at: USDLayer.Path("/Piece/Asset")).isValid)
        let measured = try PieceModelCheck.measure(modelAt: plain)
        #expect(abs(measured.bounds.width - 0.6) < 1e-4 && abs(measured.bounds.depth - 0.65) < 1e-4)
    }

    @Test func scaledModelExportsFillingTheItem() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = folder.appending(path: "made-up-chair.usdz")
        let size = ItemSize(width: 0.7, depth: 0.75, height: 0.85)
        try PieceModelNormalizer.write(
            modelAt: try Self.tripoChair(in: folder), turnedBy: 270, scaledTo: size, to: model)
        let room = try catalog.room("living-rect")
        var layout = try catalog.layout(room: "living-rect", variant: "good")
        let index = try #require(layout.items.firstIndex { $0.id == "armchair-1" })
        layout.items[index].pieceID = "made-up-chair"
        layout.items[index].size = size
        let exported = folder.appending(path: "room.usdz")
        let result = try USDExporter.export(
            room: room, layout: layout, to: exported, options: USDExportOptions(pieceModels: ["made-up-chair": model]))
        #expect(result.notes.isEmpty, "\(result.notes)")
        let item = USDLayer.Path("/Room/Items/armchair_1")
        let bounds = try StageGeometry(url: exported).bounds(under: item)
        let chair = try #require(layout.item("armchair-1"))
        var expected = Bounds3()
        for corner in chair.footprint.corners {
            expected.add(Point3(x: corner.x, y: 0, z: corner.z))
            expected.add(Point3(x: corner.x, y: chair.size.height, z: corner.z))
        }
        #expect(bounds.matches(expected, within: 0.01))
    }
}
