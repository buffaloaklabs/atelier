import AtelierCore
import Foundation
import Testing
import USDKit

@testable import AtelierUSD

/// A model laid out as some product pages' are (decision 595): no `defaultPrim`, `metersPerUnit` or `upAxis`, a root
/// prim of materials first, then a root prim of meshes in `Scope`s bound to those materials.
@Suite(.serialized, .usesUSD)
struct ModelRootTests {
    /// A made-up side table 0.54 m square and 0.52 m high: a top on a single pedestal.
    static let table: [SyntheticPieceModel.Box] = [
        SyntheticPieceModel.Box(
            min: SIMD3(-0.27, 0.50, -0.27), max: SIMD3(0.27, 0.52, 0.27), color: SIMD3(0.9, 0.9, 0.88)),
        SyntheticPieceModel.Box(min: SIMD3(-0.04, 0, -0.04), max: SIMD3(0.04, 0.50, 0.04), color: SIMD3(0.2, 0.2, 0.2)),
    ]

    private func splitTable(in folder: URL) throws -> URL {
        let texture = folder.appending(path: "marble.png")
        try SyntheticGLB.png(red: 230, green: 228, blue: 220).write(to: texture)
        let url = folder.appending(path: "table.usdz")
        try SyntheticPieceModel.write(Self.table, texture: texture, splitRoots: true, to: url)
        return url
    }

    private func expectTableSize(_ url: URL) throws {
        let bounds = try PieceModelCheck.measurement(modelAt: url).bounds
        #expect(abs(bounds.width - 0.54) < 0.001)
        #expect(abs(bounds.depth - 0.54) < 0.001)
        #expect(abs(bounds.height - 0.52) < 0.001)
    }

    /// Each mesh under `root` with its `material:binding` target, which must be a material whose surface output is
    /// connected to a shader that exists, all under `root`.
    private func expectMaterialsResolve(in stage: USDStage, under root: USDLayer.Path) {
        let meshes = stage.allDescendants.filter { $0.path.hasPrefix(root) && $0.isSchema(USDToken("Mesh")) }
        #expect(meshes.count == Self.table.count)
        for mesh in meshes {
            let targets = mesh.relationship(named: USDToken("material:binding")).targets
            #expect(targets.count == 1)
            guard let target = targets.first else { continue }
            #expect(target.hasPrefix(root))
            let material = stage.prim(at: target)
            #expect(material.isValid && material.isSchema(USDToken("Material")))
            let surface = stage.attribute(at: target.appending(property: USDToken("outputs:surface"))).connections
            #expect(surface.count == 1)
            if let output = surface.first {
                #expect(output.hasPrefix(root))
                #expect(stage.prim(at: output.primPath).isValid)
            }
        }
    }

