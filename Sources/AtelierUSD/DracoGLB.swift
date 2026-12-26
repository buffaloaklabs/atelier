import CDraco
import Foundation

/// A GLB whose meshes are compressed with `KHR_draco_mesh_compression`, rewritten as a plain GLB that Apple's tools
/// read (decision 516): `usdextract` does not decode Draco, and writes every point of such a mesh at the origin.
///
/// Each compressed primitive is decoded with the vendored Draco decoder (`CDraco`); its indices are written as
/// `UNSIGNED_INT` and each attribute as `FLOAT`, dequantized, with `POSITION`'s bounds, into new buffer views. Integer
/// data the accessor declares `normalized` is read in [0, 1] (or [−1, 1] when signed), as glTF reads it; integer data
/// it does not (`KHR_mesh_quantization`) keeps its values. The extension leaves the primitive and
/// `extensionsUsed`/`extensionsRequired`, as does `KHR_mesh_quantization` when no primitive's attribute is left
/// quantized. Images, materials, textures, nodes and every other buffer view are kept, the binary chunk re-packed on
/// 4-byte boundaries; a buffer view only Draco read is dropped when every extension the file uses is one known not to
/// name buffer views, and kept otherwise. What cannot be decoded is refused with a sentence: a primitive that draws
/// something other than triangles, has morph targets, joints or an attribute outside its Draco data, data outside the
/// file, and malformed or oversized input.
public enum DracoGLB {
    /// The extension's name.
    public static let extensionName = "KHR_draco_mesh_compression"
    /// The largest GLB read: 256 MiB, above the 200 MiB a page's download may be.
    public static let maximumInputBytes = 256 * 1024 * 1024
    /// The largest GLB written: 1 GiB.
    public static let maximumOutputBytes = 1024 * 1024 * 1024

    /// What a rewrite decoded.
    public struct Summary: Sendable, Equatable {
        /// The primitives decoded.
        public var primitives: Int
        /// Their triangles.
        public var triangles: Int
    }

    /// Whether `url` is a GLB that declares `KHR_draco_mesh_compression` as used or required. Reads only the header
    /// and the JSON chunk; anything unreadable is `false`.
    public static func declaresDraco(_ url: URL) -> Bool {
        declares(extensionName, url)
    }

    /// Whether `url` is a GLB that declares the extension `name` as used or required. Reads only the header and the JSON
    /// chunk; anything unreadable is `false`.
    static func declares(_ name: String, _ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 20), header.count == 20,
            header.prefix(4) == Data("glTF".utf8)
        else { return false }
        let length = Int(GLBFile.uint32(header, at: 12))
        guard length > 0, length <= 64 * 1024 * 1024, let json = try? handle.read(upToCount: length),
            let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any]
        else { return false }
        let used = (object["extensionsUsed"] as? [String] ?? []) + (object["extensionsRequired"] as? [String] ?? [])
        return used.contains(name)
    }

    /// Rewrites the GLB at `source` as a plain one at `destination`, which is replaced. A failure writes nothing.
    @discardableResult
    public static func decode(_ source: URL, to destination: URL) throws(DracoGLBError) -> Summary {
        let size: Int
        do {
            let values = try source.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values.isRegularFile == true, let bytes = values.fileSize else {
                throw DracoGLBError.unreadable("it is not a regular file")
            }
            size = bytes
        } catch let error as DracoGLBError {
            throw error
        } catch {
            throw .unreadable(error.localizedDescription)
        }
        guard size <= maximumInputBytes else { throw .tooLarge }
        let data: Data
        do {
            data = try Data(contentsOf: source, options: .mappedIfSafe)
        } catch {
            throw .unreadable(error.localizedDescription)
        }
        let (output, summary) = try decode(data)
        do {
            try? FileManager.default.removeItem(at: destination)
            try output.write(to: destination, options: .atomic)
        } catch {
            throw .writeFailed(error.localizedDescription)
        }
        return summary
    }

    /// `data`, a GLB, rewritten as a plain GLB.
    static func decode(_ data: Data) throws(DracoGLBError) -> (Data, Summary) {
        guard data.count <= maximumInputBytes else { throw .tooLarge }
        var file = try GLBFile(data)
        var rewriter = Rewriter(file: file)
        let summary = try rewriter.run()
        file = rewriter.file
        return (try file.encoded(), summary)
    }

    /// The extensions known not to name a buffer view, so a view only Draco read can be dropped and the rest renumbered.
    static let extensionsNamingNoBufferView: Set<String> = [
        extensionName, "KHR_mesh_quantization", "KHR_texture_transform", "KHR_lights_punctual",
        "KHR_materials_emissive_strength", "KHR_materials_clearcoat", "KHR_materials_ior", "KHR_materials_specular",
        "KHR_materials_sheen", "KHR_materials_transmission", "KHR_materials_volume", "KHR_materials_unlit",
        "KHR_materials_variants", "KHR_materials_iridescence", "KHR_materials_anisotropy",
        "KHR_materials_dispersion", "KHR_texture_basisu", "EXT_texture_webp", "EXT_texture_avif",
        "EXT_mesh_gpu_instancing",
    ]
}

