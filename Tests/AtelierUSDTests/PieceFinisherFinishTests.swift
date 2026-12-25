#if os(macOS)
    import AtelierCore
    import Foundation
    import Testing
    import USDKit
    import simd

    @testable import AtelierUSD

    /// Finishing a made-up stool's model end to end (decision 546): read, split, baked and written into a new file.
    @Suite(.usesUSD)
    struct PieceFinisherFinishTests {
        static let walnut = LabColor(srgbHex: "5D402B")!
        static let oat = LabColor(l: 80, a: 2, b: 10)

        private static func written(_ kind: SyntheticFinishModel.Kind, faceVarying: Bool = false) throws -> (URL, URL) {
            let folder = try temporaryDirectory()
            let url = folder.appending(path: "model.usdz")
            try SyntheticFinishModel.write(kind, faceVarying: faceVarying, to: url)
            return (folder, url)
        }

        private static func request(mirror: Bool = false) -> PieceFinishRequest {
            PieceFinishRequest(
                mirror: mirror, frontTurnDegrees: 0, upholstery: FabricSwatch.woven(oat), legs: walnut)
        }

        @Test func cornerUVsReadAlikeFromVertexAndFaceVaryingPrimvars() throws {
            func read(_ faceVarying: Bool) throws -> PieceFinisher.Target {
                let (folder, url) = try Self.written(.leggedStool(.init()), faceVarying: faceVarying)
                let root = try ModelConverter.extract(url, into: folder.appending(path: "layers"))
                let stage = try USDStage.open(root)
                return try PieceFinisher.target(in: stage, root: root).get()
            }
            let (vertex, faceVarying) = (try read(false), try read(true))
            #expect(vertex.mesh.cornerUVs == faceVarying.mesh.cornerUVs)
            #expect(vertex.mesh.cornerUVs == SyntheticFinishModel.build(.leggedStool(.init())).mesh.cornerUVs)
            #expect(vertex.texture.scale == SIMD2(1, -1) && vertex.texture.translation == SIMD2(0, 1))
        }

        @Test func aFinishedStoolHasWalnutLegsAndTheSwatchsSeat() throws {
            let (folder, url) = try Self.written(.leggedStool(.init()))
            let result = try PieceFinisher.finish(
                modelAt: url, request: Self.request(), to: folder.appending(path: "finished.usdz"))
            #expect(result.recolored == [.upholstery, .legs])
            #expect(PieceModelCheck.outsideReferences(of: result.url).isEmpty)
            // Read the finished texture back through the finished model.
            let root = try ModelConverter.extract(result.url, into: folder.appending(path: "check"))
            let target = try PieceFinisher.target(in: try USDStage.open(root), root: root).get()
            #expect(target.textureURL.lastPathComponent.hasSuffix("-finished.png"))
            let built = SyntheticFinishModel.build(.leggedStool(.init()))
            func meanLab(_ triangles: [Int]) -> SIMD3<Float> {
                var sum = SIMD3<Float>.zero
                for k in triangles {
                    let center =
                        (target.mesh.cornerUVs[k * 3] + target.mesh.cornerUVs[k * 3 + 1]
                            + target.mesh.cornerUVs[k * 3 + 2]) / 3
                    let i = target.texture.index(center)
                    sum += FinishColor.lab(
                        SIMD3(
                            FinishColor.toLinear(Float(target.texture.rgba[i * 4]) / 255),
                            FinishColor.toLinear(Float(target.texture.rgba[i * 4 + 1]) / 255),
                            FinishColor.toLinear(Float(target.texture.rgba[i * 4 + 2]) / 255)))
                }
                return sum / Float(triangles.count)
            }
            #expect(simd_length(meanLab(built.triangles(.leg)) - FinishColor.lab(Self.walnut)) < 3)
            #expect(simd_length(meanLab(built.triangles(.seat)) - FinishColor.lab(Self.oat)) < 4)
        }

        @Test func aModelWithoutABaseColorTextureIsMirroredButNotFinished() throws {
            let (folder, url) = try Self.written(.vertexColorsOnly)
            let result = try PieceFinisher.finish(
                modelAt: url, request: Self.request(mirror: true), to: folder.appending(path: "finished.usdz"))
            #expect(result.mirrored && result.recolored.isEmpty)
            #expect(result.notes == ["The model has no color texture to finish."])
        }

        /// A texture outside the model's folder is neither read nor rewritten (decision 558).
        @Test func aTextureOutsideTheModelIsNotFinished() throws {
            let (folder, url) = try Self.written(.leggedStool(.init()))
            let root = try ModelConverter.extract(url, into: folder.appending(path: "layers"))
            let stage = try USDStage.open(root)
            let target = try PieceFinisher.target(in: stage, root: root).get()
            let outside = folder.appending(path: "outside.png")
            try FileManager.default.copyItem(at: target.textureURL, to: outside)
            stage.attribute(at: target.fileAttribute).setValue(USDLayer.AssetPath("../outside.png"))
            try stage.save()
            guard case .failure(let refusal) = PieceFinisher.target(in: try USDStage.open(root), root: root) else {
                Issue.record("expected a refusal")
                return
            }
            #expect(refusal.sentence == "The model's color texture is outside the model, so it is not finished.")
        }

        @Test func twoMaterialsAreNotFinished() throws {
            let (folder, url) = try Self.written(.twoMaterials)
            let result = try PieceFinisher.finish(
                modelAt: url, request: Self.request(), to: folder.appending(path: "finished.usdz"))
            #expect(result.recolored.isEmpty)
            #expect(result.notes == ["The model has more than one material, so its finishes are not applied."])
        }
    }
#endif
