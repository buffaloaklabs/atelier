import AtelierCore
import Foundation
import Testing
import USDKit

@testable import AtelierUSD

/// A model turned, centered and stood on the floor (decision 423), and its shape from above (decision 422), over made-up
/// box models written at test time.
@Suite(.usesUSD)
struct PieceModelNormalizerTests {
    private static func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A made-up chair turned by 90 and moved off center and off the floor, as a capture's frame may leave it.
    private static func capturedChair() throws -> URL {
        let url = try folder().appendingPathComponent("capture.usdz")
        try SyntheticPieceModel.write(
            SyntheticPieceModel.chair, turnedBy: 90, movedBy: SIMD3(0.4, 0.05, -0.3), to: url)
        return url
    }

    @Test func aCapturedModelIsMeasuredWhereItLies() throws {
        let measured = try PieceModelCheck.measure(modelAt: try Self.capturedChair())
        // Turned by 90, the chair's 0.6 m width lies along z and its 0.65 m depth along x.
        #expect(abs(measured.bounds.width - 0.65) < 1e-4)
        #expect(abs(measured.bounds.depth - 0.60) < 1e-4)
        #expect(abs(measured.bounds.height - 0.80) < 1e-4)
        #expect(abs(measured.min.y - 0.05) < 1e-4)
    }

    @Test func aChairsSeatIsReadFromItsModel() throws {
        let url = try Self.folder().appendingPathComponent("chair.usdz")
        try SyntheticPieceModel.write(SyntheticPieceModel.chair, to: url)
        let size = ItemSize(width: 0.6, depth: 0.65, height: 0.8)
        let height = try #require(PieceModelCheck.seatHeight(modelAt: url, kind: .armchair, size: size))
        #expect(abs(height - 0.42) < 1e-4)
        let missing = url.deletingLastPathComponent().appendingPathComponent("none.usdz")
        #expect(PieceModelCheck.seatHeight(modelAt: missing, kind: .armchair, size: size) == nil)
    }

    @Test(arguments: [0.0, 90.0, 270.0, 37.0])
    func aModelIsTurnedCenteredAndStoodOnTheFloor(yaw: Double) throws {
        let source = try Self.capturedChair()
        let output = try Self.folder().appendingPathComponent("piece.usdz")
        let measurement = try PieceModelNormalizer.write(modelAt: source, turnedBy: yaw, to: output)
        let measured = try PieceModelCheck.measure(modelAt: output)
        #expect(abs(measured.min.y) < 1e-4)
        #expect(abs(measured.min.x + measured.max.x) < 1e-4)
        #expect(abs(measured.min.z + measured.max.z) < 1e-4)
        #expect(measured.bounds == measurement.bounds)
        let expected = try PieceModelCheck.shape(modelAt: source).footprint.size(turnedBy: yaw)
        #expect(abs(measured.bounds.width - expected.width) < 1e-4)
        #expect(abs(measured.bounds.depth - expected.depth) < 1e-4)
        #expect(abs(measured.bounds.height - 0.8) < 1e-4)
        #expect(PieceModelCheck.outsideReferences(of: output).isEmpty)
    }

    @Test func aTurnOf270BringsTheFrontBackToPlusZ() throws {
        // The capture turned the chair's front (+z) by 90 to +x; a further 270 brings it back to +z.
        let output = try Self.folder().appendingPathComponent("piece.usdz")
        try PieceModelNormalizer.write(modelAt: try Self.capturedChair(), turnedBy: 270, to: output)
        let shape = try PieceModelCheck.shape(modelAt: output)
        let size = shape.footprint.size(turnedBy: 0)
        #expect(abs(size.width - 0.6) < 1e-4 && abs(size.depth - 0.65) < 1e-4)
        // The back, 0.38 m tall above the seat along −z, so the highest points lie toward −z.
        let stage = try USDStage.open(output)
        var highest: [Double] = []
        _ = try PieceModelCheck.eachMesh(in: stage, under: USDLayer.Path("/Piece")) { points, _, _ in
            highest += points.filter { $0.y > 0.79 }.map(\.z)
        }
        #expect(!highest.isEmpty && highest.allSatisfy { $0 < -0.19 })
    }

    @Test func theShapeFromAboveOutlinesAnLShape() throws {
        let url = try Self.folder().appendingPathComponent("sectional.usdz")
        try SyntheticPieceModel.write(SyntheticPieceModel.sectional, to: url)
        let shape = try PieceModelCheck.shape(modelAt: url)
        let size = ItemSize(width: 2.4, depth: 1.6, height: 0.8)
        let outline = try #require(shape.planOutline(fittedTo: size))
        let polygon = Polygon(vertices: outline)
        #expect(polygon.isSimple && polygon.isCounterclockwiseFromAbove)
        #expect(Piece.outlineProblems(outline, size: size) == [])
        #expect(!polygon.contains(Vec2(x: 0.8, z: 0.5)))
        #expect(polygon.contains(Vec2(x: -0.8, z: 0.5)))
        #expect(abs(polygon.area - (2.4 * 0.9 + 0.9 * 0.7)) < 0.05)
    }

    @Test func anOutlineIsFittedToAPieceOfAnotherSize() throws {
        let url = try Self.folder().appendingPathComponent("chair.usdz")
        try SyntheticPieceModel.write(SyntheticPieceModel.chair, to: url)
        let shape = try PieceModelCheck.shape(modelAt: url)
        let size = ItemSize(width: 1.2, depth: 1.3, height: 0.8)
        let outline = try #require(shape.planOutline(fittedTo: size))
        let box = Polygon(vertices: outline).boundingBox
        #expect(abs(box.width - 1.2) < 1e-6 && abs(box.depth - 1.3) < 1e-6)
    }

    @Test func aModelReferringOutsideIsNotNormalized() throws {
        let (model, _) = try TestModels.referringOutside()
        let output = try Self.folder().appendingPathComponent("piece.usdz")
        #expect(throws: PieceModelNormalizeError.self) {
            try PieceModelNormalizer.write(modelAt: model, turnedBy: 0, to: output)
        }
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }
}
