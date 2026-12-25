import Testing

@testable import AtelierCore

struct RoomValidationTests {
    private let square = [Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 4, z: 4), Vec2(x: 4, z: 0)]

    private func door(on wallID: String, offset: Double, width: Double = 0.9, id: String = "door-1") -> Opening {
        Opening(
            id: id, kind: .door, wallID: wallID, offset: offset, width: width, sillHeight: 0, height: 2.03,
            swing: DoorSwing(style: .hinged, hinge: .nearStart, direction: .inward))
    }

    private func issues(_ room: Room) -> [ValidationIssue] {
        do {
            _ = try room.validated()
            return []
        } catch {
            return error.issues
        }
    }

    // MARK: Review Focus 3 — outlines

    @Test func clockwiseOutlineIsNormalized() throws {
        let clockwise = Array(square.reversed())
        let room = makeRoom(outline: clockwise, openings: [door(on: "wall-2", offset: 0.5)])
        let doorSpanBefore = try #require(room.openings[0].segment(in: room))

        let valid = try room.validated()
        #expect(valid.outlinePolygon.isCounterclockwiseFromAbove)
        #expect(valid.walls.count == 4)
        for (wall, edge) in zip(valid.walls, valid.outlinePolygon.edges) {
            #expect(wall.start == edge.a && wall.end == edge.b)
        }
        let doorSpanAfter = try #require(valid.openings[0].segment(in: valid))
        #expect(Set([doorSpanAfter.a, doorSpanAfter.b]).count == 2)
        #expect(
            isClose(doorSpanAfter.midpoint, doorSpanBefore.midpoint)
                && isClose(doorSpanAfter.length, doorSpanBefore.length))
        #expect(valid.openings[0].swing?.hinge == .nearEnd)
    }

    /// A door flush with the far end of its wall, its end a rounding error past it, still validates when the outline
    /// is reversed: its new offset is zero, not a hair below (decision 706).
    @Test func reversingAnOpeningFlushWithItsWallsEndLeavesNoNegativeOffset() throws {
        let clockwise = Array(square.reversed())
        let offset = 3.1000000000000005
        #expect(4 - offset - 0.9 < 0)
        let room = makeRoom(outline: clockwise, openings: [door(on: "wall-2", offset: offset)])
        let valid = try room.validated()
        #expect(valid.openings[0].offset == 0)
        #expect(isClose(valid.openings[0].width, 0.9))
    }

    @Test func repeatedClosingVertexIsDropped() throws {
        var room = makeRoom(outline: square)
        room.outline.append(square[0])
        let valid = try room.validated()
        #expect(valid.outline == square)
        #expect(valid.walls.map(\.id) == ["wall-1", "wall-2", "wall-3", "wall-4"])
    }

    @Test func collinearVertexIsDroppedAndItsWallsMerged() throws {
        // wall-2 and wall-3 both run along z = 4; the door sits on the second piece.
        let outline = [Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 1.5, z: 4), Vec2(x: 4, z: 4), Vec2(x: 4, z: 0)]
        let room = makeRoom(outline: outline, openings: [door(on: "wall-3", offset: 0.5)])
        let valid = try room.validated()
        #expect(valid.outline == square)
        #expect(valid.walls.map(\.id) == ["wall-1", "wall-2", "wall-4", "wall-5"])
        #expect(valid.openings[0].wallID == "wall-2")
        #expect(isClose(valid.openings[0].offset, 2.0))
    }

    @Test func fewerThanThreeVerticesIsRejected() {
        let found = issues(makeRoom(outline: [Vec2(x: 0, z: 0), Vec2(x: 4, z: 0)]))
        #expect(found.contains { $0.path == "/outline" && $0.problem.contains("fewer than three") })
    }

    @Test func threeCollinearVerticesAreRejected() {
        let found = issues(makeRoom(outline: [Vec2(x: 0, z: 0), Vec2(x: 2, z: 0), Vec2(x: 4, z: 0)]))
        #expect(found.contains { $0.path == "/outline" && $0.problem.contains("fewer than three") })
    }

    @Test func selfIntersectingOutlineIsRejected() {
        let bowTie = [Vec2(x: 0, z: 0), Vec2(x: 4, z: 4), Vec2(x: 4, z: 0), Vec2(x: 0, z: 4)]
        let found = issues(makeRoom(outline: bowTie))
        #expect(found.contains { $0.path == "/outline" && $0.problem.contains("self-intersecting") })
    }

    @Test func nonFiniteOutlineVertexIsRejected() {
        var outline = square
        outline[2] = Vec2(x: .nan, z: 4)
        let found = issues(makeRoom(outline: outline))
        #expect(found.contains { $0.path == "/outline/2" && $0.problem.contains("not finite") })
    }

    // MARK: Review Focus 4 — openings

    @Test func openingPastTheEndOfItsWallIsRejected() {
        let found = issues(makeRoom(outline: square, openings: [door(on: "wall-2", offset: 3.5)]))
        #expect(found.contains { $0.path == "/openings/0" && $0.problem.contains("past the end of wall 'wall-2'") })
    }

    @Test func overlappingOpeningsOnOneWallAreRejected() {
        let openings = [door(on: "wall-2", offset: 0.5), door(on: "wall-2", offset: 1.0, id: "door-2")]
        let found = issues(makeRoom(outline: square, openings: openings))
        #expect(found.contains { $0.path == "/openings/1" && $0.problem.contains("overlaps opening 'door-1'") })
    }

    @Test func openingOnAnUnknownWallIsRejected() {
        let found = issues(makeRoom(outline: square, openings: [door(on: "wall-9", offset: 0.5)]))
        #expect(found.contains { $0.path == "/openings/0/wallID" && $0.problem.contains("unknown wall 'wall-9'") })
    }

    @Test func swingOnAWindowIsRejected() {
        let window = Opening(
            id: "window-1", kind: .window, wallID: "wall-1", offset: 1, width: 1, sillHeight: 0.8, height: 1.2,
            swing: DoorSwing(style: .hinged, hinge: .nearStart, direction: .inward))
        let found = issues(makeRoom(outline: square, openings: [window]))
        #expect(found.contains { $0.path == "/openings/0/swing" })
    }

    // MARK: Walls, features and reporting

    /// A wall shorter than the tolerance keeps its own outline edge, though both its ends lie within the tolerance of
    /// its neighbors' (decision 1684), whichever way round it is written and whatever the order of the walls.
    @Test(arguments: [false, true])
    func aStepShorterThanTheToleranceKeepsItsWall(reversed: Bool) throws {
        let outline = [
            Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 2, z: 4), Vec2(x: 2, z: 3.992), Vec2(x: 5, z: 3.992),
            Vec2(x: 5, z: 0),
        ]
        var room = makeRoom(outline: outline)
        if reversed {
            room.walls = room.walls.reversed().map {
                Wall(id: $0.id, start: $0.end, end: $0.start, height: $0.height, origin: $0.origin)
            }
        }
        let validated = try room.validated()
        #expect(validated.walls.count == 6)
        #expect(Set(validated.walls.map(\.id)) == Set(room.walls.map(\.id)))
        let step = try #require(validated.walls.first { $0.length < 0.01 })
        #expect(step.id == room.walls.first { $0.length < 0.01 }?.id)
    }

    @Test func wallThatIsNotOnTheOutlineIsRejected() {
        var room = makeRoom(outline: square)
        room.walls.append(Wall(id: "wall-5", start: Vec2(x: 1, z: 1), end: Vec2(x: 2, z: 1), height: 2.44))
        let found = issues(room)
        #expect(found.contains { $0.path == "/walls/4" && $0.problem.contains("does not run along") })
    }

    @Test func outlineEdgeWithoutAWallIsRejected() {
        var room = makeRoom(outline: square)
        room.walls.removeLast()
        let found = issues(room)
        #expect(found.contains { $0.path == "/walls" && $0.problem.contains("no wall") })
    }

    @Test func featureOutsideTheRoomIsRejected() {
        let feature = FixedFeature(
            id: "column-1", kind: .column,
            footprint: OrientedBox(center: Vec2(x: 5, z: 2), width: 0.4, depth: 0.4, yawDegrees: 0), height: 2.44,
            blocksFloor: true)
        let found = issues(makeRoom(outline: square, fixedFeatures: [feature]))
        #expect(found.contains { $0.path == "/fixedFeatures/0/footprint" && $0.problem.contains("outside") })
    }

    @Test func fireplaceFacingAWallIsReported() {
        // Against wall-2 (z = 4) but turned so its front faces that wall.
        let fireplace = FixedFeature(
            id: "fireplace-1", kind: .fireplace,
            footprint: OrientedBox(center: Vec2(x: 2, z: 3.75), width: 1.5, depth: 0.5, yawDegrees: 0), height: 1.2,
            blocksFloor: true)
        let found = issues(makeRoom(outline: square, fixedFeatures: [fireplace]))
        #expect(
            found.contains { $0.path == "/fixedFeatures/0/footprint/yawDegrees" && $0.problem.contains("faces a wall") }
        )
        var turned = fireplace
        turned.footprint.yawDegrees = 180
        #expect(issues(makeRoom(outline: square, fixedFeatures: [turned])).isEmpty)
    }

    @Test func featureYawOutsideZeroTo360IsReported() {
        let feature = FixedFeature(
            id: "column-1", kind: .column,
            footprint: OrientedBox(center: Vec2(x: 2, z: 2), width: 0.4, depth: 0.4, yawDegrees: 360), height: 2.44,
            blocksFloor: true)
        let found = issues(makeRoom(outline: square, fixedFeatures: [feature]))
        #expect(found.map(\.path) == ["/fixedFeatures/0/footprint/yawDegrees"])
    }

    @Test func everyIssueIsReportedNotOnlyTheFirst() {
        var room = makeRoom(
            outline: square, openings: [door(on: "wall-9", offset: 0.5), door(on: "wall-1", offset: 3.9, id: "door-2")])
        room.ceilingHeight = -1
        let found = issues(room)
        #expect(Set(found.map(\.path)) == ["/ceilingHeight", "/openings/0/wallID", "/openings/1"])
    }

    @Test func validationErrorDescriptionListsEveryIssue() {
        let error = ValidationError(issues: [
            ValidationIssue(path: "/outline", problem: "is self-intersecting"),
            ValidationIssue(path: "/ceilingHeight", problem: "must be greater than zero"),
        ])
        #expect(error.description.contains("/outline: is self-intersecting"))
        #expect(error.description.contains("/ceilingHeight: must be greater than zero"))
    }

    // MARK: Main entry (final review, finding 10)

    private func roomWithTwoEntries(mainEntryID: String?) -> Room {
        var room = makeRoom(
            outline: square,
            openings: [
                door(on: "wall-4", offset: 0.5),
                Opening(
                    id: "passage-1", kind: .passage, wallID: "wall-1", offset: 1.0, width: 1.0, sillHeight: 0,
                    height: 2.1, swing: nil),
                Opening(
                    id: "window-1", kind: .window, wallID: "wall-2", offset: 1.0, width: 1.2, sillHeight: 0.8,
                    height: 1.2, swing: nil),
            ])
        room.mainEntryID = mainEntryID
        return room
    }

    @Test func mainEntryNamesTheEntryPeopleComeInBy() throws {
        let room = try roomWithTwoEntries(mainEntryID: "passage-1").validated()
        #expect(room.mainEntryID == "passage-1")
        #expect(RuleContext(room: room, layout: makeLayout(roomID: room.id)).mainEntry?.id == "passage-1")
        let unnamed = try roomWithTwoEntries(mainEntryID: nil).validated()
        #expect(RuleContext(room: unnamed, layout: makeLayout(roomID: unnamed.id)).mainEntry?.id == "door-1")
    }

    @Test(arguments: ["window-1", "door-9"])
    func mainEntryMustNameADoorOrPassage(id: String) {
        let found = issues(roomWithTwoEntries(mainEntryID: id))
        #expect(found.map(\.path) == ["/mainEntryID"], "\(found)")
    }

    @Test func mainEntryIsOptionalInTheFile() throws {
        let room = roomWithTwoEntries(mainEntryID: "passage-1")
        let data = try ContractCoding.encoder.encode(room)
        #expect(try ContractCoding.decoder.decode(Room.self, from: data) == room)
        let without = try ContractCoding.encoder.encode(roomWithTwoEntries(mainEntryID: nil))
        #expect(!String(decoding: without, as: UTF8.self).contains("mainEntryID"))
        #expect(try ContractCoding.decoder.decode(Room.self, from: without).mainEntryID == nil)
    }
}
