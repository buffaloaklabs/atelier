import AtelierCore
import Foundation
import Testing
import USDKit

@testable import AtelierUSD

/// Tiled wall and floor images, repeated at their real size, and a floor's image stretched over its box (decision
/// 1185). Every file is read back with USDKit.
@Suite(.usesUSD)
final class USDExporterTiledTests {
    private let directory: URL

    init() throws {
        directory = try temporaryDirectory()
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private static let wallTile = madeUpTile(width: 0.53, height: 0.69)

    private func export(_ room: Room, _ layout: Layout?, options: USDExportOptions) throws -> (
        URL, USDStage, USDExportResult
    ) {
        let url = directory.appendingPathComponent("\(UUID().uuidString).usdz")
        let result = try USDExporter.export(room: room, layout: layout, to: url, options: options)
        return (url, try USDStage.open(url), result)
    }

    private func finish(_ image: SurfaceImage, kind: SurfaceKind = .paint) -> SurfaceFinish {
        SurfaceFinish(kind: kind, color: LabColor(l: 60, a: 10, b: 10), source: .lab, image: image)
    }

    private func primName(_ id: String) -> String { id.replacingOccurrences(of: "-", with: "_") }

    /// Each image face's corners on wall `id`, with their coordinates.
    private func imageCorners(_ stage: USDStage, wall id: String) throws -> [(SIMD3<Double>, SIMD2<Double>)] {
        let path = "/Room/Walls/\(primName(id))"
        let indices = try #require(subsetIndices(stage, "\(path)/ImageFaces"))
        let mesh = try faces(stage, path)
        return indices.flatMap { zip(mesh.points[$0], mesh.coordinates[$0]).map { ($0, $1) } }
    }

    /// The `s` of the image corners at `point` on the plan, all of which must agree.
    private func s(at point: Vec2, on corners: [(SIMD3<Double>, SIMD2<Double>)]) throws -> Double {
        let matching = corners.filter { (Vec2(x: $0.0.x, z: $0.0.z) - point).length < 1e-5 }.map(\.1.x)
        let first = try #require(matching.first)
        #expect(matching.allSatisfy { $0 == first })
        return first
    }

    private func wrap(_ stage: USDStage, _ material: String) -> (String?, String?) {
        let texture = stage.prim(at: USDLayer.Path("/Room/Looks/\(material)/Texture"))
        let s: USDToken? = texture.attribute(named: USDToken("inputs:wrapS")).value()
        let t: USDToken? = texture.attribute(named: USDToken("inputs:wrapT")).value()
        return (s?.description, t?.description)
    }

    // MARK: Without tiles

    /// A stretched image on every wall and a rug's image give the file they gave before tiles: the saved text was
    /// written by the exporter before this change, the package's path set aside.
    @Test func withoutTilesTheExportIsUnchanged() throws {
        let (image, url) = try storedSurfaceImage(in: directory)
        #expect(image.tile == nil)
        var room = try catalog.room("living-rect")
        room.surfaces = RoomSurfaces(walls: finish(image))
        var layout = try catalog.layout(room: "living-rect", variant: "good")
        let rug = try #require(layout.items.firstIndex { $0.id == "rug-1" })
        layout.items[rug].pieceID = "made-up-rug"
        let (_, stage, _) = try export(
            room, layout,
            options: USDExportOptions(imageFiles: [image.fileName: url], pieceImages: ["made-up-rug": image]))
        let text = try flattenedText(stage, in: directory)
            .replacing(#/@[^@\[]*\.usdz\[/#, with: "@<package>[")
        try updateSavedExport("living-rect-good-images", to: text)
        let saved = try #require(
            Bundle.module.url(forResource: "living-rect-good-images", withExtension: "usda", subdirectory: "Resources"))
        // The image's digest is set aside in both texts, since another ImageIO may write the PNG's bytes differently.
        func withoutDigests(_ text: String) -> String { text.replacing(#/[0-9a-f]{64}\.png/#, with: "<digest>.png") }
        #expect(withoutDigests(text) == withoutDigests(try String(contentsOf: saved, encoding: .utf8)))
    }

    // MARK: Tiled walls

    /// For each wall after the first, `u` at its start is `u` at the previous wall's end: no seam but at the corner
    /// where the outline closes. With no turn, `s` is `u`.
    private func expectContinuousTiledWalls(in roomName: String) throws {
        let (image, url) = try storedSurfaceImage(in: directory, tile: Self.wallTile)
        var room = try catalog.room(roomName)
        room.surfaces = RoomSurfaces(walls: finish(image))
        let (_, stage, result) = try export(room, nil, options: USDExportOptions(imageFiles: [image.fileName: url]))
        #expect(result.notes.isEmpty)
        let walls = try room.validated().walls
        var before = 0.0
        for (index, wall) in walls.enumerated() {
            let corners = try imageCorners(stage, wall: wall.id)
            let start = try s(at: wall.start, on: corners)
            let end = try s(at: wall.end, on: corners)
            // `u` runs from the wall's start, after the walls before it, in the tile's widths.
            #expect(abs(start - -before / Self.wallTile.width) < 1e-5, "\(wall.id)")
            #expect(abs(end - -(before + wall.length) / Self.wallTile.width) < 1e-5, "\(wall.id)")
            if index >= 1 {
                let previous = try imageCorners(stage, wall: walls[index - 1].id)
                #expect(abs(start - (try s(at: wall.start, on: previous))) < 1e-9, "\(wall.id)")
            }
            before += wall.length
        }
    }

    @Test func aTiledWallsFinishIsContinuousAroundEveryCornerButTheClosingOne() throws {
        try expectContinuousTiledWalls(in: "living-rect")
    }

    /// Review Focus 4: an L-shaped room's reflex corner, where a wall's band stops at the corner, is no seam.
    @Test func tiledWallsAreContinuousAroundAnLShapedRoom() throws {
        try expectContinuousTiledWalls(in: "living-l-shaped")
    }

    /// At an L-shaped room's inner corner one wall's end lay on the other's inside face, a bare strip as wide as a wall
    /// is deep. Now every face on the outline that looks into the room carries the tiles (decision 1510).
    @Test func noBareWallEndShowsInTheRoom() throws {
        let (image, url) = try storedSurfaceImage(in: directory, tile: Self.wallTile)
        var room = try catalog.room("living-l-shaped")
        room.surfaces = RoomSurfaces(walls: finish(image))
        let (_, stage, _) = try export(room, nil, options: USDExportOptions(imageFiles: [image.fileName: url]))
        let walls = try room.validated().walls
        var seen = 0
        for wall in walls {
            let path = "/Room/Walls/\(primName(wall.id))"
            let mesh = try faces(stage, path)
            let tiled = Set(try #require(subsetIndices(stage, "\(path)/ImageFaces")))
            for index in mesh.points.indices {
                let plan = mesh.points[index].map { Vec2(x: $0.x, z: $0.z) }
                let normal = Vec2(x: mesh.normals[index].x, z: mesh.normals[index].z)
                let isInTheRoom = walls.contains { other in
                    normal.dot(other.inwardNormal) > 1 - 1e-6
                        && plan.allSatisfy { point in
                            let along = (point - other.start).dot(other.segment.direction)
                            return abs((point - other.start).dot(other.inwardNormal)) < 1e-5 && along > -1e-5
                                && along < other.length + 1e-5
                        }
                }
                guard isInTheRoom else { continue }
                seen += 1
                #expect(tiled.contains(index), "\(wall.id): a bare face at \(plan)")
            }
        }
        #expect(seen >= walls.count)
    }

    @Test func aWallWithItsOwnTiledFinishStartsAtZero() throws {
        let (image, url) = try storedSurfaceImage(in: directory, tile: Self.wallTile)
        let (other, _) = try storedSurfaceImage(in: directory, seed: 90, tile: Self.wallTile)
        var room = try catalog.room("living-rect")
        room.surfaces = RoomSurfaces(
            walls: finish(other), wallFinishes: [WallFinish(wallID: "wall-3", finish: finish(image))])
        let (_, stage, _) = try export(room, nil, options: USDExportOptions(imageFiles: [image.fileName: url]))
        let wall = try #require(try room.validated().walls.first { $0.id == "wall-3" })
        let corners = try imageCorners(stage, wall: "wall-3")
        #expect(try s(at: wall.start, on: corners) == 0)
        #expect(abs(try s(at: wall.end, on: corners) - -wall.length / Self.wallTile.width) < 1e-5)
    }

    @Test func theTopOfARepeatSitsAtTheCeilingOnEveryWall() throws {
        let (image, url) = try storedSurfaceImage(in: directory, tile: Self.wallTile)
        var room = try catalog.room("living-l-shaped")
        room.surfaces = RoomSurfaces(walls: finish(image))
        let (_, stage, _) = try export(room, nil, options: USDExportOptions(imageFiles: [image.fileName: url]))
        for wall in try room.validated().walls {
            let top = try imageCorners(stage, wall: wall.id).filter { abs($0.0.y - room.ceilingHeight) < 1e-5 }
            #expect(!top.isEmpty, "\(wall.id)")
            #expect(top.allSatisfy { $0.1.y == 0 }, "\(wall.id)")
            // Lower down, `t` counts the tile's heights below the ceiling.
            for (point, st) in try imageCorners(stage, wall: wall.id) {
                #expect(abs(st.y - (point.y - room.ceilingHeight) / Self.wallTile.height) < 1e-5)
            }
        }
    }

    @Test func aTiledMaterialRepeatsAndIsNamedTiledImage() throws {
        let (tiled, tiledURL) = try storedSurfaceImage(in: directory, tile: Self.wallTile)
        let (plain, plainURL) = try storedSurfaceImage(in: directory, seed: 90)
        var room = try catalog.room("living-rect")
        room.surfaces = RoomSurfaces(
            walls: finish(tiled), wallFinishes: [WallFinish(wallID: "wall-2", finish: finish(plain))])
        let (_, stage, _) = try export(
            room, nil, options: USDExportOptions(imageFiles: [tiled.fileName: tiledURL, plain.fileName: plainURL]))
        #expect(binding(stage, "/Room/Walls/wall_1/ImageFaces") == "/Room/Looks/TiledImage")
        #expect(binding(stage, "/Room/Walls/wall_2/ImageFaces") == "/Room/Looks/Image")
        #expect(wrap(stage, "TiledImage") == ("repeat", "repeat"))
        #expect(wrap(stage, "Image") == ("clamp", "clamp"))
        #expect(!stage.prim(at: USDLayer.Path("/Room/Looks/Image_2")).isValid)
        #expect(!stage.prim(at: USDLayer.Path("/Room/Looks/TiledImage_2")).isValid)
    }

    @Test func oneFileStretchedAndTiledGetsTwoMaterials() throws {
        let (plain, url) = try storedSurfaceImage(in: directory)
        var tiled = plain
        tiled.tile = Self.wallTile
        var room = try catalog.room("living-rect")
        room.surfaces = RoomSurfaces(wallFinishes: [
            WallFinish(wallID: "wall-2", finish: finish(plain)), WallFinish(wallID: "wall-4", finish: finish(tiled)),
        ])
        let (_, stage, _) = try export(room, nil, options: USDExportOptions(imageFiles: [plain.fileName: url]))
        #expect(binding(stage, "/Room/Walls/wall_2/ImageFaces") == "/Room/Looks/Image")
        #expect(binding(stage, "/Room/Walls/wall_4/ImageFaces") == "/Room/Looks/TiledImage")
    }

    // MARK: The floor

    private func floorCorners(_ stage: USDStage) throws -> [(SIMD3<Double>, SIMD2<Double>)] {
        let indices = try #require(subsetIndices(stage, "/Room/Floor/ImageFaces"))
        let mesh = try faces(stage, "/Room/Floor")
        return indices.flatMap { zip(mesh.points[$0], mesh.coordinates[$0]).map { ($0, $1) } }
    }

    @Test func aFloorImageGetsAnImageSubset() throws {
        let (image, url) = try storedSurfaceImage(in: directory)
        var room = try catalog.room("living-rect")
        room.surfaces = RoomSurfaces(floor: finish(image, kind: .wood))
        let (_, stage, result) = try export(room, nil, options: USDExportOptions(imageFiles: [image.fileName: url]))
        #expect(result.notes.isEmpty)
        let floor = stage.prim(at: USDLayer.Path("/Room/Floor"))
        #expect(floor.attribute(named: USDToken("primvars:st")).isValid)
        let indices = try #require(subsetIndices(stage, "/Room/Floor/ImageFaces"))
        let mesh = try faces(stage, "/Room/Floor")
        #expect(indices == Array(mesh.normals.indices))
        #expect(binding(stage, "/Room/Floor/ImageFaces") == "/Room/Looks/Image")
        #expect(binding(stage, "/Room/Floor") == "/Room/Looks/Floor")
        let surface = stage.prim(at: USDLayer.Path("/Room/Looks/Image/Surface"))
        let roughness: Float? = surface.attribute(named: USDToken("inputs:roughness")).value()
        #expect(roughness == Float(Palette.roughness(of: .wood)))
        let opacity: Float? = surface.attribute(named: USDToken("inputs:opacity")).value()
        #expect(opacity == 1)
    }

    /// The floor's image comes before the walls' in the materials' order.
    @Test func theFloorsImageIsTheFirstMaterial() throws {
        let (floorImage, floorURL) = try storedSurfaceImage(in: directory)
        let (wallImage, wallURL) = try storedSurfaceImage(in: directory, seed: 90)
        var room = try catalog.room("living-rect")
        room.surfaces = RoomSurfaces(floor: finish(floorImage, kind: .wood), walls: finish(wallImage))
        let (_, stage, _) = try export(
            room, nil,
            options: USDExportOptions(imageFiles: [floorImage.fileName: floorURL, wallImage.fileName: wallURL]))
        #expect(binding(stage, "/Room/Floor/ImageFaces") == "/Room/Looks/Image")
        #expect(binding(stage, "/Room/Walls/wall_1/ImageFaces") == "/Room/Looks/Image_2")
    }

    @Test(arguments: 0...1)
    func anUntiledFloorImageStretchesOverItsBox(quarterTurns: Int) throws {
        let (image, url) = try storedSurfaceImage(in: directory, quarterTurns: quarterTurns)
        var room = try catalog.room("living-l-shaped")
        room.surfaces = RoomSurfaces(floor: finish(image, kind: .tile))
        let (_, stage, _) = try export(room, nil, options: USDExportOptions(imageFiles: [image.fileName: url]))
        // The outline's box: x from 0 to 6, z from 0 to 5.
        let corners = try floorCorners(stage)
        #expect(corners.count >= 12)
        for (point, st) in corners {
            let expected = SurfaceTexture.coordinate(
                u: point.x / 6, v: (5 - point.z) / 5, quarterTurns: quarterTurns)
            #expect(abs(st.x - expected.s) < 1e-5 && abs(st.y - expected.t) < 1e-5, "\(point)")
        }
        // The notch's corner, inside the box, samples the image inside it.
        let notch = try #require(corners.first { abs($0.0.x - 3.5) < 1e-5 && abs($0.0.z - 2) < 1e-5 })
        let expected = SurfaceTexture.coordinate(u: 3.5 / 6, v: 3.0 / 5, quarterTurns: quarterTurns)
        #expect(abs(notch.1.x - expected.s) < 1e-5 && abs(notch.1.y - expected.t) < 1e-5)
    }

    /// The room's x and z turned by `−directionDegrees`, then divided by the tile's size.
    private func expectTiledFloor(
        _ corners: [(SIMD3<Double>, SIMD2<Double>)], tile: SurfaceTile, degrees: Double
    ) {
        let radians = degrees * .pi / 180
        for (point, st) in corners {
            // `Vec2.rotated(byDegrees:)` by −θ, written out: +x toward −z under +θ, since +z points down the page.
            let x = point.x * cos(radians) - point.z * sin(radians)
            let z = point.x * sin(radians) + point.z * cos(radians)
            #expect(abs(st.x - x / tile.width) < 1e-4 && abs(st.y - -z / tile.height) < 1e-4, "\(point)")
        }
    }

    @Test func aTiledFloorFollowsItsDirection() throws {
        let tile = madeUpTile(width: 0.19, height: 1.21, directionDegrees: 90)
        let (image, url) = try storedSurfaceImage(in: directory, tile: tile)
        var room = try catalog.room("living-l-shaped")
        room.surfaces = RoomSurfaces(floor: finish(image, kind: .wood))
        let (_, stage, _) = try export(room, nil, options: USDExportOptions(imageFiles: [image.fileName: url]))
        #expect(binding(stage, "/Room/Floor/ImageFaces") == "/Room/Looks/TiledImage")
        #expect(wrap(stage, "TiledImage") == ("repeat", "repeat"))
        let corners = try floorCorners(stage)
        expectTiledFloor(corners, tile: tile, degrees: 90)
        // At 90° the planks run along z: two corners at the same z differ in `t`, not `s`.
        let a = try #require(corners.first { abs($0.0.x) < 1e-5 && abs($0.0.z - 5) < 1e-5 })
        let b = try #require(corners.first { abs($0.0.x - 6) < 1e-5 && abs($0.0.z - 5) < 1e-5 })
        #expect(abs(a.1.x - b.1.x) < 1e-4)
        #expect(abs(abs(a.1.y - b.1.y) - 6 / tile.height) < 1e-4)
    }

    @Test func aTiledFloorWithoutADirectionUsesTheLongestWall() throws {
        let tile = madeUpTile(width: 0.19, height: 1.21)
        let (image, url) = try storedSurfaceImage(in: directory, tile: tile)
        var room = try catalog.room("living-l-shaped")
        room.surfaces = RoomSurfaces(floor: finish(image, kind: .wood))
        let (_, stage, _) = try export(room, nil, options: USDExportOptions(imageFiles: [image.fileName: url]))
        let degrees = SurfaceTile.floorDirection(of: try room.validated())
        // The longest wall, 6 m, runs along x.
        #expect(degrees == 0)
        expectTiledFloor(try floorCorners(stage), tile: tile, degrees: degrees)
    }

    @Test func aMissingTiledFileIsDrawnInColorWithANote() throws {
        let (image, _) = try storedSurfaceImage(in: directory, tile: Self.wallTile)
        let floorTile = madeUpTile(width: 0.2, height: 1.2, directionDegrees: 45)
        let (floorImage, _) = try storedSurfaceImage(in: directory, seed: 90, tile: floorTile)
        var room = try catalog.room("living-rect")
        room.surfaces = RoomSurfaces(
            floor: finish(floorImage, kind: .wood), wallFinishes: [WallFinish(wallID: "wall-2", finish: finish(image))])
        let (_, stage, result) = try export(room, nil, options: USDExportOptions())
        #expect(!stage.prim(at: USDLayer.Path("/Room/Looks/TiledImage")).isValid)
        #expect(subsetIndices(stage, "/Room/Walls/wall_2/ImageFaces") == nil)
        #expect(subsetIndices(stage, "/Room/Floor/ImageFaces") == nil)
        #expect(binding(stage, "/Room/Walls/wall_2") == "/Room/Looks/Wall_2")
        #expect(
            result.notes == [
                "floor: its image \(floorImage.fileName) is not on this Mac, so it is drawn in its color.",
                "wall-2: its image \(image.fileName) is not on this Mac, so it is drawn in its color.",
            ])
    }

    @Test func theTiledExportPassesUSDChecker() throws {
        let (wallImage, wallURL) = try storedSurfaceImage(in: directory, tile: Self.wallTile)
        let floorTile = madeUpTile(width: 0.2, height: 1.2, directionDegrees: 30)
        let (floorImage, floorURL) = try storedSurfaceImage(in: directory, seed: 90, tile: floorTile)
        var room = try catalog.room("living-l-shaped")
        room.surfaces = RoomSurfaces(floor: finish(floorImage, kind: .wood), walls: finish(wallImage))
        let layout = try catalog.layout(room: "living-l-shaped", variant: "good")
        let (usdz, _, _) = try export(
            room, layout,
            options: USDExportOptions(
                wallOpacity: 0.5, imageFiles: [wallImage.fileName: wallURL, floorImage.fileName: floorURL]))
        let result = try ModelConverter.run(
            "usdchecker", ["--arkit", usdz.path], in: directory, names: [usdz], allowFailure: true)
        #expect(result.status == 0, "\(result.output)")
    }
}
