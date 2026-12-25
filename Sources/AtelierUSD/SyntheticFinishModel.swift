#if os(macOS)
    import AtelierCore
    import Foundation
    import USDKit
    import simd

    /// Made-up textured models for finishing's tests (decisions 540, 545 and 546): boxes whose faces are cut into cells,
    /// each cell its own patch of one atlas, painted a made-up color, so a test knows every triangle's part. No vendor's
    /// model or texture is in the repo.
    public enum SyntheticFinishModel {
        /// A stool's variations, each one thing the split must read.
        public struct Stool: Sendable, Equatable {
            public enum Apron: Sendable, Equatable {
                case none
                /// A skirt under the seat in the legs' color: the frame, finished with them.
                case legColor
                /// The skirt in the legs' hue, 25 L lighter: a lit rail, still wood.
                case lit
            }

            public enum Back: Sendable, Equatable {
                case none
                /// Two wood posts, one with a band of the seat's color: wood.
                case bandOnPost
                /// Two wood posts and a back cushion of the seat's fabric, 40% of the seat's area or more: upholstery.
                case cushion
            }

            public var apron: Apron
            public var back: Back
            /// A dozen of the legs' cells painted the seat's color: speckles that join the wood.
            public var speckledLegs: Bool

            public init(apron: Apron = .none, back: Back = .none, speckledLegs: Bool = false) {
                self.apron = apron
                self.back = back
                self.speckledLegs = speckledLegs
            }
        }

        public enum Kind: Sendable, Equatable {
            /// A seat on four legs, its material's coordinates under a generated model's `UsdTransform2d`.
            case leggedStool(Stool)
            /// A box of fabric with a lightness gradient from 40 to 80 up its sides and a trim band of another color
            /// at its foot, no transform on its coordinates.
            case pouf
            /// The stool with its legs bound to a second material.
            case twoMaterials
            /// The stool colored by `displayColor` alone, with no texture.
            case vertexColorsOnly
        }

        /// What each triangle is.
        public enum Tag: Sendable, Equatable {
            case leg, seat, apron, post, band, cushion, body, trim
        }

        /// The colors, in L*a*b*.
        public static let fabric = LabColor(l: 62, a: -6, b: 4)
        public static let wood = LabColor(l: 42, a: 10, b: 22)
        public static let trim = LabColor(l: 30, a: -20, b: -25)
        /// The stool's legs end at 0.40 m, or at 0.33 m under an apron; its seat is 0.07 m thick.
        public static let legHeight: Float = 0.40
        public static let apronLegHeight: Float = 0.33

        /// A built model: its mesh and texture as `PieceFinisher` reads them, and each triangle's tag.
        public struct Built: Sendable {
            public var mesh: FinishMesh
            public var texture: FinishTexture
            public var tags: [Tag]
            /// Where the legs end, 0 without legs.
            public var legHeight: Float
            public var height: Float

            public func triangles(_ tag: Tag) -> [Int] { tags.indices.filter { tags[$0] == tag } }
        }

        // MARK: Boxes

        private struct Box {
            var min: SIMD3<Float>
            var max: SIMD3<Float>
            /// Each axis's cuts between `min` and `max`.
            var cuts: [[Float]]
            var tag: Tag
            /// A cell's tag and color, from its center, when they differ from the box's.
            var cell: (SIMD3<Float>, Int) -> (Tag, LabColor)?
            var color: LabColor

            init(
                _ min: SIMD3<Float>, _ max: SIMD3<Float>, step: SIMD3<Float>, tag: Tag, color: LabColor,
                cell: @escaping (SIMD3<Float>, Int) -> (Tag, LabColor)? = { _, _ in nil }
            ) {
                self.min = min
                self.max = max
                self.cuts = (0..<3).map { axis in
                    let n = Swift.max(1, Int(((max[axis] - min[axis]) / step[axis]).rounded()))
                    return (0...n).map { min[axis] + (max[axis] - min[axis]) * Float($0) / Float(n) }
                }
                self.tag = tag
                self.color = color
                self.cell = cell
            }
        }

        private static func boxes(_ kind: Kind) -> [Box] {
            let stool: Stool =
                switch kind {
                case .leggedStool(let stool): stool
                case .twoMaterials, .vertexColorsOnly: Stool()
                case .pouf: Stool()
                }
            if kind == .pouf {
                // Lightness 40 at the foot to 80 at the top, and a trim band at the foot.
                return [
                    Box(
                        SIMD3(-0.25, 0, -0.25), SIMD3(0.25, 0.42, 0.25), step: SIMD3(0.05, 0.03, 0.05), tag: .body,
                        color: fabric
                    ) { center, _ in
                        if center.y < 0.03 { return (.trim, trim) }
                        let l = 40 + 40 * Double(center.y / 0.42)
                        return (.body, LabColor(l: l, a: fabric.a, b: fabric.b))
                    }
                ]
            }
            let half: Float = 0.225
            let legSide: Float = 0.04
            let top = stool.apron == .none ? legHeight : apronLegHeight
            var boxes: [Box] = []
            var speckles = 0
            for (x, z) in [
                (-half, -half), (half - legSide, -half), (-half, half - legSide), (half - legSide, half - legSide),
            ] {
                boxes.append(
                    Box(
                        SIMD3(x, 0, z), SIMD3(x + legSide, top, z + legSide), step: SIMD3(legSide, 0.05, legSide),
                        tag: .leg, color: wood
                    ) { center, index in
                        guard stool.speckledLegs, index % 7 == 3, speckles < 12 else { return nil }
                        speckles += 1
                        _ = center
                        return (.leg, fabric)
                    })
            }
            if stool.apron != .none {
                let color = stool.apron == .lit ? LabColor(l: wood.l + 25, a: wood.a, b: wood.b) : wood
                // Cut at the legs' sides, so the legs' tops share the apron's edges.
                var apron = Box(
                    SIMD3(-half, apronLegHeight, -half), SIMD3(half, legHeight, half), step: SIMD3(0.05, 0.07, 0.05),
                    tag: .apron, color: color)
                for axis in [0, 2] {
                    apron.cuts[axis] = [-half, -half + legSide, half - legSide, half]
                }
                boxes.append(apron)
            }
            boxes.append(
                Box(
                    SIMD3(-half, legHeight, -half), SIMD3(half, legHeight + 0.07, half),
                    step: SIMD3(0.1125, 0.07, 0.1125),
                    tag: .seat, color: fabric))
            if stool.back != .none {
                let seatTop = legHeight + 0.07
                for x in [-half, half - legSide] {
                    let banded = stool.back == .bandOnPost && x < 0
                    boxes.append(
                        Box(
                            SIMD3(x, seatTop, -half), SIMD3(x + legSide, seatTop + 0.45, -half + legSide),
                            step: SIMD3(legSide, 0.05, legSide), tag: .post, color: wood
                        ) { center, _ in
                            banded && center.y > seatTop + 0.2 && center.y < seatTop + 0.25 ? (.band, fabric) : nil
                        })
                }
                if stool.back == .cushion {
                    boxes.append(
                        Box(
                            SIMD3(-half + legSide + 0.01, seatTop + 0.05, -half),
                            SIMD3(half - legSide - 0.01, seatTop + 0.4, -half + 0.08),
                            step: SIMD3(0.1, 0.1, 0.08), tag: .cushion, color: fabric))
                }
            }
            return boxes
        }

        // MARK: Building

        private struct Cell {
            var corners: [SIMD3<Float>]
            var tag: Tag
            var color: LabColor
            var box: Int
        }

        /// The model's cells: each face of each box cut by the box's cuts, wound counterclockwise seen from outside.
        private static func cells(_ kind: Kind) -> [Cell] {
            var cells: [Cell] = []
            for (b, box) in boxes(kind).enumerated() {
                // Each face: its fixed axis and side, and its two in-plane axes, ordered so (u × v) points out.
                let faces: [(axis: Int, high: Bool, u: Int, v: Int)] = [
                    (0, true, 2, 1), (0, false, 1, 2), (1, true, 0, 2), (1, false, 2, 0), (2, true, 1, 0),
                    (2, false, 0, 1),
                ]
                var index = 0
                for face in faces {
                    let fixed = face.high ? box.max[face.axis] : box.min[face.axis]
                    let us = box.cuts[face.u]
                    let vs = box.cuts[face.v]
                    for i in 0..<(us.count - 1) {
                        for j in 0..<(vs.count - 1) {
                            func point(_ a: Float, _ c: Float) -> SIMD3<Float> {
                                var p = SIMD3<Float>(repeating: 0)
                                p[face.axis] = fixed
                                p[face.u] = a
                                p[face.v] = c
                                return p
                            }
                            var corners = [
                                point(us[i], vs[j]), point(us[i + 1], vs[j]), point(us[i + 1], vs[j + 1]),
                                point(us[i], vs[j + 1]),
                            ]
                            // Keep the winding outward whatever the axes' order.
                            var outward = SIMD3<Float>(repeating: 0)
                            outward[face.axis] = face.high ? 1 : -1
                            if simd_dot(simd_cross(corners[1] - corners[0], corners[2] - corners[0]), outward) < 0 {
                                corners.reverse()
                            }
                            let center = corners.reduce(.zero, +) / 4
                            let (tag, color) = box.cell(center, index) ?? (box.tag, box.color)
                            cells.append(Cell(corners: corners, tag: tag, color: color, box: b))
                            index += 1
                        }
                    }
                }
            }
            return cells
        }

        /// Pixels a cell takes in the atlas, and the inset its coordinates keep from the cell's edge.
        static let cellPixels = 8

        /// The model as `PieceFinisher` reads it, with each triangle's tag.
        public static func build(_ kind: Kind) -> Built {
            let cells = cells(kind)
            let perRow = Int(Double(cells.count).squareRoot().rounded(.up))
            var side = 16
            while side < perRow * cellPixels { side *= 2 }
            let transformed = kind != .pouf
            var rgba = [UInt8](repeating: 255, count: side * side * 4)
            var points: [SIMD3<Float>] = []
            var uvs: [SIMD2<Float>] = []
            var triangles: [SIMD3<Int32>] = []
            var tags: [Tag] = []
            for (n, cell) in cells.enumerated() {
                let (cx, cy) = ((n % perRow) * cellPixels, (n / perRow) * cellPixels)
                // Paint the whole cell, with a made-up grain on wood: ±6 L from a hash of the pixel.
                for y in cy..<(cy + cellPixels) {
                    for x in cx..<(cx + cellPixels) {
                        var color = cell.color
                        if cell.tag == .leg || cell.tag == .post || cell.tag == .apron, cell.color.l < 60 {
                            color.l += Double(grain(x, y)) * 6
                        }
                        let srgb = color.srgb
                        let i = (y * side + x) * 4
                        rgba[i] = UInt8((srgb.red * 255).rounded())
                        rgba[i + 1] = UInt8((srgb.green * 255).rounded())
                        rgba[i + 2] = UInt8((srgb.blue * 255).rounded())
                    }
                }
                // Corners at the cell's inset rectangle, rows from the top.
                let inset: Float = 1
                let rows: [SIMD2<Float>] = [
                    SIMD2(Float(cx) + inset, Float(cy + cellPixels) - inset),
                    SIMD2(Float(cx + cellPixels) - inset, Float(cy + cellPixels) - inset),
                    SIMD2(Float(cx + cellPixels) - inset, Float(cy) + inset),
                    SIMD2(Float(cx) + inset, Float(cy) + inset),
                ]
                let coordinates = rows.map { texel -> SIMD2<Float> in
                    let u = texel.x / Float(side)
                    let down = texel.y / Float(side)
                    return SIMD2(u, transformed ? down : 1 - down)
                }
                let base = Int32(points.count)
                points += cell.corners
                for (a, b, c) in [(0, 1, 2), (0, 2, 3)] {
                    triangles.append(SIMD3(base + Int32(a), base + Int32(b), base + Int32(c)))
                    uvs += [coordinates[a], coordinates[b], coordinates[c]]
                    tags.append(cell.tag)
                }
            }
            let texture = FinishTexture(
                width: side, height: side, rgba: rgba, scale: transformed ? SIMD2(1, -1) : SIMD2(1, 1),
                translation: transformed ? SIMD2(0, 1) : .zero)
            let height = points.map(\.y).max() ?? 0
            let legs: Float =
                switch kind {
                case .pouf: 0
                case .leggedStool(let stool): stool.apron == .none ? legHeight : apronLegHeight
                default: legHeight
                }
            return Built(
                mesh: FinishMesh(points: points, cornerUVs: uvs, triangles: triangles), texture: texture, tags: tags,
                legHeight: legs, height: height)
        }

        private static func grain(_ x: Int, _ y: Int) -> Float {
            var h = UInt32(truncatingIfNeeded: x &* 374_761_393 &+ y &* 668_265_263)
            h = (h ^ (h >> 13)) &* 1_274_126_177
            return Float((h ^ (h >> 16)) & 0xFFFF) / 32767.5 - 1
        }

        // MARK: Writing

        /// Writes `kind` as a USDZ at `url`: one mesh (two for `twoMaterials`, the legs apart) under `/Model`, its
        /// coordinates `vertex` or, with `faceVarying`, face-varying, and a material as a generated model's: a
        /// `UsdUVTexture` whose file is the material's `inputs:baseColorTexture`, reading `st` through a
        /// `UsdTransform2d` when the build has one.
        public static func write(_ kind: Kind, faceVarying: Bool = false, to url: URL) throws {
            let built = build(kind)
            let folder = url.deletingLastPathComponent().appending(path: ".synthetic-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let image = folder.appending(path: "base_color.png")
            if kind != .vertexColorsOnly {
                guard
                    FinishImage.writePNG(
                        built.texture.rgba, width: built.texture.width, height: built.texture.height, to: image)
                else { throw CocoaError(.fileWriteUnknown) }
            }
            USDWork.begin()
            defer { USDWork.end() }
            let stage = USDStage()
            stage.upAxis = USDToken("Y")
            stage.metersPerUnit = 1
            let root = stage.definePrim(at: USDLayer.Path("/Model"), type: USDToken("Xform"))
            stage.defaultPrim = root
            _ = stage.definePrim(at: USDLayer.Path("/Model/Materials"), type: USDToken("Scope"))
            let materials = kind == .twoMaterials ? ["Body", "Legs"] : ["Body"]
            for name in materials {
                try material(
                    name, in: stage, image: kind == .vertexColorsOnly ? nil : image, transformed: kind != .pouf)
            }
            let groups: [(String, [Int])] =
                kind == .twoMaterials
                ? [("Body", built.tags.indices.filter { built.tags[$0] != .leg }), ("Legs", built.triangles(.leg))]
                : [("Body", Array(built.tags.indices))]
            for (name, triangles) in groups {
                let mesh = stage.definePrim(at: USDLayer.Path("/Model/\(name)Mesh"), type: USDToken("Mesh"))
                var points: [USDValue.Vec3f] = []
                var coordinates: [USDValue.Vec2f] = []
                var colors: [USDValue.Vec3f] = []
                for k in triangles {
                    let t = built.mesh.triangles[k]
                    for (corner, p) in [t.x, t.y, t.z].enumerated() {
                        let point = built.mesh.points[Int(p)]
                        points.append(USDValue.Vec3f(point.x, point.y, point.z))
                        let uv = built.mesh.cornerUVs[k * 3 + corner]
                        coordinates.append(USDValue.Vec2f(uv.x, uv.y))
                        let srgb = (built.tags[k] == .leg ? wood : fabric).srgb
                        colors.append(USDValue.Vec3f(Float(srgb.red), Float(srgb.green), Float(srgb.blue)))
                    }
                }
                mesh.makeAttribute(named: USDToken("points"), as: .point3f.array, custom: false)
                    .setValue(USDArray(points))
                mesh.makeAttribute(named: USDToken("faceVertexCounts"), as: .int32.array, custom: false)
                    .setValue(USDArray([Int32](repeating: 3, count: triangles.count)))
                mesh.makeAttribute(named: USDToken("faceVertexIndices"), as: .int32.array, custom: false)
                    .setValue(USDArray((0..<Int32(points.count)).map { $0 }))
                mesh.makeAttribute(
                    named: USDToken("subdivisionScheme"), as: .token, custom: false, variability: .uniform
                )
                .setValue(USDToken("none"))
                if kind == .vertexColorsOnly {
                    let display = mesh.makeAttribute(
                        named: USDToken("primvars:displayColor"), as: .color3f.array, custom: false)
                    display.setValue(USDArray(colors))
                    try display.setMetadata(USDToken("interpolation"), value: USDToken("vertex"))
                } else {
                    let st = mesh.makeAttribute(named: USDToken("primvars:st"), as: .float2.array, custom: false)
                    st.setValue(USDArray(coordinates))
                    try st.setMetadata(
                        USDToken("interpolation"), value: USDToken(faceVarying ? "faceVarying" : "vertex"))
                }
                try mesh.applyAPISchema(USDToken("MaterialBindingAPI"))
                mesh.makeRelationship(named: USDToken("material:binding"), custom: false).targets = [
                    USDLayer.Path("/Model/Materials/\(kind == .twoMaterials ? name : "Body")")
                ]
            }
            try stage.exportPackage(to: url)
        }

        /// A material as a generated model's: `inputs:baseColorTexture` on the material, read by a `UsdUVTexture`
        /// through a `UsdTransform2d` when `transformed`; with no image, a constant color.
        private static func material(_ name: String, in stage: USDStage, image: URL?, transformed: Bool) throws {
            let path = "/Model/Materials/\(name)"
            let material = stage.definePrim(at: USDLayer.Path(path), type: USDToken("Material"))
            let surface = stage.definePrim(at: USDLayer.Path("\(path)/Surface"), type: USDToken("Shader"))
            surface.makeAttribute(named: USDToken("info:id"), as: .token, custom: false, variability: .uniform)
                .setValue(USDToken("UsdPreviewSurface"))
            let diffuse = surface.makeAttribute(named: USDToken("inputs:diffuseColor"), as: .color3f, custom: false)
            if let image {
                material.makeAttribute(named: USDToken("inputs:baseColorTexture"), as: .asset, custom: false)
                    .setValue(USDLayer.AssetPath(image.path))
                let reader = stage.definePrim(at: USDLayer.Path("\(path)/Reader"), type: USDToken("Shader"))
                reader.makeAttribute(named: USDToken("info:id"), as: .token, custom: false, variability: .uniform)
                    .setValue(USDToken("UsdPrimvarReader_float2"))
                reader.makeAttribute(named: USDToken("inputs:varname"), as: .string, custom: false).setValue("st")
                reader.makeAttribute(named: USDToken("outputs:result"), as: .float2, custom: false)
                var coordinates = "\(path)/Reader.outputs:result"
                if transformed {
                    let transform = stage.definePrim(at: USDLayer.Path("\(path)/Transform"), type: USDToken("Shader"))
                    transform.makeAttribute(
                        named: USDToken("info:id"), as: .token, custom: false, variability: .uniform
                    )
                    .setValue(USDToken("UsdTransform2d"))
                    transform.makeAttribute(named: USDToken("inputs:in"), as: .float2, custom: false).connections = [
                        USDLayer.Path(coordinates)
                    ]
                    transform.makeAttribute(named: USDToken("inputs:scale"), as: .float2, custom: false)
                        .setValue(USDValue.Vec2f(1, -1))
                    transform.makeAttribute(named: USDToken("inputs:translation"), as: .float2, custom: false)
                        .setValue(USDValue.Vec2f(0, 1))
                    transform.makeAttribute(named: USDToken("outputs:result"), as: .float2, custom: false)
                    coordinates = "\(path)/Transform.outputs:result"
                }
                let texture = stage.definePrim(at: USDLayer.Path("\(path)/Image"), type: USDToken("Shader"))
                texture.makeAttribute(named: USDToken("info:id"), as: .token, custom: false, variability: .uniform)
                    .setValue(USDToken("UsdUVTexture"))
                texture.makeAttribute(named: USDToken("inputs:file"), as: .asset, custom: false).connections = [
                    USDLayer.Path("\(path).inputs:baseColorTexture")
                ]
                texture.makeAttribute(named: USDToken("inputs:st"), as: .float2, custom: false).connections = [
                    USDLayer.Path(coordinates)
                ]
                texture.makeAttribute(named: USDToken("outputs:rgb"), as: .float3, custom: false)
                diffuse.connections = [USDLayer.Path("\(path)/Image.outputs:rgb")]
            } else {
                diffuse.setValue(USDValue.Vec3f(0.6, 0.6, 0.6))
            }
            surface.makeAttribute(named: USDToken("outputs:surface"), as: .token, custom: false)
            material.makeAttribute(named: USDToken("outputs:surface"), as: .token, custom: false).connections = [
                USDLayer.Path("\(path)/Surface.outputs:surface")
            ]
        }
    }
#endif
