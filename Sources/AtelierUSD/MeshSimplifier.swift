import CMeshOptimizer
import Foundation
import USDKit

/// Simplifies the meshes of an extracted model in place, with the vendored meshoptimizer (decisions 436 and 438).
///
/// Each `Mesh` prim's `points`, faces, texture coordinates (the primvar its material reads, else `primvars:st`, at any
/// interpolation, indexed or not) and normals (`primvars:normals` or `normals`) are read; faces are fanned into triangles and corners that share a point,
/// a coordinate and a normal are welded into one vertex; `meshopt_simplifyWithAttributes` then collapses edges with
/// the coordinates weighted 1 and the normals 0.5, the target split across meshes by their share of triangles, borders
/// free to move. The mesh is written back with vertex-interpolated coordinates and normals; materials, bindings,
/// textures and transforms are untouched, so the simplified model keeps the same textures and UVs. A mesh with
/// `GeomSubset` children (materials bound per face) is kept whole, since its subsets name faces by index, and the
/// other meshes share what is left of the target (decision 457), but never less than `leastShare` of what they would
/// have had if nothing were kept (decision 1945). So is a mesh whose material reads more than one of its
/// values, or one that is not texture coordinates; every other value of the old points and faces is cleared
/// (decision 1603).
public enum MeshSimplifier {
    /// What a simplification did.
    public typealias Result = SimplificationResult

    /// The least the simplified meshes get between them, as a share of what they would have had with nothing kept whole:
    /// half (decision 1945). Changeable.
    static let leastShare = 0.5

    /// Simplifies the layer at `root` (a folder `ModelConverter.extract` wrote) to about `target` triangles, saving it
    /// in place. A model at or under the target is left as it is; one with meshes kept whole may stay over it.
    public static func simplify(extractedRoot root: URL, toTriangles target: Int) throws(ModelConversionError)
        -> Result
    {
        USDWork.begin()
        defer { USDWork.end() }
        let stage: USDStage
        do {
            stage = try USDStage.open(root)
        } catch {
            throw .toolFailed(tool: "simplifier", reason: "the model could not be read: \(error)")
        }
        let descendants = stage.allDescendants
        let subsetOwners = descendants.filter { $0.isSchema(USDToken("GeomSubset")) }.compactMap { $0.parent?.path }
        var meshes: [(USDPrim, MeshInput)] = []
        var keptTriangles = 0
        var keptWhole = 0
        for prim in descendants where prim.isSchema(USDToken("Mesh")) {
            let read = MaterialValues.read(by: prim, in: stage)
            guard let input = MeshInput(prim, coordinates: read.coordinates) else { continue }
            // meshoptimizer is handed only finite numbers (the review's M10).
            guard input.positions.allSatisfy(\.isFinite), input.attributes.allSatisfy(\.isFinite) else {
                throw .toolFailed(tool: "simplifier", reason: "a mesh has points or values that are not finite numbers")
            }
            if read.needsMore || subsetOwners.contains(where: { $0 == prim.path }) {
                keptTriangles += input.triangleCount
                keptWhole += 1
            } else {
                meshes.append((prim, input))
            }
        }
        let simplifiable = meshes.reduce(0) { $0 + $1.1.triangleCount }
        let before = simplifiable + keptTriangles
        guard before > target, simplifiable > 0 else {
            return Result(before: before, after: before, relativeError: 0, keptWhole: keptWhole)
        }
        // What the meshes kept whole leave could be nothing, which ruined the rest (decision 1945).
        let fairShare = Double(target) * Double(simplifiable) / Double(before)
        let budget = max(Double(target - keptTriangles), fairShare * leastShare)
        var after = keptTriangles
        var worst = 0.0
        for (prim, input) in meshes {
            let share = Double(input.triangleCount) / Double(simplifiable)
            let meshTarget = max(4, Int((budget * share).rounded(.down)))
            let output = input.simplified(toTriangles: meshTarget)
            worst = max(worst, output.error)
            after += output.indices.count / 3
            do {
                try output.write(to: prim, input: input)
            } catch {
                throw .toolFailed(tool: "simplifier", reason: "the simplified mesh could not be written: \(error)")
            }
        }
        do {
            try stage.save()
        } catch {
            throw .toolFailed(tool: "simplifier", reason: "the simplified model could not be saved: \(error)")
        }
        return Result(before: before, after: after, relativeError: worst, keptWhole: keptWhole)
    }
}

