#if os(macOS)
    import AtelierCore
    import Foundation
    import USDKit
    import simd

    extension PieceFinisher {
        /// What finishing found and did in a model's layer.
        struct Finishing {
            var applied: Set<AppliedFinish.Part> = []
            var notes: [String] = []
            var legTop: Float?
        }

        /// The model's one base color texture and the meshes that read it, as the split and the bake take them.
        struct Target {
            var mesh: FinishMesh
            var texture: FinishTexture
            var textureURL: URL
            /// The asset attribute naming the texture file: the `UsdUVTexture`'s `inputs:file`, or the material input
            /// it is connected to.
            var fileAttribute: USDLayer.Path
            var authoredPath: String
            /// What reading the model changed, said in the result's notes.
            var notes: [String] = []
        }

        /// Finishes the layer at `root` in place (decision 546): splits its meshes into legs, frame and upholstery,
        /// bakes the request's swatch and wood color into a new base color texture beside the old one, and points the
        /// material at it. A model with more than one material, no base color texture, or one ImageIO cannot read is
        /// left as it is, with a sentence.
        static func finish(layerAt root: URL, request: PieceFinishRequest) throws(PieceFinishError) -> Finishing {
            USDWork.begin()
            defer { USDWork.end() }
            let stage: USDStage
            do {
                stage = try USDStage.open(root)
            } catch {
                throw .unreadable(String(describing: error))
            }
            let target: Target
            switch Self.target(in: stage, root: root) {
            case .failure(let refusal): return Finishing(notes: [refusal.sentence])
            case .success(let found): target = found
            }
            // A texture that does not repeat cannot be read past its edges (decision 549).
            if !target.texture.repeats, !target.texture.coversOnly(target.mesh.cornerUVs) {
                return Finishing(notes: [
                    "The model's texture coordinates run past its texture, which does not repeat, so it is not finished."
                ])
            }
            let split = FinishSplit.split(target.mesh, texture: target.texture)
            var placement: FinishBake.Placement?
            if let wanted = request.placement {
                do throws(PieceModelNormalizeError) {
                    let fit = try PieceModelNormalizer.fit(modelAt: root, turnedBy: wanted.yawDegrees, to: wanted.size)
                    placement = FinishBake.Placement(
                        yawDegrees: Float(wanted.yawDegrees), scale: SIMD3(Float(fit.x), Float(fit.y), Float(fit.z)))
                } catch {
                    throw .unreadable(error.description)
                }
            }
            let baked = FinishBake.bake(
                target.texture, mesh: target.mesh, parts: split.parts, upholstery: request.upholstery,
                legs: request.legs, parallel: true, cancellation: request.cancellation, placement: placement)
            if request.cancellation?.isCanceled == true { throw .canceled }
            // Say only what was asked for and not found.
            var notes = target.notes
            if request.legs != nil, !split.parts.contains(.legs) { notes.append(FinishSplit.noLegsSentence) }
            if request.upholstery != nil, !split.parts.contains(.upholstery) {
                notes.append(FinishSplit.noUpholsterySentence)
            }
            // A part found but none of whose texels could be written is said, not recorded (decision 549).
            if request.upholstery != nil, split.parts.contains(.upholstery), !baked.applied.contains(.upholstery) {
                notes.append("Drawing Room could not write the fabric into the model's texture, so it was not applied.")
            }
            if request.legs != nil, split.parts.contains(.legs), !baked.applied.contains(.legs) {
                notes.append(
                    "Drawing Room could not write the leg finish into the model's texture, so it was not applied.")
            }
            var result = Finishing(applied: baked.applied, notes: notes, legTop: split.legTop)
            guard !baked.applied.isEmpty else { return result }
            let stem = target.textureURL.deletingPathExtension().lastPathComponent
            let written = target.textureURL.deletingLastPathComponent().appending(path: "\(stem)-finished.png")
            guard
                FinishImage.writePNG(
                    baked.rgba, width: target.texture.width, height: target.texture.height, to: written)
            else { throw .unwritable("the finished texture could not be written") }
            let authored = (target.authoredPath as NSString).deletingLastPathComponent
            let relative = authored.isEmpty ? written.lastPathComponent : "\(authored)/\(written.lastPathComponent)"
            stage.attribute(at: target.fileAttribute).setValue(USDLayer.AssetPath(relative))
            do {
                try stage.save()
            } catch {
                throw .unwritable(String(describing: error))
            }
            return result
        }

        // MARK: Reading the model

        private static func token(_ prim: USDPrim, _ name: String) -> String? {
            guard prim.hasAttribute(named: USDToken(name)) else { return nil }
            let value: USDToken? = prim.attribute(named: USDToken(name)).value()
            return value?.description
        }

        /// The one material's base color texture and the meshes bound to it, or the sentence saying why not.
        static func target(in stage: USDStage, root: URL) -> Result<Target, FinishRefusal> {
            let meshes = stage.allDescendants.filter { $0.isSchema(USDToken("Mesh")) }.filter { prim in
                let points: USDArray<USDValue.Vec3f>? = prim.attribute(named: USDToken("points")).value()
                return !(points?.isEmpty ?? true)
            }
            guard !meshes.isEmpty else { return .failure(.init("The model has no meshes to finish.")) }
            var bindings = Set<String>()
            var bound: USDLayer.Path?
            // A purpose binding (`material:binding:preview`, `:full`) or a face subset's binding names a material
            // too; one other than the rest means more than one material (decision 558).
            let bindingNames = ["material:binding", "material:binding:preview", "material:binding:full"]
            for prim in stage.allDescendants
            where prim.isSchema(USDToken("GeomSubset")) || prim.isSchema(USDToken("Mesh")) {
                for name in bindingNames where prim.hasRelationship(named: USDToken(name)) {
                    for target in prim.relationship(named: USDToken(name)).targets {
                        bindings.insert(target.description)
                    }
                }
            }
            for mesh in meshes {
                var found: USDLayer.Path?
                var node: USDPrim? = mesh
                while let current = node, current.path != .absoluteRoot, found == nil {
                    if current.hasRelationship(named: USDToken("material:binding")) {
                        found = current.relationship(named: USDToken("material:binding")).targets.first
                    }
                    node = current.parent
                }
                guard let found else {
                    return .failure(.init("The model has a mesh with no material, so it is not finished."))
                }
                bindings.insert(found.description)
                bound = found
            }
            guard bindings.count == 1, let materialPath = bound else {
                return .failure(.init("The model has more than one material, so its finishes are not applied."))
            }
            let noTexture = FinishRefusal("The model has no color texture to finish.")
            let inside = stage.allDescendants.filter { $0.path.hasPrefix(materialPath) }
            guard let surface = inside.first(where: { token($0, "info:id") == "UsdPreviewSurface" }),
                surface.hasAttribute(named: USDToken("inputs:diffuseColor")),
                let link = surface.attribute(named: USDToken("inputs:diffuseColor")).connections.first
            else { return .failure(noTexture) }
            let image = stage.prim(at: link.primPath)
            guard token(image, "info:id") == "UsdUVTexture", image.hasAttribute(named: USDToken("inputs:file")) else {
                return .failure(noTexture)
            }
            let file = image.attribute(named: USDToken("inputs:file"))
            let filePath = file.connections.first ?? file.path
            let asset: USDLayer.AssetPath? = stage.attribute(at: filePath).value()
            guard let authored = asset?.authoredPath, !authored.isEmpty else { return .failure(noTexture) }
            let layerFolder = root.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
            let textureURL =
                (authored.hasPrefix("/")
                ? URL(fileURLWithPath: authored) : root.deletingLastPathComponent().appending(path: authored))
                .standardizedFileURL.resolvingSymlinksInPath()
            // Only a texture inside the model's own folder is read and rewritten (decision 558).
            guard textureURL.path.hasPrefix(layerFolder.path + "/") else {
                return .failure(.init("The model's color texture is outside the model, so it is not finished."))
            }
            guard let read = FinishImage.read(textureURL) else {
                return .failure(.init("The model's color texture could not be read, so it is not finished."))
            }
            // A texture over `maximumSide` is baked at that size, and said (decision 550).
            let pixels = FinishTexture.downsampled(read)
            // The coordinates: through a `UsdTransform2d` when there is one, from the reader's primvar.
            var texture = FinishTexture(width: pixels.width, height: pixels.height, rgba: pixels.rgba)
            // `repeat`, or the default `useMetadata`, repeats; `clamp`, `mirror` and `black` do not.
            texture.repeats = ["inputs:wrapS", "inputs:wrapT"].allSatisfy { name in
                guard let wrap = token(image, name) else { return true }
                return wrap == "repeat" || wrap == "useMetadata"
            }
            var primvar = "primvars:st"
            if image.hasAttribute(named: USDToken("inputs:st")),
                var next = image.attribute(named: USDToken("inputs:st")).connections.first.map({
                    stage.prim(at: $0.primPath)
                })
            {
                if token(next, "info:id") == "UsdTransform2d" {
                    if next.hasAttribute(named: USDToken("inputs:scale")),
                        let scale: USDValue.Vec2f = next.attribute(named: USDToken("inputs:scale")).value()
                    {
                        texture.scale = SIMD2(scale.x, scale.y)
                    }
                    if next.hasAttribute(named: USDToken("inputs:rotation")),
                        let rotation: Float = next.attribute(named: USDToken("inputs:rotation")).value()
                    {
                        texture.rotationDegrees = rotation
                    }
                    if next.hasAttribute(named: USDToken("inputs:translation")),
                        let translation: USDValue.Vec2f = next.attribute(named: USDToken("inputs:translation")).value()
                    {
                        texture.translation = SIMD2(translation.x, translation.y)
                    }
                    if next.hasAttribute(named: USDToken("inputs:in")),
                        let reader = next.attribute(named: USDToken("inputs:in")).connections.first
                    {
                        next = stage.prim(at: reader.primPath)
                    }
                }
                if next.hasAttribute(named: USDToken("inputs:varname")) {
                    let attribute = next.attribute(named: USDToken("inputs:varname"))
                    if let name: String = attribute.value() {
                        primvar = "primvars:\(name)"
                    } else if let name: USDToken = attribute.value() {
                        primvar = "primvars:\(name.description)"
                    }
                }
            }
            var points: [SIMD3<Float>] = []
            var uvs: [SIMD2<Float>] = []
            var triangles: [SIMD3<Int32>] = []
            let zUp = stage.upAxis.description.uppercased() == "Z"
            let unit = stage.metersPerUnit > 0 && stage.metersPerUnit.isFinite ? stage.metersPerUnit : 1
            for mesh in meshes {
                guard let read = try? readMesh(mesh, primvar: primvar, zUp: zUp, unit: unit) else {
                    return .failure(.init("The model's texture coordinates could not be read, so it is not finished."))
                }
                let base = Int32(points.count)
                points += read.points
                uvs += read.uvs
                triangles += read.triangles.map { $0 &+ SIMD3(repeating: base) }
            }
            guard !triangles.isEmpty else { return .failure(noTexture) }
            return .success(
                Target(
                    mesh: FinishMesh(points: points, cornerUVs: uvs, triangles: triangles), texture: texture,
                    textureURL: textureURL, fileAttribute: filePath, authoredPath: authored,
                    notes: pixels.factor > 1
                        ? [
                            "The model's texture is \(read.width) by \(read.height) pixels, so it was finished at "
                                + "\(pixels.width) by \(pixels.height)."
                        ] : []))
        }

        /// A sentence for a model finishing does not change.
        struct FinishRefusal: Error {
            var sentence: String
            init(_ sentence: String) { self.sentence = sentence }
        }

        /// One mesh's points in meters with Y up, its faces fanned into triangles, and each triangle's three
        /// coordinates from `primvar` at vertex, varying or face-varying interpolation, indexed or not.
        static func readMesh(_ prim: USDPrim, primvar: String, zUp: Bool, unit: Double) throws(FinishRefusal) -> (
            points: [SIMD3<Float>], uvs: [SIMD2<Float>], triangles: [SIMD3<Int32>]
        ) {
            let refusal = FinishRefusal("unreadable")
            guard let stored: USDArray<USDValue.Vec3f> = prim.attribute(named: USDToken("points")).value(),
                let counts: USDArray<Int32> = prim.attribute(named: USDToken("faceVertexCounts")).value(),
                let indices: USDArray<Int32> = prim.attribute(named: USDToken("faceVertexIndices")).value(),
                prim.hasAttribute(named: USDToken(primvar))
            else { throw refusal }
            let world: simd_double4x4
            do throws(PieceFinishError) {
                world = try worldMatrix(of: prim)
            } catch {
                throw refusal
            }
            let points = stored.map { point -> SIMD3<Float> in
                let p = SIMD4(Double(point.x), Double(point.y), Double(point.z), 1) * world
                var placed = SIMD3(p.x, p.y, p.z) / p.w * unit
                if zUp { placed = SIMD3(placed.x, placed.z, -placed.y) }
                return SIMD3<Float>(placed)
            }
            // A point at infinity or not a number cannot be finished (decision 558).
            guard points.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }) else { throw refusal }
            let attribute = prim.attribute(named: USDToken(primvar))
            guard let values: USDArray<USDValue.Vec2f> = attribute.value() else { throw refusal }
            let interpolation: USDToken? = attribute.metadata(USDToken("interpolation"))
            let faceVarying = interpolation?.description == "faceVarying"
            guard faceVarying || ["vertex", "varying", nil].contains(interpolation?.description) else { throw refusal }
            var lookup: [Int32]?
            if prim.hasAttribute(named: USDToken("\(primvar):indices")) {
                let stored: USDArray<Int32>? = prim.attribute(named: USDToken("\(primvar):indices")).value()
                lookup = stored.map { Array($0) }
            }
            func coordinate(_ i: Int) throws(FinishRefusal) -> SIMD2<Float> {
                let index = lookup.map { $0.indices.contains(i) ? Int($0[i]) : -1 } ?? i
                guard values.indices.contains(index) else { throw refusal }
                return SIMD2(values[index].x, values[index].y)
            }
            var uvs: [SIMD2<Float>] = []
            var triangles: [SIMD3<Int32>] = []
            var start = 0
            for count in counts.map(Int.init) {
                defer { start += count }
                guard count >= 3, start + count <= indices.count else { continue }
                for corner in 1..<(count - 1) {
                    let corners = [start, start + corner, start + corner + 1]
                    let ids = corners.map { indices[$0] }
                    guard ids.allSatisfy({ points.indices.contains(Int($0)) }) else { throw refusal }
                    triangles.append(SIMD3(ids[0], ids[1], ids[2]))
                    for (slot, id) in zip(corners, ids) { uvs.append(try coordinate(faceVarying ? slot : Int(id))) }
                }
            }
            return (points, uvs, triangles)
        }
    }
#endif
