import Foundation
import Testing

@testable import AtelierCore

/// `Room.waysIn`: the doors and passages that lead out of the room, a passage into a closet left out (decision 1313).
struct RoomWaysInTests {
    /// The hall with `door-6` a passage and `door-7` a sliding closet door, both into `closet-1`, validated.
    private static func hallWithClosetPassage() throws -> Room {
        var room = ClosetSamples.hall()
        for index in room.openings.indices {
            switch room.openings[index].id {
            case "door-6": room.openings[index].kind = .passage
            case "door-7":
                room.openings[index].kind = .closetDoor
                room.openings[index].swing = DoorSwing(style: .sliding)
            default: break
            }
        }
        room.closets = [ClosetSamples.hallCloset()]
        return try room.validated()
    }

    @Test(arguments: fixtureRoomsWithoutClosets)
    func aRoomWithoutClosetsHasTheSameWaysIn(name: String) throws {
        let room = try fixtureCatalog.room(name)
        #expect(room.closets == nil)
        #expect(room.waysIn().map(\.id) == room.openings.filter { $0.isWayIn() }.map(\.id))
    }

    @Test func aPassageIntoAClosetIsNoWayIn() throws {
        let room = try Self.hallWithClosetPassage()
        #expect(room.opening("door-6")?.isWayIn() == true)
        #expect(room.waysIn().map(\.id) == ["door-1"])

        // One way in is left, so no main entry is asked for, and door-6 is offered nowhere.
        #expect(
            !room.annotationGaps.contains {
                if case .mainEntryUnchosen = $0 { return true } else { return false }
            })
        #expect(!room.annotationGaps.contains(.noDoorOrPassage))

        #expect(throws: RoomAnswerError.wrongKind(id: "door-6", kind: "closet passage")) {
            _ = try room.answering(.mainEntry(openingID: "door-6"))
        }

        let prepared = try PreparedRoom(room)
        #expect(prepared.entries.map(\.id) == ["door-1"])
    }

    @Test func aClosetCannotNameTheMainEntryPassage() throws {
        var hall = ClosetSamples.hall()
        for index in hall.openings.indices where hall.openings[index].id == "door-6" {
            hall.openings[index].kind = .passage
        }
        hall.mainEntryID = "door-6"
        let room = try hall.validated()

        #expect(throws: RoomAnswerError.closetDoorAsMainEntry(openingID: "door-6")) {
            _ = try room.answering(.addCloset(ClosetSamples.hallCloset(), door: nil))
        }

        // A closet already behind door-7 alone cannot be changed to name the main entry passage either.
        let withCloset = try room.answering(.addCloset(ClosetSamples.hallCloset(openingIDs: ["door-7"]), door: nil))
        #expect(withCloset.mainEntryID == "door-6")
        #expect(throws: RoomAnswerError.closetDoorAsMainEntry(openingID: "door-6")) {
            _ = try withCloset.answering(.setCloset(ClosetSamples.hallCloset(openingIDs: ["door-6", "door-7"])))
        }
    }
}