/// What a simplification did.
public struct SimplificationResult: Sendable, Equatable {
    public var before: Int
    public var after: Int
    /// meshoptimizer's largest relative error over the meshes, as a fraction of each mesh's extent.
    public var relativeError: Double
    /// Meshes left whole because they hold `GeomSubset`s (decision 457) or their materials read more of them than one
    /// set of texture coordinates (decision 1603).
    public var keptWhole: Int = 0
}

/// What a mesh's material reads of its own values through its `UsdPrimvarReader`s, normals aside.
private struct MaterialValues {
    /// The texture coordinates to simplify with, `primvars:st` when the material reads none the mesh has.
    var coordinates: String
    /// Whether the material reads more than one of them, or one that is not a pair of numbers.
    var needsMore: Bool

    static func read(by mesh: USDPrim, in stage: USDStage) -> MaterialValues {
        var names: [String] = []
        if let material = material(of: mesh) {
            for shader in stage.allDescendants where shader.path.hasPrefix(material) {
                guard shader.hasAttribute(named: USDToken("info:id")),
                    let id: USDToken = shader.attribute(named: USDToken("info:id")).value(),
                    id.description.hasPrefix("UsdPrimvarReader"),
                    shader.hasAttribute(named: USDToken("inputs:varname")),
                    let varname = text(of: shader.attribute(named: USDToken("inputs:varname")), in: stage)
                else { continue }
                let name = "primvars:\(varname)"
                guard varname != "normals", !names.contains(name), mesh.hasAttribute(named: USDToken(name)),
                    MeshInput.changesOverMesh(mesh.attribute(named: USDToken(name)))
                else { continue }
                names.append(name)
            }
        }
        guard let first = names.first else { return MaterialValues(coordinates: "primvars:st", needsMore: false) }
        let pairs: USDArray<USDValue.Vec2f>? = mesh.attribute(named: USDToken(first)).value()
        return MaterialValues(coordinates: first, needsMore: names.count > 1 || pairs == nil)
    }

    /// The material bound to the mesh or to the nearest prim above it with one.
    private static func material(of mesh: USDPrim) -> USDLayer.Path? {
        var node: USDPrim? = mesh
        while let prim = node, prim.path != .absoluteRoot {
            if prim.hasRelationship(named: USDToken("material:binding")),
                let bound = prim.relationship(named: USDToken("material:binding")).targets.first
            {
                return bound
            }
            node = prim.parent
        }
        return nil
    }

    /// The string or token of an input, its own or that of the input it is connected to.
    private static func text(of input: USDPrim.Attribute, in stage: USDStage) -> String? {
        var attribute = input
        for _ in 0..<8 {
            guard let source = attribute.connections.first else { break }
            let prim = stage.prim(at: source.primPath)
            guard prim.isValid else { break }
            let next = stage.attribute(at: source)
            guard next.isValid else { break }
            attribute = next
        }
        if let value: String = attribute.value() { return value }
        let value: USDToken? = attribute.value()
        return value?.description
    }
}

/// One mesh read for simplifying: welded vertices with their coordinates and normals, and triangles over them.
struct MeshInput {
    var positions: [Float] = []
    /// Per vertex: s, t, then the normal's x, y, z (zeros when absent).
    var attributes: [Float] = []
    var indices: [UInt32] = []
    var hasCoordinates = false
    var hasNormals = false
    var coordinatesName = "primvars:st"
    var normalsName = "primvars:normals"

    var triangleCount: Int { indices.count / 3 }
    var vertexCount: Int { positions.count / 3 }

    /// A primvar's values and how they map to corners.
    private struct Primvar<Value> {
        var values: [Value]
        var interpolation: String
        var indices: [Int32]?

        /// The value at a corner: `corner` counts every face's corners in order, `face` is the face, `point` the
        /// point index there.
        func value(corner: Int, face: Int, point: Int) -> Value? {
            let slot: Int
            switch interpolation {
            case "faceVarying": slot = corner
            case "uniform": slot = face
            case "constant": slot = 0
            default: slot = point
            }
            let index = indices.map { slot < $0.count ? Int($0[slot]) : -1 } ?? slot
            return index >= 0 && index < values.count ? values[index] : nil
        }
    }

