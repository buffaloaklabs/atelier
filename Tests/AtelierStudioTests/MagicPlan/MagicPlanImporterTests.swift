import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// `MagicPlanImporter`: made-up `plan.xml` files to found rooms (decisions 354 to 358).
struct MagicPlanImporterTests {
    private let importer = MagicPlanImporter(capturedAt: Date(timeIntervalSince1970: 1_790_000_000))

    private func fixture(_ name: String) throws -> Room {
        try fixtureCatalog.room(name).validated()
    }

    private func run(_ export: SyntheticMagicPlanExport) throws -> MagicPlanImport {
        try importer.importPlan(planXML: Data(export.planXML().utf8))
    }

    private func traps() throws -> MagicPlanImport {
        try run(SyntheticMagicPlanExport.withTraps([try fixture("living-rect"), try fixture("bedroom-rect")]))
    }

    private func found(_ result: MagicPlanImport, _ name: String) throws -> MagicPlanImport.Found {
        try #require(result.rooms.first { $0.extracted.room.name == name })
    }

    /// One rectangular made-up room, 4 × 3 m, clockwise on the page, with `items`.
    private func single(
        type: String = "Living Room", items: [SyntheticMagicPlanExport.ItemSpec], ceiling: Double? = 2.5,
        floorCeiling: Double? = nil, origin: Vec2 = Vec2(x: 0, z: 0), rotation: Double = 0
    ) -> SyntheticMagicPlanExport {
        SyntheticMagicPlanExport(floors: [
            .init(
                floorType: 0, ceilingHeight: floorCeiling,
                rooms: [
                    .init(
                        type: type, origin: origin, rotation: rotation,
                        points: [Vec2(x: 0, z: 0), Vec2(x: 4, z: 0), Vec2(x: 4, z: 3), Vec2(x: 0, z: 3)],
                        ceilingHeight: ceiling, items: items)
                ])
        ])
    }

    private func door(_ orientation: Int = 0, wall: Int = 0, u: Double = 0.5, width: Double = 0.8)
        -> SyntheticMagicPlanExport.ItemSpec
    {
        .init(element: .door, symbolID: "doorhinged", wallIndex: wall, u: u, width: width, orientation: orientation)
    }

    @Test func theFixtureRoomsComeBack() throws {
        let fixtures = [try fixture("living-rect"), try fixture("bedroom-rect"), try fixture("living-l-shaped")]
        let result = try run(.row(of: fixtures))
        #expect(result.rooms.count == 3)
        for (found, fixture) in zip(result.rooms, fixtures) {
            let room = found.extracted.room
            #expect(found.issues.isEmpty)
            #expect(room.walls.count == fixture.walls.count)
            var wallFor: [String: String] = [:]
            for wall in fixture.walls {
                let match = room.walls.first {
                    isClose($0.start, wall.start, within: 1e-4) && isClose($0.end, wall.end, within: 1e-4)
                }
                #expect(match != nil, "\(fixture.id) \(wall.id)")
                wallFor[wall.id] = match?.id
            }
            #expect(room.openings.count == fixture.openings.count)
            for opening in fixture.openings {
                let kind: Opening.Kind = opening.kind == .closetDoor ? .door : opening.kind
                let match = room.openings.first {
                    $0.wallID == wallFor[opening.wallID] && $0.kind == kind
                        && isClose($0.offset, opening.offset, within: 1e-4)
                }
                #expect(match != nil, "\(fixture.id) \(opening.id)")
                guard let match else { continue }
                #expect(isClose(match.width, opening.width, within: 1e-4))
                #expect(isClose(match.sillHeight, opening.sillHeight, within: 1e-4))
                #expect(isClose(match.height, opening.height, within: 1e-4))
            }
            #expect(room.openings.allSatisfy { $0.swing == nil && $0.origin == .detected })
            #expect(room.walls.allSatisfy { $0.origin == .detected })
            #expect(room.roomType == .unspecified && room.mainEntryID == nil)
            #expect(room.provenance.source == .magicPlan)
        }
    }

