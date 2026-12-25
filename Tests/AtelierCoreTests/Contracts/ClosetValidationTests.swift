import Foundation
import Testing

@testable import AtelierCore

/// A room's closets checked against its outline and openings (decision 1311).
struct ClosetValidationTests {
    private let tolerance = RuleConstants.standard.containmentTolerance

    /// The hall with door-6 and door-7 (and any others named) made closet doors, and these closets.
    private func hall(_ closets: [Closet]?, closetDoors: Set<String> = ["door-6", "door-7"]) -> Room {
        var room = ClosetSamples.hall()
        for index in room.openings.indices where closetDoors.contains(room.openings[index].id) {
            room.openings[index].kind = .closetDoor
            room.openings[index].swing = DoorSwing(style: .sliding)
        }
        room.closets = closets
        return room
    }

    private func closet(_ outline: [Vec2], id: String = "closet-1", openingIDs: [String]) -> Closet {
        Closet(id: id, outline: outline, ceilingHeight: 2.44, openingIDs: openingIDs)
    }

    /// A box behind wall-2 from `x` to `x + 2`, between `top` and `bottom` along z.
    private func box(x: Double = 6.12, top: Double = 0, bottom: Double = 3) -> [Vec2] {
        [Vec2(x: x, z: top), Vec2(x: x + 2, z: top), Vec2(x: x + 2, z: bottom), Vec2(x: x, z: bottom)]
    }

    /// The closet issues' paths, in order.
    private func closetPaths(_ room: Room) -> [String] {
        room.normalized().issues.map(\.path).filter { $0.hasPrefix("/closets") }
    }

    @Test func theHallClosetValidates() throws {
        let room = try hall([ClosetSamples.hallCloset()]).validated()
        let found = try #require(room.closets?.first)
        #expect(found.outline.count == 4)
        #expect(found.polygon.isCounterclockwiseFromAbove)
        #expect(found.openingIDs == ["door-6", "door-7"])
        #expect(room.schemaVersion == 10)
        #expect(ClosetSamples.hallWithCloset() == room)
    }

