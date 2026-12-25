#if os(macOS)
    import AppKit
    import AtelierCore
    import Foundation
    import SceneKit
    import Testing
    import USDKit

    @testable import AtelierUSD

    /// The preview's copy of a model (decision 680): a generated model's texture, named on its material and connected
    /// to the texture's file, is read by SceneKit only once the copy carries it on the texture itself.
    @Suite(.usesUSD)
    struct PieceModelPreviewTests {
        /// The diffuse contents of every material SceneKit reads from the model at `url`.
        private static func diffuseContents(of url: URL) throws -> [Any?] {
            let scene = try SCNScene(url: url, options: nil)
            var contents: [Any?] = []
            scene.rootNode.enumerateHierarchy { node, _ in
                for material in node.geometry?.materials ?? [] { contents.append(material.diffuse.contents) }
            }
            return contents
        }

        private static func isTexture(_ contents: Any?) -> Bool {
            guard let contents, !(contents is NSColor) else { return false }
            return CFGetTypeID(contents as CFTypeRef) != CGColor.typeID
        }

        @Test func sceneKitReadsAGeneratedModelsTextureOnlyThroughThePreview() throws {
            let folder = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: folder) }
            let source = folder.appending(path: "stool.usdz")
            try SyntheticFinishModel.write(.leggedStool(.init()), to: source)
            // As the model is, SceneKit does not follow the material's input: the model draws a plain color.
            let before = try Self.diffuseContents(of: source)
            #expect(!before.isEmpty && !before.contains(where: Self.isTexture))

            let preview = folder.appending(path: "preview.usdz")
            let measured = try PieceModelPreview.write(modelAt: source, to: preview)
            let after = try Self.diffuseContents(of: preview)
            #expect(!after.isEmpty && after.allSatisfy(Self.isTexture))
            // Stood up as the normalizer stands it, the same size.
            let original = try PieceModelCheck.measurement(modelAt: source).bounds
            #expect(abs(measured.bounds.width - original.width) < 0.001)
            #expect(abs(measured.bounds.height - original.height) < 0.001)
        }

        /// A house's copy references the model it scales, so the texture's input is in a referenced layer (decision
        /// 682).
        @Test func aHouseCopyScaledToItsPieceDrawsItsTexture() throws {
            let folder = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: folder) }
            let source = folder.appending(path: "stool.usdz")
            try SyntheticFinishModel.write(.leggedStool(.init()), to: source)
            let bounds = try PieceModelCheck.measurement(modelAt: source).bounds
            let copy = folder.appending(path: "copy.usdz")
            try PieceModelNormalizer.write(
                modelAt: source, turnedBy: 0,
                scaledTo: ItemSize(width: bounds.width * 1.3, depth: bounds.depth * 1.2, height: bounds.height),
                to: copy)
            #expect(!(try Self.diffuseContents(of: copy)).contains(where: Self.isTexture))
            let preview = folder.appending(path: "preview.usdz")
            try PieceModelPreview.write(modelAt: copy, to: preview)
            let after = try Self.diffuseContents(of: preview)
            #expect(!after.isEmpty && after.allSatisfy(Self.isTexture))
        }

        @Test func aTextureWithItsOwnFileIsLeftAlone() throws {
            let folder = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: folder) }
            let image = folder.appending(path: "texture.png")
            try SyntheticGLB.png(red: 120, green: 80, blue: 60).write(to: image)
            let source = folder.appending(path: "chair.usdz")
            try SyntheticPieceModel.write(SyntheticPieceModel.chair, texture: image, to: source)
            let root = try ModelConverter.extract(source, into: folder.appending(path: "layers"))
            #expect(try PieceModelPreview.inlineTextureFiles(layerAt: root) == 0)
            let preview = folder.appending(path: "preview.usdz")
            try PieceModelPreview.write(modelAt: source, to: preview)
            #expect(try Self.diffuseContents(of: preview).allSatisfy(Self.isTexture))
        }
    }
#endif