/// Why a Draco GLB could not be rewritten.
public enum DracoGLBError: Error, Sendable, Equatable, CustomStringConvertible {
    case unreadable(String)
    /// The file breaks glTF's rules: what is wrong.
    case malformed(String)
    /// The file uses something the rewrite does not decode: what.
    case unsupported(String)
    /// Draco refused a primitive's data: which primitive, and Draco's reason.
    case decodeFailed(primitive: String, reason: String)
    case tooLarge
    case writeFailed(String)

    public var description: String {
        switch self {
        case .unreadable(let reason): "The GLB could not be read: \(reason)."
        case .malformed(let reason): "The GLB is malformed: \(reason)."
        case .unsupported(let what): "The GLB uses something Drawing Room cannot decode: \(what)."
        case .decodeFailed(let primitive, let reason): "The Draco data of \(primitive) could not be decoded: \(reason)."
        case .tooLarge: "The GLB is too large to decode: it would be larger than 1 GiB, or is larger than 256 MiB."
        case .writeFailed(let reason): "The decoded GLB could not be written: \(reason)."
        }
    }
}

// MARK: The container

/// A GLB's JSON and binary chunks.
struct GLBFile {
    var json: [String: Any]
    var binary: Data

    static let magic: UInt32 = 0x4654_6C67  // "glTF"
    static let jsonChunk: UInt32 = 0x4E4F_534A  // "JSON"
    static let binaryChunk: UInt32 = 0x004E_4942  // "BIN\0"

    init(json: [String: Any], binary: Data) {
        self.json = json
        self.binary = binary
    }

