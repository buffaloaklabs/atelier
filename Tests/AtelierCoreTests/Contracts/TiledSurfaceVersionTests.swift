import Foundation
import Testing

@testable import AtelierCore

/// A floor image or any tile raises a room to version 9, a layout to 7 and a finishes history line to 13
/// (decision 1184), so an older build refuses the file as newer rather than dropping the tile on its next save.
struct TiledSurfaceVersionTests {
    static let floorImage = RoomSurfaces(floor: SurfaceFinish(kind: .wood, source: .image, image: Samples.wallImage))
    static let wallTile = RoomSurfaces(walls: SurfaceFinish(kind: .tile, source: .image, image: Samples.tiledImage))
    static let wallImage = RoomSurfaces(walls: SurfaceFinish(kind: .paint, source: .image, image: Samples.wallImage))

    @Test func aFloorImageRaisesTheRoomToNine() throws {
        #expect(Room.currentSchemaVersion == Room.closetFeaturesSchemaVersion)
        var room = Samples.room
        room.surfaces = Self.floorImage
        #expect(try room.validated().schemaVersion == 9)
        #expect(Room.schemaVersion(forPeak: nil, surfaces: Self.floorImage, openings: []) == 9)
        #expect(Self.floorImage.hasFloorImageOrTile)
    }

    @Test func aWallTileRaisesTheRoomToNine() throws {
        var room = Samples.room
        room.surfaces = Self.wallTile
        #expect(try room.validated().schemaVersion == 9)
        let ownWall = RoomSurfaces(wallFinishes: [
            WallFinish(wallID: "wall-2", finish: SurfaceFinish(kind: .tile, source: .image, image: Samples.tiledImage))
        ])
        #expect(ownWall.hasFloorImageOrTile)
        room.surfaces = ownWall
        #expect(try room.validated().schemaVersion == 9)
    }

    @Test func aProposedFloorImageOrTileRaisesTheLayoutToSeven() throws {
        #expect(Layout.currentSchemaVersion == Layout.designerFinishSchemaVersion)
        for proposed in [Self.floorImage, Self.wallTile] {
            var layout = Samples.layout
            layout.proposedSurfaces = proposed
            #expect(try layout.validated(in: Samples.room).schemaVersion == 7)
            #expect(Layout.schemaVersion(forProposedSurfaces: proposed, items: [], proposedCoverings: []) == 7)
            #expect(Layout.schemaVersion(forProposedSurfaces: proposed) == 7)
        }
    }

    @Test func aWallImageWithoutATileStaysAtFourAndThree() throws {
        #expect(!Self.wallImage.hasFloorImageOrTile)
        var room = Samples.room
        room.surfaces = Self.wallImage
        #expect(try room.validated().schemaVersion == 4)
        var layout = Samples.layout
        layout.proposedSurfaces = Self.wallImage
        #expect(try layout.validated(in: Samples.room).schemaVersion == 3)
    }

    @Test func aSourceUIDRoomWithATileIsNine() throws {
        var room = Samples.room
        room.sourceUID = "0a1b2c3d.00000007"
        #expect(try room.validated().schemaVersion == 8)
        room.surfaces = Self.wallTile
        #expect(try room.validated().schemaVersion == 9)
        #expect(Room.schemaVersion(forPeak: nil, surfaces: Self.wallTile, openings: [], sourceUID: "x") == 9)
    }

    @Test func historyLinesWithAFloorImageOrTileAreThirteen() {
        #expect(HistoryEntry.currentSchemaVersion == HistoryEntry.closetFeaturesSchemaVersion)
        #expect(HistoryEntry.tiledSurfacesSchemaVersion <= HistoryEntry.currentSchemaVersion)
        #expect(HistoryEntry.tiledSurfacesSchemaVersion == 13)
        for surfaces in [Self.floorImage, Self.wallTile] {
            #expect(HistoryEntry.schemaVersion(for: RoomAnswer.surfaces(surfaces)) == 13)
            #expect(HistoryEntry.schemaVersion(for: EditOperation.setSurfaces(surfaces)) == 13)
        }
        #expect(HistoryEntry.schemaVersion(for: RoomAnswer.surfaces(Self.wallImage)) == 6)
        #expect(HistoryEntry.schemaVersion(for: EditOperation.setSurfaces(Self.wallImage)) == 6)
        let plain = RoomSurfaces(walls: SurfaceFinish(kind: .paint, source: .lab))
        #expect(HistoryEntry.schemaVersion(for: RoomAnswer.surfaces(plain)) == 5)
        #expect(HistoryEntry.schemaVersion(for: EditOperation.setSurfaces(plain)) == 5)
        #expect(HistoryEntry.schemaVersion(for: RoomAnswer.surfaces(nil)) == 5)
    }

    @Test func aRoomNewerThanThisBuildReadsIsRefused() {
        var room = Samples.room
        room.surfaces = Self.wallTile
        room.schemaVersion = Room.currentSchemaVersion + 1
        #expect(
            room.normalized().issues.contains {
                $0.path == "/schemaVersion"
                    && $0.problem
                        == "is \(Room.currentSchemaVersion + 1), newer than version \(Room.currentSchemaVersion), the "
                        + "newest this build reads"
            })
    }
}
