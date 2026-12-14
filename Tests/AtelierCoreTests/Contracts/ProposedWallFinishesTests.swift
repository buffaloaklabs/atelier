import Foundation
import Testing

@testable import AtelierCore

/// The walls a layout proposes finishes for, never the room's own (decision 844), and the tables Core now owns
/// (decision 840).
struct ProposedWallFinishesTests {
    static let white = SurfaceFinish(kind: .paint, color: LabColor(l: 95, a: 0, b: 2), source: .lab)
    static let green = SurfaceFinish(kind: .paint, color: LabColor(l: 55, a: -20, b: 15), source: .hex)
    static let oak = SurfaceFinish(kind: .wood, source: .lab)

    private func livingRect() throws -> (Room, Layout) {
        let catalog = FixtureCatalog(root: fixturesRoot)
        return (try catalog.room("living-rect"), try catalog.layout(room: "living-rect", variant: "good"))
    }

    @Test func aRoomsFinishesAreNeverProposals() throws {
        var (room, layout) = try livingRect()
        room.surfaces = RoomSurfaces(
            walls: Self.white, wallFinishes: [WallFinish(wallID: "wall-2", finish: Self.green)])
        layout.proposedSurfaces = nil
        #expect(RoomSurfaces.proposedWallFinishes(room: room, layout: layout) == [])
        layout.proposedSurfaces = RoomSurfaces(floor: Self.oak)
        #expect(RoomSurfaces.proposedWallFinishes(room: room, layout: layout) == [])
    }

    @Test func aProposalsWallsCoverEveryWall() throws {
        var (room, layout) = try livingRect()
        layout.proposedSurfaces = RoomSurfaces(walls: Self.green)
        let finishes = RoomSurfaces.proposedWallFinishes(room: room, layout: layout)
        #expect(finishes.map(\.wallID) == room.walls.map(\.id))
        #expect(finishes.allSatisfy { $0.finish == Self.green })
        room.surfaces = RoomSurfaces(wallFinishes: [WallFinish(wallID: "wall-3", finish: Self.white)])
        #expect(RoomSurfaces.proposedWallFinishes(room: room, layout: layout) == finishes)
    }

    @Test func oneWallsOwnEntryWins() throws {
        var (room, layout) = try livingRect()
        room.surfaces = RoomSurfaces(wallFinishes: [WallFinish(wallID: "wall-1", finish: Self.white)])
        layout.proposedSurfaces = RoomSurfaces(
            walls: Self.green, wallFinishes: [WallFinish(wallID: "wall-3", finish: Self.oak)])
        let finishes = RoomSurfaces.proposedWallFinishes(room: room, layout: layout)
        #expect(finishes.count == 4)
        #expect(finishes.first { $0.wallID == "wall-3" }?.finish == Self.oak)
        #expect(finishes.first { $0.wallID == "wall-1" }?.finish == Self.green)
        layout.proposedSurfaces = RoomSurfaces(wallFinishes: [WallFinish(wallID: "wall-3", finish: Self.oak)])
        #expect(
            RoomSurfaces.proposedWallFinishes(room: room, layout: layout)
                == [WallFinish(wallID: "wall-3", finish: Self.oak)])
    }

    @Test func aFinishIsPaintedByAColorOrAnImage() {
        #expect(Self.green.isPainted)
        #expect(!Self.oak.isPainted)
        let image = SurfaceImage(digest: String(repeating: "a", count: 64), fileExtension: .png, quarterTurns: 0)
        #expect(SurfaceFinish(kind: .other, source: .image, image: image).isPainted)
    }

    @Test func roughnessIsCoresTable() {
        #expect(SurfaceKind.allCases.map(\.roughness) == [0.9, 0.6, 0.4, 1.0, 0.8, 1.0])
    }
}
