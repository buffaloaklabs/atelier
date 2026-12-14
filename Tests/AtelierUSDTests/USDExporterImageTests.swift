import AtelierCore
import Foundation
import Testing
import USDKit

@testable import AtelierUSD

/// A wall's or a rug's image stretched over its inside face or its top (decision 824). Every image is drawn here.
final class USDExporterImageTests {
    private let directory: URL

    init() throws {
        directory = try temporaryDirectory()
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    /// A made-up 4 × 2 PNG, written under its digest's name, as the house's `images/` holds it.
    private func storedImage(quarterTurns: Int = 0, seed: UInt8 = 40) throws -> (SurfaceImage, URL) {
        let rgba = (0..<8).flatMap { index -> [UInt8] in [seed &+ UInt8(index * 20), 90, 200, 255] }
        let drawn = directory.appending(path: "drawn-\(UUID().uuidString).png")
        #expect(FinishImage.writePNG(rgba, width: 4, height: 2, to: drawn))
        let bytes = try Data(contentsOf: drawn)
        let image = SurfaceImage(
            digest: SHA256Digest.hex(of: bytes), fileExtension: .png, quarterTurns: quarterTurns)
        let folder = directory.appending(path: "images")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: image.fileName)
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: drawn, to: url)
        return (image, url)
    }

    private func livingRect() throws -> (Room, Layout) {
        (try catalog.room("living-rect"), try catalog.layout(room: "living-rect", variant: "good"))
    }

    private func export(_ room: Room, _ layout: Layout?, options: USDExportOptions) throws -> (
        URL, USDStage, USDExportResult
    ) {
        let url = directory.appendingPathComponent("\(UUID().uuidString).usdz")
        let result = try USDExporter.export(room: room, layout: layout, to: url, options: options)
        return (url, try USDStage.open(url), result)
    }

    private func binding(_ stage: USDStage, _ path: String) -> String? {
        stage.prim(at: USDLayer.Path(path)).relationship(named: USDToken("material:binding")).targets.first
            .map { "\($0)" }
    }

    /// A mesh's faces in its own frame: corners, their texture coordinates and the first corner's normal, by face.
    private struct MeshFaces {
        var points: [[SIMD3<Double>]]
        var coordinates: [[SIMD2<Double>]]
        var normals: [SIMD3<Double>]
    }

    private func faces(_ stage: USDStage, _ path: String) throws -> MeshFaces {
        let prim = stage.prim(at: USDLayer.Path(path))
        let points: USDArray<USDValue.Vec3f> = try #require(prim.attribute(named: USDToken("points")).value())
        let normals: USDArray<USDValue.Vec3f> = try #require(prim.attribute(named: USDToken("normals")).value())
        let counts: USDArray<Int32> = try #require(prim.attribute(named: USDToken("faceVertexCounts")).value())
        let indices: USDArray<Int32> = try #require(prim.attribute(named: USDToken("faceVertexIndices")).value())
        let st: USDArray<USDValue.Vec2f>? = prim.attribute(named: USDToken("primvars:st")).value()
        var result = MeshFaces(points: [], coordinates: [], normals: [])
        var cursor = 0
        for count in counts {
            let corners = (0..<Int(count)).map { Int(indices[cursor + $0]) }
            cursor += Int(count)
            result.points.append(
                corners.map { SIMD3(Double(points[$0].x), Double(points[$0].y), Double(points[$0].z)) })
            result.coordinates.append(
                corners.map { index in st.map { SIMD2(Double($0[index].x), Double($0[index].y)) } ?? .zero })
            let normal = normals[corners[0]]
            result.normals.append(SIMD3(Double(normal.x), Double(normal.y), Double(normal.z)))
        }
        return result
    }

    private func subsetIndices(_ stage: USDStage, _ path: String) -> [Int]? {
        let subset = stage.prim(at: USDLayer.Path(path))
        guard subset.isValid else { return nil }
        let indices: USDArray<Int32>? = subset.attribute(named: USDToken("indices")).value()
        return indices.map { $0.map(Int.init) }
    }

    private func roomWithWallImage(
        _ image: SurfaceImage, onWall wall: String? = "wall-2", room: Room
    ) -> Room {
        var room = room
        let finish = SurfaceFinish(
            kind: .paint, color: LabColor(l: 60, a: 10, b: 10), source: .lab, image: image)
        room.surfaces =
            wall.map { RoomSurfaces(wallFinishes: [WallFinish(wallID: $0, finish: finish)]) }
            ?? RoomSurfaces(walls: finish)
        return room
    }

    // MARK: Walls

    @Test func withoutImagesTheExportIsUnchanged() throws {
        let (room, layout) = try livingRect()
        let (_, stage, _) = try export(
            room, layout, options: USDExportOptions(imageFiles: ["unused.png": directory], rugImages: [:]))
        let flat = directory.appending(path: "flat.usda")
        try stage.exportFlattened(to: flat)
        let text = try String(contentsOf: flat, encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.contains("Generated from Composed Stage of root layer") }
            .joined(separator: "\n")
        let saved = try #require(
            Bundle.module.url(forResource: "living-rect-good", withExtension: "usda", subdirectory: "Resources"))
        #expect(text == (try String(contentsOf: saved, encoding: .utf8)))
    }

    @Test func aWallsImageCoversItsInsideFace() throws {
        let (image, url) = try storedImage()
        let (plain, layout) = try livingRect()
        let room = roomWithWallImage(image, room: plain)
        let (_, stage, result) = try export(
            room, layout, options: USDExportOptions(imageFiles: [image.fileName: url]))
        #expect(result.notes.isEmpty)
        let indices = try #require(subsetIndices(stage, "/Room/Walls/wall_2/ImageFaces"))
        #expect(!indices.isEmpty)
        #expect(binding(stage, "/Room/Walls/wall_2/ImageFaces") == "/Room/Looks/Image")
        #expect(binding(stage, "/Room/Walls/wall_2") == "/Room/Looks/Wall_2")
        let mesh = try faces(stage, "/Room/Walls/wall_2")
        let wall = try #require(room.walls.first { $0.id == "wall-2" })
        for index in indices {
            let normal = mesh.normals[index]
            #expect(abs(normal.x - wall.inwardNormal.x) < 1e-6 && abs(normal.z - wall.inwardNormal.z) < 1e-6)
            #expect(abs(normal.y) < 1e-6)
        }
        // Every inside face of the wall between its ends is an image face; the parts past a corner carry none.
        let inside = mesh.normals.indices.filter {
            abs(mesh.normals[$0].x - wall.inwardNormal.x) < 1e-6 && abs(mesh.normals[$0].z - wall.inwardNormal.z) < 1e-6
                && mesh.points[$0].allSatisfy { point in
                    let plan = Vec2(x: point.x, z: point.z) - wall.start
                    let along = plan.dot(wall.segment.direction)
                    return abs(plan.dot(wall.inwardNormal)) < 1e-6 && along > -1e-6 && along < wall.length + 1e-6
                }
        }
        #expect(Set(inside) == Set(indices))
        for other in ["wall_1", "wall_3", "wall_4"] {
            #expect(subsetIndices(stage, "/Room/Walls/\(other)/ImageFaces") == nil)
        }
        let texture = stage.prim(at: USDLayer.Path("/Room/Looks/Image/Texture"))
        let file: USDLayer.AssetPath? = texture.attribute(named: USDToken("inputs:file")).value()
        #expect(file?.authoredPath.hasSuffix(image.fileName) == true)
        let wrap: USDToken? = texture.attribute(named: USDToken("inputs:wrapS")).value()
        #expect(wrap?.description == "clamp")
        let space: USDToken? = texture.attribute(named: USDToken("inputs:sourceColorSpace")).value()
        #expect(space?.description == "sRGB")
    }

    @Test(arguments: ["wall-2", "wall-4"])
    func theInsideFaceSpansTheWholeWall(wallID: String) throws {
        let (image, url) = try storedImage()
        let (plain, layout) = try livingRect()
        let room = roomWithWallImage(image, onWall: wallID, room: plain)
        let (_, stage, _) = try export(room, layout, options: USDExportOptions(imageFiles: [image.fileName: url]))
        let name = wallID.replacingOccurrences(of: "-", with: "_")
        let indices = try #require(subsetIndices(stage, "/Room/Walls/\(name)/ImageFaces"))
        let mesh = try faces(stage, "/Room/Walls/\(name)")
        let wall = try #require(room.walls.first { $0.id == wallID })
        var lowS = Double.infinity
        var highS = -Double.infinity
        for index in indices {
            for (point, st) in zip(mesh.points[index], mesh.coordinates[index]) {
                let along = (Vec2(x: point.x, z: point.z) - wall.start).dot(wall.segment.direction) / wall.length
                #expect(abs(st.x - (1 - along)) < 1e-6, "\(point)")
                #expect(abs(st.y - point.y / wall.height) < 1e-6, "\(point)")
                lowS = min(lowS, st.x)
                highS = max(highS, st.x)
            }
        }
        #expect(abs(lowS) < 1e-6 && abs(highS - 1) < 1e-6)
        // No image face lies in an opening's gap.
        for opening in room.openings where opening.wallID == wallID {
            for index in indices {
                let center = mesh.points[index].reduce(SIMD3<Double>.zero, +) / Double(mesh.points[index].count)
                let along = (Vec2(x: center.x, z: center.z) - wall.start).dot(wall.segment.direction)
                let inGap =
                    along > opening.offset + 1e-6 && along < opening.offset + opening.width - 1e-6
                    && center.y > opening.sillHeight + 1e-6 && center.y < opening.sillHeight + opening.height - 1e-6
                #expect(!inGap, "\(opening.id)")
            }
        }
    }

    /// The export's image coordinates are `WallFaces.st`, the headset's, at every corner of every image face, for
    /// each quarter turn (decision 840).
    @Test(arguments: 0...3)
    func theExportsImageCoordinatesAreWallFaces(quarterTurns: Int) throws {
        let (image, url) = try storedImage(quarterTurns: quarterTurns)
        let (plain, layout) = try livingRect()
        let room = roomWithWallImage(image, onWall: "wall-4", room: plain)
        let (_, stage, _) = try export(room, layout, options: USDExportOptions(imageFiles: [image.fileName: url]))
        let indices = try #require(subsetIndices(stage, "/Room/Walls/wall_4/ImageFaces"))
        let mesh = try faces(stage, "/Room/Walls/wall_4")
        let wall = try #require(room.walls.first { $0.id == "wall-4" })
        #expect(!indices.isEmpty)
        for index in indices {
            for (point, st) in zip(mesh.points[index], mesh.coordinates[index]) {
                let along = (Vec2(x: point.x, z: point.z) - wall.start).dot(wall.segment.direction)
                let expected = WallFaces.st(
                    along: along, height: point.y, length: wall.length, wallHeight: wall.height,
                    quarterTurns: quarterTurns)
                #expect(abs(st.x - expected.s) < 1e-6 && abs(st.y - expected.t) < 1e-6, "\(point)")
            }
        }
    }

    @Test func theWallsEntryStretchesOnEveryWall() throws {
        let (image, url) = try storedImage()
        let (plain, layout) = try livingRect()
        let room = roomWithWallImage(image, onWall: nil, room: plain)
        let (_, stage, _) = try export(room, layout, options: USDExportOptions(imageFiles: [image.fileName: url]))
        for wall in ["wall_1", "wall_2", "wall_3", "wall_4"] {
            #expect(subsetIndices(stage, "/Room/Walls/\(wall)/ImageFaces")?.isEmpty == false, "\(wall)")
            #expect(binding(stage, "/Room/Walls/\(wall)/ImageFaces") == "/Room/Looks/Image")
        }
        #expect(!stage.prim(at: USDLayer.Path("/Room/Looks/Image_2")).isValid)
    }

    @Test func theImageIsPackedOnce() throws {
        let (image, url) = try storedImage()
        let (plain, layout) = try livingRect()
        let room = roomWithWallImage(image, onWall: nil, room: plain)
        let (usdz, _, _) = try export(room, layout, options: USDExportOptions(imageFiles: [image.fileName: url]))
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/zipinfo")
        process.arguments = ["-1", usdz.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        let entries = output.split(separator: "\n").filter { $0.hasSuffix(image.fileName) }
        #expect(entries.count == 1, "\(output)")
    }

    @Test func quarterTurnsTurnTheCoordinates() throws {
        let (image, url) = try storedImage(quarterTurns: 1)
        let (plain, layout) = try livingRect()
        let room = roomWithWallImage(image, room: plain)
        let (_, stage, _) = try export(room, layout, options: USDExportOptions(imageFiles: [image.fileName: url]))
        let indices = try #require(subsetIndices(stage, "/Room/Walls/wall_2/ImageFaces"))
        let mesh = try faces(stage, "/Room/Walls/wall_2")
        let wall = try #require(room.walls.first { $0.id == "wall-2" })
        var found = false
        for index in indices {
            for (point, st) in zip(mesh.points[index], mesh.coordinates[index])
            where (Vec2(x: point.x, z: point.z) - wall.end).length < 1e-6 && abs(point.y - wall.height) < 1e-6 {
                // The top-left corner seen from inside the room: the wall's end, at the top.
                #expect(abs(st.x) < 1e-6 && abs(st.y) < 1e-6)
                found = true
            }
        }
        #expect(found)
    }

    @Test func aMissingFileIsDrawnInColorWithANote() throws {
        let (image, _) = try storedImage()
        let (plain, layout) = try livingRect()
        let room = roomWithWallImage(image, room: plain)
        let (_, stage, result) = try export(room, layout, options: USDExportOptions())
        #expect(!stage.prim(at: USDLayer.Path("/Room/Looks/Image")).isValid)
        #expect(subsetIndices(stage, "/Room/Walls/wall_2/ImageFaces") == nil)
        #expect(binding(stage, "/Room/Walls/wall_2") == "/Room/Looks/Wall_2")
        #expect(
            result.notes == ["wall-2: its image \(image.fileName) is not on this Mac, so it is drawn in its color."])
    }

    // MARK: Rugs

    private func rugLayout(_ layout: Layout) -> Layout {
        var layout = layout
        if let index = layout.items.firstIndex(where: { $0.id == "rug-1" }) {
            layout.items[index].pieceID = "made-up-rug"
        }
        return layout
    }

    @Test func aRugsImageCoversItsTop() throws {
        let (image, url) = try storedImage(seed: 120)
        let (room, plain) = try livingRect()
        let layout = rugLayout(plain)
        let (_, stage, result) = try export(
            room, layout,
            options: USDExportOptions(imageFiles: [image.fileName: url], rugImages: ["made-up-rug": image]))
        #expect(result.notes.isEmpty)
        let indices = try #require(subsetIndices(stage, "/Room/Items/rug_1/Body/ImageFaces"))
        #expect(binding(stage, "/Room/Items/rug_1/Body/ImageFaces") == "/Room/Looks/Image")
        let mesh = try faces(stage, "/Room/Items/rug_1/Body")
        let top = mesh.normals.indices.filter { mesh.normals[$0].y > 0.5 }
        #expect(indices == top)
        let rug = try #require(layout.item("rug-1"))
        for index in indices {
            for (point, st) in zip(mesh.points[index], mesh.coordinates[index]) {
                #expect(abs(st.x - (point.x / rug.size.width + 0.5)) < 1e-6)
                #expect(abs(st.y - (0.5 - point.z / rug.size.depth)) < 1e-6)
            }
        }
        #expect(binding(stage, "/Room/Items/rug_1/Body") == "/Room/Looks/Rugs")
    }

    @Test func aRugWithAModelIgnoresItsImage() throws {
        let (image, url) = try storedImage()
        let (room, plain) = try livingRect()
        let layout = rugLayout(plain)
        let model = try TestModels.box(width: 2, depth: 1.5, height: 0.01)
        defer { try? FileManager.default.removeItem(at: model.deletingLastPathComponent()) }
        let (_, stage, _) = try export(
            room, layout,
            options: USDExportOptions(
                pieceModels: ["made-up-rug": model], imageFiles: [image.fileName: url],
                rugImages: ["made-up-rug": image]))
        #expect(stage.prim(at: USDLayer.Path("/Room/Items/rug_1/Model")).isValid)
        #expect(subsetIndices(stage, "/Room/Items/rug_1/Body/ImageFaces") == nil)
        #expect(!stage.prim(at: USDLayer.Path("/Room/Looks/Image")).isValid)
    }

    @Test func aWallAndARugShareNoMaterialWithDifferentRoughness() throws {
        let (image, url) = try storedImage()
        let (plain, original) = try livingRect()
        let room = roomWithWallImage(image, room: plain)
        let layout = rugLayout(original)
        let (_, stage, _) = try export(
            room, layout,
            options: USDExportOptions(imageFiles: [image.fileName: url], rugImages: ["made-up-rug": image]))
        #expect(binding(stage, "/Room/Walls/wall_2/ImageFaces") == "/Room/Looks/Image")
        #expect(binding(stage, "/Room/Items/rug_1/Body/ImageFaces") == "/Room/Looks/Image_2")
    }

    @Test func theExportWithImagesPassesUSDChecker() throws {
        let (image, url) = try storedImage()
        let (plain, original) = try livingRect()
        let room = roomWithWallImage(image, onWall: nil, room: plain)
        let layout = rugLayout(original)
        let (usdz, _, _) = try export(
            room, layout,
            options: USDExportOptions(
                wallOpacity: 0.5, imageFiles: [image.fileName: url], rugImages: ["made-up-rug": image]))
        let result = try ModelConverter.run(
            "usdchecker", ["--arkit", usdz.path], in: directory, names: [usdz], allowFailure: true)
        #expect(result.status == 0, "\(result.output)")
    }
}
