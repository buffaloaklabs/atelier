import AtelierCore
import Foundation
import Testing
import USDKit

@testable import AtelierUSD

/// `MeshSimplifier`: a dense made-up model simplified in place, keeping its bounds, materials and UVs (decision 438).
@Suite(.serialized, .usesUSD)
struct MeshSimplifierTests {
    @Test func simplifiesToTheTarget() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let glb = folder.appending(path: "dense.glb")
        // Eight boxes at 37 quads a side: 8 × 6 × 37² × 2, about 131,000 triangles.
        try SyntheticGLB.write(
            SyntheticPieceModel.chair, subdivisions: 37, texture: SyntheticGLB.png(red: 120, green: 80, blue: 60),
            to: glb)
        let root = try ModelConverter.extract(glb, into: folder.appending(path: "extracted"))
        let sourceBounds = try PieceModelCheck.measurement(modelAt: root).bounds
        let result = try MeshSimplifier.simplify(extractedRoot: root, toTriangles: 50_000)
        #expect(result.before == SyntheticGLB.triangleCount(boxes: 8, subdivisions: 37))
        #expect(result.after <= 50_000)
        #expect(result.after > 1_000)
        let usdz = folder.appending(path: "working.usdz")
        try ModelConverter.package(root: root, to: usdz)
        #expect(try ModelStatistics.triangles(modelAt: usdz) == result.after)
        let bounds = try PieceModelCheck.measurement(modelAt: usdz).bounds
        #expect(abs(bounds.width - sourceBounds.width) <= sourceBounds.width * 0.01)
        #expect(abs(bounds.depth - sourceBounds.depth) <= sourceBounds.depth * 0.01)
        #expect(abs(bounds.height - sourceBounds.height) <= sourceBounds.height * 0.01)
        let stage = try USDStage.open(usdz)
        var meshes = 0
        for prim in stage.allDescendants where prim.isSchema(USDToken("Mesh")) {
            meshes += 1
            let st: USDArray<USDValue.Vec2f>? = prim.attribute(named: USDToken("primvars:st")).value()
            let points: USDArray<USDValue.Vec3f>? = prim.attribute(named: USDToken("points")).value()
            #expect(st?.count == points?.count)
            #expect(!prim.relationship(named: USDToken("material:binding")).targets.isEmpty)
        }
        #expect(meshes == 8)
    }

    @Test func keepsUVSeams() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let boxes = [
            SyntheticPieceModel.Box(min: SIMD3(-1, 0, -0.5), max: SIMD3(0, 1, 0.5), color: SIMD3(0.8, 0.2, 0.2)),
            SyntheticPieceModel.Box(min: SIMD3(0, 0, -0.5), max: SIMD3(1, 1, 0.5), color: SIMD3(0.2, 0.2, 0.8)),
        ]
        let glb = folder.appending(path: "pair.glb")
        try SyntheticGLB.write(boxes, subdivisions: 30, texture: SyntheticGLB.png(red: 9, green: 9, blue: 9), to: glb)
        let root = try ModelConverter.extract(glb, into: folder.appending(path: "extracted"))
        _ = try MeshSimplifier.simplify(extractedRoot: root, toTriangles: 2_000)
        let usdz = folder.appending(path: "pair.usdz")
        try ModelConverter.package(root: root, to: usdz)
        let stage = try USDStage.open(usdz)
        var materials: Set<String> = []
        for prim in stage.allDescendants where prim.isSchema(USDToken("Mesh")) {
            let st: USDArray<USDValue.Vec2f>? = prim.attribute(named: USDToken("primvars:st")).value()
            for value in Array(st ?? USDArray([])) {
                #expect((-0.0001...1.0001).contains(value.x) && (-0.0001...1.0001).contains(value.y))
            }
            for target in prim.relationship(named: USDToken("material:binding")).targets {
                materials.insert(target.description)
            }
        }
        #expect(materials.count == 2)
    }

    /// The dense made-up chair extracted, for the tests that change a mesh before simplifying.
    private func denseChair(in folder: URL) throws -> URL {
        let glb = folder.appending(path: "dense.glb")
        try SyntheticGLB.write(
            SyntheticPieceModel.chair, subdivisions: 37, texture: SyntheticGLB.png(red: 120, green: 80, blue: 60),
            to: glb)
        return try ModelConverter.extract(glb, into: folder.appending(path: "extracted"))
    }

    /// A mesh with a `GeomSubset` is kept whole, its faces and subset untouched, and the others simplified within
    /// what is left (decision 457).
    @Test func aMeshWithSubsetsIsKeptWhole() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let root = try denseChair(in: folder)
        let stage = try USDStage.open(root)
        let mesh = try #require(stage.allDescendants.first { $0.isSchema(USDToken("Mesh")) })
        let faces: USDArray<Int32> = try #require(mesh.attribute(named: USDToken("faceVertexIndices")).value())
        let subset = stage.definePrim(
            at: USDLayer.Path(mesh.path.description + "/madeUpSubset"), type: USDToken("GeomSubset"))
        subset.attribute(named: USDToken("indices")).setValue(USDArray([Int32(0), 1, 2]))
        try stage.save()
        let result = try MeshSimplifier.simplify(extractedRoot: root, toTriangles: 50_000)
        #expect(result.keptWhole == 1)
        #expect(result.after <= 50_000)
        let simplified = try USDStage.open(root)
        let kept: USDArray<Int32>? = simplified.prim(at: mesh.path).attribute(named: USDToken("faceVertexIndices"))
            .value()
        #expect(kept.map(Array.init) == Array(faces))
    }

    /// A point that is not a finite number is refused before meshoptimizer sees it (the review's M10).
    @Test func aNonFinitePointIsRefused() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let root = try denseChair(in: folder)
        let stage = try USDStage.open(root)
        let mesh = try #require(stage.allDescendants.first { $0.isSchema(USDToken("Mesh")) })
        var points = Array(try #require(mesh.attribute(named: USDToken("points")).value() as USDArray<USDValue.Vec3f>?))
        points[0] = USDValue.Vec3f(.nan, 0, 0)
        mesh.attribute(named: USDToken("points")).setValue(USDArray(points))
        try stage.save()
        #expect(throws: ModelConversionError.self) {
            _ = try MeshSimplifier.simplify(extractedRoot: root, toTriangles: 50_000)
        }
    }

    @Test func aSmallModelIsLeftAlone() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let glb = folder.appending(path: "box.glb")
        try SyntheticGLB.write([SyntheticPieceModel.chair[0]], to: glb)
        let root = try ModelConverter.extract(glb, into: folder.appending(path: "extracted"))
        let result = try MeshSimplifier.simplify(extractedRoot: root, toTriangles: 50_000)
        #expect(result == SimplificationResult(before: 12, after: 12, relativeError: 0))
    }
}
