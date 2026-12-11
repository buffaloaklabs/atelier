import Foundation

/// Made-up glTF 2.0 binary models built from boxes, written byte by byte at run time, for tests and screenshots: no
/// retailer's or service's model is in the repo (decision 437).
public enum SyntheticGLB {
    /// Writes `boxes` as a GLB at `url`: one mesh per box with positions, normals and `TEXCOORD_0`, and one material per
    /// box (its color, or with `texture` an embedded PNG every box reads through its coordinates, or with
    /// `externalImageURI` an image that points outside the file, for the hostile test, or with `webPTexture` a WebP image
    /// named only through the required `EXT_texture_webp`); `extensionsRequired` is declared
    /// as used and required, such as Draco's, without its data. `subdivisions` splits each face
    /// into a grid of that many quads a side, so a test can make a dense mesh. With `frontAlongX` the model is written
    /// in Tripo's frame: its front (+z) turned to +x, centered on the origin and scaled so its longest side is 1.
    public static func write(
        _ boxes: [SyntheticPieceModel.Box], subdivisions: Int = 1, texture: Data? = nil,
        externalImageURI: String? = nil, webPTexture: Data? = nil, frontAlongX: Bool = false,
        extensionsRequired: [String] = [], to url: URL
    ) throws {
        let steps = max(1, subdivisions)
        var placed = boxes
        if frontAlongX { placed = tripoFrame(boxes) }
        var binary = Data()
        var bufferViews: [[String: Any]] = []
        var accessors: [[String: Any]] = []
        var meshes: [[String: Any]] = []
        var nodes: [[String: Any]] = []
        var materials: [[String: Any]] = []

        func addView(_ data: Data, target: Int?) -> Int {
            while binary.count % 4 != 0 { binary.append(0) }
            var view: [String: Any] = ["buffer": 0, "byteOffset": binary.count, "byteLength": data.count]
            if let target { view["target"] = target }
            binary.append(data)
            bufferViews.append(view)
            return bufferViews.count - 1
        }

        for (index, box) in placed.enumerated() {
            let geometry = boxGeometry(box, steps: steps)
            let positions = addView(floats(geometry.positions.flatMap { [$0.x, $0.y, $0.z] }), target: 34962)
            let normals = addView(floats(geometry.normals.flatMap { [$0.x, $0.y, $0.z] }), target: 34962)
            let coordinates = addView(floats(geometry.coordinates.flatMap { [$0.x, $0.y] }), target: 34962)
            var indexData = Data(capacity: geometry.indices.count * 4)
            for value in geometry.indices {
                withUnsafeBytes(of: value.littleEndian) { indexData.append(contentsOf: $0) }
            }
            let indices = addView(indexData, target: 34963)
            let low = geometry.positions.reduce(SIMD3<Float>(repeating: .infinity)) { pointwiseMin($0, $1) }
            let high = geometry.positions.reduce(SIMD3<Float>(repeating: -.infinity)) { pointwiseMax($0, $1) }
            let base = accessors.count
            accessors.append([
                "bufferView": positions, "componentType": 5126, "count": geometry.positions.count, "type": "VEC3",
                "min": [low.x, low.y, low.z], "max": [high.x, high.y, high.z],
            ])
            accessors.append([
                "bufferView": normals, "componentType": 5126, "count": geometry.normals.count, "type": "VEC3",
            ])
            accessors.append([
                "bufferView": coordinates, "componentType": 5126, "count": geometry.coordinates.count, "type": "VEC2",
            ])
            accessors.append([
                "bufferView": indices, "componentType": 5125, "count": geometry.indices.count, "type": "SCALAR",
            ])
            meshes.append([
                "name": "Box\(index)",
                "primitives": [
                    [
                        "attributes": ["POSITION": base, "NORMAL": base + 1, "TEXCOORD_0": base + 2],
                        "indices": base + 3, "material": index, "mode": 4,
                    ]
                ],
            ])
            nodes.append(["mesh": index, "name": "Box\(index)"])
            var pbr: [String: Any] = [
                "baseColorFactor": [box.color.x, box.color.y, box.color.z, 1.0], "metallicFactor": 0.0,
                "roughnessFactor": 0.8,
            ]
            if texture != nil || externalImageURI != nil || webPTexture != nil {
                pbr["baseColorTexture"] = ["index": 0]
                pbr["baseColorFactor"] = [1.0, 1.0, 1.0, 1.0]
            }
            materials.append(["name": "Color\(index)", "pbrMetallicRoughness": pbr])
        }

        var document: [String: Any] = [
            "asset": ["version": "2.0", "generator": "Drawing Room SyntheticGLB"],
            "scene": 0,
            "scenes": [["nodes": Array(0..<nodes.count)]],
            "nodes": nodes,
            "meshes": meshes,
            "materials": materials,
            "accessors": accessors,
        ]
        if let texture {
            let view = addView(texture, target: nil)
            document["images"] = [["bufferView": view, "mimeType": "image/png"]]
            document["textures"] = [["source": 0]]
        } else if let webPTexture {
            // As IKEA's are: the image is WebP, named only through `EXT_texture_webp`, which is required (decision 598).
            let view = addView(webPTexture, target: nil)
            document["images"] = [["bufferView": view, "mimeType": "image/webp"]]
            document["textures"] = [["extensions": ["EXT_texture_webp": ["source": 0]]]]
        } else if let externalImageURI {
            document["images"] = [["uri": externalImageURI]]
            document["textures"] = [["source": 0]]
        }
        let required = extensionsRequired + (webPTexture == nil ? [] : ["EXT_texture_webp"])
        if !required.isEmpty {
            document["extensionsUsed"] = required
            document["extensionsRequired"] = required
        }
        while binary.count % 4 != 0 { binary.append(0) }
        document["bufferViews"] = bufferViews
        document["buffers"] = [["byteLength": binary.count]]

        var json = try JSONSerialization.data(withJSONObject: document, options: [.sortedKeys])
        while json.count % 4 != 0 { json.append(0x20) }
        var file = Data()
        func append(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { file.append(contentsOf: $0) } }
        append(0x4654_6C67)  // "glTF"
        append(2)
        append(UInt32(12 + 8 + json.count + 8 + binary.count))
        append(UInt32(json.count))
        append(0x4E4F_534A)  // "JSON"
        file.append(json)
        append(UInt32(binary.count))
        append(0x004E_4942)  // "BIN\0"
        file.append(binary)
        try file.write(to: url)
    }

