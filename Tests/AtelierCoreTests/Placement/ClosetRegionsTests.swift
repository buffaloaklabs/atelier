import Foundation
import Testing

@testable import AtelierCore

/// Where an item stands, in the room or in one of its closets, and a closet read as a small room (decision 1314).
struct ClosetRegionsTests {
    private func hallLayout(_ items: [PlacedItem], zones: [Zone] = []) -> Layout {
        makeLayout(items: items, zones: zones, roomID: "hall")
    }

    private func issues(_ layout: Layout, in room: Room) -> [ValidationIssue] {
        do {
            _ = try layout.validated(in: room)
            return []
        } catch {
            return error.issues
        }
    }

    // MARK: - Where an item stands

    @Test func anItemsRegionIsWhereItsCenterIs() {
        let room = ClosetSamples.hallWithCloset()
        #expect(ClosetRegions.closetID(of: ClosetSamples.dresser(at: Vec2(x: 7.6, z: 1.5)), in: room) == "closet-1")
        #expect(ClosetRegions.closetID(of: ClosetSamples.dresser(at: Vec2(x: 3, z: 1.5)), in: room) == nil)
    }

    @Test func anItemInTheWallIsARoomItem() {
        let room = ClosetSamples.hallWithCloset()
        #expect(ClosetRegions.closetID(of: ClosetSamples.dresser(at: Vec2(x: 6.06, z: 1.5)), in: room) == nil)
    }

    @Test func splitWithNoClosetItemReturnsTheLayoutItself() throws {
        let catalog = try FixtureCatalog()
        var checked = 0
        for roomName in catalog.rooms() {
            let room = try catalog.room(roomName).validated()
            for variant in catalog.layouts(forRoom: roomName) {
                let layout = try catalog.layout(room: roomName, variant: variant)
                let split = ClosetRegions.split(layout, in: room)
                // The two fixture layouts with an item in a closet (decisions 1319 and 1812).
                if ["dresser-in-walk-in", "dresser-on-shelves"].contains(variant) {
                    #expect(split.closets.map(\.closetID) == ["closet-2"])
                    #expect(split.closets.flatMap(\.items).map(\.id) == ["dresser-2"])
                    continue
                }
                #expect(split.room == layout, "\(roomName)/\(variant)")
                #expect(split.closets.isEmpty, "\(roomName)/\(variant)")
                #expect(ClosetRegions.closetItems(of: layout, in: room).isEmpty)
                checked += 1
            }
        }
        #expect(checked > 0)

        // A room with a closet and no item in it: the layout itself, too.
        let layout = hallLayout([makeItem(id: "chair-1", position: Vec2(x: 2, z: 1.5))])
        let split = ClosetRegions.split(layout, in: ClosetSamples.hallWithCloset())
        #expect(split.room == layout)
        #expect(split.closets.isEmpty)
    }

    @Test func splitAndRejoinKeepEveryItem() {
        let room = ClosetSamples.hallWithCloset()
        let chair = makeItem(id: "chair-1", position: Vec2(x: 2, z: 1.5))
        let dresser = ClosetSamples.dresser(at: Vec2(x: 7.6, z: 1.5))
        let table = makeItem(id: "table-1", kind: .sideTable, width: 0.5, depth: 0.5, position: Vec2(x: 4, z: 1))
        let layout = hallLayout([chair, dresser, table], zones: [Zone(id: "zone-1", purpose: .reading)])

        let split = ClosetRegions.split(layout, in: room)
        #expect(split.room.items == [chair, table])
        #expect(split.room.zones == layout.zones)
        #expect(split.closets == [ClosetRegions.ClosetItems(closetID: "closet-1", items: [dresser])])

        let closetItems = ClosetRegions.closetItems(of: layout, in: room)
        #expect(closetItems == [dresser])
        let rejoined = ClosetRegions.rejoin(split.room, closetItems)
        #expect(rejoined.items.count == 3)
        #expect(Set(rejoined.items.map(\.id)) == Set(layout.items.map(\.id)))
        #expect(rejoined.items == [chair, table, dresser])
        #expect(ClosetRegions.rejoin(layout, []) == layout)
    }

    // MARK: - Zones

    @Test func aClosetItemMayHaveNoZone() {
        let room = ClosetSamples.hallWithCloset()
        var dresser = ClosetSamples.dresser(at: Vec2(x: 7.6, z: 1.5))
        let zone = Zone(id: "zone-1", purpose: .sleeping)
        #expect(issues(hallLayout([dresser], zones: [zone]), in: room).isEmpty)

        dresser.zoneID = "zone-1"
        let found = issues(hallLayout([dresser], zones: [zone]), in: room)
        #expect(
            found == [
                ValidationIssue(
                    path: "/items/0/zoneID",
                    problem: "stands in closet 'closet-1'; an item in a closet belongs to no zone")
            ])

