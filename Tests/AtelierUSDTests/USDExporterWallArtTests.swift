import AtelierCore
import Foundation
import Testing
import USDKit

@testable import AtelierUSD

/// Wall art's picture drawn on its front face (decision 1194): a panel at the art's size, the image over the face
/// toward the room, upright and unmirrored as seen from the front, and over any model the piece has.
@Suite(.usesUSD)
final class USDExporterWallArtTests {
    private let directory: URL

    init() throws {
        directory = try temporaryDirectory()
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private static let artSize = ItemSize(width: 0.9, depth: 0.04, height: 0.6)

    private func storedImage(quarterTurns: Int = 0, seed: UInt8 = 60) throws -> (SurfaceImage, URL) {
        try storedSurfaceImage(in: directory, quarterTurns: quarterTurns, seed: seed)
    }

    /// `living-rect` and its `good` layout with made-up wall art, `wall-art-1`, hung on `wall-4` and naming
    /// `pieceID`, the rug naming `rugPieceID` when given.
    private func livingRectWithArt(pieceID: String? = "made-up-art", rugPieceID: String? = nil) throws -> (
        Room, Layout
    ) {
        let room = try catalog.room("living-rect")
        var layout = try catalog.layout(room: "living-rect", variant: "good")
        let wall = try #require(room.walls.first { $0.id == "wall-4" })
        let pose = MountedPlacement.onWall(
            wall, near: (wall.start + wall.end) * 0.5, size: Self.artSize, kind: .wallArt,
            constants: RuleConstants.standard, in: room)
        var art = PlacedItem(
            id: "wall-art-1", kind: .wallArt, name: "Wall art", size: Self.artSize, position: pose.position,
            yawDegrees: pose.yawDegrees, elevation: pose.elevation, mount: .wall, locked: false, placedBy: .user,
            zoneID: nil, rationale: nil)
        art.pieceID = pieceID
        layout.items.append(art)
        if let rugPieceID, let index = layout.items.firstIndex(where: { $0.id == "rug-1" }) {
            layout.items[index].pieceID = rugPieceID
        }
        return (room, layout)
    }

    private func export(_ room: Room, _ layout: Layout, options: USDExportOptions) throws -> (
        URL, USDStage, USDExportResult
    ) {
        let url = directory.appendingPathComponent("\(UUID().uuidString).usdz")
        let result = try USDExporter.export(room: room, layout: layout, to: url, options: options)
        return (url, try USDStage.open(url), result)
    }

    private func isPrim(_ stage: USDStage, _ path: String) -> Bool {
        stage.prim(at: USDLayer.Path(path)).isValid
    }

    @Test func wallArtWithAnImageIsAPanelWithTheImageOnItsFront() throws {
        let (image, url) = try storedImage()
        let (room, layout) = try livingRectWithArt()
        let (_, stage, result) = try export(
            room, layout,
            options: USDExportOptions(imageFiles: [image.fileName: url], pieceImages: ["made-up-art": image]))
        #expect(result.notes.isEmpty)
        let indices = try #require(subsetIndices(stage, "/Room/Items/wall_art_1/Body/ImageFaces"))
        #expect(binding(stage, "/Room/Items/wall_art_1/Body/ImageFaces") == "/Room/Looks/Image")
        let mesh = try faces(stage, "/Room/Items/wall_art_1/Body")
        let front = mesh.normals.indices.filter { mesh.normals[$0].z > 0.5 }
        #expect(front.count == 1)
        #expect(indices == front)
        #expect(binding(stage, "/Room/Items/wall_art_1/Body") == "/Room/Looks/Decor")
        #expect(!isPrim(stage, "/Room/Items/wall_art_1/Front"))
        #expect(!isPrim(stage, "/Room/Items/wall_art_1/Model"))
        // The panel is the art's size.
        let points = mesh.points.flatMap { $0 }
        let size = Self.artSize
        #expect(abs((points.map(\.x).max() ?? 0) - (points.map(\.x).min() ?? 0) - size.width) < 1e-5)
        #expect(abs((points.map(\.y).max() ?? 0) - (points.map(\.y).min() ?? 0) - size.height) < 1e-5)
        #expect(abs((points.map(\.z).max() ?? 0) - (points.map(\.z).min() ?? 0) - size.depth) < 1e-5)
    }

    /// The st of the front's corner at (`x`, `y`), in the art's frame.
    private func frontCoordinate(_ mesh: MeshFaces, x: Double, y: Double) throws -> SIMD2<Double> {
        let index = try #require(mesh.normals.indices.first { mesh.normals[$0].z > 0.5 })
        let corner = try #require(
            zip(mesh.points[index], mesh.coordinates[index]).first { point, _ in
                abs(point.x - x) < 1e-5 && abs(point.y - y) < 1e-5
            })
        return corner.1
    }

    @Test func theFrontsTopLeftIsTheImagesTopLeft() throws {
        let (image, url) = try storedImage()
        let (room, layout) = try livingRectWithArt()
        let (_, stage, _) = try export(
            room, layout,
            options: USDExportOptions(imageFiles: [image.fileName: url], pieceImages: ["made-up-art": image]))
        let mesh = try faces(stage, "/Room/Items/wall_art_1/Body")
        let size = Self.artSize
        // Seen from the front, left is local −x and the image's top is the art's top.
        let topLeft = try frontCoordinate(mesh, x: -size.width / 2, y: size.height)
        #expect(abs(topLeft.x) < 1e-6 && abs(topLeft.y - 1) < 1e-6)
        let bottomRight = try frontCoordinate(mesh, x: size.width / 2, y: 0)
        #expect(abs(bottomRight.x - 1) < 1e-6 && abs(bottomRight.y) < 1e-6)
        for point in mesh.points.flatMap({ $0 }) where point.z > 0 {
            #expect(abs(point.z - size.depth / 2) < 1e-5)
        }
    }