    /// The triangles each box makes with `steps` quads a side per face.
    public static func triangleCount(boxes: Int, subdivisions: Int) -> Int {
        boxes * 6 * subdivisions * subdivisions * 2
    }

    /// A made-up 4 by 4 lossless WebP of one blue, 38 bytes: ImageIO reads WebP but cannot write it.
    public static let webP = Data(base64Encoded: "UklGRh4AAABXRUJQVlA4TBEAAAAvA8AAAAdQvKIUuf+BiOh/AAA=")!

    /// A 4 by 4 PNG of one color, for a made-up texture.
    public static func png(red: UInt8, green: UInt8, blue: UInt8, side: Int = 4) -> Data {
        var raw = Data()
        for _ in 0..<side {
            raw.append(0)
            for _ in 0..<side { raw.append(contentsOf: [red, green, blue]) }
        }
        func chunk(_ type: String, _ body: Data) -> Data {
            var data = Data()
            withUnsafeBytes(of: UInt32(body.count).bigEndian) { data.append(contentsOf: $0) }
            let typed = Data(type.utf8) + body
            data.append(typed)
            withUnsafeBytes(of: crc32(typed).bigEndian) { data.append(contentsOf: $0) }
            return data
        }
        var header = Data()
        withUnsafeBytes(of: UInt32(side).bigEndian) { header.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt32(side).bigEndian) { header.append(contentsOf: $0) }
        header.append(contentsOf: [8, 2, 0, 0, 0])
        return Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + chunk("IHDR", header)
            + chunk("IDAT", zlibStored(raw)) + chunk("IEND", Data())
    }

    // MARK: Geometry

    private struct Geometry {
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var coordinates: [SIMD2<Float>] = []
        var indices: [UInt32] = []
    }

