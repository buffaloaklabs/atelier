import Foundation
import USDKit

/// Made-up models, written with USDKit at run time: no vendor's file is in the repo.
enum TestModels {
    /// A box `width` × `depth` × `height` meters, centered on x and z and standing on y = 0 (z = 0 when Z up), as a
    /// USDZ in a new temporary directory. Its points are written in the file's units (`metersPerUnit`), shrunk by
    /// `scale` when given, which an `xformOp:scale` on the mesh's parent then makes up. `defaultPrim` names the root
    /// unless `withDefaultPrim` is false.
    static func box(
        width: Double, depth: Double, height: Double, metersPerUnit: Double = 1, upAxis: String = "Y",
        scale: Double? = nil, translate: SIMD3<Double>? = nil, withDefaultPrim: Bool = true
    ) throws -> URL {
        let stage = USDStage()
        stage.upAxis = USDToken(upAxis)
        stage.metersPerUnit = metersPerUnit
        let root = stage.definePrim(at: USDLayer.Path("/Model"), type: USDToken("Xform"))
        if withDefaultPrim { stage.defaultPrim = root }
        let body = stage.definePrim(at: USDLayer.Path("/Model/Body"), type: USDToken("Xform"))
        let unit = 1 / metersPerUnit
        let factor = 1 / (scale ?? 1)
        if let scale {
            body.addTransformOperation(type: .scale)
            body.attribute(named: USDToken("xformOp:scale")).setValue(USDValue.Vec3d(scale, scale, scale))
        }
        if let translate {
            body.addTransformOperation(type: .translate)
            body.attribute(named: USDToken("xformOp:translate"))
                .setValue(USDValue.Vec3d(translate.x, translate.y, translate.z))
        }
        let (w, d, h) = (width * unit * factor / 2, depth * unit * factor / 2, height * unit * factor)
        // Y up: x across, y up, z deep. Z up: x across, y deep (toward −y is the front), z up.
        let corners: [SIMD3<Double>] = [
            SIMD3(-w, 0, -d), SIMD3(w, 0, -d), SIMD3(w, 0, d), SIMD3(-w, 0, d),
            SIMD3(-w, h, -d), SIMD3(w, h, -d), SIMD3(w, h, d), SIMD3(-w, h, d),
        ].map { upAxis == "Z" ? SIMD3($0.x, -$0.z, $0.y) : $0 }
        let mesh = stage.definePrim(at: USDLayer.Path("/Model/Body/Mesh"), type: USDToken("Mesh"))
        mesh.makeAttribute(named: USDToken("points"), as: .point3f.array, custom: false)
            .setValue(USDArray(corners.map { USDValue.Vec3f(Float($0.x), Float($0.y), Float($0.z)) }))
        mesh.makeAttribute(named: USDToken("faceVertexCounts"), as: .int32.array, custom: false)
            .setValue(USDArray([Int32](repeating: 4, count: 6)))
        mesh.makeAttribute(named: USDToken("faceVertexIndices"), as: .int32.array, custom: false)
            .setValue(
                USDArray([0, 3, 2, 1, 4, 5, 6, 7, 0, 1, 5, 4, 1, 2, 6, 5, 2, 3, 7, 6, 3, 0, 4, 7].map(Int32.init)))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("model.usdz")
        try stage.exportPackage(to: url)
        return url
    }

    /// A file that is no USD at all, ending `.usdz`.
    static func notUSD() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("broken.usdz")
        try Data("not a model".utf8).write(to: url)
        return url
    }

    /// A plain-text model in `<root>/piece/models/model.usda`, whose layers refer outside its folder: a reference by
    /// absolute path, a `../` sublayer, an asset attribute by absolute path, and a reference through a symbolic link
    /// that leaves the folder. Every file referred to exists, so a packager could copy it.
    static func referringOutside() throws -> (model: URL, root: URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let outside = root.appendingPathComponent("outside")
        let folder = root.appendingPathComponent("piece/models")
        for directory in [outside, folder] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let mesh = """
            def Mesh "Body" {
                point3f[] points = [(-0.5, 0, -0.5), (0.5, 0, -0.5), (0.5, 1, 0.5), (-0.5, 1, 0.5)]
                int[] faceVertexCounts = [4]
                int[] faceVertexIndices = [0, 1, 2, 3]
            }
            """
        for file in [outside.appendingPathComponent("secret.usda"), root.appendingPathComponent("piece/up.usda")] {
            try "#usda 1.0\n\(mesh)\n".write(to: file, atomically: true, encoding: .utf8)
        }
        try Data("not a picture".utf8).write(to: outside.appendingPathComponent("texture.png"))
        try FileManager.default.createSymbolicLink(
            at: folder.appendingPathComponent("linked.usda"),
            withDestinationURL: outside.appendingPathComponent("secret.usda"))
        let text = """
            #usda 1.0
            (
                defaultPrim = "Model"
                subLayers = [@../up.usda@]
            )
            def Xform "Model" (
                prepend references = @\(outside.path)/secret.usda@
            ) {
                \(mesh)
                asset texture = @\(outside.path)/texture.png@
                def Xform "Linked" (
                    prepend references = @linked.usda@
                ) {
                }
            }
            """
        let model = folder.appendingPathComponent("model.usda")
        try text.write(to: model, atomically: true, encoding: .utf8)
        return (model, root)
    }

    /// The outside paths `referringOutside()` names, as its layers write them.
    static func outsidePaths(_ root: URL) -> [String] {
        let outside = root.appendingPathComponent("outside").path
        return ["\(outside)/secret.usda", "../up.usda", "\(outside)/texture.png", "linked.usda"]
    }
}
