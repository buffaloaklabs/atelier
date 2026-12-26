import AtelierCore
import CDraco
import Foundation
import Testing

@testable import AtelierUSD

/// A Draco GLB rewritten as a plain one (decision 516), over the made-up stool in `Resources/draco/`, whose README says
/// how it was made: two boxes, 24 triangles, 0.8 m wide, 0.9 m tall and 0.5 m deep.
@Suite(.serialized, .usesUSD)
struct DracoGLBTests {
    static func fixture() throws -> URL {
        try #require(
            Bundle.module.url(
                forResource: "made-up-stool-draco", withExtension: "glb", subdirectory: "Resources/draco"))
    }

    static func fixtureFile() throws -> GLBFile {
        try GLBFile(try Data(contentsOf: try fixture()))
    }

    /// The error `body` throws, or `nil` with an issue recorded when it throws none.
    static func error(_ body: () throws(DracoGLBError) -> Void) -> DracoGLBError? {
        do throws(DracoGLBError) {
            try body()
            Issue.record("the GLB was accepted")
            return nil
        } catch {
            return error
        }
    }

    /// `file` rewritten, its JSON and binary read back.
    static func decoded(_ file: GLBFile) throws -> (GLBFile, DracoGLB.Summary) {
        let (data, summary) = try DracoGLB.decode(try file.encoded())
        return (try GLBFile(data), summary)
    }

    static func floats(_ file: GLBFile, accessor index: Int) -> [Float] {
        let accessors = file.json["accessors"] as! [[String: Any]]
        let views = file.json["bufferViews"] as! [[String: Any]]
        let accessor = accessors[index]
        let view = views[accessor["bufferView"] as! Int]
        let offset = view["byteOffset"] as! Int
        let length = view["byteLength"] as! Int
        return stride(from: offset, to: offset + length, by: 4).map {
            Float(bitPattern: GLBFile.uint32(file.binary, at: $0))
        }
    }

    @Test func vendoredVersionIsPinned() {
        #expect(String(cString: cdraco_version()) == "1.5.9")
    }

    @Test func tellsADracoGLB() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let plain = folder.appending(path: "plain.glb")
        try SyntheticGLB.write(SyntheticPieceModel.chair, to: plain)
        #expect(DracoGLB.declaresDraco(try Self.fixture()))
        #expect(!DracoGLB.declaresDraco(plain))
    }

    @Test func decodesTheStool() throws {
        let (file, summary) = try Self.decoded(try Self.fixtureFile())
        #expect(summary == DracoGLB.Summary(primitives: 2, triangles: 24))
        #expect(file.json["extensionsUsed"] == nil)
        #expect(file.json["extensionsRequired"] == nil)
        let accessors = try #require(file.json["accessors"] as? [[String: Any]])
        let views = try #require(file.json["bufferViews"] as? [[String: Any]])
        // The two Draco views are dropped; each primitive adds its indices and three attributes.
        #expect(views.count == 8)
        for view in views { #expect((view["byteOffset"] as? Int ?? 1) % 4 == 0) }
        #expect((file.json["buffers"] as? [[String: Any]])?.first?["byteLength"] as? Int == file.binary.count)
        let mesh = try #require((file.json["meshes"] as? [[String: Any]])?.first)
        let primitives = try #require(mesh["primitives"] as? [[String: Any]])
        let boxes: [(low: SIMD3<Float>, high: SIMD3<Float>)] = [
            (SIMD3(-0.4, 0, -0.25), SIMD3(0.4, 0.45, 0.25)), (SIMD3(-0.4, 0.45, -0.25), SIMD3(0.4, 0.9, -0.15)),
        ]
        for (primitive, box) in zip(primitives, boxes) {
            #expect(primitive["extensions"] == nil)
            #expect(primitive["material"] as? Int == 0)
            let attributes = try #require(primitive["attributes"] as? [String: Int])
            let indices = accessors[try #require(primitive["indices"] as? Int)]
            #expect(indices["componentType"] as? Int == 5125)
            #expect(indices["count"] as? Int == 36)
            for name in ["POSITION", "NORMAL", "TEXCOORD_0"] {
                let accessor = accessors[try #require(attributes[name])]
                #expect(accessor["componentType"] as? Int == 5126)
                #expect(accessor["count"] as? Int == 24)
            }
            let position = try #require(attributes["POSITION"])
            let low = try #require(accessors[position]["min"] as? [Double])
            let high = try #require(accessors[position]["max"] as? [Double])
            for axis in 0..<3 {
                #expect(abs(low[axis] - Double(box.low[axis])) < 0.001)
                #expect(abs(high[axis] - Double(box.high[axis])) < 0.001)
            }
            let normals = Self.floats(file, accessor: try #require(attributes["NORMAL"]))
            #expect(normals.count == 72)
            for start in stride(from: 0, to: normals.count, by: 3) {
                let length = (normals[start..<(start + 3)].map { $0 * $0 }.reduce(0, +)).squareRoot()
                #expect(abs(length - 1) < 0.01)
            }
            let coordinates = Self.floats(file, accessor: try #require(attributes["TEXCOORD_0"]))
            #expect(coordinates.allSatisfy { $0 >= -0.001 && $0 <= 1.001 })
        }
    }

    @Test func decodedStoolConverts() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let plain = folder.appending(path: "stool.glb")
        let summary = try DracoGLB.decode(try Self.fixture(), to: plain)
        #expect(summary.triangles == 24)
        #expect(!DracoGLB.declaresDraco(plain))
        let usdz = folder.appending(path: "stool.usdz")
        try ModelConverter.convert(plain, to: usdz)
        let bounds = try PieceModelCheck.measurement(modelAt: usdz).bounds
        #expect(abs(bounds.width - 0.8) < 0.002)
        #expect(abs(bounds.height - 0.9) < 0.002)
        #expect(abs(bounds.depth - 0.5) < 0.002)
        #expect(try ModelStatistics.triangles(modelAt: usdz) == 24)
    }

    /// Without the rewrite Apple's tools write every point at the origin, and the levels refuse it.
    @Test func undecodedStoolHasNoSize() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let fixture = try Self.fixture()
        do throws(ModelConversionError) {
            _ = try LevelsOfDetail.prepare(candidates: [fixture], workFolder: folder)
            Issue.record("an undecoded Draco model was prepared")
        } catch {
            #expect(error == .noExtent)
            #expect(error.description.contains("no size"))
        }
    }

    @Test func keepsAnEmbeddedTextureAndRenumbersItsView() throws {
        var file = try Self.fixtureFile()
        let png = SyntheticGLB.png(red: 160, green: 110, blue: 60)
        // The image's view goes first, so every Draco view moves up one.
        var views = file.json["bufferViews"] as! [[String: Any]]
        var binary = file.binary
        let imageOffset = binary.count
        binary.append(png)
        while binary.count % 4 != 0 { binary.append(0) }
        views.insert(["buffer": 0, "byteOffset": imageOffset, "byteLength": png.count], at: 0)
        file.binary = binary
        file.json["bufferViews"] = views
        file.json["buffers"] = [["byteLength": binary.count]]
        var meshes = file.json["meshes"] as! [[String: Any]]
        var primitives = meshes[0]["primitives"] as! [[String: Any]]
        for index in primitives.indices {
            var extensions = primitives[index]["extensions"] as! [String: Any]
            var draco = extensions[DracoGLB.extensionName] as! [String: Any]
            draco["bufferView"] = (draco["bufferView"] as! Int) + 1
            extensions[DracoGLB.extensionName] = draco
            primitives[index]["extensions"] = extensions
        }
        meshes[0]["primitives"] = primitives
        file.json["meshes"] = meshes
        file.json["images"] = [["bufferView": 0, "mimeType": "image/png", "name": "MadeUpGrain"]]
        file.json["textures"] = [["source": 0]]
        var materials = file.json["materials"] as! [[String: Any]]
        materials[0]["pbrMetallicRoughness"] = ["baseColorTexture": ["index": 0], "metallicFactor": 0.0]
        file.json["materials"] = materials
        file.json["extensionsUsed"] = [DracoGLB.extensionName, "KHR_mesh_quantization"]

        let (decoded, _) = try Self.decoded(file)
        #expect(decoded.json["extensionsUsed"] == nil)
        let image = try #require((decoded.json["images"] as? [[String: Any]])?.first)
        let imageView = try #require(image["bufferView"] as? Int)
        let view = try #require((decoded.json["bufferViews"] as? [[String: Any]])?[imageView])
        let offset = try #require(view["byteOffset"] as? Int)
        #expect(decoded.binary.subdata(in: offset..<(offset + png.count)) == png)

        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let glb = folder.appending(path: "textured.glb")
        try decoded.encoded().write(to: glb)
        let usdz = folder.appending(path: "textured.usdz")
        try ModelConverter.convert(glb, to: usdz)
        let packed = try Data(contentsOf: usdz)
        #expect(packed.range(of: Data(".png".utf8)) != nil)
        #expect(abs(try PieceModelCheck.measurement(modelAt: usdz).bounds.width - 0.8) < 0.002)
    }

    @Test func malformedDracoDataIsASentence() throws {
        var file = try Self.fixtureFile()
        let view = (file.json["bufferViews"] as! [[String: Any]])[0]
        let offset = view["byteOffset"] as! Int
        let length = view["byteLength"] as! Int
        file.binary.replaceSubrange(offset..<(offset + length), with: Data(repeating: 0x5A, count: length))
        let error = Self.error { () throws(DracoGLBError) in _ = try DracoGLB.decode(try file.encoded()) }
        guard case .decodeFailed(let primitive, _) = error else {
            Issue.record("unexpected \(String(describing: error))")
            return
        }
        #expect(primitive == "mesh \"Body\"'s primitive 1")
        #expect(
            error?.description.hasPrefix("The Draco data of mesh \"Body\"'s primitive 1 could not be decoded") == true)
    }

    @Test func unknownAttributeIDIsASentence() throws {
        var file = try Self.fixtureFile()
        var meshes = file.json["meshes"] as! [[String: Any]]
        var primitives = meshes[0]["primitives"] as! [[String: Any]]
        primitives[1]["extensions"] = [
            DracoGLB.extensionName: ["bufferView": 1, "attributes": ["NORMAL": 0, "POSITION": 7, "TEXCOORD_0": 2]]
        ]
        meshes[0]["primitives"] = primitives
        file.json["meshes"] = meshes
        let error = Self.error { () throws(DracoGLBError) in _ = try DracoGLB.decode(try file.encoded()) }
        #expect(
            error
                == .decodeFailed(
                    primitive: "mesh \"Body\"'s primitive 2", reason: "its Draco data has no attribute 7 for POSITION"))
    }

    @Test func truncatedInputIsASentence() throws {
        let data = try Data(contentsOf: try Self.fixture())
        // The file cut short: its header's length runs past the end.
        let cut = Self.error { () throws(DracoGLBError) in _ = try DracoGLB.decode(data.prefix(data.count / 2)) }
        guard case .malformed = cut else {
            Issue.record("unexpected \(String(describing: cut))")
            return
        }
        // A buffer view that runs past the binary chunk.
        var file = try Self.fixtureFile()
        var views = file.json["bufferViews"] as! [[String: Any]]
        views[1]["byteLength"] = file.binary.count
        file.json["bufferViews"] = views
        let past = Self.error { () throws(DracoGLBError) in _ = try DracoGLB.decode(try file.encoded()) }
        #expect(past == .malformed("buffer view 1 runs past the end of the binary chunk"))
        // The Draco stream itself cut short.
        file = try Self.fixtureFile()
        views = file.json["bufferViews"] as! [[String: Any]]
        views[0]["byteLength"] = 40
        file.json["bufferViews"] = views
        let short = Self.error { () throws(DracoGLBError) in _ = try DracoGLB.decode(try file.encoded()) }
        guard case .decodeFailed(let primitive, let reason) = short else {
            Issue.record("unexpected \(String(describing: short))")
            return
        }
        #expect(primitive == "mesh \"Body\"'s primitive 1")
        #expect(!reason.isEmpty)
    }

    @Test func unsupportedPrimitivesAreRefused() throws {
        for (key, value, expected) in [
            ("mode", 0 as Any, "mesh \"Body\"'s primitive 1 draws something other than triangles"),
            ("targets", [["POSITION": 1]] as Any, "mesh \"Body\"'s primitive 1 has morph targets"),
        ] {
            var file = try Self.fixtureFile()
            var meshes = file.json["meshes"] as! [[String: Any]]
            var primitives = meshes[0]["primitives"] as! [[String: Any]]
            primitives[0][key] = value
            meshes[0]["primitives"] = primitives
            file.json["meshes"] = meshes
            let error = Self.error { () throws(DracoGLBError) in _ = try DracoGLB.decode(try file.encoded()) }
            #expect(error == .unsupported(expected))
        }
        let notGLB = Self.error { () throws(DracoGLBError) in _ = try DracoGLB.decode(Data("made-up text".utf8)) }
        #expect(notGLB == .malformed("it does not begin with a GLB header"))
    }

    /// Two primitives that name the same accessors, each with Draco data of its own, each keep their own points
    /// (decision 1861).
    @Test func primitivesSharingAnAccessorKeepTheirOwnData() throws {
        let original = try Self.fixtureFile()
        let (plain, _) = try Self.decoded(original)
        func primitives(_ file: GLBFile) -> [[String: Any]] {
            (file.json["meshes"] as! [[String: Any]]).flatMap { $0["primitives"] as! [[String: Any]] }
        }
        func accessor(_ primitive: [String: Any], _ name: String) -> Int {
            (primitive["attributes"] as! [String: Int])[name]!
        }
        let expected = primitives(plain).map { Self.floats(plain, accessor: accessor($0, "POSITION")) }
        try #require(expected.count == 2 && expected[0] != expected[1])

        /// The stool with its second primitive's fields replaced by its first's.
        func sharing(_ keys: [String]) -> GLBFile {
            var file = original
            var meshes = file.json["meshes"] as! [[String: Any]]
            var parts = meshes[0]["primitives"] as! [[String: Any]]
            for key in keys { parts[1][key] = parts[0][key] }
            meshes[0]["primitives"] = parts
            file.json["meshes"] = meshes
            return file
        }
        let file = sharing(["attributes", "indices"])
        let (shared, summary) = try Self.decoded(file)
        let found = primitives(shared)
        #expect(summary.triangles == 24)
        #expect(found.map { Self.floats(shared, accessor: accessor($0, "POSITION")) } == expected)
        #expect(found[0]["indices"] as? Int != found[1]["indices"] as? Int)

        // The same Draco data named twice is written once.
        let twice = sharing(["attributes", "indices", "extensions"])
        let same = primitives(try Self.decoded(twice).0)
        #expect(accessor(same[0], "POSITION") == accessor(same[1], "POSITION"))
    }

    /// Bytes changed at random in the Draco data never crash the decoder: each rewrite succeeds or gives a sentence.
    @Test func corruptedDracoDataNeverCrashes() throws {
        let original = try Self.fixtureFile()
        let view = (original.json["bufferViews"] as! [[String: Any]])[0]
        let offset = view["byteOffset"] as! Int
        let length = view["byteLength"] as! Int
        var generator = SeededGenerator(seed: 516)
        for _ in 0..<300 {
            var file = original
            for _ in 0..<Int.random(in: 1...6, using: &generator) {
                let at = offset + Int.random(in: 0..<length, using: &generator)
                file.binary[at] = UInt8.random(in: 0...255, using: &generator)
            }
            do {
                _ = try DracoGLB.decode(try file.encoded())
            } catch {
                #expect(!error.description.isEmpty)
            }
        }
    }
}
