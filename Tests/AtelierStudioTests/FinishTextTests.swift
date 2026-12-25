import AtelierCore
import Testing

@testable import AtelierStudio

/// The words for finishes (decision 766).
struct FinishTextTests {
    private let paint = SurfaceFinish(kind: .paint, name: "Chantilly Lace", source: .lab)
    private let oak = SurfaceFinish(kind: .wood, name: "White oak", source: .lab)

    @Test func chipAndWallsText() {
        #expect(FinishText.chip(oak) == "Wood · White oak")
        #expect(FinishText.chip(SurfaceFinish(kind: .paint, source: .lab)) == "Paint")
        #expect(FinishText.chip(nil) == "Not set")
        let one = WallFinish(wallID: "wall-1", finish: oak)
        let two = WallFinish(wallID: "wall-2", finish: oak)
        #expect(FinishText.walls(nil, wallCount: 4) == "Not set")
        #expect(FinishText.walls(RoomSurfaces(walls: paint), wallCount: 4) == "Paint · Chantilly Lace")
        #expect(
            FinishText.walls(RoomSurfaces(walls: paint, wallFinishes: [one, two]), wallCount: 4)
                == "Paint · Chantilly Lace · 2 walls differ")
        #expect(FinishText.walls(RoomSurfaces(wallFinishes: [one]), wallCount: 4) == "1 wall differs")
        #expect(
            FinishText.walls(RoomSurfaces(walls: paint, wallFinishes: [one, two]), wallCount: 2) == "Each wall its own")
        #expect(FinishText.approximate == "Colors on screen and in the export are approximate.")
    }

    @Test func proposedText() {
        #expect(FinishText.proposed(nil, room: oak) == "As the room")
        #expect(FinishText.proposed(oak, room: oak) == "Wood · White oak · same as the room")
        #expect(FinishText.proposed(oak, room: nil) == "Wood · White oak")
        let room = RoomSurfaces(walls: paint)
        #expect(FinishText.proposedWalls(nil, room: room, wallCount: 4) == "As the room")
        #expect(FinishText.proposedWalls(RoomSurfaces(floor: oak), room: room, wallCount: 4) == "As the room")
        #expect(
            FinishText.proposedWalls(RoomSurfaces(walls: paint), room: room, wallCount: 4)
                == "Paint · Chantilly Lace · same as the room")
        #expect(
            FinishText.proposedWalls(
                RoomSurfaces(wallFinishes: [WallFinish(wallID: "wall-3", finish: oak)]), room: room, wallCount: 4)
                == "1 wall differs")
    }

    /// The sheet's words under a designer's color are not a Nix reading's, until a person changes it (decision 1272).
    @Test func aDesignersColorIsNotCalledAReading() throws {
        let sage = SurfaceFinish(kind: .paint, color: LabColor(l: 68, a: -9, b: 12), source: .designer)
        var form = FinishForm(sage)
        #expect(form.isDesigners)
        #expect(FinishText.labNote(for: form) == FinishText.designerNote)
        // Renamed, it is still the designer's color, in the sheet and in the inspector.
        form.name = "Our sage"
        #expect(FinishText.labNote(for: form) == FinishText.designerNote)
        #expect(
            try FinishText.proposed(form.finish().get(), room: oak) == "Paint · Our sage · suggested by the designer")
        form.l = "60"
        #expect(!form.isDesigners)
        #expect(FinishText.labNote(for: form) == FinishText.labNote)
        #expect(!FinishForm(oak).isDesigners && !FinishForm(nil).isDesigners)
        #expect(FinishText.labNote(for: FinishForm(oak)) == FinishText.labNote)
    }

    /// A color a model suggested is never shown as if it were read from the wall (decision 1271).
    @Test func designerFinishesAreMarkedAsSuggestions() {
        let sage = SurfaceFinish(
            kind: .paint, color: LabColor(l: 68, a: -9, b: 12), name: "Soft sage", source: .designer)
        #expect(FinishText.designerMark == "suggested by the designer")
        #expect(FinishText.designerNote == "The designer suggested this color. It was not measured.")
        #expect(FinishText.proposed(sage, room: oak) == "Paint · Soft sage · suggested by the designer")
        #expect(FinishText.proposed(oak, room: nil) == "Wood · White oak")
        let room = RoomSurfaces(walls: paint)
        func words(_ proposal: RoomSurfaces) -> String {
            FinishText.proposedWalls(proposal, room: room, wallCount: 4)
        }
        let accent = WallFinish(wallID: "wall-3", finish: sage)
        #expect(words(RoomSurfaces(walls: sage)) == "Paint · Soft sage · suggested by the designer")
        #expect(words(RoomSurfaces(wallFinishes: [accent])) == "1 wall differs · suggested by the designer")
        #expect(
            words(RoomSurfaces(walls: paint, wallFinishes: [accent]))
                == "Paint · Chantilly Lace · 1 wall differs · suggested by the designer")
        // The floor's suggestion does not mark walls a person proposed, nor walls left as the room's.
        #expect(
            words(RoomSurfaces(floor: sage, walls: oak)) == "Wood · White oak")
        #expect(words(RoomSurfaces(floor: sage)) == "As the room")
    }

    @Test func chipNamesTheImage() {
        let image = SurfaceImage(digest: String(repeating: "c4", count: 32), fileExtension: .png)
        #expect(
            FinishText.chip(SurfaceFinish(kind: .paint, name: "Chantilly Lace", source: .lab, image: image))
                == "Paint · Chantilly Lace · image")
        #expect(FinishText.chip(SurfaceFinish(kind: .paint, source: .image, image: image)) == "Paint · image")
    }

    /// A tiled image reads " · tiled" on the floor as on the walls, an untiled one " · image" (decision 1190).
    @Test func aTiledFloorReadsTiled() {
        let original = SurfaceTile.Original(
            digest: String(repeating: "d5", count: 32), fileExtension: .png, pixelWidth: 600, pixelHeight: 240)
        let tile = SurfaceTile(
            width: 1.2, height: 0.762, match: .straight, repeatWidth: 1.2, repeatHeight: 0.762, widthSource: .owner,
            heightSource: .owner, original: original,
            crop: SurfaceTile.PixelRect(x: 0, y: 0, width: 600, height: 240))
        let image = SurfaceImage(digest: String(repeating: "e6", count: 32), fileExtension: .png, tile: tile)
        let floor = SurfaceFinish(kind: .wood, name: "White oak", source: .lab, image: image)
        #expect(FinishText.chip(floor) == "Wood · White oak · tiled")
        #expect(FinishText.walls(RoomSurfaces(walls: floor), wallCount: 4) == "Wood · White oak · tiled")
        #expect(FinishText.proposed(floor, room: nil) == "Wood · White oak · tiled")
        // A pattern repeated over paint is wallpaper on the walls, and never said to be paint (decision 1752).
        var pattern = SurfaceFinish(kind: .paint, name: "Made-up Fern", source: .lab, image: image)
        #expect(
            FinishText.walls(RoomSurfaces(walls: pattern), wallCount: 4) == "Wallpaper · Made-up Fern · tiled")
        #expect(
            FinishText.proposedWalls(RoomSurfaces(walls: pattern), room: nil, wallCount: 4)
                == "Wallpaper · Made-up Fern · tiled")
        #expect(FinishText.chip(pattern) == "Made-up Fern · tiled")
        pattern.name = nil
        #expect(FinishText.chip(pattern) == "Pattern · tiled")
        #expect(FinishText.chip(pattern, onWalls: true) == "Wallpaper · tiled")
    }

    @Test func aFloorImageReadsImageAsWallsDo() {
        let image = SurfaceImage(digest: String(repeating: "f7", count: 32), fileExtension: .jpg)
        let floor = SurfaceFinish(kind: .tile, name: "Slate", source: .lab, image: image)
        #expect(FinishText.chip(floor) == "Tile · Slate · image")
        #expect(FinishText.chip(floor) == FinishText.walls(RoomSurfaces(walls: floor), wallCount: 4))
    }

    /// An imported floor names its kind and MagicPlan's word, and no color (decision 1387).
    @Test func anImportedFloorIsSaidInMagicPlansWord() {
        let hardwood = MagicPlanFloorTypes.finish(for: "Hardwood")
        let cork = MagicPlanFloorTypes.finish(for: "Made-up Cork")
        #expect(FinishText.importedFloor(hardwood) == "Floor: wood, from MagicPlan's 'Hardwood'")
        #expect(FinishText.importedFloor(cork) == "Floor: other, from MagicPlan's 'Made-up Cork'")
        #expect(FinishText.importedFloor(nil) == nil && FinishText.importedFloor(oak) == nil)
        #expect(FinishText.chip(hardwood) == "Wood · MagicPlan's 'Hardwood'")
        #expect(FinishText.chip(cork) == "Other · Made-up Cork")
        #expect(FinishText.proposed(hardwood, room: hardwood) == "Wood · MagicPlan's 'Hardwood' · same as the room")
    }

    /// A chip drawn in a color nobody gave says so (decision 1387).
    @Test func theKindsUsualColorIsSaid() {
        #expect(FinishText.usualColorNote(oak) == "Drawn in the kind's usual color, not a color anyone gave.")
        #expect(FinishText.usualColorNote(MagicPlanFloorTypes.finish(for: "Tile")) != nil)
        #expect(FinishText.usualColorNote(nil) == nil)
        let colored = SurfaceFinish(kind: .wood, color: LabColor(l: 45, a: 9, b: 20), source: .lab)
        #expect(FinishText.usualColorNote(colored) == nil)
    }

    /// An empty Name on the floor's sheet suggests a floor, never a paint (decision 1556).
    @Test func aFloorsNameSuggestsAFloor() {
        #expect(FinishText.namePrompt(for: .wall) == "Chantilly Lace")
        #expect(FinishText.namePrompt(for: .floor) == "Natural Oak")
    }
}
