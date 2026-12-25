import AtelierCore
import Foundation
import USDKit

/// Made-up models built from colored boxes, written with USDKit at run time, for tests, screenshots and the made-up
/// capture (`atelier pieces synthesize-capture`): no real capture or vendor's model is in the repo.
public enum SyntheticPieceModel {
    /// One box, in meters with Y up, in the model's own frame, and its color.
    public struct Box: Sendable, Equatable {
        public var min: SIMD3<Double>
        public var max: SIMD3<Double>
        /// Linear red, green and blue, each in [0, 1].
        public var color: SIMD3<Double>
        /// An image file this box's material reads in place of `write`'s `texture`, each face spanning it.
        public var texture: URL?

        public init(min: SIMD3<Double>, max: SIMD3<Double>, color: SIMD3<Double>, texture: URL? = nil) {
            self.min = min
            self.max = max
            self.color = color
            self.texture = texture
        }
    }

    /// The made-up chair's wood and fabric, and the made-up tints a script's stand-in finisher paints them
    /// (decision 547): a flat oatmeal for the fabric and a flat dark brown for the wood, so a screenshot's before and
    /// after differ without any real finish.
    public static let chairWood = SIMD3(0.45, 0.30, 0.18)
    public static let chairFabric = SIMD3(0.30, 0.47, 0.55)
    public static let tintedWood = SIMD3(0.20, 0.12, 0.07)
    public static let tintedFabric = SIMD3(0.84, 0.78, 0.66)

    /// A made-up armchair 0.6 m wide, 0.65 m deep and 0.8 m high, centered on x and z, standing on y = 0, its front
    /// toward +z: a seat, a back along −z, two arms and four legs splayed 2 cm past the seat.
    public static let chair: [Box] = {
        let wood = chairWood
        let fabric = chairFabric
        var boxes = [
            Box(min: SIMD3(-0.28, 0.22, -0.30), max: SIMD3(0.28, 0.42, 0.30), color: fabric),
            Box(min: SIMD3(-0.28, 0.42, -0.30), max: SIMD3(0.28, 0.80, -0.20), color: fabric),
            Box(min: SIMD3(-0.28, 0.42, -0.20), max: SIMD3(-0.20, 0.60, 0.26), color: fabric),
            Box(min: SIMD3(0.20, 0.42, -0.20), max: SIMD3(0.28, 0.60, 0.26), color: fabric),
        ]
        for (x, z) in [(-0.30, -0.325), (0.26, -0.325), (-0.30, 0.285), (0.26, 0.285)] {
            boxes.append(Box(min: SIMD3(x, 0, z), max: SIMD3(x + 0.04, 0.22, z + 0.04), color: wood))
        }
        return boxes
    }()

    /// A made-up L-shaped sofa 2.4 m wide and 1.6 m deep, its long arm along −z and the short one along −x.
    public static let sectional: [Box] = {
        let fabric = SIMD3(0.55, 0.52, 0.46)
        return [
            Box(min: SIMD3(-1.2, 0, -0.8), max: SIMD3(1.2, 0.8, 0.1), color: fabric),
            Box(min: SIMD3(-1.2, 0, 0.1), max: SIMD3(-0.3, 0.8, 0.8), color: fabric),
        ]
    }()

