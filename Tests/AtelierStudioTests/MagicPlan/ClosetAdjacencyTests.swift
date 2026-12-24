import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Finding which rooms of a made-up MagicPlan plan are closets, and of which rooms (decision 1321).
struct ClosetAdjacencyTests {
    typealias Export = SyntheticMagicPlanExport

    private let importer = MagicPlanImporter(capturedAt: Date(timeIntervalSince1970: 1_790_000_000))

    private func run(_ export: Export) throws -> MagicPlanImport {
        try importer.importPlan(planXML: Data(export.planXML().utf8))
    }

    private func trapsExport() throws -> Export {
        Export.withTraps([
            try fixtureCatalog.room("living-rect").validated(), try fixtureCatalog.room("bedroom-rect").validated(),
        ])
    }

    private func index(_ result: MagicPlanImport, _ name: String) throws -> Int {
        try #require(result.rooms.firstIndex { $0.extracted.room.name == name })
    }

    private func closetNotes(_ found: MagicPlanImport.Found) -> [ExtractionLog.Entry] {
        found.extracted.log.entries.filter { $0.subject == "closet" }
    }

    /// A made-up rectangular room, `width` × 3 m, its walls clockwise on the page: 0 the far one (z = 0), 1 east, 2 the
    /// near one, 3 west.
    private func room(
        _ type: String, _ label: String? = nil, x: Double, width: Double = 3, ceiling: Double? = 2.4,
        items: [Export.ItemSpec] = []
    ) -> Export.RoomSpec {
        Export.RoomSpec(
            type: type, label: label, origin: Vec2(x: x, z: 0),
            points: [Vec2(x: 0, z: 0), Vec2(x: width, z: 0), Vec2(x: width, z: 3), Vec2(x: 0, z: 3)],
            ceilingHeight: ceiling, items: items)
    }

    private func door(wall: Int) -> Export.ItemSpec {
        Export.ItemSpec(element: .door, symbolID: "doorhinged", wallIndex: wall, u: 0.5, width: 0.8)
    }

    private func plan(_ rooms: [Export.RoomSpec], ceiling: Double? = 2.5) -> Export {
        Export(floors: [.init(floorType: 0, ceilingHeight: ceiling, rooms: rooms)])
    }

    /// Whether `outline` is `expected`, turned counterclockwise as a validated outline is, from any first vertex.
    private func matches(_ outline: [Vec2], _ expected: [Vec2]) -> Bool {
        let vertices = Polygon(vertices: expected).normalized().vertices
        guard outline.count == vertices.count else { return false }
        return vertices.indices.contains { shift in
            outline.indices.allSatisfy { outline[$0].distance(to: vertices[($0 + shift) % vertices.count]) <= 1e-6 }
        }
    }