    /// Review Focus 5: a turned image lies upright on the front as `SurfaceTexture.coordinate` turns it.
    @Test func aTurnedImageLiesUprightOnTheFront() throws {
        let (image, url) = try storedImage(quarterTurns: 1)
        let (room, layout) = try livingRectWithArt()
        let (_, stage, _) = try export(
            room, layout,
            options: USDExportOptions(imageFiles: [image.fileName: url], pieceImages: ["made-up-art": image]))
        let mesh = try faces(stage, "/Room/Items/wall_art_1/Body")
        let index = try #require(mesh.normals.indices.first { mesh.normals[$0].z > 0.5 })
        let size = Self.artSize
        for (point, st) in zip(mesh.points[index], mesh.coordinates[index]) {
            let expected = SurfaceTexture.coordinate(
                u: point.x / size.width + 0.5, v: point.y / size.height, quarterTurns: 1)
            #expect(abs(st.x - expected.s) < 1e-5 && abs(st.y - expected.t) < 1e-5)
        }
    }

    @Test func theImageWinsOverAModel() throws {
        let (image, url) = try storedImage()
        let (room, layout) = try livingRectWithArt()
        let model = try TestModels.box(width: 0.9, depth: 0.04, height: 0.6)
        defer { try? FileManager.default.removeItem(at: model.deletingLastPathComponent()) }
        let (_, stage, result) = try export(
            room, layout,
            options: USDExportOptions(
                pieceModels: ["made-up-art": model], imageFiles: [image.fileName: url],
                pieceImages: ["made-up-art": image]))
        #expect(result.notes.isEmpty)
        #expect(!isPrim(stage, "/Room/Items/wall_art_1/Model"))
        #expect(subsetIndices(stage, "/Room/Items/wall_art_1/Body/ImageFaces") != nil)
        #expect(binding(stage, "/Room/Items/wall_art_1/Body/ImageFaces") == "/Room/Looks/Image")
    }

    @Test func aMissingArtFileIsTheBoxWithANote() throws {
        let (image, _) = try storedImage()
        let (room, layout) = try livingRectWithArt()
        let model = try TestModels.box(width: 0.9, depth: 0.04, height: 0.6)
        defer { try? FileManager.default.removeItem(at: model.deletingLastPathComponent()) }
        let (_, stage, result) = try export(
            room, layout,
            options: USDExportOptions(pieceModels: ["made-up-art": model], pieceImages: ["made-up-art": image]))
        #expect(isPrim(stage, "/Room/Items/wall_art_1/Body"))
        #expect(!isPrim(stage, "/Room/Items/wall_art_1/Model"))
        #expect(isPrim(stage, "/Room/Items/wall_art_1/Front"))
        #expect(subsetIndices(stage, "/Room/Items/wall_art_1/Body/ImageFaces") == nil)
        #expect(!isPrim(stage, "/Room/Looks/Image"))
        #expect(
            result.notes == [
                "wall-art-1: its image \(image.fileName) is not on this Mac, so it is drawn in its color."
            ])
    }

    @Test func withoutWallArtImagesTheExportIsUnchanged() throws {
        let (rugImage, url) = try storedImage(seed: 120)
        let options = USDExportOptions(imageFiles: [rugImage.fileName: url], pieceImages: ["made-up-rug": rugImage])
        let (room, named) = try livingRectWithArt(pieceID: "made-up-art", rugPieceID: "made-up-rug")
        let (_, cleared) = try livingRectWithArt(pieceID: nil, rugPieceID: "made-up-rug")
        let (firstURL, first, _) = try export(room, named, options: options)
        let (secondURL, second, _) = try export(room, cleared, options: options)
        // The image's asset path names its own package; the rest is byte for byte the same.
        let text = try flattenedText(first, in: directory).replacingOccurrences(of: firstURL.path, with: "<package>")
        let other = try flattenedText(second, in: directory).replacingOccurrences(of: secondURL.path, with: "<package>")
        #expect(text.contains("<package>"))
        #expect(text == other)
        #expect(binding(first, "/Room/Items/rug_1/Body/ImageFaces") == "/Room/Looks/Image")
        #expect(isPrim(first, "/Room/Items/wall_art_1/Front"))
    }

    @Test func wallArtsImageIsNamedAfterTheRugs() throws {
        let (rugImage, rugURL) = try storedImage(seed: 120)
        let (artImage, artURL) = try storedImage(seed: 10)
        let (room, layout) = try livingRectWithArt(rugPieceID: "made-up-rug")
        let (_, stage, _) = try export(
            room, layout,
            options: USDExportOptions(
                imageFiles: [rugImage.fileName: rugURL, artImage.fileName: artURL],
                pieceImages: ["made-up-rug": rugImage, "made-up-art": artImage]))
        #expect(binding(stage, "/Room/Items/rug_1/Body/ImageFaces") == "/Room/Looks/Image")
        #expect(binding(stage, "/Room/Items/wall_art_1/Body/ImageFaces") == "/Room/Looks/Image_2")
    }

    @Test func theWallArtExportPassesUSDChecker() throws {
        let (image, url) = try storedImage()
        let (room, layout) = try livingRectWithArt()
        let (usdz, _, _) = try export(
            room, layout,
            options: USDExportOptions(imageFiles: [image.fileName: url], pieceImages: ["made-up-art": image]))
        let result = try ModelConverter.run(
            "usdchecker", ["--arkit", usdz.path], in: directory, names: [usdz], allowFailure: true)
        #expect(result.status == 0, "\(result.output)")
    }
}