    /// Whether a value differs between the mesh's points, corners or faces, so it belongs to those it was written for.
    static func changesOverMesh(_ attribute: USDPrim.Attribute) -> Bool {
        let interpolation: USDToken? = attribute.metadata(USDToken("interpolation"))
        return ["vertex", "varying", "faceVarying", "uniform"].contains(interpolation?.description ?? "")
    }

    init(positions: [Float], attributes: [Float], indices: [UInt32]) {
        self.positions = positions
        self.attributes = attributes
        self.indices = indices
    }

    /// The mesh with the texture coordinates in the primvar `coordinates`.
    init?(_ prim: USDPrim, coordinates: String = "primvars:st") {
        guard let points: USDArray<USDValue.Vec3f> = prim.attribute(named: USDToken("points")).value(),
            let counts: USDArray<Int32> = prim.attribute(named: USDToken("faceVertexCounts")).value(),
            let faceIndices: USDArray<Int32> = prim.attribute(named: USDToken("faceVertexIndices")).value(),
            !points.isEmpty
        else { return nil }
        let pointList = Array(points)
        let st = MeshInput.primvar(prim, coordinates, as: USDValue.Vec2f.self)
        coordinatesName = coordinates
        var normals = MeshInput.primvar(prim, "primvars:normals", as: USDValue.Vec3f.self)
        if normals == nil, let plain = MeshInput.primvar(prim, "normals", as: USDValue.Vec3f.self) {
            normals = plain
            normalsName = "normals"
        }
        hasCoordinates = st != nil
        hasNormals = normals != nil
        struct Key: Hashable {
            var point: Int32
            var s: UInt32
            var t: UInt32
            var nx: UInt32
            var ny: UInt32
            var nz: UInt32
        }
        var welded: [Key: UInt32] = [:]
        var corner = 0
        var cursor = 0
        let indexList = Array(faceIndices)
        for (face, count) in Array(counts).enumerated() {
            let size = Int(count)
            guard size >= 3, cursor + size <= indexList.count else {
                cursor += max(0, size)
                corner += max(0, size)
                continue
            }
            var faceVertices: [UInt32] = []
            for offset in 0..<size {
                let point = Int(indexList[cursor + offset])
                guard point >= 0, point < pointList.count else { continue }
                let coordinate = st?.value(corner: corner + offset, face: face, point: point) ?? USDValue.Vec2f(0, 0)
                let normal =
                    normals?.value(corner: corner + offset, face: face, point: point) ?? USDValue.Vec3f(0, 0, 0)
                let key = Key(
                    point: Int32(point), s: coordinate.x.bitPattern, t: coordinate.y.bitPattern,
                    nx: normal.x.bitPattern, ny: normal.y.bitPattern, nz: normal.z.bitPattern)
                if let existing = welded[key] {
                    faceVertices.append(existing)
                } else {
                    let vertex = UInt32(positions.count / 3)
                    let position = pointList[point]
                    positions += [position.x, position.y, position.z]
                    attributes += [coordinate.x, coordinate.y, normal.x, normal.y, normal.z]
                    welded[key] = vertex
                    faceVertices.append(vertex)
                }
            }
            if faceVertices.count >= 3 {
                for fan in 1..<(faceVertices.count - 1) {
                    indices += [faceVertices[0], faceVertices[fan], faceVertices[fan + 1]]
                }
            }
            cursor += size
            corner += size
        }
        guard !indices.isEmpty else { return nil }
    }

    private static func primvar<Value: USDPrim.Attribute.Value & USDValueProtocol>(
        _ prim: USDPrim, _ name: String, as: Value.Type
    )
        -> Primvar<Value>?
    {
        guard prim.hasAttribute(named: USDToken(name)) else { return nil }
        let attribute = prim.attribute(named: USDToken(name))
        guard let values: USDArray<Value> = attribute.value(), !values.isEmpty else { return nil }
        let interpolation: USDToken? = attribute.metadata(USDToken("interpolation"))
        var indices: [Int32]?
        if prim.hasAttribute(named: USDToken("\(name):indices")),
            let stored: USDArray<Int32> = prim.attribute(named: USDToken("\(name):indices")).value(), !stored.isEmpty
        {
            indices = Array(stored)
        }
        return Primvar(values: Array(values), interpolation: interpolation?.description ?? "vertex", indices: indices)
    }

