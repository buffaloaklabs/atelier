import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// `VisionExport`: where Send to Vision Pro writes, with what, and what it says first (decision 392).
struct VisionExportTests {
    private let house: House
    private let catalog: PieceCatalog

    init() throws {
        house = try FixtureHouse.build(at: try temporaryDirectory().appending(path: "house"), catalog: fixtureCatalog)
        catalog = PieceCatalog(house: house)
    }

    private func layout(_ variant: String) throws -> (Layout, RuleReport) {
        let store = try house.store(forRoom: "living-rect")
        let room = try store.room()
        let layout = try store.layout(variant: variant)
        return (layout, RuleCatalog.standard.evaluate(room: room, layout: layout))
    }

    private func plan(_ layout: Layout, _ report: RuleReport, variant: String = "good") -> VisionExport {
        VisionExport.plan(
            house: house, roomSlug: "living-rect", variant: variant, layout: layout, report: report, catalog: catalog)
    }

    /// `layout` with sofa-1 naming `pieceID`.
    private func naming(_ pieceID: String, in layout: Layout) -> Layout {
        var layout = layout
        let index = layout.items.firstIndex { $0.id == "sofa-1" }!
        layout.items[index].pieceID = pieceID
        return layout
    }

    /// A made-up model file: the zip signature and 60 more bytes, enough for the catalog's copy.
    private func modelFile() throws -> URL {
        let url = try temporaryDirectory().appending(path: "sofa.usdz")
        try (Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: 7, count: 60)).write(to: url)
        return url
    }

    @Test func theFileSitsUnderTheHousesExports() throws {
        let (layout, report) = try layout("good")
        let export = plan(layout, report)
        #expect(export.file == house.url.appending(path: "exports/living-rect/good.usdz"))
        #expect(VisionExport.suggestedFileName(roomSlug: "living-rect", variant: "good") == "living-rect-good.usdz")
    }

    @Test func aCeilingByDefault() throws {
        let (layout, report) = try layout("good")
        let export = plan(layout, report)
        #expect(export.includeCeiling)
        #expect(!export.seeThroughWalls)
        #expect(export.wallOpacity == 1)
        let seeThrough = VisionExport.plan(
            house: house, roomSlug: "living-rect", variant: "good", layout: layout, report: report, catalog: catalog,
            includeCeiling: false, seeThroughWalls: true)
        #expect(!seeThrough.includeCeiling)
        #expect(seeThrough.wallOpacity == 0.4)
    }

    @Test func piecesWithModelsAreMapped() throws {
        let attached = try catalog.attachModel(from: try modelFile(), to: "harbor-sofa")
        let (layout, report) = try layout("good")
        let export = plan(naming("harbor-sofa", in: layout), report)
        #expect(export.pieceModels == ["harbor-sofa": catalog.url.appending(path: "models/\(attached.modelFile!)")])
        #expect(export.notes.isEmpty)
    }

    @Test func aPieceWithoutAModelIsLeftOut() throws {
        let (layout, report) = try layout("good")
        let export = plan(naming("harbor-sofa", in: layout), report)
        #expect(export.pieceModels.isEmpty)
        #expect(export.notes.isEmpty)
    }

    @Test func aModelTheCatalogRefusesIsNoted() throws {
        let attached = try catalog.attachModel(from: try modelFile(), to: "harbor-sofa")
        try FileManager.default.removeItem(at: catalog.url.appending(path: "models/\(attached.modelFile!)"))
        let (layout, report) = try layout("good")
        let export = plan(naming("harbor-sofa", in: layout), report)
        #expect(export.pieceModels.isEmpty)
        #expect(export.notes.count == 1)
        #expect(export.notes.first?.contains("is drawn as a box") == true)
    }

    @Test func anUnknownPieceIsNoted() throws {
        let (layout, report) = try layout("good")
        let export = plan(naming("no-such-piece", in: layout), report)
        #expect(export.pieceModels.isEmpty)
        #expect(
            export.notes == [
                "sofa-1 names the piece no-such-piece, which the catalog does not hold; it is drawn as a box."
            ])
    }

    @Test func aValidLayoutHasNoSummary() throws {
        let (layout, report) = try layout("good")
        #expect(plan(layout, report).invalidSummary == nil)
    }

    @Test func anInvalidLayoutHasASummary() throws {
        let (layout, report) = try layout("chair-in-door-swing")
        let export = plan(layout, report, variant: "chair-in-door-swing")
        let name = RuleCatalog.displayName(of: DoorSwingClearRule().id)
        #expect(export.invalidSummary == "fails 1 hard rule (\(name))")
    }

    // MARK: Images (decision 825)

    private func store(_ fill: UInt8) throws -> SurfaceImage {
        try SurfaceImageLibrary(house: house).store(
            PreparedSurfaceImage(
                bytes: Data([0x89, 0x50, 0x4E, 0x47]) + Data(repeating: fill, count: 20), fileExtension: .png,
                pixelWidth: 1, pixelHeight: 1))
    }

    private func roomAndRug(wall: SurfaceImage, rug: SurfaceImage, rugModel: Bool = false) throws -> (
        Room, Layout, [Piece]
    ) {
        var room = try house.store(forRoom: "living-rect").room()
        room.surfaces = RoomSurfaces(wallFinishes: [
            WallFinish(wallID: "wall-2", finish: SurfaceFinish(kind: .paint, source: .image, image: wall))
        ])
        var (layout, _) = try layout("good")
        let index = try #require(layout.items.firstIndex { $0.id == "rug-1" })
        layout.items[index].pieceID = "made-up-rug"
        let piece = Piece(
            id: "made-up-rug", name: "Made-up Rug", kind: .rug, size: layout.items[index].size,
            modelFile: rugModel ? "made-up-rug.usdz" : nil, status: .considering, surfaceImage: rug)
        return (room, layout, [piece])
    }

    @Test func surfaceImagesNamesEveryStoredImage() throws {
        let wall = try store(1)
        let rug = try store(2)
        let (room, layout, pieces) = try roomAndRug(wall: wall, rug: rug)
        let library = SurfaceImageLibrary(house: house)
        let found = VisionExport.surfaceImages(room: room, layout: layout, pieces: pieces, library: library)
        #expect(
            found.files == [
                wall.fileName: try library.fileURL(for: wall).get(), rug.fileName: try library.fileURL(for: rug).get(),
            ])
        #expect(found.pieceImages == ["made-up-rug": rug])
        #expect(VisionExport.namesImages(room: room, layout: layout, pieces: pieces))
        let (plainLayout, _) = try self.layout("good")
        #expect(
            !VisionExport.namesImages(
                room: try house.store(forRoom: "living-rect").room(), layout: plainLayout, pieces: []))
    }

    @Test func aMissingImageIsLeftOut() throws {
        let wall = try store(1)
        let absent = SurfaceImage(digest: String(repeating: "9", count: 64), fileExtension: .jpg)
        let (room, layout, pieces) = try roomAndRug(wall: wall, rug: absent)
        let found = VisionExport.surfaceImages(
            room: room, layout: layout, pieces: pieces, library: SurfaceImageLibrary(house: house))
        #expect(Set(found.files.keys) == [wall.fileName])
        // The rug's image is still named, so the exporter says it drew the rug in its color.
        #expect(found.pieceImages == ["made-up-rug": absent])
        #expect(VisionExport.surfaceImages(room: room, layout: layout, pieces: pieces, library: nil).files.isEmpty)
    }

    @Test func aRugPieceWithAModelIsLeftOut() throws {
        let wall = try store(1)
        let rug = try store(2)
        let (room, layout, pieces) = try roomAndRug(wall: wall, rug: rug, rugModel: true)
        let found = VisionExport.surfaceImages(
            room: room, layout: layout, pieces: pieces, library: SurfaceImageLibrary(house: house))
        #expect(found.pieceImages.isEmpty)
        #expect(Set(found.files.keys) == [wall.fileName])
    }

    /// The floor's image, the room's or the layout's proposal, is named and found like a wall's (decision 1185).
    @Test func aFloorImageIsNamedAndFound() throws {
        let recorded = try store(4)
        let proposed = try store(5)
        let library = SurfaceImageLibrary(house: house)
        var room = try house.store(forRoom: "living-rect").room()
        room.surfaces = RoomSurfaces(floor: SurfaceFinish(kind: .wood, source: .image, image: recorded))
        var (layout, _) = try layout("good")
        var found = VisionExport.surfaceImages(room: room, layout: layout, pieces: [], library: library)
        #expect(found.files == [recorded.fileName: try library.fileURL(for: recorded).get()])
        #expect(VisionExport.namedImages(room: room, layout: layout, pieces: []) == [recorded])
        layout.proposedSurfaces = RoomSurfaces(floor: SurfaceFinish(kind: .tile, source: .image, image: proposed))
        found = VisionExport.surfaceImages(room: room, layout: layout, pieces: [], library: library)
        #expect(found.files == [proposed.fileName: try library.fileURL(for: proposed).get()])
        #expect(VisionExport.namedImages(room: room, layout: layout, pieces: []) == [proposed])
    }

    // MARK: Wall art (decision 1194)

    /// The room, the `good` layout with made-up wall art hung on `wall-4` naming `made-up-art`, and the catalog's
    /// piece for it, with `image` and, when `model`, a model.
    private func roomAndArt(image: SurfaceImage?, model: Bool = false) throws -> (Room, Layout, Piece) {
        let room = try house.store(forRoom: "living-rect").room()
        var (layout, _) = try layout("good")
        let size = ItemSize(width: 0.9, depth: 0.04, height: 0.6)
        let wall = try #require(room.walls.first { $0.id == "wall-4" })
        let pose = MountedPlacement.onWall(
            wall, near: (wall.start + wall.end) * 0.5, size: size, kind: .wallArt, constants: RuleConstants.standard,
            in: room)
        var art = PlacedItem(
            id: "wall-art-1", kind: .wallArt, name: "Wall art", size: size, position: pose.position,
            yawDegrees: pose.yawDegrees, elevation: pose.elevation, mount: .wall, locked: false, placedBy: .user,
            zoneID: nil, rationale: nil)
        var piece = try catalog.add(
            PieceDraft(name: "Made-up Art", kind: .wallArt, size: size, surfaceImage: image))
        if model { piece = try catalog.attachModel(from: try modelFile(), to: piece.id) }
        art.pieceID = piece.id
        layout.items.append(art)
        return (room, layout, piece)
    }

    @Test func wallArtsImageIsNamedAndFound() throws {
        let image = try store(7)
        let (room, layout, piece) = try roomAndArt(image: image, model: true)
        let library = SurfaceImageLibrary(house: house)
        let found = VisionExport.surfaceImages(room: room, layout: layout, pieces: [piece], library: library)
        #expect(found.pieceImages == [piece.id: image])
        #expect(found.files == [image.fileName: try library.fileURL(for: image).get()])
        #expect(VisionExport.namedImages(room: room, layout: layout, pieces: [piece]) == [image])
        // Without an image, wall art names none.
        let (_, plainLayout, plain) = try roomAndArt(image: nil)
        #expect(
            VisionExport.surfaceImages(room: room, layout: plainLayout, pieces: [plain], library: library).pieceImages
                .isEmpty)
    }

    @Test func wallArtsModelIsLeftOutWhenItHasAnImage() throws {
        let image = try store(7)
        let (room, layout, piece) = try roomAndArt(image: image, model: true)
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        let export = VisionExport.plan(
            house: house, roomSlug: "living-rect", variant: "good", layout: layout, report: report, catalog: catalog,
            room: room)
        #expect(export.pieceModels[piece.id] == nil)
        #expect(export.notes.isEmpty)
        #expect(export.pieceImages == [piece.id: image])
        // Without the image, its model is drawn.
        try catalog.setSurfaceImage(nil, of: piece.id)
        #expect(VisionExport.pieceModels(for: layout, in: catalog).models[piece.id] != nil)
    }

    /// The headset is sent wall art's picture, its model left out (decision 2119).
    @Test func anchoredImagesNameWallArt() throws {
        let image = try store(7)
        let (room, layout, piece) = try roomAndArt(image: image, model: true)
        let library = SurfaceImageLibrary(house: house)
        let found = VisionExport.anchoredImages(room: room, layout: layout, pieces: [piece], library: library)
        #expect(found.named == [image] && found.pieceImages == [piece.id: image])
        #expect(found.files == [image.fileName: try library.fileURL(for: image).get()])
        #expect(VisionExport.pieceModels(for: layout, in: catalog).models[piece.id] == nil)
    }

    // MARK: The anchored viewer (decision 846)

    @Test func anchoredImagesAreProposalsOnly() throws {
        let recorded = try store(1)
        let proposed = try store(3)
        let rug = try store(2)
        var (room, layout, pieces) = try roomAndRug(wall: recorded, rug: rug)
        let library = SurfaceImageLibrary(house: house)
        // The room's recorded image alone, and the rug's: only the rug's is drawn.
        var found = VisionExport.anchoredImages(room: room, layout: layout, pieces: pieces, library: library)
        #expect(found.named == [rug])
        #expect(found.files == [rug.fileName: try library.fileURL(for: rug).get()])
        #expect(found.pieceImages == ["made-up-rug": rug])
        // A proposal's image is drawn, the recorded one still not.
        layout.proposedSurfaces = RoomSurfaces(wallFinishes: [
            WallFinish(wallID: "wall-3", finish: SurfaceFinish(kind: .other, source: .image, image: proposed))
        ])
        found = VisionExport.anchoredImages(room: room, layout: layout, pieces: pieces, library: library)
        #expect(found.named == [proposed, rug])
        #expect(Set(found.files.keys) == [proposed.fileName, rug.fileName])
        // A rug piece with a model shows the model.
        pieces[0].modelFile = "made-up-rug.usdz"
        found = VisionExport.anchoredImages(room: room, layout: layout, pieces: pieces, library: library)
        #expect(found.named == [proposed])
        #expect(found.pieceImages.isEmpty)
        room.surfaces = nil
        #expect(VisionExport.anchoredImages(room: room, layout: layout, pieces: pieces, library: nil).files.isEmpty)
    }

    /// The headset is sent no floor image and no tiled image, so iCloud Drive is not asked for them (decision 1186);
    /// the USDZ export's lists keep them.
    @Test func anchoredImagesLeaveOutTheFloorAndTiles() throws {
        let floor = try store(4)
        let stretched = try store(5)
        var tiled = try store(6)
        tiled.tile = SurfaceTile(
            width: 0.5, height: 0.5, match: .straight, repeatWidth: 0.5, repeatHeight: 0.5, widthSource: .page,
            heightSource: .page,
            original: SurfaceTile.Original(
                digest: tiled.digest, fileExtension: tiled.fileExtension, pixelWidth: 1, pixelHeight: 1),
            crop: SurfaceTile.PixelRect(x: 0, y: 0, width: 1, height: 1))
        let rug = try store(2)
        let library = SurfaceImageLibrary(house: house)
        var (room, layout, pieces) = try roomAndRug(wall: stretched, rug: rug)
        room.surfaces = nil
        layout.proposedSurfaces = RoomSurfaces(
            floor: SurfaceFinish(kind: .wood, source: .image, image: floor),
            wallFinishes: [
                WallFinish(wallID: "wall-2", finish: SurfaceFinish(kind: .paint, source: .image, image: stretched)),
                WallFinish(wallID: "wall-3", finish: SurfaceFinish(kind: .paint, source: .image, image: tiled)),
            ])
        let found = VisionExport.anchoredImages(room: room, layout: layout, pieces: pieces, library: library)
        #expect(found.named == [stretched, rug])
        #expect(Set(found.files.keys) == [stretched.fileName, rug.fileName])
        // The USDZ export's lists keep the floor's and the tiled image.
        #expect(
            Set(VisionExport.namedImages(room: room, layout: layout, pieces: pieces)) == [floor, stretched, tiled, rug])
    }
}
