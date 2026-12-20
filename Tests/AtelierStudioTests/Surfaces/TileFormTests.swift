import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The editable tile proposed from a page's reading and the stored swatch, and the tile it makes (decision 1189).
struct TileFormTests {
    private static let digest = String(repeating: "ab", count: 32)

    private func original(_ image: SwatchImage) -> SurfaceTile.Original {
        SurfaceTile.Original(
            digest: Self.digest, fileExtension: .png, pixelWidth: image.width, pixelHeight: image.height)
    }

    private func room() throws -> Room { try fixtureCatalog.room("living-rect") }

    /// A half drop whose repeat is 42 × 54 pixels, the shape of 21″ × 27″.
    private static let halfDrop = MadeUpSwatches.lattice(cell: (width: 42, height: 54), shear: 2, across: 6, down: 5)

    private func proposed(
        _ pixels: SwatchImage, _ reading: SurfacePageReading, surface: TileSurface = .wall
    ) throws -> TileForm {
        TileForm.proposed(
            original: original(pixels), pixels: pixels, reading: reading, surface: surface, room: try room())
    }

    @Test func aWallpaperProposalIsReadFromThePage() throws {
        let reading = SurfacePageReader.read(try ListingParserTests.page("surface-wallpaper-half-drop"), kind: nil)
        let form = try proposed(Self.halfDrop, reading)
        #expect(form.match == .halfDrop)
        #expect(form.widthSource == .page && form.heightSource == .page)
        #expect(form.page == "https://www.example.com/wallcoverings/fernhollow-trellis")
        #expect(abs(Double(form.crop.width) - 42) <= 1 && abs(Double(form.crop.height) - 54) <= 1)
        #expect(form.notes.isEmpty, "\(form.notes)")
        let tile = try form.tile().get()
        #expect(abs(tile.width - 2 * 0.5334) < 1e-9)
        #expect(abs(tile.height - 0.6858) < 1e-9)
        #expect(tile.directionDegrees == nil)
        #expect(!tile.isUnconfirmed)
        let unit = form.unit(from: Self.halfDrop)
        #expect(unit.width == 2 * form.crop.width && unit.height == form.crop.height)
    }

    @Test func aMissingHorizontalRepeatIsCountedFromTheAspect() throws {
        let form = try proposed(Self.halfDrop, SurfacePageReading(product: .wallpaper, repeatHeight: 0.6858))
        #expect(form.match == .halfDrop)
        #expect(form.heightSource == .page)
        #expect(form.widthSource == .counted)
        let expected = 0.6858 * Double(form.crop.width) / Double(form.crop.height)
        #expect(abs((form.repeatWidth?.value ?? 0) - expected) < 1e-9)
        #expect(try form.tile().get().isUnconfirmed)
    }

    @Test func theRollWidthStandsInForTheHorizontalRepeat() throws {
        let form = try proposed(
            Self.halfDrop, SurfacePageReading(product: .wallpaper, repeatHeight: 0.6858, rollWidth: 0.5334))
        #expect(form.widthSource == .page)
        #expect(abs((form.repeatWidth?.value ?? 0) - 0.5334) < 1e-9)
    }

    @Test func anAspectDisagreementKeepsThePageAndSaysSo() throws {
        let form = try proposed(
            Self.halfDrop, SurfacePageReading(product: .wallpaper, repeatWidth: 0.6858, repeatHeight: 0.6858))
        #expect(form.repeatWidth?.value == 0.6858 && form.repeatHeight?.value == 0.6858)
        #expect(form.widthSource == .page && form.heightSource == .page)
        #expect(form.notes.contains { $0.contains("%") }, "\(form.notes)")
    }

    @Test func aPageMatchWinsOverTheSwatchs() throws {
        let form = try proposed(Self.halfDrop, SurfacePageReading(product: .tile, match: .offset(denominator: 2)))
        #expect(form.match == .offset(denominator: 2))
        // A half brick's repeat is the whole straight unit's width and half its height.
        #expect(abs(Double(form.crop.width) - 84) <= 1 && abs(Double(form.crop.height) - 27) <= 1)
    }

    @Test func aStraightLatticeIsStraight() throws {
        let pixels = MadeUpSwatches.lattice(cell: (width: 40, height: 40), shear: 1, across: 6, down: 6)
        let form = try proposed(pixels, SurfacePageReading(product: .tile, tileWidth: 0.3048, tileHeight: 0.3048))
        #expect(form.match == .straight)
        #expect(form.widthSource == .page && form.heightSource == .page)
    }

    private static let planks = MadeUpSwatches.planks(
        widths: Array(repeating: 40, count: 6), length: 600, buttJoints: false, seamStrength: 0.6, streakStrength: 0.3)

