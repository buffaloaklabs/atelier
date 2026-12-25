import AtelierCore
import Foundation
import Testing
import USDKit

@testable import AtelierUSD

/// `LevelsOfDetail`: which candidate is the working model and which the full one (decision 438).
@Suite(.serialized, .usesUSD)
struct LevelsOfDetailTests {
    /// A made-up GLB of one box with `subdivisions` quads a side: 12 × subdivisions² triangles.
    private func box(_ subdivisions: Int, in folder: URL, named name: String) throws -> URL {
        let url = folder.appending(path: name)
        try SyntheticGLB.write([SyntheticPieceModel.chair[0]], subdivisions: subdivisions, to: url)
        return url
    }

    @Test func smallModelIsWorkingAlone() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let prepared = try LevelsOfDetail.prepare(
            candidates: [try box(1, in: folder, named: "a.glb")], workFolder: folder.appending(path: "work"))
        #expect(prepared.full == nil)
        #expect(prepared.workingTriangles == 12)
        #expect(FileManager.default.fileExists(atPath: prepared.working.path))
    }

    @Test func largestIsFullAndLargestSmallIsWorking() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        // 12 × 20² = 4,800; 12 × 60² = 43,200; 12 × 80² = 76,800.
        let candidates = [
            try box(20, in: folder, named: "lod1.glb"), try box(60, in: folder, named: "lod2.glb"),
            try box(80, in: folder, named: "lod3.glb"),
        ]
        let prepared = try LevelsOfDetail.prepare(candidates: candidates, workFolder: folder.appending(path: "work"))
        #expect(prepared.workingTriangles == 43_200)
        #expect(prepared.fullTriangles == 76_800)
        #expect(try ModelStatistics.triangles(modelAt: prepared.working) == 43_200)
        #expect(try prepared.full.map { try ModelStatistics.triangles(modelAt: $0) } == 76_800)
    }

    @Test func noneSmallSimplifiesTheSmallest() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let candidates = [try box(90, in: folder, named: "big.glb"), try box(75, in: folder, named: "smaller.glb")]
        let prepared = try LevelsOfDetail.prepare(candidates: candidates, workFolder: folder.appending(path: "work"))
        #expect(prepared.workingTriangles <= LevelsOfDetail.workingTriangles)
        #expect(prepared.fullTriangles == 12 * 90 * 90)
    }

    /// A generated, textured model through every step the app takes with it, and a captured one through its own: none
    /// of the files made names a file outside itself, now that the check reads every field of a layer (decision 1538).
    @Test func noStepTheAppTakesNamesAFileOutside() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        // Generated: over the working model's limit, so the simplifier writes one too.
        let glb = folder.appending(path: "generated.glb")
        try SyntheticGLB.write(
            [SyntheticPieceModel.chair[0]], subdivisions: 80,
            texture: SyntheticGLB.png(red: 180, green: 90, blue: 40), frontAlongX: true, to: glb)
        let prepared = try LevelsOfDetail.prepare(candidates: [glb], workFolder: folder.appending(path: "work"))
        let full = try #require(prepared.full)
        #expect(prepared.workingTriangles < prepared.fullTriangles ?? 0)
        // Finished: a stool in the look of a generated model, mirrored, its seat and legs baked.
        let stool = folder.appending(path: "stool.usdz")
        try SyntheticFinishModel.write(.leggedStool(.init()), to: stool)
        let finished = try PieceFinisher.finish(
            modelAt: stool,
            request: PieceFinishRequest(
                mirror: true, frontTurnDegrees: 90, upholstery: FabricSwatch.woven(LabColor(l: 80, a: 2, b: 10)),
                legs: LabColor(l: 40, a: 8, b: 18)),
            to: folder.appending(path: "finished.usdz"))
        // Captured: a textured model as Object Capture leaves it.
        let image = folder.appending(path: "texture.png")
        try SyntheticGLB.png(red: 90, green: 120, blue: 60).write(to: image)
        let captured = folder.appending(path: "captured.usdz")
        try SyntheticPieceModel.write(
            SyntheticPieceModel.chair, turnedBy: 90, movedBy: SIMD3(0.35, 0.04, -0.2), texture: image, to: captured)

        for source in [prepared.working, full, finished.url, stool, captured] {
            #expect(PieceModelCheck.outsideReferences(of: source).isEmpty, "\(source.lastPathComponent)")
            // Placed: turned, centered and stood on the floor, as every one is before it is a piece's.
            let placed = folder.appending(path: "placed-\(source.lastPathComponent)")
            _ = try PieceModelNormalizer.write(modelAt: source, turnedBy: 90, to: placed)
            #expect(PieceModelCheck.outsideReferences(of: placed).isEmpty, "\(placed.lastPathComponent)")
            _ = try PieceModelCheck.measurement(modelAt: placed)
        }
    }

    /// A model whose points are all in one place has no size and is refused (decision 516).
    /// A model kept whole because its material reads two sets of coordinates stays over the usual count, and a note
    /// says so (decision 1608); one that is simplified has none.
    @Test func aModelKeptWholeOverTheUsualCountSaysSo() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let glb = folder.appending(path: "dense.glb")
        // 12 × 75² = 67,500.
        try SyntheticGLB.write(
            [SyntheticPieceModel.chair[0]], subdivisions: 75,
            texture: SyntheticGLB.png(red: 120, green: 80, blue: 60), to: glb)
        let plain = try LevelsOfDetail.prepare(candidates: [glb], workFolder: folder.appending(path: "plain"))
        #expect(plain.workingTriangles <= LevelsOfDetail.workingTriangles)
        #expect(!plain.notes.contains { $0.contains("could not be simplified") })

        let root = try ModelConverter.extract(glb, into: folder.appending(path: "extracted"))
        let stage = try USDStage.open(root)
        let mesh = try #require(stage.allDescendants.first { $0.isSchema(USDToken("Mesh")) })
        try readSecondCoordinates(of: mesh, in: stage)
        try stage.save()
        let model = folder.appending(path: "two-sets.usdz")
        try ModelConverter.package(root: root, to: model)
        let kept = try LevelsOfDetail.prepare(candidates: [model], workFolder: folder.appending(path: "kept"))
        #expect(kept.workingTriangles == 67_500)
        #expect(kept.full == nil)
        let note = try #require(kept.notes.first { $0.contains("could not be simplified") })
        #expect(note.contains("67,500 triangles, over the usual 60,000"))
        // However such a model comes to a piece, its measurement counts the triangles, and the sheets say so.
        let check = PieceModelCheck(
            try PieceModelCheck.measurement(modelAt: kept.working),
            against: ItemSize(width: 1, depth: 1, height: 1))
        #expect(check.triangles == 67_500)
        #expect(
            LevelsOfDetail.heavyNote(triangles: check.triangles)
                == "This model has 67,500 triangles, over the usual 60,000. The room may draw slowly in 3D and on "
                + "Vision Pro.")
        #expect(LevelsOfDetail.heavyNote(triangles: LevelsOfDetail.simplifyAbove) == nil)
    }

    @Test func modelWithAllPointsInOnePlaceIsRefused() throws {
        let flat = try TestModels.box(width: 0, depth: 0, height: 0)
        defer { try? FileManager.default.removeItem(at: flat.deletingLastPathComponent()) }
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(throws: ModelConversionError.noExtent) {
            try LevelsOfDetail.prepare(candidates: [flat], workFolder: folder)
        }
    }
}
