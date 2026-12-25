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

    // MARK: The correction view's edits (decision 1190)

    /// A stored tile opens again as the form that made it, so the correction view can mark it again.
    @Test func aTileReadsBackAsItsForm() throws {
        var form = try proposed(
            Self.planks, SurfacePageReading(product: .plank, plankFaceWidth: 0.127), surface: .floor)
        form.directionDegrees = 90
        let tile = try form.tile().get()
        let again = TileForm(tile, surface: .floor)
        #expect(try again.tile().get() == tile)
        #expect(again.unit(from: Self.planks) == form.unit(from: Self.planks))
        #expect(again.notes.isEmpty)
        let wall = try proposed(Self.halfDrop, SurfacePageReading(product: .wallpaper, repeatHeight: 0.6858))
        #expect(try TileForm(try wall.tile().get(), surface: .wall).tile().get() == (try wall.tile().get()))
    }

    /// A box dragged by hand keeps the swatch's scale for a counted side and the page's or the owner's size as it is.
    @Test func aCountedSideScalesWithTheCrop() throws {
        var form = try proposed(Self.halfDrop, SurfacePageReading(product: .wallpaper, repeatHeight: 0.6858))
        let width = try #require(form.repeatWidth?.value)
        let before = form.crop
        form.recrop(
            to: SurfaceTile.PixelRect(x: before.x, y: before.y, width: before.width * 2, height: before.height + 5))
        #expect(abs((form.repeatWidth?.value ?? 0) - 2 * width) < 1e-9)
        #expect(form.widthSource == .counted)
        #expect(form.repeatHeight?.value == 0.6858 && form.heightSource == .page)
        #expect(form.crop.width == before.width * 2)
    }

    /// A plank box dragged by hand stays planks (decision 1190): its edges across the grain snap to the seams found,
    /// the planks between them are counted, its length along the grain is kept, and its unit is the plank unit of
    /// the new box, staggered, at least two planks; dragged back out, it takes the seams it dropped; its size across
    /// the grain follows the planks kept, whoever set it. Only "Not planks" tiles it as cut.
    @Test func aDraggedPlankBoxKeepsItsPlanks() throws {
        var form = try proposed(
            Self.planks, SurfacePageReading(product: .plank, plankFaceWidth: 0.127), surface: .floor)
        let found = try #require(form.plank)
        #expect(found.count == 6 && !found.grainVertical)
        let crop = form.crop
        // The bottom edge dragged to just past the third seam from the top: two planks.
        let third = found.seams[2]
        form.recrop(
            to: SurfaceTile.PixelRect(
                x: crop.x + 30, y: crop.y, width: crop.width - 60, height: Int(third.rounded()) + 3 - crop.y))
        let plank = try #require(form.plank)
        #expect(plank.count == 2)
        #expect(plank.seams == Array(found.seams[0...2]))
        #expect(form.match == .straight)
        #expect(form.crop.x == crop.x && form.crop.width == crop.width)
        #expect(form.crop.y == Int(found.seams[0].rounded()) && form.crop.height == Int(third.rounded()) - form.crop.y)
        #expect(abs((form.repeatHeight?.value ?? 0) - 2 * 0.127) < 1e-9)
        #expect(form.heightSource == .counted)
        let unit = form.unit(from: Self.planks)
        #expect(
            unit
                == TileBuilder.plankUnit(
                    from: Self.planks, plank: plank, crop: form.crop, seedDigest: form.original.digest))
        #expect(unit.height == form.crop.height && unit.width == crop.width)
        // An edge dragged onto the other keeps two planks, so no strip repeats with its seam straight across.
        form.recrop(to: SurfaceTile.PixelRect(x: crop.x, y: form.crop.y, width: crop.width, height: 8))
        #expect(form.plank?.count == TileForm.minimumPlanks)
        #expect(abs((form.repeatHeight?.value ?? 0) - 2 * 0.127) < 1e-9)
        // So does a box dragged off the last seam.
        let lastSeam = Int((found.seams.last ?? 0).rounded())
        form.recrop(to: SurfaceTile.PixelRect(x: crop.x, y: lastSeam - 2, width: crop.width, height: 2))
        #expect(form.plank?.count == 2 && form.plank?.seams == Array(found.seams.suffix(3)))
        // Dragged back out to the whole swatch, it takes every seam found again.
        form.recrop(to: SurfaceTile.PixelRect(x: 0, y: 0, width: crop.width, height: Self.planks.height))
        #expect(form.plank?.count == 6 && form.plank?.seams == found.seams)
        // Accepted, the size across the grain is the owner's, and still follows the planks kept.
        form.accept()
        #expect(form.heightSource == .owner)
        let fourth = Int(found.seams[3].rounded())
        form.recrop(to: SurfaceTile.PixelRect(x: crop.x, y: 0, width: crop.width, height: fourth))
        #expect(form.plank?.count == 3)
        #expect(abs((form.repeatHeight?.value ?? 0) - 3 * 0.127) < 1e-9)
        #expect(form.heightSource == .owner)
        // Typed, it is scaled by the planks kept over the planks before.
        form.typed(width: nil, height: "1 ft")
        form.recrop(to: SurfaceTile.PixelRect(x: crop.x, y: 0, width: crop.width, height: Self.planks.height))
        #expect(form.plank?.count == 6)
        #expect(abs((form.repeatHeight?.value ?? 0) - 2 * 0.3048) < 1e-9)
        // No match is chosen for planks; "Not planks" tiles the box as cut.
        form.choose(.halfDrop)
        #expect(form.match == .straight && form.plank != nil)
        form.notPlanks()
        #expect(form.plank == nil && form.foundSeams.isEmpty)
        form.choose(.halfDrop)
        #expect(form.match == .halfDrop)
    }

    /// The keys move a plank box from seam to seam, never under two planks, and any other box by pixels (decision 1707).
    @Test func theKeysMoveTheBox() throws {
        var form = try proposed(
            Self.planks, SurfacePageReading(product: .plank, plankFaceWidth: 0.127), surface: .floor)
        let geometry = TileCropGeometry(
            imageSize: (Self.planks.width, Self.planks.height), viewSize: (width: 300, height: 200))
        let whole = form
        form.nudge(.bottomLeft, dx: 0, dy: -1, in: geometry)
        #expect(form.plank?.count == 5)
        form.nudge(.bottomLeft, dx: 0, dy: 10, in: geometry)
        #expect(form.plank == whole.plank && form.crop == whole.crop)
        form.nudge(.bottomRight, dx: 0, dy: 1, in: geometry)
        form.nudge(.topLeft, dx: -1, dy: 0, in: geometry)
        #expect(form.plank == whole.plank && form.crop == whole.crop)
        for _ in 0..<8 { form.nudge(.topRight, dx: 0, dy: 1, in: geometry) }
        #expect(form.plank?.count == TileForm.minimumPlanks)
        #expect(form.plank?.seams.last == whole.plank?.seams.last)
        form.notPlanks()
        let crop = form.crop
        form.nudge(.topLeft, dx: 3, dy: 2, in: geometry)
        #expect(
            form.crop
                == SurfaceTile.PixelRect(x: crop.x + 3, y: crop.y + 2, width: crop.width - 3, height: crop.height - 2))
    }

    /// A floor's direction: along the longest wall first, then along each wall by its ID.
    @Test func theFloorsDirectionChoicesNameEachWall() throws {
        let room = try room()
        let choices = TileForm.directionChoices(in: room)
        #expect(choices.count == room.walls.count + 1)
        #expect(choices.first?.wallID == nil)
        #expect(choices.first?.degrees == SurfaceTile.floorDirection(of: room))
        #expect(choices.first?.title == TileText.alongTheLongestWall)
        let second = try #require(room.walls.dropFirst().first)
        #expect(choices[2].wallID == second.id && choices[2].title == "Along \(second.id)")
        #expect(choices[2].degrees == SurfaceTile.degrees(alongLineOf: second.end - second.start))
    }

    /// The unit stored is scaled to at most `maximumUnitSide` on its long side, its shape kept; its real size is the
    /// tile's, unchanged.
    @Test func theStoredUnitIsCappedAtItsLongSide() throws {
        let form = try proposed(Self.halfDrop, SurfacePageReading(product: .wallpaper, repeatHeight: 0.6858))
        let unit = form.unit(from: Self.halfDrop)
        #expect(form.storedUnit(from: Self.halfDrop) == unit)
        let capped = form.storedUnit(from: Self.halfDrop, maximumSide: 42)
        #expect(max(capped.width, capped.height) == 42)
        #expect(abs(Double(capped.width) / Double(capped.height) - Double(unit.width) / Double(unit.height)) < 0.05)
        #expect(TileForm.maximumUnitSide == 4096)
    }
}
