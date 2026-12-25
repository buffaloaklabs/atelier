#if os(macOS)
    import AtelierCore
    import Foundation
    import Testing
    import USDKit
    import simd

    @testable import AtelierUSD

    /// A model mirrored across its own left-right axis into a new file (decision 545), over the made-up sectional, its
    /// chaise toward the front on its left as seen from in front of it.
    @Suite(.usesUSD)
    struct PieceFinisherTests {
        /// The made-up sectional, textured so its coordinates are face-varying, turned by `-frontTurn` and moved off
        /// center, so `frontTurn` brings its front back to +z.
        private static func sectional(frontTurn: Double, in folder: URL) throws -> URL {
            let image = folder.appending(path: "texture.png")
            try SyntheticGLB.png(red: 120, green: 80, blue: 60).write(to: image)
            let url = folder.appending(path: "sectional.usdz")
            try SyntheticPieceModel.write(
                SyntheticPieceModel.sectional, turnedBy: Angle.normalized(-frontTurn), movedBy: SIMD3(0.4, 0.02, -0.3),
                texture: image, to: url)
            return url
        }

        /// The sign of the chaise's side across the piece, in its own frame: −1 on its −x side, +1 on its +x.
        private static func chaiseSide(of url: URL, frontTurn: Double) throws -> Double {
            let shape = try PieceModelCheck.shape(modelAt: url)
            let bounds = shape.footprint.bounds(turnedBy: frontTurn)
            let center = (bounds.min + bounds.max) * 0.5
            // The chaise is all that reaches past the back's 0.9 m depth toward the front.
            let front = shape.footprint.hull.map { $0.rotated(byDegrees: frontTurn) - center }.filter {
                $0.z > bounds.max.z - center.z - 0.5
            }
            let mean = front.map(\.x).reduce(0, +) / Double(front.count)
            return mean < 0 ? -1 : 1
        }

        @Test(arguments: [0.0, 90.0, 270.0])
        func mirroringMovesTheChaiseToTheOtherSide(frontTurn: Double) throws {
            let folder = try temporaryDirectory()
            let source = try Self.sectional(frontTurn: frontTurn, in: folder)
            #expect(try Self.chaiseSide(of: source, frontTurn: frontTurn) == -1)
            let result = try PieceFinisher.finish(
                modelAt: source, request: PieceFinishRequest(mirror: true, frontTurnDegrees: frontTurn),
                to: folder.appending(path: "mirrored.usdz"))
            #expect(result.mirrored)
            #expect(try Self.chaiseSide(of: result.url, frontTurn: frontTurn) == 1)
            // The same size, in the same place.
            let before = try PieceModelCheck.measure(modelAt: source)
            let after = try PieceModelCheck.measure(modelAt: result.url)
            #expect(simd_length(before.min - after.min) < 1e-4 && simd_length(before.max - after.max) < 1e-4)
            #expect(PieceModelCheck.outsideReferences(of: result.url).isEmpty)
        }

        /// A layer of one quad under a group with an `extentsHint`, its coordinates written as `texCoord2f[]`, and
        /// `extra` added to the mesh.
        private static func quad(extra: String = "", in folder: URL) throws -> URL {
            let url = folder.appending(path: "quad.usda")
            try """
            #usda 1.0
            (
                defaultPrim = "Root"
                metersPerUnit = 1
                upAxis = "Y"
            )
            def Xform "Root"
            {
                float3[] extentsHint = [(0, 0, 0), (1, 0, 1)]
                def Mesh "Quad"
                {
                    int[] faceVertexCounts = [4]
                    int[] faceVertexIndices = [0, 1, 2, 3]
                    point3f[] points = [(0, 0, 0), (1, 0, 0), (1, 0, 1), (0, 0, 1)]
                    texCoord2f[] primvars:st = [(0, 0), (1, 0), (1, 1), (0, 1)] (interpolation = "faceVarying")
                    \(extra)
                }
            }
            """.write(to: url, atomically: true, encoding: .utf8)
            return url
        }

        /// `texCoord2f[]` coordinates are reversed with the faces, and the parent's `extentsHint` is cleared; a
        /// face-varying value that cannot be reversed, or an instanced part, refuses the mirror (decision 557).
        @Test func mirroringReversesTexCoordsAndRefusesWhatItCannot() throws {
            let folder = try temporaryDirectory()
            let quad = try Self.quad(in: folder)
            try PieceFinisher.mirror(layerAt: quad, frontTurnDegrees: 0)
            let stage = try USDStage.open(quad)
            let mesh = stage.prim(at: USDLayer.Path("/Root/Quad"))
            let st: USDArray<USDValue.Vec2f> = try #require(mesh.attribute(named: USDToken("primvars:st")).value())
            #expect(st.map(\.x) == [0, 1, 1, 0] && st.map(\.y) == [1, 1, 0, 0])
            let root = stage.prim(at: USDLayer.Path("/Root"))
            let hint: USDArray<USDValue.Vec3f>? = root.attribute(named: USDToken("extentsHint")).value()
            #expect(hint == nil)

            let other = try temporaryDirectory()
            let labeled = try Self.quad(
                extra: #"int[] primvars:label = [1, 2, 3, 4] (interpolation = "faceVarying")"#, in: other)
            #expect(throws: PieceFinishError.self) { try PieceFinisher.mirror(layerAt: labeled, frontTurnDegrees: 0) }
        }

        @Test func mirroringKeepsFacesOutward() throws {
            let folder = try temporaryDirectory()
            let source = try Self.sectional(frontTurn: 90, in: folder)
            let result = try PieceFinisher.finish(
                modelAt: source, request: PieceFinishRequest(mirror: true, frontTurnDegrees: 90),
                to: folder.appending(path: "mirrored.usdz"))
            let stage = try USDStage.open(result.url)
            var faces = 0
            for prim in stage.allDescendants where prim.isSchema(USDToken("Mesh")) {
                let points: USDArray<USDValue.Vec3f> = try #require(prim.attribute(named: USDToken("points")).value())
                let normals: USDArray<USDValue.Vec3f> = try #require(prim.attribute(named: USDToken("normals")).value())
                let counts: USDArray<Int32> = try #require(prim.attribute(named: USDToken("faceVertexCounts")).value())
                let indices: USDArray<Int32> = try #require(
                    prim.attribute(named: USDToken("faceVertexIndices")).value())
                let coordinates: USDArray<USDValue.Vec2f> = try #require(
                    prim.attribute(named: USDToken("primvars:st")).value())
                func vector(_ p: USDValue.Vec3f) -> SIMD3<Double> { SIMD3(Double(p.x), Double(p.y), Double(p.z)) }
                let all = points.map(vector)
                let middle = all.reduce(.zero, +) / Double(all.count)
                var start = 0
                for count in counts.map(Int.init) {
                    defer { start += count }
                    let corners = (start..<(start + count)).map { Int(indices[$0]) }
                    let face = corners.map { all[$0] }
                    // Newell's normal, from the winding.
                    var wound = SIMD3<Double>.zero
                    for i in 0..<count {
                        let (a, b) = (face[i], face[(i + 1) % count])
                        wound += SIMD3((a.y - b.y) * (a.z + b.z), (a.z - b.z) * (a.x + b.x), (a.x - b.x) * (a.y + b.y))
                    }
                    let outward = face.reduce(.zero, +) / Double(count) - middle
                    #expect(simd_dot(wound, outward) > 0)
                    for corner in corners { #expect(simd_dot(wound, vector(normals[corner])) > 0) }
                    faces += 1
                }
                #expect(coordinates.count == indices.count)
            }
            #expect(faces > 0)
        }

        @Test func eachCornerKeepsItsCoordinate() throws {
            let folder = try temporaryDirectory()
            let source = try Self.sectional(frontTurn: 0, in: folder)
            let result = try PieceFinisher.finish(
                modelAt: source, request: PieceFinishRequest(mirror: true, frontTurnDegrees: 0),
                to: folder.appending(path: "mirrored.usdz"))
            /// Each mesh's coordinate at each face's each point.
            func cornerTable(_ url: URL) throws -> [[String: USDValue.Vec2f]] {
                let stage = try USDStage.open(url)
                return try stage.allDescendants.filter { $0.isSchema(USDToken("Mesh")) }.map { prim in
                    let counts: USDArray<Int32> = try #require(
                        prim.attribute(named: USDToken("faceVertexCounts")).value())
                    let indices: USDArray<Int32> = try #require(
                        prim.attribute(named: USDToken("faceVertexIndices")).value())
                    let coordinates: USDArray<USDValue.Vec2f> = try #require(
                        prim.attribute(named: USDToken("primvars:st")).value())
                    var table: [String: USDValue.Vec2f] = [:]
                    var start = 0
                    for (face, count) in counts.map(Int.init).enumerated() {
                        for corner in start..<(start + count) {
                            table["\(face)-\(indices[corner])"] = coordinates[corner]
                        }
                        start += count
                    }
                    return table
                }
            }
            // A point's coordinate is the same before and after: the winding and the coordinates turned together.
            let before = try cornerTable(source)
            let after = try cornerTable(result.url)
            #expect(before.count == after.count)
            for (b, a) in zip(before, after) {
                #expect(a == b)
            }
        }

        @Test func theSourceIsNeverChanged() throws {
            let folder = try temporaryDirectory()
            let source = try Self.sectional(frontTurn: 0, in: folder)
            let bytes = try Data(contentsOf: source)
            _ = try PieceFinisher.finish(
                modelAt: source, request: PieceFinishRequest(mirror: true, frontTurnDegrees: 0),
                to: folder.appending(path: "mirrored.usdz"))
            #expect(try Data(contentsOf: source) == bytes)
            let left = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
            #expect(left == ["mirrored.usdz", "sectional.usdz", "texture.png"])
        }

        @Test func anUnmirroredRequestCopiesTheModel() throws {
            let folder = try temporaryDirectory()
            let source = try Self.sectional(frontTurn: 0, in: folder)
            let result = try PieceFinisher.finish(
                modelAt: source, request: PieceFinishRequest(mirror: false, frontTurnDegrees: 0),
                to: folder.appending(path: "copy.usdz"))
            #expect(!result.mirrored && result.notes.isEmpty)
            #expect(try Data(contentsOf: result.url) == Data(contentsOf: source))
        }

        @Test func aTargetThatIsNotAUSDZIsRefused() throws {
            let folder = try temporaryDirectory()
            let source = try Self.sectional(frontTurn: 0, in: folder)
            #expect(throws: PieceFinishError.unwritable("it does not end .usdz")) {
                try PieceFinisher.finish(
                    modelAt: source, request: PieceFinishRequest(mirror: true, frontTurnDegrees: 0),
                    to: folder.appending(path: "mirrored.glb"))
            }
        }
    }
#endif
