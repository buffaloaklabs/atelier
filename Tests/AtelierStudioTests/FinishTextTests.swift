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

    @Test func chipNamesTheImage() {
        let image = SurfaceImage(digest: String(repeating: "c4", count: 32), fileExtension: .png)
        #expect(
            FinishText.chip(SurfaceFinish(kind: .paint, name: "Chantilly Lace", source: .lab, image: image))
                == "Paint · Chantilly Lace · image")
        #expect(FinishText.chip(SurfaceFinish(kind: .paint, source: .image, image: image)) == "Paint · image")
    }
}
