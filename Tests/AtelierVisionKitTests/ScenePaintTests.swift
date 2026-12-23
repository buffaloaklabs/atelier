import AtelierCore
import DrawingRoomLink
import Foundation
import Testing

@testable import AtelierVisionKit

/// What the headset paints of a scene: a layout's proposals with a color or an image, and rugs' images (decision 844).
struct ScenePaintTests {
    static let white = SurfaceFinish(kind: .paint, color: LabColor(l: 95, a: 0, b: 2), source: .lab)
    static let green = SurfaceFinish(kind: .paint, color: LabColor(l: 55, a: -20, b: 15), source: .hex)
    static let paintAlone = SurfaceFinish(kind: .paint, source: .lab)
    static let stripes = SurfaceImage(digest: String(repeating: "b", count: 64), fileExtension: .png)
    static let rugImage = SurfaceImage(digest: String(repeating: "c", count: 64), fileExtension: .jpg)
    static let file = URL(fileURLWithPath: "/made-up/images/stripes.png")
    static let rugFile = URL(fileURLWithPath: "/made-up/images/rug.jpg")

    /// `goodScene()` with the room's and the layout's finishes as given, and `rug-1`'s image when asked.
    static func scene(room: RoomSurfaces? = nil, proposed: RoomSurfaces? = nil, rug: Bool = false) throws
        -> SceneMessage
    {
        var scene = try goodScene()
        scene.room.surfaces = room
        scene.layout.proposedSurfaces = proposed
        if rug { scene.rugImages = [RugImage(itemID: "rug-1", image: rugImage)] }
        // A Mac that sends images lists the ones it names.
        let named = scene.namedImages.map {
            SceneImage(digest: $0.digest, fileExtension: $0.fileExtension, byteCount: 1)
        }
        scene.images = named.isEmpty ? nil : named
        return scene
    }

    /// An older Mac's scene lists no images and can never send them: none is counted missing (decision 843, as
    /// amended).
    @Test func anOlderMacsImagesAreNeverMissing() throws {
        let imageAlone = SurfaceFinish(kind: .other, source: .image, image: Self.stripes)
        var scene = try Self.scene(
            proposed: RoomSurfaces(wallFinishes: [WallFinish(wallID: "wall-2", finish: imageAlone)]), rug: true)
        scene.images = nil
        let paint = ScenePaint.make(scene: scene, imageFiles: [:])
        #expect(paint.hasProposals)
        #expect(!paint.isMissingImages)
    }

    @Test func onlyProposalsArePainted() throws {
        let scene = try Self.scene(room: RoomSurfaces(walls: Self.white))
        let paint = ScenePaint.make(scene: scene, imageFiles: [:])
        #expect(paint.walls == [])
        #expect(!paint.hasProposals)
        #expect(paint == .none)
        let floor = SurfaceFinish(kind: .wood, source: .imported(from: .magicPlan, value: "Hardwood"))
        #expect(ScenePaint.make(scene: try Self.scene(room: RoomSurfaces(floor: floor)), imageFiles: [:]) == .none)
    }

    @Test func aProposalsWallsPaintEveryWall() throws {
        let scene = try Self.scene(room: RoomSurfaces(walls: Self.white), proposed: RoomSurfaces(walls: Self.green))
        let paint = ScenePaint.make(scene: scene, imageFiles: [:])
        #expect(paint.walls.map(\.wallID) == scene.room.walls.map(\.id))
        #expect(paint.walls.allSatisfy { $0.color == Self.green.color && $0.roughness == 0.9 && $0.image == nil })
        #expect(paint.hasProposals)
    }

    @Test func oneWallsOwnEntryWins() throws {
        let red = SurfaceFinish(kind: .tile, color: LabColor(l: 45, a: 40, b: 20), source: .lab)
        let scene = try Self.scene(
            proposed: RoomSurfaces(walls: Self.green, wallFinishes: [WallFinish(wallID: "wall-3", finish: red)]))
        let paint = ScenePaint.make(scene: scene, imageFiles: [:])
        let wall = try #require(paint.walls.first { $0.wallID == "wall-3" })
        #expect(wall.color == red.color)
        #expect(wall.roughness == 0.4)
    }

    @Test func aKindAloneIsNotPainted() throws {
        let scene = try Self.scene(
            proposed: RoomSurfaces(
                walls: Self.green, wallFinishes: [WallFinish(wallID: "wall-2", finish: Self.paintAlone)]))
        let paint = ScenePaint.make(scene: scene, imageFiles: [:])
        #expect(!paint.walls.contains { $0.wallID == "wall-2" })
        #expect(paint.walls.count == 3)
        let alone = try Self.scene(proposed: RoomSurfaces(walls: Self.paintAlone))
        #expect(ScenePaint.make(scene: alone, imageFiles: [:]) == .none)
    }

    @Test func aProposalEqualToTheRoomsIsPainted() throws {
        let scene = try Self.scene(room: RoomSurfaces(walls: Self.green), proposed: RoomSurfaces(walls: Self.green))
        #expect(ScenePaint.make(scene: scene, imageFiles: [:]).walls.count == 4)
    }