    /// Writes `boxes` as a USDZ at `url`, under a root prim `/Capture` turned by `yawDegrees` about +Y and moved by
    /// `offset`, so a test or a made-up capture has something to turn back and center. One mesh per box, each bound to
    /// a matte material of its color, or with `texture` (an image file, which the package carries), of that image read
    /// through the box's `st` coordinates, as a photogrammetry model's materials are.
    ///
    /// With `splitRoots`, the model is laid out as some product pages' models are (decision 595), and `yawDegrees` and
    /// `offset` are ignored: no `defaultPrim`, `metersPerUnit` or `upAxis` authored, points in centimeters (USD's
    /// fallback unit), a root prim `/Materials` of the materials first, then a root prim `/Untitled` holding one
    /// `Scope` per box with its mesh, each mesh bound to its material across the two root prims without
    /// `MaterialBindingAPI`; with `texture`, the shading quirks `ModelRoot` rewrites: `diffuseColor` typed `float3`, a token
    /// `varname`, and a normal map with no color space, scale or bias.
    ///
    /// With `textureOnMaterial`, each texture's file is named on its material as `inputs:baseColorTexture` and the
    /// texture's `inputs:file` connected to it, as a generated model's material is (decision 680).
    public static func write(
        _ boxes: [Box], turnedBy yawDegrees: Double = 0, movedBy offset: SIMD3<Double> = .zero, texture: URL? = nil,
        splitRoots: Bool = false, textureOnMaterial: Bool = false, to url: URL
    ) throws {
        USDWork.begin()
        defer { USDWork.end() }
        let stage = USDStage()
        let looks: String
        let unit: Double
        if splitRoots {
            looks = "/Materials"
            unit = 100
            _ = stage.definePrim(at: USDLayer.Path(looks), type: USDToken("Scope"))
            _ = stage.definePrim(at: USDLayer.Path("/Untitled"), type: USDToken(""))
        } else {
            looks = "/Capture/Looks"
            unit = 1
            stage.upAxis = USDToken("Y")
            stage.metersPerUnit = 1
            let root = stage.definePrim(at: USDLayer.Path("/Capture"), type: USDToken("Xform"))
            stage.defaultPrim = root
            root.addTransformOperation(type: .translate)
            root.addTransformOperation(type: .rotateY)
            root.attribute(named: USDToken("xformOp:translate"))
                .setValue(USDValue.Vec3d(offset.x, offset.y, offset.z))
            root.attribute(named: USDToken("xformOp:rotateY")).setValue(yawDegrees)
            _ = stage.definePrim(at: USDLayer.Path(looks), type: USDToken("Scope"))
        }
        for (index, box) in boxes.enumerated() {
            let look = "\(looks)/Color\(index)"
            let material = stage.definePrim(at: USDLayer.Path(look), type: USDToken("Material"))
            let shader = stage.definePrim(at: USDLayer.Path("\(look)/Surface"), type: USDToken("Shader"))
            shader.makeAttribute(named: USDToken("info:id"), as: .token, custom: false, variability: .uniform)
                .setValue(USDToken("UsdPreviewSurface"))
            // A page's model may type the color `float3`, the coordinates' name a token and its normal map's reading
            // unset, each of which Apple's check refuses (decision 595).
            let diffuse = shader.makeAttribute(
                named: USDToken("inputs:diffuseColor"), as: splitRoots ? .float3 : .color3f, custom: false)
            if let texture = box.texture ?? texture {
                let reader = stage.definePrim(at: USDLayer.Path("\(look)/Coordinates"), type: USDToken("Shader"))
                reader.makeAttribute(named: USDToken("info:id"), as: .token, custom: false, variability: .uniform)
                    .setValue(USDToken("UsdPrimvarReader_float2"))
                if splitRoots {
                    reader.makeAttribute(named: USDToken("inputs:varname"), as: .token, custom: false)
                        .setValue(USDToken("st"))
                } else {
                    // A string, as the shader's definition declares it, so the package passes `usdchecker --arkit`.
                    reader.makeAttribute(named: USDToken("inputs:varname"), as: .string, custom: false)
                        .setValue("st")
                }
                reader.makeAttribute(named: USDToken("outputs:result"), as: .float2, custom: false)
                let image = stage.definePrim(at: USDLayer.Path("\(look)/Image"), type: USDToken("Shader"))
                image.makeAttribute(named: USDToken("info:id"), as: .token, custom: false, variability: .uniform)
                    .setValue(USDToken("UsdUVTexture"))
                let file = image.makeAttribute(named: USDToken("inputs:file"), as: .asset, custom: false)
                if textureOnMaterial {
                    material.makeAttribute(named: USDToken("inputs:baseColorTexture"), as: .asset, custom: false)
                        .setValue(USDLayer.AssetPath(texture.path))
                    file.connections = [USDLayer.Path("\(look).inputs:baseColorTexture")]
                } else {
                    file.setValue(USDLayer.AssetPath(texture.path))
                }
                image.makeAttribute(named: USDToken("inputs:st"), as: .float2, custom: false).connections = [
                    USDLayer.Path("\(look)/Coordinates.outputs:result")
                ]
                image.makeAttribute(named: USDToken("outputs:rgb"), as: .float3, custom: false)
                diffuse.connections = [USDLayer.Path("\(look)/Image.outputs:rgb")]
                if splitRoots {
                    let normal = stage.definePrim(at: USDLayer.Path("\(look)/Normal"), type: USDToken("Shader"))
                    normal.makeAttribute(named: USDToken("info:id"), as: .token, custom: false, variability: .uniform)
                        .setValue(USDToken("UsdUVTexture"))
                    normal.makeAttribute(named: USDToken("inputs:file"), as: .asset, custom: false)
                        .setValue(USDLayer.AssetPath(texture.path))
                    normal.makeAttribute(named: USDToken("inputs:st"), as: .float2, custom: false).connections = [
                        USDLayer.Path("\(look)/Coordinates.outputs:result")
                    ]
                    normal.makeAttribute(named: USDToken("outputs:rgb"), as: .float3, custom: false)
                    shader.makeAttribute(named: USDToken("inputs:normal"), as: .normal3f, custom: false).connections = [
                        USDLayer.Path("\(look)/Normal.outputs:rgb")
                    ]
                }
            } else {
                diffuse.setValue(USDValue.Vec3f(Float(box.color.x), Float(box.color.y), Float(box.color.z)))
            }
            shader.makeAttribute(named: USDToken("inputs:roughness"), as: .float, custom: false).setValue(Float(0.8))
            shader.makeAttribute(named: USDToken("outputs:surface"), as: .token, custom: false)
            material.makeAttribute(named: USDToken("outputs:surface"), as: .token, custom: false).connections = [
                USDLayer.Path("\(look)/Surface.outputs:surface")
            ]

            var mesh = MeshData()
            let corners = [
                Vec2(x: box.min.x, z: box.max.z), Vec2(x: box.max.x, z: box.max.z), Vec2(x: box.max.x, z: box.min.z),
                Vec2(x: box.min.x, z: box.min.z),
            ]
            mesh.addPrism(Prism(base: corners, bottom: box.min.y, top: box.max.y))
            let meshPath: String
            if splitRoots {
                _ = stage.definePrim(at: USDLayer.Path("/Untitled/Part\(index)"), type: USDToken("Scope"))
                meshPath = "/Untitled/Part\(index)/Box\(index)"
            } else {
                meshPath = "/Capture/Box\(index)"
            }
            let prim = stage.definePrim(at: USDLayer.Path(meshPath), type: USDToken("Mesh"))
            prim.makeAttribute(named: USDToken("points"), as: .point3f.array, custom: false)
                .setValue(
                    USDArray(
                        mesh.points.map {
                            USDValue.Vec3f(Float($0.x * unit), Float($0.y * unit), Float($0.z * unit))
                        }))
            let normals = prim.makeAttribute(named: USDToken("normals"), as: .normal3f.array, custom: false)
            normals.setValue(USDArray(mesh.normals.map { USDValue.Vec3f(Float($0.x), Float($0.y), Float($0.z)) }))
            try normals.setMetadata(USDToken("interpolation"), value: USDToken("vertex"))
            prim.makeAttribute(named: USDToken("faceVertexCounts"), as: .int32.array, custom: false)
                .setValue(USDArray(mesh.faceVertexCounts))
            prim.makeAttribute(named: USDToken("faceVertexIndices"), as: .int32.array, custom: false)
                .setValue(USDArray(mesh.faceVertexIndices))
            prim.makeAttribute(named: USDToken("subdivisionScheme"), as: .token, custom: false, variability: .uniform)
                .setValue(USDToken("none"))
            if (box.texture ?? texture) != nil {
                // Each face's corners at the image's corners.
                let corners = [USDValue.Vec2f(0, 0), USDValue.Vec2f(1, 0), USDValue.Vec2f(1, 1), USDValue.Vec2f(0, 1)]
                let coordinates = prim.makeAttribute(
                    named: USDToken("primvars:st"), as: .float2.array, custom: false)
                coordinates.setValue(USDArray(mesh.faceVertexIndices.indices.map { corners[$0 % 4] }))
                try coordinates.setMetadata(USDToken("interpolation"), value: USDToken("faceVarying"))
            }
            if !splitRoots { try prim.applyAPISchema(USDToken("MaterialBindingAPI")) }
            prim.makeRelationship(named: USDToken("material:binding"), custom: false).targets = [USDLayer.Path(look)]
        }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try stage.exportPackage(to: url)
    }
}
