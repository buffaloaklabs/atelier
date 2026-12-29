import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Where an update's review says each wall and opening is (decision 2062). `living-rect` is 4.27 m by 4.88 m, z = 0 at the
/// top of the plan.
struct RoomUpdatePlacesTests {
    private func room() throws -> Room { try fixtureCatalog.room("living-rect").validated() }

    @Test func aWallIsNamedByItsSideAndLength() throws {
        let room = try room()
        var sides: [String: String] = [:]
        for wall in room.walls {
            let middle = (wall.start + wall.end) * 0.5
            let side =
                middle.z < 0.01 ? "top" : middle.z > 4.87 ? "bottom" : middle.x < 0.01 ? "left" : "right"
            sides[wall.id] = side
            #expect(RoomUpdateText.side(of: wall) == side)
            #expect(
                RoomUpdateText.named(wall: wall.id, in: room)
                    == "\(wall.id), at the \(side), \(Length.feetAndInches(wall.length)) long")
        }
        #expect(Set(sides.values) == ["top", "bottom", "left", "right"])
        for opening in room.openings {
            let side = try #require(sides[opening.wallID])
            #expect(RoomUpdateText.named(opening: opening.id, in: room) == "\(opening.id), on the \(side) wall")
        }
    }

    @Test func aSlantedWallIsAtACorner() throws {
        var room = try room()
        // The top right corner cut off.
        room.outline = [
            Vec2(x: 0, z: 0), Vec2(x: 0, z: 4.88), Vec2(x: 4.27, z: 4.88), Vec2(x: 4.27, z: 1), Vec2(x: 3.27, z: 0),
        ]
        room.openings = []
        room.fixedFeatures = []
        room.mainEntryID = nil
        room.walls = room.outline.indices.map { index in
            Wall(
                id: "wall-\(index + 1)", start: room.outline[index],
                end: room.outline[(index + 1) % room.outline.count], height: 2.4)
        }
        #expect(room.walls.map(RoomUpdateText.side) == ["left", "bottom", "right", "top right", "top"])
    }

    @Test func whatTheRoomDoesNotHaveKeepsItsID() throws {
        let room = try room()
        #expect(RoomUpdateText.named(wall: "wall-99", in: room) == "wall-99")
        #expect(RoomUpdateText.named(opening: "door-99", in: room) == "door-99")
    }

    @Test func theFooterSaysAnUpdateCannotBeUndone() {
        #expect(RoomUpdateText.keeps.hasPrefix("This can't be undone."))
    }
}
