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

    /// A part of one triangle, as a small label is, is kept when asked for more than it has (decision 1861).
    @Test func aPartWithFewerTrianglesThanItsTargetIsKept() {
        let single = MeshInput(
            positions: [0, 0, 0, 1, 0, 0, 0, 1, 0], attributes: [Float](repeating: 0, count: 15), indices: [0, 1, 2])
        #expect(single.simplified(toTriangles: 4).indices == [0, 1, 2])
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

    /// The dense chair with every mesh's texture coordinates moved from `st` to `name`, and its materials reading them
    /// there, as some modeling programs write them.
    private func denseChair(coordinatesNamed name: String, in folder: URL) throws -> URL {
        let root = try denseChair(in: folder)
        let stage = try USDStage.open(root)
        for prim in stage.allDescendants {
            if prim.isSchema(USDToken("Mesh")) {
                let st = prim.attribute(named: USDToken("primvars:st"))
                let values: USDArray<USDValue.Vec2f> = try #require(st.value())
                let interpolation: USDToken = try #require(st.metadata(USDToken("interpolation")))
                let named = prim.makeAttribute(
                    named: USDToken("primvars:\(name)"), as: .float2.array, custom: false)
                named.setValue(values)
                try named.setMetadata(USDToken("interpolation"), value: interpolation)
                if prim.hasAttribute(named: USDToken("primvars:st:indices")),
                    let indices: USDArray<Int32> = prim.attribute(named: USDToken("primvars:st:indices")).value()
                {
                    prim.makeAttribute(
                        named: USDToken("primvars:\(name):indices"), as: .int32.array, custom: false
                    ).setValue(indices)
                    _ = prim.attribute(named: USDToken("primvars:st:indices")).clear()
                }
                _ = st.clear()
            } else if prim.hasAttribute(named: USDToken("inputs:varname")) {
                let varname = prim.attribute(named: USDToken("inputs:varname"))
                if varname.typeName == .token { varname.setValue(USDToken(name)) } else { varname.setValue(name) }
            }
        }
        try stage.save()
        return root
    }

    /// Coordinates a material reads under another name than `st` are simplified with their points, seams and all
    /// (decision 1603).
    @Test func coordinatesOfAnotherNameFollowTheirPoints() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let root = try denseChair(coordinatesNamed: "UVMap", in: folder)
        let result = try MeshSimplifier.simplify(extractedRoot: root, toTriangles: 50_000)
        #expect(result.after <= 50_000 && result.keptWhole == 0)
        let stage = try USDStage.open(root)
        for prim in stage.allDescendants where prim.isSchema(USDToken("Mesh")) {
            let points: USDArray<USDValue.Vec3f> = try #require(prim.attribute(named: USDToken("points")).value())
            let map = prim.attribute(named: USDToken("primvars:UVMap"))
            let values: USDArray<USDValue.Vec2f> = try #require(map.value())
            #expect(values.count == points.count)
            let interpolation: USDToken? = map.metadata(USDToken("interpolation"))
            #expect(interpolation?.description == "vertex")
            #expect(Set(values.map { [$0.x, $0.y] }).count > 1)
        }
    }

    /// Values a mesh carries that its material does not read, such as tangents, are dropped with the points they
    /// belonged to, and a value of the whole mesh stays (decision 1603).
    @Test func otherValuesOfTheOldPointsAreCleared() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let root = try denseChair(in: folder)
        let stage = try USDStage.open(root)
        let mesh = try #require(stage.allDescendants.first { $0.isSchema(USDToken("Mesh")) })
        let points: USDArray<USDValue.Vec3f> = try #require(mesh.attribute(named: USDToken("points")).value())
        let counts: USDArray<Int32> = try #require(mesh.attribute(named: USDToken("faceVertexCounts")).value())
        func add(_ name: String, _ count: Int, _ interpolation: String) throws {
            let attribute = mesh.makeAttribute(
                named: USDToken("primvars:\(name)"), as: .float3.array, custom: false)
            attribute.setValue(USDArray([USDValue.Vec3f](repeating: USDValue.Vec3f(1, 0, 0), count: count)))
            try attribute.setMetadata(USDToken("interpolation"), value: USDToken(interpolation))
        }
        try add("tangents", points.count, "vertex")
        try add("perFace", counts.count, "uniform")
        try add("whole", 1, "constant")
        try stage.save()
        _ = try MeshSimplifier.simplify(extractedRoot: root, toTriangles: 50_000)
        // The stage is held: reading a prim after its stage is gone ends the process.
        let reread = try USDStage.open(root)
        func values(_ name: String) -> Int {
            let value: USDArray<USDValue.Vec3f>? = reread.prim(at: mesh.path)
                .attribute(named: USDToken("primvars:\(name)")).value()
            return value?.count ?? 0
        }
        #expect(values("tangents") == 0)
        #expect(values("perFace") == 0)
        #expect(values("whole") == 1)
    }

    /// A material that reads two sets of coordinates, such as one for its occlusion map, needs both, so its mesh is kept
    /// whole (decision 1603).
    @Test func aMeshReadThroughTwoSetsOfCoordinatesIsKeptWhole() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let root = try denseChair(in: folder)
        let stage = try USDStage.open(root)
        let mesh = try #require(stage.allDescendants.first { $0.isSchema(USDToken("Mesh")) })
        let values = try readSecondCoordinates(of: mesh, in: stage)
        try stage.save()
        let result = try MeshSimplifier.simplify(extractedRoot: root, toTriangles: 50_000)
        #expect(result.keptWhole == 1)
        #expect(result.after <= 50_000)
        let reread = try USDStage.open(root)
        let kept: USDArray<USDValue.Vec2f>? = reread.prim(at: mesh.path)
            .attribute(named: USDToken("primvars:st")).value()
        #expect(kept?.count == values.count)
        withExtendedLifetime(reread) {}
    }

    /// Meshes kept whole that pass the target alone leave the others half the share they would have had, never a few
    /// triangles each (decision 1945).
    @Test func largePartsKeptWholeDoNotRuinTheOthers() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let root = try denseChair(in: folder)
        let stage = try USDStage.open(root)
        let paths = stage.allDescendants.filter { $0.isSchema(USDToken("Mesh")) }.map(\.path)
        #expect(paths.count == 8)
        // Four of the eight, about 65,700 triangles, are over the target of 50,000 on their own.
        for path in paths.prefix(4) { try readSecondCoordinates(of: stage.prim(at: path), in: stage) }
        try stage.save()
        let result = try MeshSimplifier.simplify(extractedRoot: root, toTriangles: 50_000)
        #expect(result.keptWhole == 4)
        #expect(result.after <= result.before / 2 + 12_500)
        let reread = try USDStage.open(root)
        for path in paths.dropFirst(4) {
            let counts: USDArray<Int32> = try #require(
                reread.prim(at: path).attribute(named: USDToken("faceVertexCounts")).value())
            // Half of each one's share of 6,250; meshoptimizer may stop a little under it.
            #expect((2_500...3_125).contains(counts.count), "\(path): \(counts.count)")
        }
        withExtendedLifetime(reread) {}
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

/// Gives `mesh` a second set of texture coordinates, `st1`, a copy of its first, and its material a shader that reads
/// it; returns the coordinates.
@discardableResult
func readSecondCoordinates(of mesh: USDPrim, in stage: USDStage) throws -> USDArray<USDValue.Vec2f> {
    let st = mesh.attribute(named: USDToken("primvars:st"))
    let values: USDArray<USDValue.Vec2f> = try #require(st.value())
    let interpolation: USDToken = try #require(st.metadata(USDToken("interpolation")))
    let second = mesh.makeAttribute(named: USDToken("primvars:st1"), as: .float2.array, custom: false)
    second.setValue(values)
    try second.setMetadata(USDToken("interpolation"), value: interpolation)
    let material = try #require(mesh.relationship(named: USDToken("material:binding")).targets.first)
    let reader = stage.definePrim(
        at: USDLayer.Path("\(material)/SecondCoordinates"), type: USDToken("Shader"))
    reader.makeAttribute(named: USDToken("info:id"), as: .token, custom: false, variability: .uniform)
        .setValue(USDToken("UsdPrimvarReader_float2"))
    reader.makeAttribute(named: USDToken("inputs:varname"), as: .string, custom: false).setValue("st1")
    return values
}