    @Test func theTrapsPlansClosetIsProposedBehindTheHall() throws {
        let result = try run(try trapsExport())
        let hall = result.rooms[try index(result, "Made-up Hall")]
        let recognized = hall.adjoining.filter(\.recognized)
        #expect(recognized.count == 1)
        let proposal = try #require(recognized.first)
        #expect(proposal.foundIndex == (try index(result, "Closet")))
        #expect(
            matches(
                proposal.closet.outline,
                [Vec2(x: 6.12, z: 0), Vec2(x: 8.12, z: 0), Vec2(x: 8.12, z: 3), Vec2(x: 6.12, z: 3)]))
        #expect(proposal.gap == 0.12)
        #expect(proposal.closet.ceilingHeight == 2.4)
        #expect(!proposal.ceilingUnconfirmed)
        // The closet has only a type, so it has no name of its own.
        #expect(proposal.closet.name == nil)
        #expect(proposal.closet.origin == .detected)
        #expect(proposal.closet.sourceUID == result.rooms[proposal.foundIndex].extracted.room.sourceUID)
        let room = hall.extracted.room
        let east = room.openings.filter { opening in
            opening.segment(in: room).map { abs($0.a.x - 6) < 1e-6 && abs($0.b.x - 6) < 1e-6 } == true
        }
        #expect(east.count == 2)
        #expect(Set(proposal.closet.openingIDs) == Set(east.map(\.id)))
        // Attached, it validates.
        let attached = try room.answering(.addCloset(proposal.closet, door: nil))
        #expect(attached.closets?.map(\.id) == ["closet-1"])
        // Both of its doors are the hall's, so nothing is left to say.
        #expect(closetNotes(result.rooms[proposal.foundIndex]).isEmpty)
    }

    @Test func importingAloneChangesNoRoom() throws {
        let result = try run(try trapsExport())
        #expect(result.rooms.contains { !$0.adjoining.isEmpty })
        #expect(result.rooms.allSatisfy { $0.extracted.room.closets == nil })
        #expect(result.rooms.allSatisfy { !$0.extracted.room.openings.contains { $0.kind == .closetDoor } })
    }

    @Test func anUnrecognizedNeighborIsListedButNotRecognized() throws {
        let result = try run(
            plan([room("Bedroom", x: 0, items: [door(wall: 1)]), room("Other", "Made-up Nook", x: 3.12)]))
        #expect(result.rooms[0].adjoining.map(\.foundIndex) == [1])
        #expect(result.rooms[0].adjoining.map(\.recognized) == [false])
        #expect(result.rooms[0].adjoining.first?.closet.name == "Made-up Nook")
        #expect(result.rooms[1].adjoining.map(\.foundIndex) == [0])
        #expect(result.rooms.allSatisfy { closetNotes($0).isEmpty })
    }

    @Test func isClosetReadsTypeAndLabel() {
        #expect(MagicPlanClosetTypes.isCloset(type: "Closet", label: nil))
        #expect(MagicPlanClosetTypes.isCloset(type: "Other", label: "Hall closet"))
        #expect(MagicPlanClosetTypes.isCloset(type: "Other", label: "CLOSET 2"))
        #expect(!MagicPlanClosetTypes.isCloset(type: "Other", label: nil))
        #expect(!MagicPlanClosetTypes.isCloset(type: "Bedroom", label: "Main"))
    }

    @Test func aClosetWithNoDoorToARoomIsNoted() throws {
        let result = try run(plan([room("Bedroom", x: 0), room("Closet", x: 3.12, width: 1)]))
        #expect(result.rooms[0].adjoining.isEmpty)
        #expect(
            closetNotes(result.rooms[1]).map(\.message) == [
                "No door to another room was found. Add it as a room."
            ])
        #expect(closetNotes(result.rooms[0]).isEmpty)
    }

    @Test func aClosetBetweenTwoRoomsIsProposedUnderBoth() throws {
        let window = Export.ItemSpec(element: .window, symbolID: "windowhung", wallIndex: 0, u: 0.5, width: 0.4)
        let result = try run(
            plan([
                room("Bedroom", x: 0, items: [door(wall: 1)]),
                room("Closet", x: 3.12, width: 1, items: [door(wall: 1), window]),
                room("Office", x: 4.24),
            ]))
        for index in [0, 2] {
            let found = result.rooms[index]
            #expect(found.adjoining.map(\.foundIndex) == [1])
            #expect(found.adjoining.map(\.recognized) == [true])
            #expect(found.adjoining.first?.closet.openingIDs == ["door-1"])
        }
        // Both doors belong to a room that takes the closet; the window belongs to none.
        let notes = closetNotes(result.rooms[1])
        #expect(notes.count == 1)
        #expect(notes.first?.level == .info)
        #expect(notes.first?.message.hasSuffix("leaves out window-1.") == true)
    }

    @Test func anOverlappingClosetIsNotProposed() throws {
        var export = try trapsExport()
        let closetSpec = try #require(export.floors[0].rooms.firstIndex { $0.type == "Closet" })
        export.floors[0].rooms[closetSpec].origin.x = 5.5
        let result = try run(export)
        let hall = result.rooms[try index(result, "Made-up Hall")]
        let closet = result.rooms[try index(result, "Closet")]
        #expect(hall.issues.isEmpty)
        #expect(!hall.adjoining.contains { $0.recognized })
        let answer = ClosetAdjacency.closet(of: closet.extracted.room, behind: hall.extracted.room, reach: 0.30)
        #expect(answer.closet == nil)
        #expect(answer.reason?.contains("reaches into the room") == true)
        #expect(closetNotes(closet).contains { $0.level == .warning && $0.message.contains("reaches into the room") })
    }

    /// Two rooms a closet overlaps are two reasons, and the advice once, which says no door was found (decision 1322).
    @Test func eachRefusalIsNotedAndTheAdviceOnce() throws {
        let result = try run(plan([room("Bedroom", x: 0), room("Closet", x: 2.5), room("Office", x: 5)]))
        let notes = closetNotes(result.rooms[1])
        #expect(notes.count == 3)
        #expect(notes.allSatisfy { $0.level == .warning })
        #expect(notes[0].message.hasPrefix("Closet cannot be a closet of Bedroom: its outline reaches into the room"))
        #expect(notes[1].message.hasPrefix("Closet cannot be a closet of Office: its outline reaches into the room"))
        #expect(notes[2].message == ClosetText.unconnectedNote)
    }

    /// One door opens into the closet; the other's center does too, but its end runs past the closet's edge.
    @Test func aDoorPastTheClosetsEdgeIsTheReason() throws {
        let doors = [0.2, 0.6].map {
            Export.ItemSpec(element: .door, symbolID: "doorhinged", wallIndex: 1, u: $0, width: 0.8)
        }
        var closet = room("Closet", x: 3.12, width: 1)
        closet.points = [Vec2(x: 0, z: 0), Vec2(x: 1, z: 0), Vec2(x: 1, z: 2), Vec2(x: 0, z: 2)]
        let result = try run(plan([room("Bedroom", x: 0, items: doors), closet]))
        #expect(result.rooms[0].adjoining.isEmpty)
        let bedroom = result.rooms[0].extracted.room
        let past = try #require(
            bedroom.openings.first { opening in
                opening.segment(in: bedroom).map { max($0.a.z, $0.b.z) > 2 } == true
            })
        let notes = closetNotes(result.rooms[1])
        #expect(
            notes.map(\.message) == [
                "Closet cannot be a closet of Bedroom: it names opening '\(past.id)' on wall '\(past.wallID)', which does "
                    + "not face the closet: no edge of the closet parallel to the wall lies behind the whole opening, at "
                    + "most 0.60 m from it.",
                "Add it as a room.",
            ])

        // Too low for its door as well: the log says both (decision 1473).
        closet.ceilingHeight = 1.93
        let low = try run(plan([room("Bedroom", x: 0, items: doors), closet]))
        let reason = try #require(closetNotes(low.rooms[1]).first?.message)
        #expect(reason.contains("most 0.60 m from it; and its ceiling height is 1.93 m, below the top of"), "\(reason)")
    }

    /// A closet's ceiling is at least as high as its doors (decision 1430): MagicPlan's door is 2.04 m tall.
    @Test func aFoundClosetLowerThanItsDoorIsRefusedForItsCeiling() throws {
        func bedroomAndCloset(ceiling: Double) throws -> MagicPlanImport {
            try run(
                plan([
                    room("Bedroom", x: 0, items: [door(wall: 1)]), room("Closet", x: 3.12, width: 1, ceiling: ceiling),
                ]))
        }
        let result = try bedroomAndCloset(ceiling: 1.93)
        #expect(result.rooms[0].adjoining.isEmpty)
        let reason =
            "Closet cannot be a closet of Bedroom: its ceiling height is 1.93 m, below the top of opening 'door-1' "
            + "(2.04 m); a closet's ceiling is at least as high as its doors."
        #expect(closetNotes(result.rooms[1]).map(\.message) == [reason, "Add it as a room."])
        let (bedroom, closet) = (result.rooms[0].extracted.room, result.rooms[1].extracted.room)
        let answer = ClosetAdjacency.closet(of: closet, behind: bedroom, reach: 0.30)
        #expect(answer.closet == nil && answer.reason == reason)
        #expect(try bedroomAndCloset(ceiling: 2.04).rooms[0].adjoining.count == 1)
    }

    /// A reach-in whose doors span its full width, drawn exactly as wide as its door and 0.1 mm narrower, as rounding may
    /// leave it (decision 1311).
    @Test(arguments: [0.0, 0.0001])
    func aClosetAsWideAsItsDoorIsProposed(narrower: Double) throws {
        // The door is 0.8 m wide, from z = 1.1 to 1.9 on the bedroom's east wall.
        var closet = room("Closet", x: 3.12, width: 0.6)
        let (top, bottom) = (1.1, 1.9 - narrower)
        closet.points = [
            Vec2(x: 0, z: top), Vec2(x: 0.6, z: top), Vec2(x: 0.6, z: bottom), Vec2(x: 0, z: bottom),
        ]
        let result = try run(plan([room("Bedroom", x: 0, items: [door(wall: 1)]), closet]))
        let proposal = try #require(
            result.rooms[0].adjoining.first, "\(closetNotes(result.rooms[1]).map(\.message))")
        #expect(proposal.recognized && proposal.closet.openingIDs.count == 1)
        let attached = try result.rooms[0].extracted.room.answering(.addCloset(proposal.closet, door: nil))
        #expect(try PreparedRoom(attached).closets.map(\.closetID) == ["closet-1"])
    }

    /// An opening over a counter leads nowhere a person walks (decision 631), so it ties no closet.
    @Test func aPassThroughTiesNoCloset() throws {
        let passThrough = Export.ItemSpec(
            element: .door, symbolID: "dooropening", wallIndex: 1, u: 0.5, width: 0.8, height: 1, sill: 1)
        let result = try run(plan([room("Bedroom", x: 0, items: [passThrough]), room("Closet", x: 3.12, width: 1)]))
        let opening = try #require(result.rooms[0].extracted.room.openings.first)
        #expect(opening.kind == .passage && !opening.isWalkable())
        #expect(result.rooms[0].adjoining.isEmpty)
        #expect(closetNotes(result.rooms[1]).map(\.message) == [ClosetText.unconnectedNote])
    }

    @Test func aRoomWithNoPositionHasNoCloset() throws {
        let result = try run(try trapsExport())
        let hall = result.rooms[try index(result, "Made-up Hall")].extracted.room
        var closet = result.rooms[try index(result, "Closet")].extracted.room
        closet.provenance.worldFromRoom = nil
        let answer = ClosetAdjacency.closet(of: closet, behind: hall, reach: 0.30)
        #expect(answer.closet == nil)
        #expect(answer.reason?.contains("where they stand") == true)
    }

    @Test func aClosetPastTheReachIsNotFound() throws {
        let rooms = [room("Bedroom", x: 0, items: [door(wall: 1)]), room("Closet", x: 3.4, width: 1)]
        let result = try run(plan(rooms))
        #expect(result.rooms[0].adjoining.isEmpty)
        let (bedroom, closet) = (result.rooms[0].extracted.room, result.rooms[1].extracted.room)
        #expect(ClosetAdjacency.closet(of: closet, behind: bedroom, reach: 0.30).closet == nil)
        #expect(ClosetAdjacency.closet(of: closet, behind: bedroom, reach: 0.45).gap == 0.4)
    }

    @Test func roomsOnDifferentFloorsNeverAdjoin() throws {
        let result = try run(
            Export(floors: [
                .init(floorType: 0, ceilingHeight: 2.5, rooms: [room("Bedroom", x: 0, items: [door(wall: 1)])]),
                .init(floorType: 1, ceilingHeight: 2.5, rooms: [room("Closet", x: 3.12, width: 1)]),
            ]))
        #expect(result.rooms.count == 2)
        #expect(result.rooms.allSatisfy { $0.adjoining.isEmpty })
    }

    @Test func aClosetCeilingFromTheFloorIsUnconfirmed() throws {
        let result = try run(
            plan([
                room("Bedroom", x: 0, items: [door(wall: 1)]), room("Closet", x: 3.12, width: 1, ceiling: nil),
            ]))
        let proposal = try #require(result.rooms[0].adjoining.first)
        #expect(proposal.ceilingUnconfirmed)
        #expect(proposal.closet.ceilingHeight == 2.5)
        #expect(!result.rooms[0].ceilingUnconfirmed)
        #expect(result.rooms[1].ceilingUnconfirmed)
    }

    @Test func aRoomWithAProblemElsewhereStillTakesItsCloset() throws {
        let tall = Export.ItemSpec(
            element: .window, symbolID: "windowhung", wallIndex: 0, u: 0.5, width: 1, height: 1.8, sill: 1)
        let result = try run(
            plan([room("Bedroom", x: 0, items: [door(wall: 1), tall]), room("Closet", x: 3.12, width: 1)]))
        #expect(!result.rooms[0].issues.isEmpty)
        #expect(result.rooms[0].adjoining.map(\.recognized) == [true])
    }

    @Test func withClosetsPutsAReachInBehindTheBedroomsClosetDoor() throws {
        let bedroom = try fixtureCatalog.room("bedroom-rect").validated()
        let living = try fixtureCatalog.room("living-rect").validated()
        let result = try run(.withClosets([living, bedroom]))
        #expect(result.rooms.count == 3)
        #expect(result.rooms.allSatisfy { $0.issues.isEmpty })
        let found = result.rooms[1]
        let proposal = try #require(found.adjoining.first)
        #expect(found.adjoining.count == 1)
        #expect(proposal.recognized)
        #expect(proposal.closet.name == "Made-up Reach-in")
        #expect(proposal.gap == 0.12)
        #expect(proposal.closet.openingIDs.count == 1)
        let size = try #require(proposal.closet.size(in: found.extracted.room))
        #expect(abs(size.across - 0.61) < 1e-6)
        #expect(abs(size.along - 1.82) < 1e-6)
        // The door is the fixture's closet door.
        let closetDoor = try #require(bedroom.openings.first { $0.kind == .closetDoor })
        let door = try #require(found.extracted.room.opening(proposal.closet.openingIDs[0]))
        #expect(abs(door.width - closetDoor.width) < 1e-4)
        #expect(result.rooms[0].adjoining.isEmpty)
        #expect(closetNotes(result.rooms[2]).isEmpty)
    }

    @Test func wallReachReadsThePlan() throws {
        // The exterior width, 0.25 m, is the thickest wall of every made-up plan, and 0.05 m more is reached.
        let data = Data(try trapsExport().planXML().utf8)
        #expect(abs(try #require(MagicPlanImporter.wallReach(planXML: data)) - 0.30) < 1e-9)
        var thick = plan([room("Bedroom", x: 0)])
        thick.floors.append(.init(floorType: 1, interiorWallWidth: 0.4, rooms: [room("Office", x: 0)]))
        let thickReach = MagicPlanImporter.wallReach(planXML: Data(thick.planXML().utf8))
        #expect(abs(try #require(thickReach) - 0.45) < 1e-9)
        #expect(MagicPlanImporter.wallReach(planXML: Data("not a plan".utf8)) == nil)
    }
}