        // In the room, the same item may name the zone.
        var inRoom = ClosetSamples.dresser(at: Vec2(x: 3, z: 1.5))
        inRoom.zoneID = "zone-1"
        #expect(issues(hallLayout([inRoom], zones: [zone]), in: room).isEmpty)
    }

    @Test func aZonesFocalPointMayNotStandInACloset() {
        let room = ClosetSamples.hallWithCloset()
        let dresser = ClosetSamples.dresser(at: Vec2(x: 7.6, z: 1.5))
        let zone = Zone(id: "zone-1", purpose: .sleeping, focalPoint: .item(id: "dresser-9"))
        #expect(
            issues(hallLayout([dresser], zones: [zone]), in: room) == [
                ValidationIssue(
                    path: "/zones/0/focalPoint", problem: "names 'dresser-9', which stands in closet 'closet-1'")
            ])

        let inRoom = ClosetSamples.dresser(at: Vec2(x: 3, z: 1.5))
        #expect(issues(hallLayout([inRoom], zones: [zone]), in: room).isEmpty)
    }

    // MARK: - The closet as a room

    /// `closet-1` of `hall` as a room.
    private func closetRoom(of hall: Room) throws -> Room {
        let closet = try #require(hall.closet("closet-1"))
        return try #require(closet.asRoom(in: hall))
    }

    @Test func theHallClosetAsARoom() throws {
        let hall = ClosetSamples.hallWithCloset()
        let closet = try #require(hall.closet("closet-1"))
        let room = try #require(closet.asRoom(in: hall))

        #expect(try room.validated() == room)
        #expect(Set(room.outline) == Set(closet.outline))
        #expect(room.ceilingHeight == closet.ceilingHeight)
        #expect(room.ceilingHeight == 2.44)
        #expect(room.walls.map(\.id) == (1...4).map { "closet-1-wall-\($0)" })
        #expect(room.fixedFeatures.isEmpty)
        #expect(room.roomType == .other)
        #expect(room.closets == nil)
        #expect(room.openings.map(\.id) == ["door-6", "door-7"])
        for opening in room.openings {
            let original = try #require(hall.opening(opening.id))
            #expect(opening.kind == .door)
            #expect(opening.width == original.width)
            #expect(opening.sillHeight == original.sillHeight)
            #expect(opening.height == original.height)
            #expect(opening.swing == original.swing)
            let span = try #require(opening.segment(in: room))
            let originalSpan = try #require(original.segment(in: hall))
            #expect(abs(span.midpoint.z - originalSpan.midpoint.z) < 1e-6)
            #expect(abs(span.a.x - 6.12) < 1e-9)
            #expect(abs(span.b.x - 6.12) < 1e-9)
        }
    }

    @Test func theCeilingIsTheClosetsOwn() throws {
        var hall = ClosetSamples.hall()
        for index in hall.openings.indices where ["door-6", "door-7"].contains(hall.openings[index].id) {
            hall.openings[index].kind = .closetDoor
            hall.openings[index].swing = DoorSwing(style: .sliding)
        }
        var closet = ClosetSamples.hallCloset()
        closet.ceilingHeight = 2.4
        hall.closets = [closet]
        hall = try hall.validated()
        let room = try closetRoom(of: hall)
        #expect(room.ceilingHeight == 2.4)
        #expect(room.walls.allSatisfy { $0.height == 2.4 })
    }

    @Test func aPassageStaysAPassage() throws {
        var hall = ClosetSamples.hall()
        for index in hall.openings.indices where hall.openings[index].id == "door-6" {
            hall.openings[index].kind = .passage
        }
        for index in hall.openings.indices where hall.openings[index].id == "door-7" {
            hall.openings[index].kind = .closetDoor
            hall.openings[index].swing = DoorSwing(style: .sliding)
        }
        hall.closets = [ClosetSamples.hallCloset()]
        hall = try hall.validated()
        let room = try closetRoom(of: hall)
        #expect(room.opening("door-6")?.kind == .passage)
        #expect(room.opening("door-7")?.kind == .door)
    }

    /// The hall with `door-6` a hinged closet door swinging `direction` from `nearStart`, its closet attached.
    private func hallWithHingedDoor(_ direction: DoorSwing.Direction) throws -> Room {
        var hall = ClosetSamples.hallWithCloset()
        for index in hall.openings.indices where hall.openings[index].id == "door-6" {
            hall.openings[index].swing = DoorSwing(style: .hinged, hinge: .nearStart, direction: direction)
        }
        return try hall.validated()
    }

    @Test func theSwingIsSeenFromInside() throws {
        let outward = try hallWithHingedDoor(.outward)
        let room = try closetRoom(of: outward)
        let door = try #require(room.opening("door-6"))
        #expect(door.swing == DoorSwing(style: .hinged, hinge: .nearEnd, direction: .inward))
        let sectors = try #require(door.swingSectors(in: room))
        #expect(!sectors.isEmpty)
        // Same hinge point as in the hall, on the closet's side of the wall.
        let hallSpan = try #require(outward.opening("door-6")?.segment(in: outward))
        for sector in sectors {
            #expect(abs(sector.center.z - hallSpan.a.z) < 1e-6)
            #expect(sector.center.x >= 6.12 - 1e-9)
            let corners = [0.0, 0.5, 1.0].map { fraction in
                sector.center
                    + Sector.direction(atDegrees: sector.startDegrees + sector.sweepDegrees * fraction)
                    * sector.radius
            }
            #expect(corners.allSatisfy { $0.x >= 6.12 - 1e-9 })
        }

        let inward = try hallWithHingedDoor(.inward)
        let inwardRoom = try closetRoom(of: inward)
        let inwardDoor = try #require(inwardRoom.opening("door-6"))
        #expect(inwardDoor.swing?.direction == .outward)
        #expect(inwardDoor.swingSectors(in: inwardRoom) == [])
    }

    @Test func aClosetWhoseOpeningsCannotBePlacedHasNoRoom() {
        let hall = ClosetSamples.hallWithCloset()
        #expect(ClosetSamples.hallCloset(openingIDs: ["door-1"]).asRoom(in: hall) == nil)
        #expect(ClosetSamples.hallCloset(openingIDs: ["door-404"]).asRoom(in: hall) == nil)
        #expect(ClosetSamples.hallCloset(openingIDs: []).asRoom(in: hall) == nil)
    }

    @Test func isWalkInReadsTheDepthFromTheDoorsWall() {
        let hall = ClosetSamples.hallWithCloset()
        func closet(across: Double) -> Closet {
            var closet = ClosetSamples.hallCloset()
            let far = 6.12 + across
            closet.outline = [Vec2(x: 6.12, z: 0), Vec2(x: far, z: 0), Vec2(x: far, z: 3), Vec2(x: 6.12, z: 3)]
            return closet
        }
        #expect(ClosetSamples.hallCloset().isWalkIn(in: hall))
        #expect(!closet(across: 0.61).isWalkIn(in: hall))
        #expect(closet(across: 1.20).isWalkIn(in: hall))
        #expect(!closet(across: 1.19).isWalkIn(in: hall))
        #expect(Closet.walkInDepth == 1.20)
    }

    // MARK: - Doorways (decision 1431)

    /// The hall whose closet's face is skewed 4.95° from the wall, through door-6 alone.
    private func hallWithSkewedCloset() throws -> Room {
        var hall = ClosetSamples.hallWithCloset()
        hall.closets?[0].outline = [
            Vec2(x: 6.38, z: 3), Vec2(x: 6.12, z: 0), Vec2(x: 8.12, z: 0), Vec2(x: 8.12, z: 3),
        ]
        hall.closets?[0].openingIDs = ["door-6"]
        return try hall.validated()
    }

    @Test func aSkewedClosetsDoorIsPlacedStraightOutFromItsOpening() throws {
        let hall = try hallWithSkewedCloset()
        let closet = try #require(hall.closet("closet-1"))
        let door = try #require(hall.opening("door-6"))
        let outward = -(try #require(hall.wall("wall-2")).inwardNormal)
        let roomMid = try #require(door.segment(in: hall)).midpoint
        let derived = try #require(closet.asRoom(in: hall))
        let placedMid = try #require(derived.opening(door.id)?.segment(in: derived)).midpoint
        #expect(abs((placedMid - roomMid).cross(outward)) < 1e-6)

        // The wall's two points are straight in from the edge's.
        let doorway = try #require(closet.doorways(in: hall)?.first)
        let edge = closet.polygon.edges[doorway.edge]
        for (along, wallPoint) in [(doorway.start, doorway.wallStart), (doorway.end, doorway.wallEnd)] {
            #expect(abs(wallPoint.x - 6) < 1e-9)
            #expect(abs((edge.a + edge.direction * along - wallPoint).cross(outward)) < 1e-9)
        }
    }

    @Test func doorwaysNameEachOpeningsEdgeAndSpan() throws {
        let hall = ClosetSamples.hallWithCloset()
        let closet = try #require(hall.closet("closet-1"))
        let doorways = try #require(closet.doorways(in: hall))
        #expect(doorways.map(\.openingID) == ["door-6", "door-7"])
        for doorway in doorways {
            let edge = closet.polygon.edges[doorway.edge]
            #expect(edge.a.x == 6.12 && edge.b.x == 6.12)
            let opening = try #require(hall.opening(doorway.openingID))
            #expect(abs(doorway.end - doorway.start - opening.width) < 1e-9)
            let start = edge.a + edge.direction * doorway.start
            let end = edge.a + edge.direction * doorway.end
            #expect(abs(doorway.wallStart.x - 6) < 1e-9 && abs(doorway.wallEnd.x - 6) < 1e-9)
            #expect(abs(doorway.wallStart.z - start.z) < 1e-9 && abs(doorway.wallEnd.z - end.z) < 1e-9)
            let span = try #require(opening.segment(in: hall))
            #expect(abs(min(start.z, end.z) - min(span.a.z, span.b.z)) < 1e-9)
        }
        #expect(ClosetSamples.hallCloset(openingIDs: ["door-6", "door-1"]).doorways(in: hall) == nil)
    }

    @Test func aDoorPastTheCornerIsCutToTheEdge() throws {
        // door-6 runs from z = 1.6 to 2.8.
        for (top, bottom) in [(1.605, 3.0), (1.5, 2.795)] {
            var hall = ClosetSamples.hallWithCloset()
            hall.closets?[0].outline = [
                Vec2(x: 6.12, z: top), Vec2(x: 8.12, z: top), Vec2(x: 8.12, z: bottom), Vec2(x: 6.12, z: bottom),
            ]
            hall.closets?[0].openingIDs = ["door-6"]
            hall = try hall.validated()
            let closet = try #require(hall.closet("closet-1"))
            let doorway = try #require(closet.doorways(in: hall)?.first)
            let length = closet.polygon.edges[doorway.edge].length
            #expect(doorway.start >= 0 && doorway.end <= length)
            #expect((doorway.start == 0) != (doorway.end == length))
            #expect(abs(doorway.end - doorway.start - 1.195) < 1e-9)
        }
    }

    // MARK: - A closet lower than its door (decision 1430)

    /// The hall with its closet's ceiling 0.10 m below its doors' tops, as stored before that was refused.
    private func hallWithLowCloset() throws -> Room {
        var hall = ClosetSamples.hallWithCloset()
        hall.closets?[0].ceilingHeight = 1.93
        return try hall.validated()
    }

    @Test func aDoorTallerThanItsClosetIsCutToTheCeiling() throws {
        let room = try closetRoom(of: hallWithLowCloset())
        #expect(room.ceilingHeight == 1.93)
        #expect(room.openings.map(\.height) == [1.93, 1.93])
        // From a sill, what is left under the ceiling; from a sill at the ceiling, nothing, so there is no room.
        var hall = try hallWithLowCloset()
        let index = try #require(hall.openings.firstIndex { $0.id == "door-6" })
        hall.openings[index].sillHeight = 0.1
        hall.openings[index].height = 2.0
        let raised = try closetRoom(of: hall.validated())
        #expect(abs((raised.opening("door-6")?.height ?? 0) - 1.83) < 1e-9)
        hall.openings[index].sillHeight = 1.93
        hall.openings[index].height = 0.3
        hall = try hall.validated()
        #expect(hall.closet("closet-1")?.asRoom(in: hall) == nil)
    }

    @Test func aLowClosetsItemsAreStillChecked() throws {
        let hall = try hallWithLowCloset()
        // Through the closet's far wall: a hard failure found only by checking it in the closet.
        let layout = try hallLayout([ClosetSamples.dresser(at: Vec2(x: 8.0, z: 1.5))]).validated(in: hall)
        let report = RuleCatalog.standard.evaluate(room: hall, layout: layout)
        #expect(!report.isValid)
        #expect(
            report.findings.contains {
                $0.ruleID == "containment" && $0.status == .fail && $0.closetID == "closet-1"
                    && $0.itemIDs == ["dresser-9"]
            })
        let inside = try hallLayout([ClosetSamples.dresser(at: Vec2(x: 7.895, z: 1.5))]).validated(in: hall)
        #expect(RuleCatalog.standard.evaluate(room: hall, layout: inside).isValid)
    }

    @Test func aLowClosetIsDrawnInTheBlueprintLook() throws {
        let hall = try hallWithLowCloset()
        let layout = try hallLayout([ClosetSamples.dresser(at: Vec2(x: 7.895, z: 1.5))]).validated(in: hall)
        let scene = PlanSceneBuilder.build(
            room: hall, layout: layout, report: RuleCatalog.standard.evaluate(room: hall, layout: layout),
            options: PlanOptions(look: .blueprint))
        #expect(scene.elements.filter { $0.style == .closetFloor }.count == 1)
        // The outline is open at both doorways, which a low ceiling leaves where they are (decision 1435).
        #expect(scene.elements.filter { $0.style == .closetWall }.count == 2)
    }

    // MARK: - A closet with an item in it

    /// A store of the closet hall whose `main` variant holds a dresser in `closet-1`.
    private func storeWithDresserInCloset(itemAt center: Vec2 = Vec2(x: 7.6, z: 1.5)) throws -> (
        directory: URL, store: ProjectStore, room: Room
    ) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let room = ClosetSamples.hallWithCloset()
        let store = try ProjectStore.create(
            at: directory.appendingPathComponent("Hall.atelier"), name: "Hall", room: room)
        try store.save(layout: hallLayout([ClosetSamples.dresser(at: center)]), variant: "main")
        return (directory, store, try store.room())
    }

    private func line(_ answer: RoomAnswer) -> HistoryEntry {
        HistoryEntry(timestamp: Samples.date, variant: "main", roomAnswer: answer, actor: .user)
    }

    @Test func removingAClosetWithAnItemInItIsRefused() throws {
        let (directory, store, room) = try storeWithDresserInCloset()
        defer { try? FileManager.default.removeItem(at: directory) }
        let remove = RoomAnswer.removeCloset(closetID: "closet-1")
        let removed = try room.answering(remove)
        // Validation alone would let it go: containment is a rule.
        #expect(throws: Never.self) { try store.layout(variant: "main").validated(in: removed.validated()) }
        #expect {
            try store.replaceRoom(with: removed, expecting: room, recording: line(remove))
        } throws: { error in
            guard case ProjectStoreError.layoutInvalidated(let variant, let reason) = error else { return false }
            return variant == "main" && reason.contains("dresser-9") && reason.contains("closet-1")
        }
        #expect(try store.room() == room)
        #expect(try store.history().isEmpty)

        // Moved out of the closet, the dresser lets it go.
        try store.save(layout: hallLayout([ClosetSamples.dresser(at: Vec2(x: 3, z: 1.5))]), variant: "main")
        try store.replaceRoom(with: removed, expecting: room, recording: line(remove))
        #expect(try store.room().closets == nil)
    }

    @Test func removingAnEmptyClosetSucceeds() throws {
        let (directory, store, room) = try storeWithDresserInCloset(itemAt: Vec2(x: 3, z: 1.5))
        defer { try? FileManager.default.removeItem(at: directory) }
        let remove = RoomAnswer.removeCloset(closetID: "closet-1")
        try store.replaceRoom(with: try room.answering(remove), expecting: room, recording: line(remove))
        #expect(try store.room().closets == nil)
    }

    @Test func changingAClosetThatStillHoldsTheItemSucceeds() throws {
        let (directory, store, room) = try storeWithDresserInCloset()
        defer { try? FileManager.default.removeItem(at: directory) }
        var closet = ClosetSamples.hallCloset()
        closet.outline = [Vec2(x: 6.12, z: 0), Vec2(x: 7.9, z: 0), Vec2(x: 7.9, z: 3), Vec2(x: 6.12, z: 3)]
        let set = RoomAnswer.setCloset(closet)
        try store.replaceRoom(with: try room.answering(set), expecting: room, recording: line(set))
        #expect(try store.room().closet("closet-1")?.outline.contains(Vec2(x: 7.9, z: 0)) == true)

        // Shrunk past the dresser's center, it is refused.
        let current = try store.room()
        closet.outline = [Vec2(x: 6.12, z: 0), Vec2(x: 7.2, z: 0), Vec2(x: 7.2, z: 3), Vec2(x: 6.12, z: 3)]
        let shrink = RoomAnswer.setCloset(closet)
        #expect {
            try store.replaceRoom(with: try current.answering(shrink), expecting: current, recording: line(shrink))
        } throws: { error in
            guard case ProjectStoreError.layoutInvalidated = error else { return false }
            return true
        }
    }
}