    @Test func anImageNeedsItsFile() throws {
        var both = Self.green
        both.image = Self.stripes
        let scene = try Self.scene(proposed: RoomSurfaces(wallFinishes: [WallFinish(wallID: "wall-2", finish: both)]))
        let present = ScenePaint.make(scene: scene, imageFiles: [Self.stripes.fileName: Self.file])
        #expect(present.walls.first?.image == Self.stripes)
        #expect(present.walls.first?.imageFile == Self.file)
        #expect(!present.isMissingImages)
        let absent = ScenePaint.make(scene: scene, imageFiles: [:])
        #expect(absent.walls.count == 1)
        #expect(absent.walls.first?.image == nil)
        #expect(absent.walls.first?.color == Self.green.color)
        #expect(absent.isMissingImages)

        let imageAlone = SurfaceFinish(kind: .other, source: .image, image: Self.stripes)
        let alone = try Self.scene(
            proposed: RoomSurfaces(wallFinishes: [WallFinish(wallID: "wall-2", finish: imageAlone)]))
        let missing = ScenePaint.make(scene: alone, imageFiles: [:])
        #expect(missing.walls == [])
        #expect(missing.hasProposals)
        #expect(missing.isMissingImages)
    }

    @Test func aRugNeedsItsImagesFile() throws {
        let scene = try Self.scene(rug: true)
        let present = ScenePaint.make(scene: scene, imageFiles: [Self.rugImage.fileName: Self.rugFile])
        #expect(present.rugs == [PaintedRug(itemID: "rug-1", image: Self.rugImage, imageFile: Self.rugFile)])
        #expect(present.hasProposals)
        let absent = ScenePaint.make(scene: scene, imageFiles: [:])
        #expect(absent.rugs == [])
        #expect(absent.hasProposals)
        #expect(absent.isMissingImages)
    }

    @Test func aRugTheSceneDoesNotNameIsNotPainted() throws {
        let scene = try Self.scene()
        let paint = ScenePaint.make(scene: scene, imageFiles: [Self.rugImage.fileName: Self.rugFile])
        #expect(paint.rugs == [])
        #expect(!paint.hasProposals)
    }

    /// The Mac sends no tiled image's file (`VisionExport.anchoredImages`) and a scene built from the stripped copy names
    /// none, so the headset counts none missing (decision 1186).
    @Test func aStrippedSceneIsNotMissingImages() async throws {
        let folder = try visionFolder()
        let file = folder.appending(path: Self.stripes.fileName)
        try Data(repeating: 9, count: 100).write(to: file)
        let tile = SurfaceTile(
            width: 0.5, height: 0.5, match: .straight, repeatWidth: 0.5, repeatHeight: 0.5, widthSource: .page,
            heightSource: .page,
            original: SurfaceTile.Original(
                digest: String(repeating: "f", count: 64), fileExtension: .png, pixelWidth: 100, pixelHeight: 100),
            crop: SurfaceTile.PixelRect(x: 0, y: 0, width: 100, height: 100))
        let tiled = SurfaceImage(digest: String(repeating: "e", count: 64), fileExtension: .png, tile: tile)
        var scene = try goodScene()
        scene.layout.proposedSurfaces = RoomSurfaces(
            floor: SurfaceFinish(kind: .wood, source: .image, image: Self.rugImage),
            wallFinishes: [
                WallFinish(wallID: "wall-2", finish: SurfaceFinish(kind: .paint, source: .image, image: Self.stripes)),
                WallFinish(wallID: "wall-3", finish: SurfaceFinish(kind: .paint, source: .image, image: tiled)),
            ])
        let layout = try scene.layout.validated(in: scene.room)
        let made = try await SceneMessage.make(
            room: scene.room, layout: layout, layoutName: scene.layoutName, invalidSummary: nil, pieceModels: [:],
            imageFiles: [Self.stripes.fileName: file], digests: ModelDigests())
        let paint = ScenePaint.make(scene: made.scene, imageFiles: [Self.stripes.fileName: file])
        #expect(!paint.isMissingImages)
        #expect(paint.walls.map(\.wallID) == ["wall-2"])
    }

    @Test func theBudgetReducesLargeScenes() {
        let side = (width: 4096, height: 4096)
        #expect(ScenePaint.maximumTextureSide(pixelSizes: Array(repeating: side, count: 4)) == nil)
        #expect(ScenePaint.maximumTextureSide(pixelSizes: Array(repeating: side, count: 7)) == 2048)
        #expect(ScenePaint.maximumTextureSide(pixelSizes: []) == nil)
    }

    @Test func paintText() {
        #expect(PaintText.summary(walls: 2, rugs: 1) == "Painting 2 walls and 1 rug.")
        #expect(PaintText.summary(walls: 1, rugs: 0) == "Painting 1 wall.")
        #expect(PaintText.summary(walls: 0, rugs: 1) == "Painting 1 rug.")
        #expect(PaintText.summary(walls: 0, rugs: 0) == nil)
        #expect(
            PaintText.notFound("wall-2")
                == "wall-2: no real wall found near the plan's. Look at that wall, or choose Adjust.")
    }
}