    /// Reads a GLB 2.0 container: its header, its JSON chunk and its binary chunk, if any, each inside the file.
    init(_ data: Data) throws(DracoGLBError) {
        let bytes = Data(data)
        guard bytes.count >= 20, Self.uint32(bytes, at: 0) == Self.magic else {
            throw .malformed("it does not begin with a GLB header")
        }
        guard Self.uint32(bytes, at: 4) == 2 else { throw .unsupported("a GLB container other than version 2") }
        let total = Int(Self.uint32(bytes, at: 8))
        guard total <= bytes.count, total >= 20 else {
            throw .malformed("its header gives a length of \(total) bytes, and the file holds \(bytes.count)")
        }
        let jsonLength = Int(Self.uint32(bytes, at: 12))
        guard Self.uint32(bytes, at: 16) == Self.jsonChunk, jsonLength > 0, jsonLength <= total - 20 else {
            throw .malformed("its first chunk is not JSON that fits in the file")
        }
        let jsonData = bytes.subdata(in: 20..<(20 + jsonLength))
        guard let object = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw .malformed("its JSON chunk cannot be read as a JSON object")
        }
        json = object
        binary = Data()
        var offset = 20 + jsonLength
        offset += (4 - offset % 4) % 4
        if offset + 8 <= total {
            let length = Int(Self.uint32(bytes, at: offset))
            if Self.uint32(bytes, at: offset + 4) == Self.binaryChunk {
                guard length <= total - offset - 8 else {
                    throw .malformed("its binary chunk runs past the file's end")
                }
                binary = bytes.subdata(in: (offset + 8)..<(offset + 8 + length))
            }
        }
    }

    /// The GLB's bytes: the JSON padded with spaces and the binary with zeros, each to 4 bytes.
    func encoded() throws(DracoGLBError) -> Data {
        var text: Data
        do {
            text = try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys, .withoutEscapingSlashes])
        } catch {
            throw .writeFailed("its JSON could not be written: \(error.localizedDescription)")
        }
        while text.count % 4 != 0 { text.append(0x20) }
        var body = binary
        while body.count % 4 != 0 { body.append(0) }
        let total = 12 + 8 + text.count + (body.isEmpty ? 0 : 8 + body.count)
        guard total <= DracoGLB.maximumOutputBytes else { throw .tooLarge }
        var out = Data(capacity: total)
        func append(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { out.append(contentsOf: $0) } }
        append(Self.magic)
        append(2)
        append(UInt32(total))
        append(UInt32(text.count))
        append(Self.jsonChunk)
        out.append(text)
        if !body.isEmpty {
            append(UInt32(body.count))
            append(Self.binaryChunk)
            out.append(body)
        }
        return out
    }

    static func uint32(_ data: Data, at offset: Int) -> UInt32 {
        let start = data.startIndex + offset
        return data[start..<(start + 4)].enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * $1.offset) }
    }
}

// MARK: Decoding

/// A decoded Draco mesh, freed with its owner.
private final class DracoMesh {
    let pointer: OpaquePointer

    init(_ data: Data) throws(DracoGLBError) {
        var message = [CChar](repeating: 0, count: 512)
        let decoded = data.withUnsafeBytes { raw -> OpaquePointer? in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return nil }
            return cdraco_decode(base, raw.count, &message, message.count)
        }
        guard let decoded else {
            let reason = String(decoding: message.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            throw .decodeFailed(primitive: "", reason: reason.isEmpty ? "the data is empty" : reason)
        }
        pointer = decoded
    }

    deinit { cdraco_free(pointer) }

    var points: Int { Int(cdraco_point_count(pointer)) }
    var faces: Int { Int(cdraco_face_count(pointer)) }

    func indices() -> [UInt32]? {
        var out = [UInt32](repeating: 0, count: faces * 3)
        let status = out.withUnsafeMutableBufferPointer { cdraco_read_indices(pointer, $0.baseAddress, $0.count) }
        return status == 0 ? out : nil
    }

    func attribute(_ id: UInt32) -> cdraco_attribute_info? {
        var info = cdraco_attribute_info()
        return cdraco_attribute(pointer, id, &info) == 0 ? info : nil
    }

    func values(_ id: UInt32, components: Int) -> [Float]? {
        var out = [Float](repeating: 0, count: points * components)
        let status = out.withUnsafeMutableBufferPointer { cdraco_read_attribute(pointer, id, $0.baseAddress, $0.count) }
        return status == 0 ? out : nil
    }
}

/// One pass over a GLB's primitives.
struct Rewriter {
    var file: GLBFile
    /// The new buffer views' bytes, each placed after the kept views when the binary is re-packed.
    private var added: [(view: [String: Any], data: Data)] = []
    private var addedBytes = 0
    /// The accessors already rewritten in their own place.
    private var rewritten: Set<Int> = []
    /// Where each accessor's data from one Draco source went, so primitives sharing both share the result.
    private var placed: [String: Int] = [:]
    /// The buffer views a primitive's Draco data lives in.
    private var dracoViews: Set<Int> = []