    /// The mesh simplified to about `target` triangles, its unused vertices dropped.
    func simplified(toTriangles target: Int) -> MeshOutput {
        // meshoptimizer ends the process when asked for more triangles than a mesh has (decision 1861).
        let target = min(target, triangleCount)
        var destination = [UInt32](repeating: 0, count: indices.count)
        var error: Float = 0
        let weights: [Float] = [1, 1, 0.5, 0.5, 0.5]
        let count = destination.withUnsafeMutableBufferPointer { out in
            indices.withUnsafeBufferPointer { input in
                positions.withUnsafeBufferPointer { points in
                    attributes.withUnsafeBufferPointer { values in
                        weights.withUnsafeBufferPointer { weight in
                            meshopt_simplifyWithAttributes(
                                out.baseAddress, input.baseAddress, input.count, points.baseAddress, vertexCount, 12,
                                values.baseAddress, 20, weight.baseAddress, 5, nil, target * 3, 1, 0, &error)
                        }
                    }
                }
            }
        }
        var remap: [UInt32: UInt32] = [:]
        var output = MeshOutput(error: Double(error))
        for index in destination.prefix(count) {
            if let mapped = remap[index] {
                output.indices.append(mapped)
                continue
            }
            let mapped = UInt32(output.positions.count)
            remap[index] = mapped
            let base = Int(index)
            output.positions.append(
                USDValue.Vec3f(positions[base * 3], positions[base * 3 + 1], positions[base * 3 + 2]))
            output.coordinates.append(USDValue.Vec2f(attributes[base * 5], attributes[base * 5 + 1]))
            output.normals.append(
                USDValue.Vec3f(attributes[base * 5 + 2], attributes[base * 5 + 3], attributes[base * 5 + 4]))
            output.indices.append(mapped)
        }
        return output
    }
}

/// A simplified mesh, ready to write back.
struct MeshOutput {
    var positions: [USDValue.Vec3f] = []
    var coordinates: [USDValue.Vec2f] = []
    var normals: [USDValue.Vec3f] = []
    var indices: [UInt32] = []
    var error: Double

    init(error: Double) {
        self.error = error
    }

    func write(to prim: USDPrim, input: MeshInput) throws {
        prim.attribute(named: USDToken("points")).setValue(USDArray(positions))
        prim.attribute(named: USDToken("faceVertexCounts"))
            .setValue(USDArray([Int32](repeating: 3, count: indices.count / 3)))
        prim.attribute(named: USDToken("faceVertexIndices")).setValue(USDArray(indices.map { Int32($0) }))
        if input.hasCoordinates {
            let st = prim.attribute(named: USDToken(input.coordinatesName))
            st.setValue(USDArray(coordinates))
            try st.setMetadata(USDToken("interpolation"), value: USDToken("vertex"))
            if prim.hasAttribute(named: USDToken("\(input.coordinatesName):indices")) {
                _ = prim.attribute(named: USDToken("\(input.coordinatesName):indices")).clear()
            }
        }
        if input.hasNormals {
            let normals = prim.attribute(named: USDToken(input.normalsName))
            normals.setValue(USDArray(self.normals))
            try normals.setMetadata(USDToken("interpolation"), value: USDToken("vertex"))
            if prim.hasAttribute(named: USDToken("\(input.normalsName):indices")) {
                _ = prim.attribute(named: USDToken("\(input.normalsName):indices")).clear()
            }
        }
        // Any other value of the old points, corners or faces, such as tangents, belongs to none of the new ones.
        let written = [input.hasCoordinates ? input.coordinatesName : nil, input.hasNormals ? input.normalsName : nil]
        for attribute in prim.attributes {
            let name = attribute.name.description
            guard name.hasPrefix("primvars:"), !name.hasSuffix(":indices"), !written.contains(name),
                MeshInput.changesOverMesh(attribute)
            else { continue }
            _ = attribute.clear()
            if prim.hasAttribute(named: USDToken("\(name):indices")) {
                _ = prim.attribute(named: USDToken("\(name):indices")).clear()
            }
        }
        // A mesh's stored extent no longer matches once its points move.
        if prim.hasAttribute(named: USDToken("extent")) {
            _ = prim.attribute(named: USDToken("extent")).clear()
        }
    }
}