    @Test func theFourOrientationsArePinned() throws {
        let expected: [DoorSwing] = [
            DoorSwing(style: .hinged, hinge: .nearEnd, direction: .inward),
            DoorSwing(style: .hinged, hinge: .nearEnd, direction: .outward),
            DoorSwing(style: .hinged, hinge: .nearStart, direction: .inward),
            DoorSwing(style: .hinged, hinge: .nearStart, direction: .outward),
        ]
        for orientation in 0..<4 {
            let result = try run(single(items: [door(orientation)]))
            let found = try #require(result.rooms.first)
            #expect(found.proposals.swings == ["door-1": expected[orientation]], "orientation \(orientation)")
            // The hinge end in the file: bit 1 at the wall's end vertex (4, 0), else its start (0, 0).
            let room = found.extracted.room
            let opening = try #require(room.opening("door-1"))
            let span = try #require(opening.segment(in: room))
            let hingePoint = expected[orientation].hinge == .nearStart ? span.a : span.b
            let fileHinge = orientation & 2 != 0 ? Vec2(x: 2.4, z: 0) : Vec2(x: 1.6, z: 0)
            #expect(isClose(hingePoint, fileHinge, within: 1e-6), "orientation \(orientation)")
        }
    }

    @Test func aProposalIsNotAnAnswer() throws {
        let found = try #require(try run(single(items: [door(2)])).rooms.first)
        let room = found.extracted.room
        #expect(room.opening("door-1")?.swing == nil)
        #expect(room.annotationGaps.contains(.doorWithoutSwing(openingID: "door-1")))
        #expect(room.roomType == .unspecified)
        #expect(found.proposals.roomType == .livingRoom)
    }

    @Test func anOpeningIsPlacedByItsCenter() throws {
        // u 0.25 and 0.8 wide on the 4 m wall from (0, 0) to (4, 0): from 0.6 to 1.4 in the file's order.
        let found = try #require(try run(single(items: [door(u: 0.25, width: 0.8)])).rooms.first)
        let room = found.extracted.room
        let span = try #require(room.opening("door-1")?.segment(in: room))
        let xs = [span.a.x, span.b.x].sorted()
        #expect(isClose(xs[0], 0.6, within: 1e-9) && isClose(xs[1], 1.4, within: 1e-9))
        #expect(isClose(span.a.z, 0) && isClose(span.b.z, 0))
    }

