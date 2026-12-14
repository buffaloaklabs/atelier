import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// `DoorText`: a hinge in words as seen from inside the room (decision 362).
struct DoorTextTests {
    @Test func theRightHandEndIsTheWallsStart() throws {
        // For every wall of every validated fixture room: facing the wall from inside is −inwardNormal, and the right
        // hand, with +z down the page, is (−facing.z, facing.x); it points back toward the wall's start.
        for name in fixtureCatalog.rooms() {
            for wall in try fixtureCatalog.room(name).validated().walls {
                let facing = wall.inwardNormal * -1
                let right = Vec2(x: -facing.z, z: facing.x)
                #expect(right.dot(wall.end - wall.start) < 0, "\(name) \(wall.id)")
            }
        }
        #expect(DoorText.hand(of: .nearStart) == .right)
        #expect(DoorText.hand(of: .nearEnd) == .left)
        #expect(DoorText.hinge(for: .left) == .nearEnd)
        #expect(DoorText.hinge(for: .right) == .nearStart)
    }

    @Test func describingADoor() throws {
        let room = try fixtureCatalog.room("living-rect").validated()
        let door = try #require(room.opening("door-1"))
        #expect(DoorText.describe(door) == "Hinged, hinge on the right, opens into the room")
        var pocket = door
        pocket.swing = DoorSwing(style: .pocket)
        #expect(DoorText.describe(pocket) == "Pocket door")
        var closet = door
        closet.kind = .closetDoor
        closet.swing = DoorSwing(style: .sliding)
        #expect(DoorText.describe(closet) == "Closet door, sliding")
        closet.swing = DoorSwing(style: .hinged, hinge: .nearEnd, direction: .outward)
        #expect(DoorText.describe(closet) == "Closet door, hinged, hinge on the left, opens out of the room")
        #expect(DoorText.describe(try #require(room.opening("window-1"))) == "Window")
    }

    @Test func describingAPair() throws {
        let room = try fixtureCatalog.room("living-rect").validated()
        var door = try #require(room.opening("door-1"))
        door.swing = DoorSwing(style: .hinged, direction: .inward, leaves: .pair)
        #expect(DoorText.describe(door) == "Pair of hinged doors, open into the room")
        door.swing = DoorSwing(style: .hinged, direction: .outward, leaves: .pair)
        #expect(DoorText.describe(door) == "Pair of hinged doors, open out of the room")
        door.swing = DoorSwing(style: .hinged, leaves: .pair)
        #expect(DoorText.describe(door) == "Pair of hinged doors")
        door.kind = .closetDoor
        door.swing = DoorSwing(style: .bifold, leaves: .pair)
        #expect(DoorText.describe(door) == "Closet, pair of bifold doors")
        door.swing = DoorSwing(style: .bifold, direction: .outward, leaves: .pair)
        #expect(DoorText.describe(door) == "Closet, pair of bifold doors, fold out of the room")
        door.swing = DoorSwing(style: .sliding, leaves: .single)
        #expect(DoorText.describe(door) == "Closet door, sliding")
    }

    @Test func describingAPassage() throws {
        let room = try fixtureCatalog.room("living-narrow").validated()
        var passage = try #require(room.opening("passage-1"))
        #expect(DoorText.describe(passage) == "Passage, no door")
        passage.sillHeight = 0.9
        #expect(DoorText.describe(passage) == "Pass-through, above the floor")
    }
}