    @Test func duplicateAndBorrowedIDsAreReported() {
        let upper = closet(box(top: 1.5), openingIDs: ["door-6"])
        let lower = closet(box(bottom: 1.5), id: "closet-2", openingIDs: ["door-7"])
        #expect(closetPaths(hall([upper, lower])) == [])
        #expect(
            closetPaths(
                hall(
                    [upper, lower].map {
                        var c = $0
                        c.id = "closet-1"
                        return c
                    })) == ["/closets/1/id"])
        for borrowed in ["door-1", "wall-2"] {
            var named = upper
            named.id = borrowed
            #expect(closetPaths(hall([named, lower])) == ["/closets/0/id"], "\(borrowed)")
        }
        var room = hall([closet(box(top: 1.5), id: "hearth-1", openingIDs: ["door-6"])])
        room.fixedFeatures = [
            FixedFeature(
                id: "hearth-1", kind: .fireplace,
                footprint: OrientedBox(center: Vec2(x: 3, z: 2.8), width: 1.2, depth: 0.4, yawDegrees: 180),
                height: 1.1, blocksFloor: true)
        ]
        #expect(closetPaths(room) == ["/closets/0/id"])
    }

    @Test func emptyOpeningIDsIsReported() {
        #expect(closetPaths(hall([closet(box(), openingIDs: [])])) == ["/closets/0/openingIDs"])
    }

    @Test func anUnknownOpeningIsReported() {
        #expect(closetPaths(hall([closet(box(), openingIDs: ["door-6", "door-9"])])) == ["/closets/0/openingIDs/1"])
    }

    @Test func aWindowIsReported() {
        var room = hall([closet(box(), openingIDs: ["door-6", "door-7"])], closetDoors: ["door-6"])
        room.openings[2].kind = .window
        room.openings[2].sillHeight = 0.9
        room.openings[2].height = 1.0
        #expect(closetPaths(room) == ["/closets/0/openingIDs/1"])
    }

    @Test func aDoorIsReported() {
        let room = hall([closet(box(), openingIDs: ["door-6", "door-7"])], closetDoors: ["door-6"])
        #expect(closetPaths(room) == ["/closets/0/openingIDs/1"])
    }

    @Test func anOpeningNamedByTwoClosetsIsReported() {
        let upper = closet(box(top: 1.5), id: "closet-1", openingIDs: ["door-6"])
        let lower = closet(box(bottom: 1.5), id: "closet-2", openingIDs: ["door-7", "door-6"])
        #expect(closetPaths(hall([upper, lower])) == ["/closets/1/openingIDs/1"])
    }

    @Test func aClosetOnTheWrongWallIsReported() {
        let room = hall(
            [closet(box(), openingIDs: ["door-6", "door-1"])], closetDoors: ["door-1", "door-6", "door-7"])
        let issues = room.normalized().issues.filter { $0.path.hasPrefix("/closets") }
        #expect(issues.map(\.path) == ["/closets/0/openingIDs/1"])
        #expect(issues.first?.problem.contains("door-1") == true)
    }

    @Test func aClosetTooFarBehindItsWallIsReported() {
        #expect(
            closetPaths(hall([closet(box(x: 6.70), openingIDs: ["door-6", "door-7"])])) == [
                "/closets/0/openingIDs/0", "/closets/0/openingIDs/1",
            ])
        #expect(closetPaths(hall([closet(box(x: 6.60), openingIDs: ["door-6", "door-7"])])) == [])
    }

    @Test func aDoorWiderThanTheFacingEdgeIsReported() {
        // door-6 runs from z = 1.6 to 2.8; the closet's facing edge stops at 2.5.
        #expect(
            closetPaths(hall([closet(box(top: 1.5, bottom: 2.5), openingIDs: ["door-6"])])) == [
                "/closets/0/openingIDs/0"
            ])
    }

    /// An importer rounds outlines to 0.1 mm, so a door as wide as its closet may end a hair past the corner: up to the
    /// containment tolerance is allowed, and the closet still reads as a room with its door cut to the edge.
    @Test(arguments: [(0.0, true), (0.0001, true), (0.02, false)])
    func aDoorAsWideAsTheClosetMayEndAHairPastItsCorner(past: Double, isAccepted: Bool) throws {
        // door-6 runs from z = 1.6 to 2.8.
        for ends in [(top: 1.6, bottom: 2.8 - past), (top: 1.6 + past, bottom: 2.8)] {
            let room = hall([closet(box(top: ends.top, bottom: ends.bottom), openingIDs: ["door-6"])])
            #expect(closetPaths(room) == (isAccepted ? [] : ["/closets/0/openingIDs/0"]), "\(ends)")
            guard isAccepted else { continue }
            let valid = try room.validated()
            let inside = try #require(valid.closets?.first?.asRoom(in: valid), "\(ends)")
            let door = try #require(inside.opening("door-6"))
            #expect(abs(door.width - (1.2 - past)) < 1e-9)
            #expect(try PreparedRoom(valid).closets.map(\.closetID) == ["closet-1"])
        }
    }

    @Test func aClosetReachingIntoTheRoomIsReported() {
        // A five-sided closet through door-6 whose corner at z = 0.5 pokes through wall-2 into the hall.
        func poking(by depth: Double) -> Room {
            hall([
                closet(
                    [
                        Vec2(x: 6.12, z: 1.5), Vec2(x: 6.12, z: 3), Vec2(x: 8.12, z: 3), Vec2(x: 8.12, z: 0.5),
                        Vec2(x: 6 - depth, z: 0.5),
                    ], openingIDs: ["door-6"])
            ])
        }
        #expect(closetPaths(poking(by: 3 * tolerance)) == ["/closets/0/outline"])
        #expect(closetPaths(poking(by: tolerance / 2)) == [])
    }

    @Test func twoOverlappingClosetsAreReported() {
        let upper = closet(box(top: 1.5), id: "closet-1", openingIDs: ["door-6"])
        let lower = closet(box(bottom: 1.6), id: "closet-2", openingIDs: ["door-7"])
        #expect(closetPaths(hall([upper, lower])) == ["/closets/1/outline"])
        // The same closet twice, with no vertex of either strictly inside the other.
        let again = closet(box(top: 1.5), id: "closet-2", openingIDs: ["door-7"])
        #expect(closetPaths(hall([upper, again])).contains("/closets/1/outline"))
    }

    @Test func normalizesAClockwiseLShapedCloset() throws {
        let clockwise = [
            Vec2(x: 6.12, z: 0), Vec2(x: 8.12, z: 0), Vec2(x: 8.12, z: 1.5), Vec2(x: 7.12, z: 1.5),
            Vec2(x: 7.12, z: 1.5), Vec2(x: 7.12, z: 3), Vec2(x: 6.12, z: 3),
        ]
        #expect(!Polygon(vertices: clockwise).normalized().vertices.isEmpty)
        #expect(Polygon(vertices: clockwise).signedArea > 0)
        let room = try hall([closet(clockwise, openingIDs: ["door-6", "door-7"])]).validated()
        let found = try #require(room.closets?.first)
        #expect(found.outline.count == 6)
        #expect(found.polygon.isCounterclockwiseFromAbove)
        #expect(found.outline.first == Vec2(x: 6.12, z: 0))
    }

    @Test func aCeilingOutOfRangeIsReported() {
        for height in [0, 10.5] {
            var bad = ClosetSamples.hallCloset()
            bad.ceilingHeight = height
            #expect(closetPaths(hall([bad])) == ["/closets/0/ceilingHeight"], "\(height)")
        }
    }

    // MARK: - A ceiling below a door's top (decision 1430)

    /// The hall whose closet's ceiling is `height`, as a room stored before the check holds it.
    private func storedHall(closetCeiling height: Double) throws -> Room {
        var room = ClosetSamples.hallWithCloset()
        room.closets?[0].ceilingHeight = height
        return try room.validated()
    }

    /// `answer`'s issues when it leaves the room invalid.
    private func issues(answering answer: RoomAnswer, in room: Room) -> [ValidationIssue] {
        do {
            _ = try room.answering(answer)
            Issue.record("The answer was accepted.")
            return []
        } catch {
            guard case .invalid(let issues) = error else {
                Issue.record("Expected .invalid, got \(error)")
                return []
            }
            return issues
        }
    }

    @Test func addingAClosetLowerThanItsDoorIsRefusedByTheAnswer() {
        var low = ClosetSamples.hallCloset()
        low.ceilingHeight = 1.93
        let expected = ValidationIssue(
            path: "/closets/0/ceilingHeight",
            problem: "is 1.93 m, below the top of opening 'door-6' (2.03 m); a closet's ceiling is at least as high as "
                + "its doors")
        // One issue, though both doors are too tall.
        #expect(issues(answering: .addCloset(low, door: nil), in: ClosetSamples.hall()) == [expected])
        // A door added with the closet counts too.
        var bare = ClosetSamples.hall()
        bare.openings.removeAll { $0.id != "door-1" }
        low.openingIDs = []
        let door = NewClosetDoor(wallID: "wall-2", offset: 1, width: 0.8, height: 2.0)
        let added = issues(answering: .addCloset(low, door: door), in: bare)
        #expect(added.map(\.path) == ["/closets/0/ceilingHeight"])
        #expect(added.first?.problem.contains("'closetDoor-1' (2.00 m)") == true)
    }

    @Test func loweringAClosetsCeilingUnderItsDoorIsRefusedByTheAnswer() {
        var low = ClosetSamples.hallCloset()
        low.ceilingHeight = 1.93
        let found = issues(answering: .setCloset(low), in: ClosetSamples.hallWithCloset())
        #expect(found.map(\.path) == ["/closets/0/ceilingHeight"])
        #expect(found.first?.problem.contains("below the top of opening 'door-6'") == true)
    }

    @Test func aClosetCeilingAtItsDoorsTopIsAccepted() throws {
        let hall = ClosetSamples.hallWithCloset()
        let door = try #require(hall.opening("door-6"))
        var closet = ClosetSamples.hallCloset()
        closet.ceilingHeight = door.sillHeight + door.height
        #expect(closet.openingAboveCeiling(in: hall) == nil)
        #expect(try hall.answering(.setCloset(closet)).closet("closet-1")?.ceilingHeight == 2.03)
        #expect(try ClosetSamples.hall().answering(.addCloset(closet, door: nil)).closets?.count == 1)
        closet.ceilingHeight = 2.02
        #expect(closet.openingAboveCeiling(in: hall)?.id == "door-6")
    }

    @Test func aStoredLowClosetDecodesValidatesAndLoads() throws {
        let room = try storedHall(closetCeiling: 1.93)
        #expect(room.normalized().issues == [])
        let decoded = try ContractCoding.decoder.decode(Room.self, from: ContractCoding.encoder.encode(room))
        #expect(try decoded.validated() == room)

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = try ProjectStore.create(
            at: directory.appendingPathComponent("Hall.atelier"), name: "Hall", room: room)
        #expect(try store.room() == room)

        // An answer about something else is saved with the closet as it was; a higher ceiling then corrects it.
        func answer(_ answer: RoomAnswer) throws -> Room {
            let current = try store.room()
            try store.replaceRoom(
                with: try current.answering(answer), expecting: current,
                recording: HistoryEntry(timestamp: Samples.date, variant: "main", roomAnswer: answer, actor: .user))
            return try store.room()
        }
        #expect(try answer(.confirmWall(wallID: "wall-1")).closets == room.closets)
        var raised = try #require(room.closet("closet-1"))
        raised.ceilingHeight = 2.3
        #expect(try answer(.setCloset(raised)).closet("closet-1")?.ceilingHeight == 2.3)
        #expect(try store.history().count == 2)
    }

    @Test func anotherClosetsLowCeilingDoesNotRefuseAnAnswer() throws {
        var room = hall([
            closet(box(top: 1.5), openingIDs: ["door-6"]),
            closet(box(bottom: 1.5), id: "closet-2", openingIDs: ["door-7"]),
        ])
        room.closets?[0].ceilingHeight = 1.93
        room = try room.validated()
        var second = try #require(room.closet("closet-2"))
        second.ceilingHeight = 2.3
        #expect(try room.answering(.setCloset(second)).closet("closet-2")?.ceilingHeight == 2.3)
        second.ceilingHeight = 1.9
        #expect(issues(answering: .setCloset(second), in: room).map(\.path) == ["/closets/1/ceilingHeight"])
    }

    @Test func aMainEntryIntoAClosetIsReported() {
        var room = hall([ClosetSamples.hallCloset()], closetDoors: ["door-7"])
        for index in room.openings.indices where room.openings[index].id != "door-7" {
            room.openings[index].kind = .passage
        }
        #expect(room.normalized().issues == [])
        room.mainEntryID = "door-6"
        let issues = room.normalized().issues
        #expect(issues.map(\.path) == ["/mainEntryID"])
        #expect(issues.first?.problem.contains("closet-1") == true)
        // The other passage leads out of the room.
        room.mainEntryID = "door-1"
        #expect(room.normalized().issues == [])
    }

    @Test func anEmptyClosetListBecomesNil() throws {
        let room = try hall([]).validated()
        #expect(room.closets == nil)
        #expect(room.schemaVersion < 10)
        #expect(room.schemaVersion == hall(nil).normalized().room.schemaVersion)
        #expect(Room.schemaVersion(forPeak: nil, surfaces: nil, openings: [], closets: []) == 1)
    }

    @Test(arguments: FixtureCatalog(root: fixturesRoot).rooms())
    func fixturesStillValidate(name: String) throws {
        let room = try FixtureCatalog(root: fixturesRoot).room(name).validated()
        #expect(room.closets?.count == (name.hasPrefix("bedroom-closet") ? 2 : nil))
    }
}