    @Test func theMadeUpModelIsLaidOutAsAPagesModel() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let stage = try USDStage.open(try splitTable(in: folder))
        #expect(stage.defaultPrim == nil)
        #expect(!stage.hasAuthoredMetersPerUnit)
        let roots = stage.allDescendants.filter { $0.parent?.path == .absoluteRoot }.map(\.path.description)
        #expect(roots == ["/Materials", "/Untitled"])
    }

    /// Unprepared, the model is read through its first root prim with a mesh, in USD's fallback unit, centimeters.
    @Test func readsTheRootPrimWithMeshesInCentimeters() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = try splitTable(in: folder)
        try expectTableSize(model)
        let stage = try USDStage.open(model)
        let (root, fellBack) = try PieceModelCheck.referencedPrim(in: stage)
        #expect(root == USDLayer.Path("/Untitled"))
        #expect(fellBack)
    }

    #if os(macOS)
        /// Preparation moves both root prims under a default prim `/Model`, rewrites the bindings and connections, and
        /// writes the units USD read the file in.
        @Test func preparationGivesADefaultPrimThatKeepsTheMaterials() throws {
            let folder = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: folder) }
            let usdz = folder.appending(path: "prepared.usdz")
            try ModelConverter.convert(try splitTable(in: folder), to: usdz)
            let stage = try USDStage.open(usdz)
            #expect(stage.defaultPrim?.path == USDLayer.Path("/Model"))
            #expect(stage.hasAuthoredMetersPerUnit)
            #expect(stage.metersPerUnit == 0.01)
            #expect(stage.upAxis.description == "Y")
            try expectTableSize(usdz)
            expectMaterialsResolve(in: stage, under: USDLayer.Path("/Model"))
            // The shading Apple's check refused is rewritten: the color's type, the coordinates' name's type, and the
            // normal map's reading.
            let look = "/Model/Materials/Color0"
            #expect(stage.attribute(at: USDLayer.Path("\(look)/Surface.inputs:diffuseColor")).typeName == .color3f)
            let varname = stage.attribute(at: USDLayer.Path("\(look)/Coordinates.inputs:varname"))
            #expect(varname.typeName == .string)
            #expect((varname.value() as String?) == "st")
            let normal = "\(look)/Normal"
            #expect(
                (stage.attribute(at: USDLayer.Path("\(normal).inputs:sourceColorSpace")).value() as USDToken?)?
                    .description == "raw")
            #expect(
                (stage.attribute(at: USDLayer.Path("\(normal).inputs:scale")).value() as USDValue.Vec4f?)
                    == ModelRoot.normalScale)
            #expect(
                (stage.attribute(at: USDLayer.Path("\(normal).inputs:bias")).value() as USDValue.Vec4f?)
                    == ModelRoot.normalBias)
            let meshes = stage.allDescendants.filter { $0.isSchema(USDToken("Mesh")) }
            #expect(meshes.allSatisfy { $0.hasAPISchema(USDToken("MaterialBindingAPI")) })
            #expect(PieceModelCheck.outsideReferences(of: usdz).isEmpty)
            // The texture travels in the package.
            let bytes = try Data(contentsOf: usdz)
            #expect(bytes.range(of: Data("marble.png".utf8)) != nil)
        }

        /// The path the page's model was refused on: its levels of detail are prepared at its size.
        @Test func levelsOfDetailPrepareTheModel() throws {
            let folder = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: folder) }
            let prepared = try LevelsOfDetail.prepare(
                candidates: [try splitTable(in: folder)], workFolder: folder.appending(path: "work"))
            try expectTableSize(prepared.working)
        }

        /// The export references the prepared model's default prim, so it draws the geometry with its materials.
        @Test func theExportReferencesTheGeometryWithItsMaterials() throws {
            let folder = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: folder) }
            let usdz = folder.appending(path: "prepared.usdz")
            try ModelConverter.convert(try splitTable(in: folder), to: usdz)
            let room = try catalog.room("living-rect")
            var layout = try catalog.layout(room: "living-rect", variant: "good")
            let index = try #require(layout.items.firstIndex { $0.id == "sofa-1" })
            layout.items[index].pieceID = "vena-table"
            let output = folder.appending(path: "room.usdz")
            let result = try USDExporter.export(
                room: room, layout: layout, to: output, options: USDExportOptions(pieceModels: ["vena-table": usdz]))
            #expect(result.notes.isEmpty)
            let stage = try USDStage.open(output)
            let asset = USDLayer.Path("/Room/Items/sofa_1/Model/Asset")
            #expect(stage.prim(at: asset).isValid)
            expectMaterialsResolve(in: stage, under: asset)
        }
    #endif

    /// A layer with one root prim and no default gets that prim; one already settled is left alone.
    @Test func settlesALoneRootPrimAndLeavesASettledLayer() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let lone = folder.appending(path: "lone.usda")
        try "#usda 1.0\ndef Xform \"Chair\" {\n}\n".write(to: lone, atomically: true, encoding: .utf8)
        let changes = try ModelRoot.settle(layerAt: lone)
        #expect(changes.defaultPrim == "Chair")
        #expect(changes.movedRoots.isEmpty)
        #expect(changes.metersPerUnit == 0.01)
        #expect(changes.upAxis == "Y")
        #expect(try ModelRoot.settle(layerAt: lone).isEmpty)
    }

    /// The new default prim's name never collides with a root prim's, and a binding without its API is given it.
    @Test func theWrapperAvoidsARootPrimsName() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let layer = folder.appending(path: "named.usda")
        let text = """
            #usda 1.0
            def Scope "Model" {
                def Material "Look" {
                }
            }
            def Xform "Geometry" {
                def Mesh "Body" {
                    point3f[] points = [(0, 0, 0), (100, 0, 0), (100, 100, 0)]
                    int[] faceVertexCounts = [3]
                    int[] faceVertexIndices = [0, 1, 2]
                    rel material:binding = </Model/Look>
                }
            }
            """
        try text.write(to: layer, atomically: true, encoding: .utf8)
        let changes = try ModelRoot.settle(layerAt: layer)
        #expect(changes.defaultPrim == "Model_1")
        #expect(changes.movedRoots == ["/Model", "/Geometry"])
        #expect(changes.bindingAPIApplied == ["/Model_1/Geometry/Body"])
        let stage = try USDStage.open(layer)
        let binding = stage.relationship(at: USDLayer.Path("/Model_1/Geometry/Body.material:binding")).targets
        #expect(binding == [USDLayer.Path("/Model_1/Model/Look")])
    }

    private func layer(_ text: String, named name: String = "model.usda") throws -> URL {
        let folder = try temporaryDirectory()
        let url = folder.appending(path: name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// A triangle 0.5 m wide and high in centimeters, under `/Untitled`, bound to a material in a separate root prim
    /// with a prepended binding and, inside a variant, a second binding; then a helper root, `/UntitledX`, whose name
    /// begins with the geometry's, holding a far larger shadow plane.
    static let tableWithShadow = """
        #usda 1.0
        def Scope "Materials" {
            def Material "Look" {
            }
            def Material "Other" {
            }
        }
        def Xform "Untitled" {
            def Mesh "Body" (
                prepend apiSchemas = ["MaterialBindingAPI"]
                variantSets = ["finish"]
                variants = { string finish = "oak" }
            ) {
                point3f[] points = [(0, 0, 0), (50, 0, 0), (50, 50, 0)]
                int[] faceVertexCounts = [3]
                int[] faceVertexIndices = [0, 1, 2]
                prepend rel material:binding = </Materials/Look>
                variantSet "finish" = {
                    "oak" {
                        rel material:binding:preview = </Materials/Other>
                    }
                }
            }
        }
        def Xform "UntitledX" {
            def Mesh "ShadowPlane" {
                point3f[] points = [(-500, 0, -500), (500, 0, -500), (500, 0, 500)]
                int[] faceVertexCounts = [3]
                int[] faceVertexIndices = [0, 1, 2]
            }
        }
        """

    /// Only the geometry and the root prims it reaches are moved: a helper root with its own mesh stays outside the
    /// default prim, so what is measured does not change.
    @Test func aHelperRootStaysOutsideAndIsNotMeasured() throws {
        let url = try layer(Self.tableWithShadow)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let before = try PieceModelCheck.measurement(modelAt: url).bounds
        let changes = try ModelRoot.settle(layerAt: url)
        #expect(changes.movedRoots == ["/Materials", "/Untitled"])
        #expect(changes.defaultPrim == "Model")
        let stage = try USDStage.open(url)
        #expect(stage.prim(at: USDLayer.Path("/UntitledX/ShadowPlane")).isValid)
        let after = try PieceModelCheck.measurement(modelAt: url).bounds
        #expect(after == before)
        #expect(abs(after.width - 0.5) < 1e-6 && abs(after.height - 0.5) < 1e-6)
    }

    /// A prepended binding stays prepended, and a binding inside a variant follows the move.
    @Test func prependedAndVariantBindingsFollowTheMove() throws {
        let url = try layer(Self.tableWithShadow)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try ModelRoot.settle(layerAt: url)
        let layer = try USDLayer.open(url.path)
        let binding = try #require(
            layer.spec(at: USDLayer.Path("/Model/Untitled/Body.material:binding"))?
                .field(USDToken("targetPaths"), as: USDLayer.ListOperation<USDLayer.Path>.self))
        #expect(binding.items(for: .prepended) == [USDLayer.Path("/Model/Materials/Look")])
        #expect(binding.items(for: .explicit).isEmpty)
        let variant = USDLayer.Path("/Model/Untitled/Body")
            .appending(variantSet: USDToken("finish"), variant: USDToken("oak"))
            .appending(property: USDToken("material:binding:preview"))
        let preview = try #require(
            layer.spec(at: variant)?.field(
                USDToken("targetPaths"), as: USDLayer.ListOperation<USDLayer.Path>.self))
        #expect(ModelRoot.allItems(preview) == [USDLayer.Path("/Model/Materials/Other")])
        let stage = try USDStage.open(url)
        #expect(
            stage.prim(at: USDLayer.Path("/Model/Untitled/Body")).relationship(named: USDToken("material:binding"))
                .targets == [USDLayer.Path("/Model/Materials/Look")])
    }

    /// An inherit from one root prim to another leaves the root prims as they are, with a note.
    @Test func anArcAcrossRootPrimsLeavesThemInPlace() throws {
        let url = try layer(
            """
            #usda 1.0
            class "_Base" {
            }
            def Scope "Materials" {
                def Material "Look" {
                }
            }
            def Xform "Untitled" (
                inherits = </_Base>
            ) {
                def Mesh "Body" {
                    point3f[] points = [(0, 0, 0), (50, 0, 0), (50, 50, 0)]
                    int[] faceVertexCounts = [3]
                    int[] faceVertexIndices = [0, 1, 2]
                    rel material:binding = </Materials/Look>
                }
            }
            """)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let changes = try ModelRoot.settle(layerAt: url)
        #expect(changes.movedRoots.isEmpty)
        #expect(changes.defaultPrim == nil)
        #expect(changes.notes.count == 1)
        #expect(changes.notes.first?.contains("an inherit from /Untitled to /_Base") == true)
        // The stage is held, so its prims stay valid while they are read.
        let stage = try USDStage.open(url)
        #expect(stage.prim(at: USDLayer.Path("/Untitled/Body")).isValid)
    }

    /// A model with a default prim and correct shading keeps both; only missing metadata is written.
    @Test func aSettledModelOnlyGainsItsMetadata() throws {
        let url = try layer(
            """
            #usda 1.0
            (
                defaultPrim = "Chair"
            )
            def Xform "Chair" {
                def Mesh "Body" (
                    prepend apiSchemas = ["MaterialBindingAPI"]
                ) {
                    point3f[] points = [(0, 0, 0), (1, 0, 0), (1, 1, 0)]
                    int[] faceVertexCounts = [3]
                    int[] faceVertexIndices = [0, 1, 2]
                    rel material:binding = </Chair/Look>
                }
                def Material "Look" {
                    token outputs:surface.connect = </Chair/Look/Surface.outputs:surface>
                    def Shader "Surface" {
                        uniform token info:id = "UsdPreviewSurface"
                        color3f inputs:diffuseColor = (0.5, 0.5, 0.5)
                        token outputs:surface
                    }
                    def Shader "Coordinates" {
                        uniform token info:id = "UsdPrimvarReader_float2"
                        string inputs:varname = "st"
                        float2 outputs:result
                    }
                }
            }
            def Xform "Helper" {
            }
            """)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let changes = try ModelRoot.settle(layerAt: url)
        var expected = ModelRoot.Changes()
        expected.metersPerUnit = 0.01
        expected.upAxis = "Y"
        #expect(changes == expected)
        let stage = try USDStage.open(url)
        #expect(stage.defaultPrim?.path == USDLayer.Path("/Chair"))
        #expect(stage.prim(at: USDLayer.Path("/Helper")).isValid)
    }
}
