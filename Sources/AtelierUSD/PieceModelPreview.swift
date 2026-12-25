#if os(macOS)
    import AtelierCore
    import Foundation
    import USDKit

    /// A copy of a model for the placing step's SceneKit preview (decision 680): stood up as `PieceModelNormalizer`
    /// stands it at no turn, with every texture's file written on the texture itself.
    ///
    /// A generated model's material, and a finished one's, names its base color texture as an input on the material
    /// (`inputs:baseColorTexture`) that the `UsdUVTexture`'s `inputs:file` is connected to. RealityKit and Quick Look
    /// follow that connection; SceneKit and Model I/O do not, and draw the model a plain white. The copy carries each
    /// connected file's asset on the texture's own `inputs:file`, so SceneKit reads the model's textures, the page's
    /// finish among them. The model itself is never changed, and nothing but the preview reads the copy.
    public enum PieceModelPreview {
        /// Writes `source` upright, in meters and on the floor, to `target`, which must end `.usdz`, its texture
        /// inputs carried onto the textures. A model whose layer cannot be unpacked or edited is written upright as
        /// it is, so the preview still draws its shape.
        @discardableResult
        public static func write(modelAt source: URL, to target: URL) throws(PieceModelNormalizeError)
            -> PieceModelMeasurement
        {
            let folder = target.deletingLastPathComponent()
                .appending(path: ".preview-\(UUID().uuidString)", directoryHint: .isDirectory)
            defer { try? FileManager.default.removeItem(at: folder) }
            if let root = try? ModelConverter.extract(source, into: folder),
                (try? inlineTextureFiles(layerAt: root)) != nil,
                let written = try? PieceModelNormalizer.write(modelAt: root, turnedBy: 0, to: target)
            {
                return written
            }
            return try PieceModelNormalizer.write(modelAt: source, turnedBy: 0, to: target)
        }

        /// Gives every `UsdUVTexture` whose `inputs:file` is connected the asset its connection reaches, followed
        /// through at most eight inputs, and removes the connection; saves the layer when anything changed. Returns
        /// how many textures it changed.
        @discardableResult
        static func inlineTextureFiles(layerAt root: URL) throws -> Int {
            USDWork.begin()
            defer { USDWork.end() }
            let stage = try USDStage.open(root)
            let folder = root.deletingLastPathComponent().path
            var changed = 0
            for prim in stage.allDescendants where prim.hasAttribute(named: USDToken("info:id")) {
                let id: USDToken? = prim.attribute(named: USDToken("info:id")).value()
                guard id?.description == "UsdUVTexture", prim.hasAttribute(named: USDToken("inputs:file")) else {
                    continue
                }
                let file = prim.attribute(named: USDToken("inputs:file"))
                guard var next = file.connections.first else { continue }
                var asset: USDLayer.AssetPath?
                for _ in 0..<8 {
                    let attribute = stage.attribute(at: next)
                    if let value: USDLayer.AssetPath = attribute.value(), !value.authoredPath.isEmpty {
                        asset = value
                        break
                    }
                    guard let further = attribute.connections.first else { break }
                    next = further
                }
                guard let asset else { continue }
                // The resolved path relative to the root layer's folder, since the texture may be named in a layer the
                // model references (a house copy references the model it scales, decision 682), whose own relative
                // path would not resolve from the root layer; relative, so the package carries the file.
                var path = asset.authoredPath
                if let resolved = asset.resolvedPath, resolved.hasPrefix(folder + "/") {
                    path = String(resolved.dropFirst(folder.count + 1))
                }
                file.connections = []
                file.setValue(USDLayer.AssetPath(path))
                changed += 1
            }
            if changed > 0 { try stage.save() }
            return changed
        }
    }
#endif
