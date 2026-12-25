#if os(macOS)
    import AtelierCore
    import Foundation
    import USDKit
    import simd

    /// What to do to a piece's model: mirror it across its own left-right axis (decision 545), bake a fabric onto
    /// its upholstery and move its wood to a color (decision 546).
    public struct PieceFinishRequest: Sendable {
        public var mirror: Bool
        /// The turn that brings the model's front to +z, as the catalog entry records it.
        public var frontTurnDegrees: Double
        public var upholstery: FabricSwatch?
        public var legs: LabColor?
        /// Set when the finish is no longer wanted; the bake stops at its next step (decision 551).
        public var cancellation: FinishCancellation?
        /// The piece's turn and size, so a fabric tiles at its width on the piece (decision 552); `nil` bakes at the
        /// model's own size.
        public var placement: (yawDegrees: Double, size: ItemSize)?

        public init(mirror: Bool, frontTurnDegrees: Double, upholstery: FabricSwatch? = nil, legs: LabColor? = nil) {
            self.mirror = mirror
            self.frontTurnDegrees = frontTurnDegrees
            self.upholstery = upholstery
            self.legs = legs
        }

        /// Whether the request finishes any part.
        public var finishes: Bool { upholstery != nil || legs != nil }
    }

    /// The finished model and what was done to it.
    public struct PieceFinishResult: Sendable, Equatable {
        public var url: URL
        public var mirrored: Bool
        /// The parts whose finish was baked.
        public var recolored: Set<AppliedFinish.Part>
        public var notes: [String]
        /// Where the legs end, in meters above the model's lowest point, when legs were found.
        public var legTop: Float?

        public init(
            url: URL, mirrored: Bool, recolored: Set<AppliedFinish.Part> = [], notes: [String] = [],
            legTop: Float? = nil
        ) {
            self.url = url
            self.mirrored = mirrored
            self.recolored = recolored
            self.notes = notes
            self.legTop = legTop
        }
    }

    /// Why a model could not be finished.
    public enum PieceFinishError: Error, Sendable, Equatable, CustomStringConvertible {
        case unreadable(String)
        case noMeshes
        case unwritable(String)
        case canceled
        /// A model Drawing Room cannot mirror correctly, with the sentence that says why (decision 557).
        case cannotMirror(String)

        public var description: String {
            switch self {
            case .unreadable(let reason): "The model could not be read: \(reason)"
            case .noMeshes: "The model has no meshes."
            case .unwritable(let reason): "The finished model could not be written: \(reason)"
            case .canceled: "Canceled."
            case .cannotMirror(let sentence): sentence
            }
        }
    }

    /// Finishes a piece's model into a new USDZ, never changing the original (decision 545): mirrored across the
    /// vertical plane through its bounds' center that holds its front direction, by rewriting each mesh's points,
    /// normals and face winding, so every renderer sees ordinary geometry rather than a negative scale.
    public enum PieceFinisher {
        /// Writes `source` finished as `request` asks to `target`, which must end `.usdz`; written beside it and
        /// renamed into place. A request that changes nothing copies the model.
        public static func finish(modelAt source: URL, request: PieceFinishRequest, to target: URL)
            throws(PieceFinishError) -> PieceFinishResult
        {
            guard target.pathExtension.lowercased() == "usdz" else { throw .unwritable("it does not end .usdz") }
            let folder = target.deletingLastPathComponent()
            let temporary = folder.appending(
                path: ".\(target.deletingPathExtension().lastPathComponent)-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: temporary) }
            let packaged = temporary.appending(path: "finished.usdz")
            var finishing = Finishing()
            if request.mirror || request.finishes {
                let root: URL
                do {
                    root = try ModelConverter.extract(source, into: temporary.appending(path: "layers"))
                } catch {
                    throw .unreadable(error.description)
                }
                if request.mirror { try mirror(layerAt: root, frontTurnDegrees: request.frontTurnDegrees) }
                if request.finishes { finishing = try finish(layerAt: root, request: request) }
                if request.cancellation?.isCanceled == true { throw .canceled }
                do {
                    try ModelConverter.package(root: root, to: packaged)
                } catch {
                    throw .unwritable(error.description)
                }
            } else {
                do {
                    try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: source, to: packaged)
                } catch {
                    throw .unwritable(error.localizedDescription)
                }
            }
            guard rename(packaged.path, target.path) == 0 else {
                throw .unwritable(String(cString: strerror(errno)))
            }
            return PieceFinishResult(
                url: target, mirrored: request.mirror, recolored: finishing.applied, notes: finishing.notes,
                legTop: finishing.legTop)
        }

        /// Mirrors every mesh of the layer at `root` in place, across the vertical plane through the bounds' center
        /// whose normal is the model's right (local +x of a front turned to +z).
        static func mirror(layerAt root: URL, frontTurnDegrees: Double) throws(PieceFinishError) {
            USDWork.begin()
            defer { USDWork.end() }
            let measured: (min: SIMD3<Double>, max: SIMD3<Double>)
            do throws(PieceModelError) {
                let m = try PieceModelCheck.measure(modelAt: root)
                measured = (m.min, m.max)
            } catch {
                if error == .noMeshes { throw .noMeshes }
                throw .unreadable(error.description)
            }
            let stage: USDStage
            do {
                stage = try USDStage.open(root)
            } catch {
                throw .unreadable(String(describing: error))
            }
            // The plane in the stage's own units and axes. Y up (x, y, z) is the stage's (x, −z, y) when Z is up.
            let zUp = stage.upAxis.description.uppercased() == "Z"
            let scale = stage.metersPerUnit > 0 && stage.metersPerUnit.isFinite ? stage.metersPerUnit : 1
            func toStage(_ v: SIMD3<Double>) -> SIMD3<Double> { zUp ? SIMD3(v.x, -v.z, v.y) : v }
            let right = Vec2(x: 1, z: 0).rotated(byDegrees: -frontTurnDegrees)
            let center = toStage((measured.min + measured.max) / 2) / scale
            let normal = simd_normalize(toStage(SIMD3(right.x, 0, right.z)))
            // The reflection as a row-vector matrix: p' = p × R, with R = I − 2nnᵀ and a translation of 2(c·n)n.
            let linearReflection =
                matrix_identity_double3x3 - 2
                * simd_double3x3(rows: [
                    normal.x * normal, normal.y * normal, normal.z * normal,
                ])
            let shift = 2 * simd_dot(center, normal) * normal
            let reflection = simd_double4x4(rows: [
                SIMD4(linearReflection[0], 0), SIMD4(linearReflection[1], 0), SIMD4(linearReflection[2], 0),
                SIMD4(shift, 1),
            ])

            // Instances share their meshes with every copy, and a point instancer places copies by its own
            // transforms; neither is mirrored here, so a model with them is refused rather than half mirrored.
            if !stage.descendants(where: .isInstance).isEmpty
                || stage.allDescendants.contains(where: { $0.isSchema(USDToken("PointInstancer")) })
            {
                throw .cannotMirror("The model is built from instanced parts, which Drawing Room cannot mirror.")
            }
            var meshes = 0
            for prim in stage.allDescendants where prim.isSchema(USDToken("Mesh")) {
                guard let points: USDArray<USDValue.Vec3f> = prim.attribute(named: USDToken("points")).value(),
                    !points.isEmpty
                else { continue }
                meshes += 1
                let world = try worldMatrix(of: prim)
                // The mesh's own reflection: to the stage, reflected, and back.
                let local = world * reflection * world.inverse
                prim.attribute(named: USDToken("points")).setValue(
                    USDArray(
                        points.map { point -> USDValue.Vec3f in
                            let p = SIMD4(Double(point.x), Double(point.y), Double(point.z), 1) * local
                            return USDValue.Vec3f(Float(p.x / p.w), Float(p.y / p.w), Float(p.z / p.w))
                        }))
                // Normals take the inverse transpose of the linear part; the reflection is its own inverse.
                let linear = simd_double3x3(rows: [
                    SIMD3(local[0][0], local[1][0], local[2][0]), SIMD3(local[0][1], local[1][1], local[2][1]),
                    SIMD3(local[0][2], local[1][2], local[2][2]),
                ])
                let normalMatrix = linear.inverse.transpose
                for name in ["normals", "primvars:normals"] where prim.hasAttribute(named: USDToken(name)) {
                    let attribute = prim.attribute(named: USDToken(name))
                    guard let values: USDArray<USDValue.Vec3f> = attribute.value() else { continue }
                    attribute.setValue(
                        USDArray(
                            values.map { value -> USDValue.Vec3f in
                                let n = SIMD3(Double(value.x), Double(value.y), Double(value.z)) * normalMatrix
                                let unit = simd_length(n) > 0 ? simd_normalize(n) : n
                                return USDValue.Vec3f(Float(unit.x), Float(unit.y), Float(unit.z))
                            }))
                }
                try reverseWinding(prim)
                // A mesh's stored extent no longer matches once its points move.
                if prim.hasAttribute(named: USDToken("extent")) {
                    _ = prim.attribute(named: USDToken("extent")).clear()
                }
            }
            guard meshes > 0 else { throw .noMeshes }
            // A stored bound over children no longer matches either.
            for prim in stage.allDescendants where prim.hasAttribute(named: USDToken("extentsHint")) {
                _ = prim.attribute(named: USDToken("extentsHint")).clear()
            }
            do {
                try stage.save()
            } catch {
                throw .unwritable(String(describing: error))
            }
        }

        /// Reverses each face's corners in `faceVertexIndices` and in every face-varying primvar (its indices when it
        /// has them), so the mirrored faces still face outward.
        static func reverseWinding(_ prim: USDPrim) throws(PieceFinishError) {
            guard let counts: USDArray<Int32> = prim.attribute(named: USDToken("faceVertexCounts")).value() else {
                return
            }
            let sizes = counts.map(Int.init)
            let total = sizes.reduce(0, +)
            func reversed<T>(_ values: [T]) -> [T]? {
                guard values.count == total else { return nil }
                var out: [T] = []
                out.reserveCapacity(values.count)
                var start = 0
                for size in sizes {
                    out += values[start..<(start + size)].reversed()
                    start += size
                }
                return out
            }
            let indicesAttribute = prim.attribute(named: USDToken("faceVertexIndices"))
            if let indices: USDArray<Int32> = indicesAttribute.value(), let flipped = reversed(Array(indices)) {
                indicesAttribute.setValue(USDArray(flipped))
            }
            for attribute in prim.attributes {
                let name = attribute.name.description
                guard name.hasPrefix("primvars:") || name == "normals", !name.hasSuffix(":indices") else { continue }
                let interpolation: USDToken? = attribute.metadata(USDToken("interpolation"))
                guard interpolation?.description == "faceVarying" else { continue }
                let indexName = USDToken("\(name):indices")
                if prim.hasAttribute(named: indexName) {
                    let indexAttribute = prim.attribute(named: indexName)
                    if let stored: USDArray<Int32> = indexAttribute.value(), let flipped = reversed(Array(stored)) {
                        indexAttribute.setValue(USDArray(flipped))
                    }
                    continue
                }
                // A face-varying value that cannot be reversed would sit on the wrong corners: refused (decision 557).
                if let values: USDArray<USDValue.Vec2f> = attribute.value(), let flipped = reversed(Array(values)) {
                    attribute.setValue(USDArray(flipped))
                } else if let values: USDArray<USDValue.Vec3f> = attribute.value(),
                    let flipped = reversed(Array(values))
                {
                    attribute.setValue(USDArray(flipped))
                } else if let values: USDArray<Float> = attribute.value(), let flipped = reversed(Array(values)) {
                    attribute.setValue(USDArray(flipped))
                } else {
                    throw .cannotMirror(
                        "The model's \(name.replacingOccurrences(of: "primvars:", with: "")) values cannot be mirrored "
                            + "with it, so it was not mirrored.")
                }
            }
        }

        /// The prim's local-to-stage matrix, rows as USD writes them: a point is `[x y z 1] × M`.
        static func worldMatrix(of prim: USDPrim) throws(PieceFinishError) -> simd_double4x4 {
            var matrix = matrix_identity_double4x4
            var current: USDPrim? = prim
            while let node = current, node.path != .absoluteRoot {
                for operation in node.transformOperations where operation.hasTimeSamples {
                    throw .unreadable("\(node.path.description) has a time-sampled \(operation.name.description)")
                }
                if let local = node.transform() {
                    let rows = (0..<4).map { row in SIMD4((0..<4).map { local[row][$0] }) }
                    matrix = matrix * simd_double4x4(rows: rows)
                }
                current = node.parent
            }
            return matrix
        }
    }
#endif