    @Test func aPlankProposalIsCounted() throws {
        let form = try proposed(
            Self.planks, SurfacePageReading(product: .plank, plankFaceWidth: 0.127, plankWidthsNamed: [0.127]),
            surface: .floor)
        let plank = try #require(form.plank)
        #expect(plank.count == 6)
        #expect(form.match == .straight)
        #expect(form.widthSource == .counted && form.heightSource == .counted)
        let tile = try form.tile().get()
        #expect(tile.isUnconfirmed)
        #expect(abs(tile.height - 6 * 0.127) < 1e-9)
        // 600 pixels along the grain at 0.127 m a 40-pixel plank.
        #expect(abs(tile.width - 600 * 0.127 / 40) < 0.05)
        #expect(tile.plank == plank)
        let unit = form.unit(from: Self.planks)
        #expect(unit.width == 600)
    }

    @Test func aMixedWidthFloorAsksForTheSwatchsWidth() throws {
        let form = try proposed(
            Self.planks, SurfacePageReading(product: .plank, plankWidthsNamed: [0.0762, 0.127, 0.1778]),
            surface: .floor)
        #expect(form.plank == nil)
        #expect(form.repeatWidth == nil && form.repeatHeight == nil)
        #expect(form.notes.contains { $0.contains("3″") && $0.contains("7″") }, "\(form.notes)")
        #expect(form.tile() == .failure(.sizeMissing))
    }

    @Test func acceptingMakesTheSizesTheOwners() throws {
        var form = try proposed(
            Self.planks, SurfacePageReading(product: .plank, plankFaceWidth: 0.127), surface: .floor)
        form.accept()
        #expect(form.widthSource == .owner && form.heightSource == .owner)
        #expect(try !form.tile().get().isUnconfirmed)
    }

    @Test func typingASizeMakesItTheOwners() throws {
        var form = try proposed(Self.halfDrop, SurfacePageReading(product: .wallpaper, repeatHeight: 0.6858))
        form.typed(width: "1 ft 9 in", height: nil)
        #expect(form.widthSource == .owner)
        #expect(form.heightSource == .page)
        #expect(abs((form.repeatWidth?.value ?? 0) - 0.5334) < 1e-9)
    }

    @Test func noLatticeAsksTheOwner() throws {
        let flat = SwatchImage(width: 120, height: 90, rgba: [UInt8](repeating: 180, count: 120 * 90 * 4))
        var form = try proposed(flat, SurfacePageReading(product: .tile, tileWidth: 0.3048, tileHeight: 0.3048))
        #expect(form.crop == SurfaceTile.PixelRect(x: 0, y: 0, width: 120, height: 90))
        #expect(form.match == .straight)
        #expect(form.repeatWidth == nil && form.repeatHeight == nil)
        #expect(form.notes.contains { $0.contains("1′ 0″") }, "\(form.notes)")
        #expect(form.tile() == .failure(.sizeMissing))
        form.typed(width: "12 in", height: "9 in")
        #expect(form.widthSource == .owner && form.heightSource == .owner)
        let tile = try form.tile().get()
        #expect(abs(tile.width - 0.3048) < 1e-9 && abs(tile.height - 0.2286) < 1e-9)
    }

    @Test func aSizeOutOfRangeIsRefused() throws {
        let flat = SwatchImage(width: 64, height: 64, rgba: [UInt8](repeating: 180, count: 64 * 64 * 4))
        var form = try proposed(flat, SurfacePageReading(product: .tile))
        form.typed(width: "20 m", height: "1 m")
        #expect(form.tile() == .failure(.sizeOutOfRange))
        form.typed(width: "1 m", height: "1 m")
        form.crop = SurfaceTile.PixelRect(x: 10, y: 0, width: 64, height: 64)
        #expect(form.tile() == .failure(.cropOutside))
    }

    @Test func theFloorDirectionDefaultsToTheLongestWall() throws {
        let room = try room()
        let form = try proposed(
            Self.planks, SurfacePageReading(product: .plank, plankFaceWidth: 0.127), surface: .floor)
        #expect(form.directionDegrees == SurfaceTile.floorDirection(of: room))
        #expect(try proposed(Self.halfDrop, SurfacePageReading(product: .wallpaper)).directionDegrees == nil)
    }

    @Test func aLayoutNotDrawnIsSaid() throws {
        let form = try proposed(
            Self.planks,
            SurfacePageReading(product: .plank, plankFaceWidth: 0.127, layoutNotDrawn: "herringbone"),
            surface: .floor)
        #expect(form.notes.contains(TileText.notDrawnAsLaid("herringbone")))
    }

    @Test func theFormsTileValidates() throws {
        var room = try room()
        let form = try proposed(
            Self.planks, SurfacePageReading(product: .plank, plankFaceWidth: 0.127), surface: .floor)
        let tile = try form.tile().get()
        room.surfaces = RoomSurfaces(
            floor: SurfaceFinish(
                kind: .wood, source: .image,
                image: SurfaceImage(digest: Self.digest, fileExtension: .png, tile: tile)))
        let validated = try room.validated()
        #expect(validated.surfaces?.floor?.image?.tile == tile)
    }
}