    init(file: GLBFile) {
        self.file = file
    }

    mutating func run() throws(DracoGLBError) -> DracoGLB.Summary {
        var json = file.json
        let buffers = json["buffers"] as? [[String: Any]] ?? []
        if buffers.count > 1 || buffers.contains(where: { $0["uri"] != nil }) {
            throw .unsupported("data in a buffer outside the GLB's binary chunk")
        }
        var accessors = json["accessors"] as? [[String: Any]] ?? []
        /// The accessors as the file wrote them, whose component types say how the data is read.
        let originals = accessors
        let views = json["bufferViews"] as? [[String: Any]] ?? []
        guard var meshes = json["meshes"] as? [[String: Any]] else {
            throw .malformed("it has no meshes")
        }
        var summary = DracoGLB.Summary(primitives: 0, triangles: 0)
        var decodedViews: [Int: DracoMesh] = [:]
        for meshIndex in meshes.indices {
            guard var primitives = meshes[meshIndex]["primitives"] as? [[String: Any]] else {
                throw .malformed("mesh \(meshIndex + 1) has no primitives")
            }
            let meshName = (meshes[meshIndex]["name"] as? String).map { "mesh \"\($0)\"" } ?? "mesh \(meshIndex + 1)"
            for primitiveIndex in primitives.indices {
                var primitive = primitives[primitiveIndex]
                var extensions = primitive["extensions"] as? [String: Any] ?? [:]
                guard let draco = extensions[DracoGLB.extensionName] else { continue }
                let label = "\(meshName)'s primitive \(primitiveIndex + 1)"
                guard let draco = draco as? [String: Any], let viewIndex = Self.integer(draco["bufferView"]),
                    let map = draco["attributes"] as? [String: Any]
                else { throw .malformed("\(label) names no Draco buffer view or attributes") }
                if let mode = primitive["mode"], Self.integer(mode) != 4 {
                    throw .unsupported("\(label) draws something other than triangles")
                }
                if primitive["targets"] != nil { throw .unsupported("\(label) has morph targets") }
                guard var attributes = primitive["attributes"] as? [String: Any], !attributes.isEmpty else {
                    throw .malformed("\(label) has no attributes")
                }
                guard views.indices.contains(viewIndex) else {
                    throw .malformed("\(label) names buffer view \(viewIndex), which does not exist")
                }
                let mesh: DracoMesh
                if let cached = decodedViews[viewIndex] {
                    mesh = cached
                } else {
                    let bytes = try bytes(of: views[viewIndex], index: viewIndex)
                    do {
                        mesh = try DracoMesh(bytes)
                    } catch {
                        guard case .decodeFailed(_, let reason) = error else { throw error }
                        throw .decodeFailed(primitive: label, reason: reason)
                    }
                    decodedViews[viewIndex] = mesh
                }
                dracoViews.insert(viewIndex)
                let points = mesh.points
                guard points > 0, mesh.faces > 0 else {
                    throw .decodeFailed(primitive: label, reason: "it holds no triangles")
                }

                // Indices.
                guard let indices = mesh.indices() else {
                    throw .decodeFailed(primitive: label, reason: "a face names a point that does not exist")
                }
                let given = Self.integer(primitive["indices"])
                if let given, !originals.indices.contains(given) {
                    throw .malformed("\(label)'s indices name accessor \(given), which does not exist")
                }
                let (indexAccessor, isPlaced) = place(given, source: "\(viewIndex)/indices", in: &accessors)
                primitive["indices"] = indexAccessor
                if !isPlaced {
                    var data = Data(capacity: indices.count * 4)
                    for value in indices { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
                    accessors[indexAccessor] = Self.kept(from: accessors[indexAccessor]).merging([
                        "bufferView": try add(data, target: 34963), "byteOffset": 0, "componentType": 5125,
                        "count": indices.count, "type": "SCALAR",
                    ]) { $1 }
                }

                // Attributes.
                for (name, value) in attributes.sorted(by: { $0.key < $1.key }) {
                    if name.hasPrefix("JOINTS_") { throw .unsupported("\(label) has joints (\(name))") }
                    guard let given = Self.integer(value), originals.indices.contains(given) else {
                        throw .malformed("\(label)'s \(name) names an accessor that does not exist")
                    }
                    guard let id = Self.integer(map[name]), id >= 0, id <= Int(UInt32.max) else {
                        throw .unsupported("\(label)'s \(name) is not in its Draco data")
                    }
                    let accessor = originals[given]
                    guard let type = accessor["type"] as? String, let components = Self.components[type] else {
                        throw .malformed("\(label)'s \(name) accessor has no type glTF allows for an attribute")
                    }
                    if accessor["sparse"] != nil { throw .unsupported("\(label)'s \(name) is sparse") }
                    guard let info = mesh.attribute(UInt32(id)) else {
                        throw .decodeFailed(
                            primitive: label, reason: "its Draco data has no attribute \(id) for \(name)")
                    }
                    guard Int(info.components) == components else {
                        throw .decodeFailed(
                            primitive: label,
                            reason: "\(name) has \(info.components) components in the Draco data and \(components) "
                                + "in its accessor")
                    }
                    let (accessorIndex, isPlaced) = place(given, source: "\(viewIndex)/\(id)", in: &accessors)
                    attributes[name] = accessorIndex
                    if isPlaced { continue }
                    guard var floats = mesh.values(UInt32(id), components: components) else {
                        throw .decodeFailed(primitive: label, reason: "\(name)'s values cannot be read as numbers")
                    }
                    let componentType = Self.integer(accessor["componentType"]) ?? 5126
                    let normalized = (accessor["normalized"] as? Bool) ?? false
                    if normalized, !info.normalized, Self.integerTypes.contains(info.data_type),
                        let maximum = Self.normalizedMaximum[componentType]
                    {
                        for index in floats.indices { floats[index] = max(-1, floats[index] / maximum) }
                    }
                    guard floats.allSatisfy(\.isFinite) else {
                        throw .decodeFailed(primitive: label, reason: "\(name) holds a value that is not a number")
                    }
                    var data = Data(capacity: floats.count * 4)
                    for float in floats {
                        withUnsafeBytes(of: float.bitPattern.littleEndian) { data.append(contentsOf: $0) }
                    }
                    let view = try add(data, target: 34962)
                    var replaced = Self.kept(from: accessor).merging([
                        "bufferView": view, "byteOffset": 0, "componentType": 5126, "count": points, "type": type,
                    ]) { $1 }
                    if name == "POSITION" {
                        var low = [Float](repeating: .infinity, count: components)
                        var high = [Float](repeating: -.infinity, count: components)
                        for (index, float) in floats.enumerated() {
                            low[index % components] = min(low[index % components], float)
                            high[index % components] = max(high[index % components], float)
                        }
                        replaced["min"] = low.map(Double.init)
                        replaced["max"] = high.map(Double.init)
                    }
                    accessors[accessorIndex] = replaced
                }
                primitive["attributes"] = attributes
                extensions[DracoGLB.extensionName] = nil
                primitive["extensions"] = extensions.isEmpty ? nil : extensions
                primitives[primitiveIndex] = primitive
                summary.primitives += 1
                summary.triangles += mesh.faces
            }
            meshes[meshIndex]["primitives"] = primitives
        }
        guard summary.primitives > 0 else { throw .malformed("no primitive holds Draco data") }
        json["meshes"] = meshes
        json["accessors"] = accessors
        Self.removeExtension(DracoGLB.extensionName, from: &json)
        if Self.everyAttributeIsFloat(json) { Self.removeExtension("KHR_mesh_quantization", from: &json) }
        file.json = json
        try repack()
        return summary
    }

    /// Bytes of a buffer view, inside the binary chunk.
    private func bytes(of view: [String: Any], index: Int) throws(DracoGLBError) -> Data {
        let offset = Self.integer(view["byteOffset"]) ?? 0
        guard let length = Self.integer(view["byteLength"]), length > 0, offset >= 0,
            Self.integer(view["buffer"]) ?? 0 == 0
        else { throw .malformed("buffer view \(index) has no length in the binary chunk") }
        guard offset <= file.binary.count, length <= file.binary.count - offset else {
            throw .malformed("buffer view \(index) runs past the end of the binary chunk")
        }
        guard length <= Int(CDRACO_MAXIMUM_INPUT_BYTES) else { throw .tooLarge }
        let start = file.binary.startIndex + offset
        return file.binary.subdata(in: start..<(start + length))
    }

    /// Adds a buffer view holding `data`, placed when the binary is re-packed; returns its index.
    private mutating func add(_ data: Data, target: Int) throws(DracoGLBError) -> Int {
        addedBytes += data.count + 3
        guard addedBytes + file.binary.count <= DracoGLB.maximumOutputBytes else { throw .tooLarge }
        let views = file.json["bufferViews"] as? [[String: Any]] ?? []
        added.append((["buffer": 0, "byteLength": data.count, "target": target], data))
        return views.count + added.count - 1
    }

    /// The accessor that takes the data `source` holds for accessor `given`, and whether it holds it already. Primitives
    /// may name one accessor and each compress its own data for it: the first keeps the accessor, and each other source
    /// gets a copy (decision 1861). A new accessor when `given` is `nil`.
    private mutating func place(
        _ given: Int?, source: String, in accessors: inout [[String: Any]]
    ) -> (index: Int, isPlaced: Bool) {
        guard let given else {
            accessors.append([:])
            return (accessors.count - 1, false)
        }
        let key = "\(given)/\(source)"
        if let index = placed[key] { return (index, true) }
        var index = given
        if !rewritten.insert(given).inserted {
            accessors.append(Self.kept(from: accessors[given]))
            index = accessors.count - 1
        }
        placed[key] = index
        return (index, false)
    }

    /// Writes the binary chunk again: the views kept, then the views added, each on a 4-byte boundary. A view only
    /// Draco read is dropped, and the rest renumbered, when every extension used is known not to name a view.
    private mutating func repack() throws(DracoGLBError) {
        var json = file.json
        var views = json["bufferViews"] as? [[String: Any]] ?? []
        let used = Set(json["extensionsUsed"] as? [String] ?? [])
        var accessors = json["accessors"] as? [[String: Any]] ?? []
        var images = json["images"] as? [[String: Any]] ?? []
        var referenced = Set<Int>()
        for accessor in accessors {
            if let view = Self.integer(accessor["bufferView"]) { referenced.insert(view) }
            if let sparse = accessor["sparse"] as? [String: Any] {
                for part in ["indices", "values"] {
                    if let view = Self.integer((sparse[part] as? [String: Any])?["bufferView"]) {
                        referenced.insert(view)
                    }
                }
            }
        }
        for image in images { if let view = Self.integer(image["bufferView"]) { referenced.insert(view) } }
        let canDrop = used.isSubset(of: DracoGLB.extensionsNamingNoBufferView)
        let dropped = canDrop ? dracoViews.subtracting(referenced) : []

        let total = views.count + added.count
        var renumbered = [Int?](repeating: nil, count: total)
        var binary = Data()
        var kept: [[String: Any]] = []
        func align() { while binary.count % 4 != 0 { binary.append(0) } }
        for (index, view) in views.enumerated() where !dropped.contains(index) {
            var view = view
            let offset = Self.integer(view["byteOffset"]) ?? 0
            let length = Self.integer(view["byteLength"]) ?? 0
            guard offset >= 0, length >= 0, offset <= file.binary.count, length <= file.binary.count - offset,
                Self.integer(view["buffer"]) ?? 0 == 0
            else { throw .malformed("buffer view \(index) runs past the end of the binary chunk") }
            align()
            let start = file.binary.startIndex + offset
            view["byteOffset"] = binary.count
            binary.append(file.binary[start..<(start + length)])
            renumbered[index] = kept.count
            kept.append(view)
        }
        for (position, entry) in added.enumerated() {
            align()
            var view = entry.view
            view["byteOffset"] = binary.count
            binary.append(entry.data)
            renumbered[views.count + position] = kept.count
            kept.append(view)
        }
        align()
        guard binary.count <= DracoGLB.maximumOutputBytes else { throw .tooLarge }
        views = kept
        func map(_ value: Any?) -> Int? { Self.integer(value).flatMap { $0 < total ? renumbered[$0] : nil } }
        for index in accessors.indices {
            if accessors[index]["bufferView"] != nil {
                accessors[index]["bufferView"] = map(accessors[index]["bufferView"])
            }
            if var sparse = accessors[index]["sparse"] as? [String: Any] {
                for part in ["indices", "values"] {
                    if var entry = sparse[part] as? [String: Any] {
                        entry["bufferView"] = map(entry["bufferView"])
                        sparse[part] = entry
                    }
                }
                accessors[index]["sparse"] = sparse
            }
        }
        for index in images.indices where images[index]["bufferView"] != nil {
            images[index]["bufferView"] = map(images[index]["bufferView"])
        }
        json["bufferViews"] = views
        json["accessors"] = accessors
        if json["images"] != nil { json["images"] = images }
        var buffers = json["buffers"] as? [[String: Any]] ?? [[:]]
        if buffers.isEmpty { buffers = [[:]] }
        buffers[0]["byteLength"] = binary.count
        json["buffers"] = buffers
        file.json = json
        file.binary = binary
    }

    // MARK: Helpers

    static let components = ["SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4]
    /// Draco's integer data types, by its numbers.
    static let integerTypes: Set<Int32> = [1, 2, 3, 4, 5, 6, 7, 8]
    /// The divisor glTF reads a normalized component type by.
    static let normalizedMaximum: [Int: Float] = [5120: 127, 5121: 255, 5122: 32_767, 5123: 65_535]

    /// What an accessor keeps when its data is replaced: its name, extensions and extras.
    static func kept(from accessor: [String: Any]) -> [String: Any] {
        accessor.filter { ["name", "extensions", "extras"].contains($0.key) }
    }

    static func integer(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let double = number.doubleValue
        guard double.rounded() == double, abs(double) < 1e15 else { return nil }
        return number.intValue
    }

    static func removeExtension(_ name: String, from json: inout [String: Any]) {
        for key in ["extensionsUsed", "extensionsRequired"] {
            guard let list = json[key] as? [String] else { continue }
            let rest = list.filter { $0 != name }
            json[key] = rest.isEmpty ? nil : rest
        }
    }

    /// Whether every primitive's attributes are `FLOAT`, so `KHR_mesh_quantization` is no longer needed.
    static func everyAttributeIsFloat(_ json: [String: Any]) -> Bool {
        let accessors = json["accessors"] as? [[String: Any]] ?? []
        for mesh in json["meshes"] as? [[String: Any]] ?? [] {
            for primitive in mesh["primitives"] as? [[String: Any]] ?? [] {
                var names = Array((primitive["attributes"] as? [String: Any] ?? [:]).values)
                for target in primitive["targets"] as? [[String: Any]] ?? [] { names += Array(target.values) }
                for value in names {
                    guard let index = integer(value), accessors.indices.contains(index),
                        integer(accessors[index]["componentType"]) == 5126
                    else { return false }
                }
            }
        }
        return true
    }
}