    /// Six faces, each a grid of `steps` by `steps` quads with its own vertices, wound counterclockwise seen from
    /// outside.
    private static func boxGeometry(_ box: SyntheticPieceModel.Box, steps: Int) -> Geometry {
        let low = SIMD3<Float>(box.min)
        let high = SIMD3<Float>(box.max)
        let center = (low + high) / 2
        let half = (high - low) / 2
        // Each face: its normal and two axes whose cross product is the normal.
        let faces: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = [
            (SIMD3(1, 0, 0), SIMD3(0, 0, -1), SIMD3(0, 1, 0)), (SIMD3(-1, 0, 0), SIMD3(0, 0, 1), SIMD3(0, 1, 0)),
            (SIMD3(0, 1, 0), SIMD3(1, 0, 0), SIMD3(0, 0, -1)), (SIMD3(0, -1, 0), SIMD3(1, 0, 0), SIMD3(0, 0, 1)),
            (SIMD3(0, 0, 1), SIMD3(1, 0, 0), SIMD3(0, 1, 0)), (SIMD3(0, 0, -1), SIMD3(-1, 0, 0), SIMD3(0, 1, 0)),
        ]
        var geometry = Geometry()
        for (normal, u, v) in faces {
            let base = UInt32(geometry.positions.count)
            for row in 0...steps {
                for column in 0...steps {
                    let a = Float(column) / Float(steps)
                    let b = Float(row) / Float(steps)
                    let local = normal + u * (2 * a - 1) + v * (2 * b - 1)
                    geometry.positions.append(center + local * half)
                    geometry.normals.append(normal)
                    geometry.coordinates.append(SIMD2(a, b))
                }
            }
            let width = UInt32(steps + 1)
            for row in 0..<UInt32(steps) {
                for column in 0..<UInt32(steps) {
                    let corner = base + row * width + column
                    geometry.indices += [
                        corner, corner + 1, corner + width + 1, corner, corner + width + 1, corner + width,
                    ]
                }
            }
        }
        return geometry
    }

    /// The boxes in Tripo's frame: front (+z) turned to +x (a quarter turn counterclockwise from above), centered on
    /// the origin, longest side 1.
    static func tripoFrame(_ boxes: [SyntheticPieceModel.Box]) -> [SyntheticPieceModel.Box] {
        func turned(_ point: SIMD3<Double>) -> SIMD3<Double> { SIMD3(point.z, point.y, -point.x) }
        let turnedBoxes = boxes.map { box in
            let a = turned(box.min)
            let b = turned(box.max)
            return SyntheticPieceModel.Box(min: pointwiseMin(a, b), max: pointwiseMax(a, b), color: box.color)
        }
        let low = turnedBoxes.reduce(SIMD3<Double>(repeating: .infinity)) { pointwiseMin($0, $1.min) }
        let high = turnedBoxes.reduce(SIMD3<Double>(repeating: -.infinity)) { pointwiseMax($0, $1.max) }
        let center = (low + high) / 2
        let extent = high - low
        let scale = 1 / max(extent.x, extent.y, extent.z)
        return turnedBoxes.map {
            SyntheticPieceModel.Box(min: ($0.min - center) * scale, max: ($0.max - center) * scale, color: $0.color)
        }
    }

    private static func floats(_ values: [Float]) -> Data {
        var data = Data(capacity: values.count * 4)
        for value in values { withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) } }
        return data
    }

    // MARK: PNG helpers

    /// `data` as a zlib stream of stored (uncompressed) blocks.
    private static func zlibStored(_ data: Data) -> Data {
        var out = Data([0x78, 0x01])
        var offset = 0
        let bytes = [UInt8](data)
        repeat {
            let length = min(65_535, bytes.count - offset)
            let final: UInt8 = offset + length >= bytes.count ? 1 : 0
            out.append(final)
            out.append(contentsOf: [
                UInt8(length & 0xFF), UInt8(length >> 8), UInt8(~length & 0xFF), UInt8((~length >> 8) & 0xFF),
            ])
            out.append(contentsOf: bytes[offset..<(offset + length)])
            offset += length
        } while offset < bytes.count
        var a: UInt32 = 1
        var b: UInt32 = 0
        for byte in bytes {
            a = (a + UInt32(byte)) % 65_521
            b = (b + a) % 65_521
        }
        withUnsafeBytes(of: ((b << 16) | a).bigEndian) { out.append(contentsOf: $0) }
        return out
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = (crc >> 1) ^ (0xEDB8_8320 & (0 &- (crc & 1))) }
        }
        return ~crc
    }
}
