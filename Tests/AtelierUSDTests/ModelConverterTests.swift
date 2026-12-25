import AtelierCore
import Foundation
import Testing

@testable import AtelierUSD

/// GLB and USDZ through Apple's USD tools, over made-up models (decision 437).
@Suite(.serialized, .usesUSD)
struct ModelConverterTests {
    @Test func convertsATexturedGLB() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let glb = folder.appending(path: "chair.glb")
        try SyntheticGLB.write(
            SyntheticPieceModel.chair, texture: SyntheticGLB.png(red: 180, green: 90, blue: 40), to: glb)
        let usdz = folder.appending(path: "chair.usdz")
        try ModelConverter.convert(glb, to: usdz)
        let measured = try PieceModelCheck.measurement(modelAt: usdz).bounds
        #expect(abs(measured.width - 0.60) < 0.001)
        #expect(abs(measured.depth - 0.65) < 0.001)
        #expect(abs(measured.height - 0.80) < 0.001)
        #expect(PieceModelCheck.outsideReferences(of: usdz).isEmpty)
        #expect(try ModelStatistics.triangles(modelAt: usdz) == 8 * 12)
    }

    @Test func convertsAUSDZThroughTheSamePath() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appending(path: "source.usdz")
        try SyntheticPieceModel.write(SyntheticPieceModel.sectional, to: source)
        // Named as anything: the first bytes decide.
        let renamed = folder.appending(path: "download.bin")
        try FileManager.default.moveItem(at: source, to: renamed)
        let usdz = folder.appending(path: "converted.usdz")
        try ModelConverter.convert(renamed, to: usdz)
        let measured = try PieceModelCheck.measurement(modelAt: usdz).bounds
        #expect(abs(measured.width - 2.4) < 0.001)
        #expect(abs(measured.depth - 1.6) < 0.001)
    }

    @Test func refusesAGLBWithAnOutsideImage() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let glb = folder.appending(path: "hostile.glb")
        try SyntheticGLB.write(
            SyntheticPieceModel.chair, externalImageURI: "https://cdn.example.com/x.png", to: glb)
        let usdz = folder.appending(path: "hostile.usdz")
        do {
            try ModelConverter.convert(glb, to: usdz)
            // A converter that drops the outside image entirely is also safe: nothing outside is referenced.
            #expect(PieceModelCheck.outsideReferences(of: usdz).isEmpty)
        } catch {
            switch error {
            case .referencesOutside, .toolFailed, .checkFailed: break
            default: Issue.record("unexpected \(error)")
            }
            #expect(!FileManager.default.fileExists(atPath: usdz.path))
        }
    }

    @Test func refusesANonZipUSDZ() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let text = folder.appending(path: "model.usdz")
        try Data("not a model at all".utf8).write(to: text)
        #expect(throws: ModelConversionError.notAModel) {
            try ModelConverter.convert(text, to: folder.appending(path: "out.usdz"))
        }
    }

    @Test func countsTriangles() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let box = [SyntheticPieceModel.Box(min: SIMD3(-0.5, 0, -0.5), max: SIMD3(0.5, 1, 0.5), color: SIMD3(1, 1, 1))]
        let glb = folder.appending(path: "box.glb")
        try SyntheticGLB.write(box, to: glb)
        let usdz = folder.appending(path: "box.usdz")
        try ModelConverter.convert(glb, to: usdz)
        #expect(try ModelStatistics.triangles(modelAt: usdz) == 12)
        let dense = folder.appending(path: "dense.glb")
        try SyntheticGLB.write(box, subdivisions: 10, to: dense)
        let denseUSDZ = folder.appending(path: "dense.usdz")
        try ModelConverter.convert(dense, to: denseUSDZ)
        #expect(
            try ModelStatistics.triangles(modelAt: denseUSDZ) == SyntheticGLB.triangleCount(boxes: 1, subdivisions: 10))
    }

    /// A USDZ's root layer is its first zip entry, read from the first local file header (the review's M9).
    @Test func readsTheFirstZipEntrysName() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let header = folder.appending(path: "made-up.usdz")
        var bytes: [UInt8] = [0x50, 0x4B, 0x03, 0x04] + [UInt8](repeating: 0, count: 22) + [6, 0, 0, 0]
        bytes += Array("z.usda".utf8)
        try Data(bytes).write(to: header)
        #expect(ModelConverter.firstZipEntryName(of: header) == "z.usda")
        try Data("not a zip".utf8).write(to: header)
        #expect(ModelConverter.firstZipEntryName(of: header) == nil)
    }

    @Test func pathsAreShortenedInErrors() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let folder = home.appending(path: "Made-Up/work")
        let text = ModelConverter.shortened(
            "could not read \(folder.path)/model.glb in \(home.path)/x", names: [folder])
        #expect(text == "could not read model.glb in ~" + "/x")
    }
}