    @Test func aRotatedRoomIsNotTurned() throws {
        let found = try #require(
            try run(single(items: [], origin: Vec2(x: 3, z: 1), rotation: 2.8492)).rooms.first)
        let room = found.extracted.room
        let world = room.outline.map { $0 + Vec2(x: 3, z: 1) }
        let expected = [Vec2(x: 3, z: 1), Vec2(x: 7, z: 1), Vec2(x: 7, z: 4), Vec2(x: 3, z: 4)]
        #expect(Set(world.map { "\($0.x),\($0.z)" }) == Set(expected.map { "\($0.x),\($0.z)" }))
    }

    @Test func theRepeatedRoomIsIgnored() throws {
        let result = try traps()
        for found in result.rooms {
            #expect(found.extracted.room.name != "Made-up Old Label")
            #expect(found.extracted.room.ceilingHeight != 3.3)
            #expect(!found.extracted.room.openings.contains { abs($0.width - 0.7) < 1e-9 })
        }
    }

    @Test func wallItemsAreNotOpenings() throws {
        let hall = try found(try traps(), "Made-up Hall")
        let room = hall.extracted.room
        #expect(!room.openings.contains { [0.1, 0.08, 0.6].contains($0.width) })
        #expect(hall.extracted.log.entries.contains { $0.subject == "wall items" && $0.message.hasPrefix("3 ") })
        #expect(room.openings.contains { $0.kind == .door && abs($0.width - 0.9) < 1e-9 })  // the glass door
    }

    @Test func aDoorListedInOneRoomReachesTheOther() throws {
        let result = try traps()
        let closet = try found(result, "Closet")
        let doors = closet.extracted.room.openings.filter { $0.kind == .door }
        #expect(doors.count == 2)
        #expect(closet.extracted.log.entries.contains { $0.message == "Listed only in Made-up Hall; added to Closet." })
        // Only the closet's own twin carries a proposal.
        #expect(closet.proposals.swings.count == 1)
        let hall = try found(result, "Made-up Hall")
        #expect(!hall.extracted.log.entries.contains { $0.message.hasPrefix("Listed only in") })
    }

    @Test func anAutoTwinIsNotAddedTwice() throws {
        let result = try traps()
        let hall = try found(result, "Made-up Hall").extracted.room
        let closet = try found(result, "Closet")
        // The twin door, at z from 1.8 to 2.6 on the shared wall: one in each room.
        func onShared(_ room: Room, x: Double) -> [Opening] {
            room.openings.filter { opening in
                guard let span = opening.segment(in: room) else { return false }
                let world = room.provenance.worldFromRoom.map { Vec2(x: $0[12], z: $0[14]) } ?? Vec2(x: 0, z: 0)
                let a = span.a + world
                let b = span.b + world
                return abs(a.x - x) < 1e-4 && abs(min(a.z, b.z) - 11.8) < 1e-4
            }
        }
        #expect(onShared(hall, x: 6).count == 1)
        #expect(onShared(closet.extracted.room, x: 6.12).count == 1)
        let twin = try #require(onShared(closet.extracted.room, x: 6.12).first)
        #expect(closet.proposals.swings[twin.id] != nil)
        let hallTwin = try #require(onShared(hall, x: 6).first)
        #expect(try found(result, "Made-up Hall").proposals.swings[hallTwin.id] != nil)
    }

    @Test func doubleAndPocketDoors() throws {
        let hall = try found(try traps(), "Made-up Hall")
        let room = hall.extracted.room
        let double = try #require(room.openings.first { abs($0.width - 1.5) < 1e-9 })
        // A double hinged door is proposed as a hinged pair, its direction left to the person (decision 860).
        #expect(double.kind == .door)
        #expect(hall.proposals.swings[double.id] == DoorSwing(style: .hinged, leaves: .pair))
        let pocket = try #require(room.openings.first { abs($0.height - 2.03) < 1e-9 && abs($0.width - 0.8) < 1e-9 })
        #expect(hall.proposals.swings[pocket.id] == DoorSwing(style: .pocket))
    }

    @Test func frenchDoorsAreProposedAsAPairThatTheAnswerCompletes() throws {
        let items: [SyntheticMagicPlanExport.ItemSpec] = [
            .init(element: .door, symbolID: "doorfrench", wallIndex: 0, u: 0.5, width: 1.5, orientation: 1)
        ]
        let found = try #require(try run(single(items: items, ceiling: 2.6)).rooms.first)
        let room = found.extracted.room
        let door = try #require(room.openings.first)
        #expect(door.kind == .door && door.swing == nil)
        let proposal = try #require(found.proposals.swings[door.id])
        #expect(proposal == DoorSwing(style: .hinged, leaves: .pair))
        // The proposal lacks a direction, so it is no answer until the person gives one.
        #expect(throws: RoomAnswerError.self) {
            try room.answering(.door(openingID: door.id, kind: .door, swing: proposal))
        }
        var answered = proposal
        answered.direction = .outward
        let done = try room.answering(.door(openingID: door.id, kind: .door, swing: answered))
        #expect(done.openings[0].swing == answered)
    }

    @Test func aHingedPairRoundTripsAsADoubleHingedDoor() throws {
        let export = SyntheticMagicPlanExport.row(of: [try fixture("dining-french")])
        #expect(export.planXML().contains("symbolId=\"doordoublehinged\""))
        let found = try #require(try run(export).rooms.first)
        let pair = try #require(found.extracted.room.openings.first { abs($0.width - 1.52) < 1e-6 })
        #expect(found.proposals.swings[pair.id] == DoorSwing(style: .hinged, leaves: .pair))
    }

    @Test func heightsComeFromEditsThenDefaults() throws {
        let items: [SyntheticMagicPlanExport.ItemSpec] = [
            .init(element: .door, symbolID: "doorhinged", wallIndex: 0, u: 0.3, width: 0.8, height: 2.10),
            .init(element: .window, symbolID: "windowhung", wallIndex: 1, u: 0.5, width: 1.0),
            .init(element: .wideOpening, symbolID: "dooropening", wallIndex: 2, u: 0.5, width: 1.5, height: 0),
            .init(element: .door, symbolID: "doorhinged", wallIndex: 3, u: 0.5, width: 0.8, height: 0),
            .init(element: .door, symbolID: "doorhinged", wallIndex: 0, u: 0.7, width: 0.8),
        ]
        let found = try #require(try run(single(items: items, ceiling: 2.6)).rooms.first)
        let room = found.extracted.room
        #expect(found.issues.isEmpty)
        let edited = try #require(room.openings.first { abs($0.height - 2.10) < 1e-9 })
        #expect(edited.sillHeight == 0)
        #expect(!found.unconfirmed.contains(.height(openingID: edited.id)))
        #expect(!found.unconfirmed.contains(.sill(openingID: edited.id)))
        let window = try #require(room.openings.first { $0.kind == .window })
        #expect(window.height == 1.2 && window.sillHeight == 1.0)
        #expect(found.unconfirmed.contains(.sill(openingID: window.id)))
        #expect(found.unconfirmed.contains(.height(openingID: window.id)))
        let toCeiling = room.openings.filter { abs($0.sillHeight + $0.height - 2.6) < 1e-9 }
        #expect(toCeiling.count == 2)
        for opening in toCeiling {
            #expect(!found.unconfirmed.contains(.height(openingID: opening.id)))
        }
        let unedited = try #require(room.openings.first { $0.kind == .door && abs($0.height - 2.04) < 1e-9 })
        #expect(unedited.sillHeight == 0)
        #expect(found.unconfirmed.contains(.height(openingID: unedited.id)))
        #expect(!found.unconfirmed.contains(.sill(openingID: unedited.id)))
        #expect(found.extracted.log.entries.contains { $0.subject == "defaults" && $0.message.hasPrefix("3 ") })
    }

    @Test func editedValuesAreFoundByInstanceID() throws {
        let hall = try found(try traps(), "Made-up Hall").extracted.room
        let window = try #require(hall.openings.first { $0.kind == .window })
        // The instance whose id the window names says 0.9; the decoy whose uid is that id says 0.3.
        #expect(window.sillHeight == 0.9 && window.height == 1.3)
    }

    @Test func aRoomThatCannotValidateIsFoundWithItsProblems() throws {
        let result = try traps()
        let laundry = try found(result, "Made-up Laundry")
        #expect(laundry.issues.count == 1)
        let issue = try #require(laundry.issues.first)
        let room = laundry.extracted.room
        let window = try #require(room.openings.first { $0.kind == .window })
        #expect(issue.path.hasSuffix("/height"))
        #expect(window.height == 1.4)  // no clamp
        #expect(laundry.extracted.log.warnings.contains { $0.message.hasPrefix("Does not validate yet") })
        for other in result.rooms where other.extracted.room.name != "Made-up Laundry" {
            #expect(other.issues.isEmpty, "\(other.extracted.room.name): \(other.issues)")
            #expect((try? other.extracted.room.validated()) != nil)
        }
    }

    @Test func theCeilingChain() throws {
        let own = try #require(try run(single(items: [], ceiling: 2.7, floorCeiling: 2.5)).rooms.first)
        #expect(own.extracted.room.ceilingHeight == 2.7 && !own.unconfirmed.contains(.ceiling))
        #expect(own.ceilingSource == "from the room")
        let floor = try #require(try run(single(items: [], ceiling: nil, floorCeiling: 2.5)).rooms.first)
        #expect(floor.extracted.room.ceilingHeight == 2.5 && floor.unconfirmed.contains(.ceiling))
        #expect(floor.extracted.room.walls.allSatisfy { $0.height == 2.5 })
        let none = try #require(try run(single(items: [], ceiling: nil)).rooms.first)
        #expect(none.extracted.room.ceilingHeight == 2.44 && none.unconfirmed.contains(.ceiling))
        #expect(none.extracted.log.entries.contains { $0.subject == "ceiling" && $0.message.contains("default") })
        let deck = try #require(try run(single(type: "Deck", items: [], ceiling: nil)).rooms.first)
        #expect(deck.extracted.room.ceilingHeight == 2.44 && !deck.unconfirmed.contains(.ceiling))
    }

    @Test func floorsAreNamedByFloorName() throws {
        let result = try traps()
        #expect(Set(result.rooms.map(\.floor)) == ["Made-up Floor", "Floor 2", "Made-up Upstairs"])
        #expect(result.log.entries.contains { $0.message.contains("floor type -52") })
    }

    @Test func everyFloorIsImported() throws {
        let result = try traps()
        #expect(result.rooms.filter { $0.floor == "Floor 2" }.map(\.extracted.room.name) == ["Made-up Studio"])
        #expect(
            result.rooms.filter { $0.floor == "Made-up Upstairs" }.map(\.extracted.room.name) == ["Made-up Bedroom"])
        #expect(result.rooms.filter { $0.floor == "Made-up Floor" }.count == 5)
    }

    @Test func twoRoomsOfOneNameAreNumbered() throws {
        let points = [Vec2(x: 0, z: 0), Vec2(x: 3, z: 0), Vec2(x: 3, z: 3), Vec2(x: 0, z: 3)]
        let export = SyntheticMagicPlanExport(floors: [
            .init(
                floorType: 0,
                rooms: [
                    .init(type: "Bedroom", origin: Vec2(x: 0, z: 0), points: points),
                    .init(type: "Bedroom", origin: Vec2(x: 5, z: 0), points: points),
                ])
        ])
        let rooms = try run(export).rooms.map(\.extracted.room)
        #expect(rooms.map(\.name) == ["Bedroom", "Bedroom 2"])
        #expect(rooms[0].id != rooms[1].id)
    }

    @Test func aSlightOverhangIsClamped() throws {
        let export = SyntheticMagicPlanExport(floors: [
            .init(
                floorType: 0,
                rooms: [
                    .init(
                        type: "Hall", origin: Vec2(x: 0, z: 0),
                        points: [
                            Vec2(x: 0, z: 0), Vec2(x: 0.356, z: 0), Vec2(x: 0.356, z: 0.5), Vec2(x: 2, z: 0.5),
                            Vec2(x: 2, z: 2), Vec2(x: 0, z: 2),
                        ], ceilingHeight: 2.5, items: [door(u: 0.5, width: 0.40)])
                ])
        ])
        let found = try #require(try run(export).rooms.first)
        let opening = try #require(found.extracted.room.opening("door-1"))
        #expect(isClose(opening.width, 0.356, within: 1e-9) && isClose(opening.offset, 0, within: 1e-9))
        #expect(found.extracted.log.warnings.contains { $0.message.contains("clamped") })
        let far = SyntheticMagicPlanExport(floors: [
            .init(
                floorType: 0,
                rooms: [
                    .init(
                        type: "Hall", origin: Vec2(x: 0, z: 0), points: export.floors[0].rooms[0].points,
                        ceilingHeight: 2.5, items: [door(u: 0.5, width: 0.6)])
                ])
        ])
        let dropped = try #require(try run(far).rooms.first)
        #expect(dropped.extracted.room.openings.isEmpty)
        #expect(dropped.extracted.log.warnings.contains { $0.message.contains("left out") })
    }

    @Test func openingsAreNumberedAroundTheValidatedRoom() throws {
        let items: [SyntheticMagicPlanExport.ItemSpec] = [
            .init(element: .window, symbolID: "windowhung", wallIndex: 2, u: 0.5, width: 1),
            door(wall: 1),
            .init(element: .window, symbolID: "windowfixed", wallIndex: 0, u: 0.5, width: 1),
        ]
        let room = try #require(try run(single(items: items)).rooms.first).extracted.room
        #expect(Set(room.openings.map(\.id)) == ["door-1", "window-1", "window-2"])
        let order = room.openings.map { opening in
            (room.walls.firstIndex { $0.id == opening.wallID } ?? 0, opening.offset)
        }
        #expect(zip(order, order.dropFirst()).allSatisfy { $0 < $1 })
        #expect(room.walls.map(\.id) == ["wall-1", "wall-2", "wall-3", "wall-4"])
    }

    @Test func theRoomHasNoNegativeCoordinate() throws {
        let room = try #require(try run(single(items: [], origin: Vec2(x: -7, z: 2))).rooms.first).extracted.room
        #expect(room.outline.map(\.x).min() == 0 && room.outline.map(\.z).min() == 0)
        let world = try #require(room.provenance.worldFromRoom)
        #expect(world[12] == -7 && world[13] == 0 && world[14] == 2)
        #expect(room.provenance.notes == "Imported from MagicPlan plan.xml, Floor 1.")
    }

    /// Instance ids are per floor: the same `W-1-1` on two floors carries each floor's own values (the review's M1).
    @Test func instanceIDsAreLookedUpPerFloor() throws {
        let points = [Vec2(x: 0, z: 0), Vec2(x: 4, z: 0), Vec2(x: 4, z: 3), Vec2(x: 0, z: 3)]
        func floor(_ type: Int, height: Double) -> SyntheticMagicPlanExport.FloorSpec {
            .init(
                floorType: type,
                rooms: [
                    .init(
                        type: "Bedroom", origin: Vec2(x: 0, z: 0), points: points, ceilingHeight: 2.6,
                        items: [
                            .init(
                                element: .door, symbolID: "doorhinged", wallIndex: 0, u: 0.5, width: 0.8,
                                height: height, instanceID: "W-1-1")
                        ])
                ])
        }
        let rooms = try run(SyntheticMagicPlanExport(floors: [floor(0, height: 2.0), floor(1, height: 2.2)])).rooms
        #expect(rooms.map { $0.extracted.room.opening("door-1")?.height } == [2.0, 2.2])
    }

    @Test func aFolderWithoutAPlanIsRefused() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(throws: MagicPlanImportError.missing("The folder holds no plan.xml.")) {
            try importer.importPlan(at: folder)
        }
    }
}

private func isClose(_ a: Double, _ b: Double, within tolerance: Double = 1e-9) -> Bool {
    abs(a - b) <= tolerance
}

private func isClose(_ a: Vec2, _ b: Vec2, within tolerance: Double = 1e-9) -> Bool {
    a.distance(to: b) <= tolerance
}
