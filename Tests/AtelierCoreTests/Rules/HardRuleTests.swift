import Foundation
import Testing

@testable import AtelierCore

/// One passing and one failing case for each hard rule of spec section 6, plus the edge cases the plan names.
struct HardRuleTests {
    private func expectAllPass(_ report: RuleReport, _ id: RuleID, sourceLocation: SourceLocation = #_sourceLocation) {
        let findings = report.findings(id)
        #expect(!findings.isEmpty, "\(id) produced no finding", sourceLocation: sourceLocation)
        #expect(
            findings.allSatisfy { $0.status == .pass }, "\(id): \(findings.map(\.message))",
            sourceLocation: sourceLocation)
    }

    private func onlyFailure(
        _ report: RuleReport, _ id: RuleID, sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> RuleFinding {
        let failures = report.failures(id)
        #expect(failures.count == 1, "\(id): \(failures.map(\.message))", sourceLocation: sourceLocation)
        return try #require(failures.first, sourceLocation: sourceLocation)
    }

    // MARK: containment

    @Test func containmentPassesOnGoodLayout() throws {
        expectAllPass(try fixtureReport("living-rect", "good"), "containment")
    }

    @Test func sofaThroughWallFailsContainment() throws {
        let failure = try onlyFailure(try fixtureReport("living-rect", "sofa-through-wall"), "containment")
        #expect(failure.itemIDs == ["sofa-1"])
        let outside = try #require(failure.measurements.first)
        #expect(isClose(outside.value, 0.10, within: 0.005))
        #expect(outside.unit == .meters)
    }

    @Test func armchairInTheNotchFailsContainment() throws {
        let failure = try onlyFailure(try fixtureReport("living-l-shaped", "armchair-in-notch"), "containment")
        #expect(failure.itemIDs == ["armchair-2"])
        #expect(try #require(failure.measurements.first).value > 0.01)
    }

    @Test func wallMountedItemMustSitOnAWall() throws {
        let room = try fixtureCatalog.room("living-rect")
        let onWall = makeItem(
            id: "art-1", kind: .wallArt, size: ItemSize(width: 1, depth: 0.04, height: 0.7),
            position: Vec2(x: 2, z: 4.86), yawDegrees: 180, elevation: 1.4, mount: .wall)
        var floating = onWall
        floating.id = "art-2"
        floating.position = Vec2(x: 2, z: 3)
        let report = RuleCatalog.standard.evaluate(
            room: room, layout: makeLayout(items: [onWall, floating], roomID: room.id))
        #expect(report.failures("containment").map(\.itemIDs) == [["art-2"]])
    }

    @Test func aWallItemHungAcrossAnOpeningFailsContainment() throws {
        // living-rect: window-1 spans z 1.5 to 2.7 on wall-1 (x = 0), 0.76 to 2.13 m up; door-1 spans x 3.06 to 3.97
        // on wall-4 (z = 0), up to 2.03 m.
        let room = try fixtureCatalog.room("living-rect")
        let tv = makeItem(
            id: "tv-1", kind: .tv, size: ItemSize(width: 1.2, depth: 0.06, height: 0.7),
            position: Vec2(x: 0.03, z: 2.1),
            yawDegrees: 90, elevation: 1.1, mount: .wall)
        let mirror = makeItem(
            id: "mirror-1", kind: .mirror, size: ItemSize(width: 0.6, depth: 0.03, height: 1.2),
            position: Vec2(x: 3.4, z: 0.015), elevation: 0.6, mount: .wall)
        let overDoor = makeItem(
            id: "art-1", kind: .wallArt, size: ItemSize(width: 0.8, depth: 0.03, height: 0.3),
            position: Vec2(x: 3.5, z: 0.015), elevation: 2.08, mount: .wall)
        let besideWindow = makeItem(
            id: "art-2", kind: .wallArt, size: ItemSize(width: 0.8, depth: 0.03, height: 0.6),
            position: Vec2(x: 0.015, z: 0.9), yawDegrees: 90, elevation: 1.2, mount: .wall)
        let report = RuleCatalog.standard.evaluate(
            room: room, layout: makeLayout(items: [tv, mirror, overDoor, besideWindow], roomID: room.id))
        let failures = report.failures("containment")
        #expect(failures.map(\.itemIDs) == [["tv-1"], ["mirror-1"]], "\(failures.map(\.message))")
        #expect(failures.map(\.openingIDs) == [["window-1"], ["door-1"]])
        let overlap = try #require(failures.first?.measurements.first { $0.name.hasPrefix("overlap") })
        #expect(isClose(overlap.value, 1.2, within: 1e-9))
    }

    // MARK: noOverlap

    @Test func noOverlapPassesOnGoodLayout() throws {
        expectAllPass(try fixtureReport("living-rect", "good"), "noOverlap")
    }

    @Test func tableOverlappingSofaFailsNoOverlap() throws {
        let failure = try onlyFailure(try fixtureReport("living-rect", "table-overlaps-sofa"), "noOverlap")
        #expect(Set(failure.itemIDs) == ["sofa-1", "coffee-table-1"])
        #expect(try #require(failure.measurements.first).value > 0.2)
    }

    /// Two items whose footprints penetrate by at most `containmentTolerance` do not overlap (ruling of 2026-09-28):
    /// a nightstand pushed `depth` into a bed's side, in a room square to the axes and in one turned by `turn` degrees
    /// with everything in it.
    @Test(arguments: [0.0, 0.005, 0.009, 0.011], [0.0, 0.1, -0.1])
    func itemsWithinToleranceOfEachOtherDoNotOverlap(depth: Double, turn: Double) throws {
        func turned(_ point: Vec2) -> Vec2 { point.rotated(byDegrees: turn) }
        let room = try makeRoom(
            outline: [Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 5, z: 4), Vec2(x: 5, z: 0)].map(turned)
        ).validated()
        let items = [
            makeItem(
                id: "bed-1", kind: .bed, size: ItemSize(width: 1.52, depth: 2.03, height: 0.6),
                position: turned(Vec2(x: 2.5, z: 2.5)), yawDegrees: Angle.normalized(180 + turn)),
            makeItem(
                id: "nightstand-1", kind: .nightstand, size: ItemSize(width: 0.45, depth: 0.4, height: 0.55),
                position: turned(Vec2(x: 2.5 + 0.76 + 0.225 - depth, z: 3.3)), yawDegrees: Angle.normalized(180 + turn)),
        ]
        let report = RuleCatalog.standard.evaluate(room: room, layout: makeLayout(items: items, roomID: room.id))
        let failures = report.failures("noOverlap")
        if depth <= 0.01 {
            #expect(failures.isEmpty, "\(depth) m in, turned \(turn)°: \(failures.map(\.message))")
        } else {
            let failure = try #require(failures.first, "\(depth) m in, turned \(turn)°")
            #expect(failures.count == 1)
            #expect(isClose(try #require(failure.measurements.first).value, depth, within: 1e-9))
        }
    }

    /// `bedroom-bay/good`, whose nightstands touch its bed, in its room turned a fraction of a degree with every item
    /// keeping its round yaw, as a captured room's walls are a little off the axes: the touching items stay within
    /// tolerance of each other.
    @Test(arguments: [0.1, -0.1, 0.2, -0.2, 0.3, -0.3])
    func touchingItemsInATurnedRoomDoNotOverlap(turn: Double) throws {
        let room = try fixtureCatalog.room("bedroom-bay")
        let layout = try fixtureCatalog.layout(room: "bedroom-bay", variant: "good")
        func turned(_ point: Vec2) -> Vec2 { point.rotated(byDegrees: turn) }
        var turnedRoom = room
        turnedRoom.outline = room.outline.map(turned)
        turnedRoom.walls = room.walls.map {
            Wall(id: $0.id, start: turned($0.start), end: turned($0.end), height: $0.height)
        }
        turnedRoom.fixedFeatures = room.fixedFeatures.map { feature in
            var feature = feature
            feature.footprint.center = turned(feature.footprint.center)
            return feature
        }
        var movedLayout = layout
        movedLayout.items = layout.items.map { item in
            var item = item
            item.position = turned(item.position)
            return item
        }
        let validRoom = try turnedRoom.validated()
        let report = RuleCatalog.standard.evaluate(room: validRoom, layout: try movedLayout.validated(in: validRoom))
        #expect(report.failures("noOverlap").isEmpty, "\(report.failures("noOverlap").map(\.message))")
    }

    @Test func rugUnderSofaDoesNotCollide() throws {
        let room = try fixtureCatalog.room("living-rect")
        let items = [
            makeItem(
                id: "sofa-1", kind: .sofa, size: ItemSize(width: 2.2, depth: 0.95, height: 0.85),
                position: Vec2(x: 2, z: 3)),
            makeItem(
                id: "rug-1", kind: .rug, size: ItemSize(width: 2.8, depth: 2.2, height: 0.01),
                position: Vec2(x: 2, z: 3)),
        ]
        let report = RuleCatalog.standard.evaluate(room: room, layout: makeLayout(items: items, roomID: room.id))
        #expect(report.failures("noOverlap").isEmpty)
    }

    @Test func wallMountedTVAboveConsoleDoesNotCollide() throws {
        let room = try fixtureCatalog.room("living-rect")
        let items = [
            makeItem(
                id: "console-1", kind: .consoleTable, size: ItemSize(width: 1.4, depth: 0.4, height: 0.8),
                position: Vec2(x: 2, z: 4.68), yawDegrees: 180),
            makeItem(
                id: "tv-1", kind: .tv, size: ItemSize(width: 1.45, depth: 0.06, height: 0.85),
                position: Vec2(x: 2, z: 4.85), yawDegrees: 180, elevation: 1.1, mount: .wall),
        ]
        let report = RuleCatalog.standard.evaluate(room: room, layout: makeLayout(items: items, roomID: room.id))
        #expect(report.failures("noOverlap").isEmpty)
        #expect(report.failures("containment").isEmpty)

        var low = items
        low[1].elevation = 0.5
        let lowReport = RuleCatalog.standard.evaluate(room: room, layout: makeLayout(items: low, roomID: room.id))
        #expect(lowReport.failures("noOverlap").map { Set($0.itemIDs) } == [["console-1", "tv-1"]])
    }

    // MARK: fixedFeatureClear

    @Test func fixedFeatureClearPassesWhenNothingSitsOnAFeature() throws {
        expectAllPass(try fixtureReport("living-dining-open", "good"), "fixedFeatureClear")
        expectAllPass(try fixtureReport("office-small", "good"), "fixedFeatureClear")
    }

    @Test func sideboardOnTheColumnFailsFixedFeatureClear() throws {
        let failure = try onlyFailure(
            try fixtureReport("living-dining-open", "sideboard-on-column"), "fixedFeatureClear")
        #expect(failure.itemIDs == ["sideboard-1"])
        #expect(failure.featureIDs == ["column-1"])
        #expect(try #require(failure.measurements.first).value > 0.1)
    }

    /// The failure names a cabinet's kind in words, and an earlier kind as it always has.
    @Test(arguments: [
        (FixedFeature.Kind.baseCabinet, "base cabinet"), (.wallCabinet, "wall cabinet"),
        (.tallCabinet, "tall cabinet"), (.island, "island"), (.shelving, "built-in shelves"), (.builtIn, "builtIn"),
        (.closet, "closet"),
    ])
    func fixedFeatureClearSaysTheKindInWords(kind: FixedFeature.Kind, words: String) throws {
        var room = try closetRoom(asOpening: false)
        room.fixedFeatures[0].id = "feature-1"
        room.fixedFeatures[0].kind = kind
        room.schemaVersion = room.lowestSchemaVersion
        room = try room.validated()
        let report = RuleCatalog.standard.evaluate(room: room, layout: dresserLayout(gap: 0.5, in: room))
        let failure = try onlyFailure(report, "fixedFeatureClear")
        #expect(failure.message.hasSuffix(" stands on feature-1 (\(words))."), "\(failure.message)")
    }

    // MARK: doorSwingClear

    @Test func doorSwingClearPassesOnGoodLayout() throws {
        expectAllPass(try fixtureReport("living-rect", "good"), "doorSwingClear")
    }

    @Test func chairInDoorSwingFailsDoorSwingClear() throws {
        let failure = try onlyFailure(try fixtureReport("living-rect", "chair-in-door-swing"), "doorSwingClear")
        #expect(failure.itemIDs == ["armchair-1"])
        #expect(failure.openingIDs == ["door-1"])
        #expect(try #require(failure.measurements.first).value > 0)
    }

    @Test func outwardAndSlidingDoorsHaveNoSwingSector() throws {
        // `door-2` in the open plan slides; an armchair where a hinged leaf would sweep is not in its way.
        let room = try fixtureCatalog.room("living-dining-open")
        let door = try #require(room.opening("door-2"))
        let span = try #require(door.segment(in: room))
        let inward = try #require(door.inwardNormal(in: room))
        let chair = makeItem(
            id: "armchair-1", kind: .armchair, size: ItemSize(width: 0.8, depth: 0.8, height: 0.85),
            position: span.a + span.direction * 0.4 + inward * 1.2)
        let report = RuleCatalog.standard.evaluate(room: room, layout: makeLayout(items: [chair], roomID: room.id))
        #expect(report.findings("doorSwingClear").allSatisfy { !$0.openingIDs.contains("door-2") })
        #expect(report.failures("doorSwingClear").isEmpty)
    }

    // MARK: doorApproachClear

    @Test func doorApproachClearPassesOnGoodLayout() throws {
        expectAllPass(try fixtureReport("living-rect", "good"), "doorApproachClear")
        expectAllPass(try fixtureReport("dining-rect", "good"), "doorApproachClear")
    }

    @Test func plantInDoorApproachFailsDoorApproachClear() throws {
        let failure = try onlyFailure(
            try fixtureReport("living-rect", "plant-in-door-approach"), "doorApproachClear")
        #expect(failure.itemIDs == ["plant-1"])
        #expect(failure.openingIDs == ["door-1"])
        #expect(try #require(failure.measurements.first).value > 0)
    }

    @Test func doorAtCornerClipsApproachZoneToRoom() throws {
        // The wall from (2, 4) to (3, 0) leans in over the door, so the approach zone's far corner lies outside.
        let room = try makeRoom(
            outline: [Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 2, z: 4), Vec2(x: 3, z: 0)],
            openings: [
                Opening(
                    id: "door-1", kind: .door, wallID: "wall-4", offset: 0, width: 0.8, sillHeight: 0, height: 2.03,
                    swing: DoorSwing(style: .sliding, hinge: .nearStart, direction: .inward))
            ]
        ).validated()
        let zone = try #require(room.opening("door-1")?.approachZone(in: room, depth: 0.76))
        #expect(!room.outlinePolygon.contains(zone, tolerance: 0.01))

        let chair = makeItem(
            id: "armchair-1", kind: .armchair, size: ItemSize(width: 0.8, depth: 0.8, height: 0.85),
            position: Vec2(x: 1, z: 3))
        let report = RuleCatalog.standard.evaluate(room: room, layout: makeLayout(items: [chair], roomID: room.id))
        let finding = try #require(report.findings("doorApproachClear").first)
        #expect(finding.status == .pass)
        guard case .path(let clipped) = try #require(finding.overlays.first).geometry else {
            Issue.record("expected the clipped zone as a path overlay")
            return
        }
        let polygon = Polygon(vertices: clipped)
        #expect(polygon.area < zone.area - 0.01)
        #expect(polygon.vertices.allSatisfy { room.outlinePolygon.contains($0) })

        // An item beyond the leaning wall overlaps the unclipped zone but not the room part of it.
        let outside = makeItem(
            id: "plant-1", kind: .plant, size: ItemSize(width: 0.3, depth: 0.3, height: 0.8),
            position: Vec2(x: 3.1, z: 0.6))
        let outsideReport = RuleCatalog.standard.evaluate(
            room: room, layout: makeLayout(items: [outside], roomID: room.id))
        #expect(outsideReport.failures("doorApproachClear").isEmpty)
        #expect(!outsideReport.failures("containment").isEmpty)
    }

    /// A 4 × 4 m room with a partition 0.10 m thick that leaves a corridor `corridor` wide along `wall-1` (x = 0), open
    /// at its top end. `door-1` is in the top wall.
    private func corridorRoom(corridor: Double, openings: [Opening] = [], fixedFeatures: [FixedFeature] = []) throws
        -> Room
    {
        let far = corridor + 0.1
        return try makeRoom(
            outline: [
                Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: corridor, z: 4), Vec2(x: corridor, z: 0.9),
                Vec2(x: far, z: 0.9), Vec2(x: far, z: 4), Vec2(x: 4, z: 4), Vec2(x: 4, z: 0),
            ],
            openings: [
                Opening(
                    id: "door-1", kind: .door, wallID: "wall-8", offset: 0.5, width: 0.81, sillHeight: 0, height: 2.03,
                    swing: DoorSwing(style: .sliding, hinge: .nearStart, direction: .inward))
            ] + openings, fixedFeatures: fixedFeatures
        ).validated()
    }

    /// A bookshelf 0.8 m wide with its back at `x`, facing +x, centered on z = 1.4.
    private func shelf(backAt x: Double) -> PlacedItem {
        makeItem(
            id: "bookshelf-1", kind: .bookshelf, size: ItemSize(width: 0.8, depth: 0.3, height: 1.8),
            position: Vec2(x: x + 0.15, z: 1.4), yawDegrees: 90)
    }

    private func stool(x: Double) -> PlacedItem {
        makeItem(
            id: "ottoman-1", kind: .ottoman, size: ItemSize(width: 0.3, depth: 0.3, height: 1.2),
            position: Vec2(x: x, z: 1.4))
    }

    @Test func aPieceBeyondAPartitionIsNotInTheDoorsApproach() throws {
        let room = try corridorRoom(
            corridor: 0.65,
            openings: [
                Opening(
                    id: "door-2", kind: .door, wallID: "wall-1", offset: 1, width: 0.8, sillHeight: 0, height: 2.03,
                    swing: DoorSwing(style: .sliding, hinge: .nearStart, direction: .inward))
            ])
        func findings(_ item: PlacedItem) -> [RuleFinding] {
            RuleCatalog.standard.evaluate(room: room, layout: makeLayout(items: [item], roomID: room.id))
                .findings("doorApproachClear").filter { $0.openingIDs == ["door-2"] }
        }
        #expect(findings(shelf(backAt: 0.75)).map(\.status) == [.pass])
        #expect(findings(stool(x: 0.5)).map(\.status) == [.fail])
    }

    @Test func aPieceBeyondAPartitionIsNotBeforeTheFireplace() throws {
        let fireplace = FixedFeature(
            id: "fireplace-1", kind: .fireplace,
            footprint: OrientedBox(center: Vec2(x: 0.05, z: 1.4), width: 0.8, depth: 0.1, yawDegrees: 90), height: 1.2,
            blocksFloor: true)
        let room = try corridorRoom(corridor: 0.65, fixedFeatures: [fireplace])
        func statuses(_ item: PlacedItem) -> [RuleFinding.Status] {
            RuleCatalog.standard.evaluate(room: room, layout: makeLayout(items: [item], roomID: room.id))
                .findings("fireplaceClear").map(\.status)
        }
        #expect(statuses(shelf(backAt: 0.75)) == [.pass])
        #expect(statuses(stool(x: 0.45)) == [.fail])
    }

    @Test func aPieceBeyondAPartitionDoesNotBlockTheWindow() throws {
        let room = try corridorRoom(
            corridor: 0.15,
            openings: [
                Opening(
                    id: "window-1", kind: .window, wallID: "wall-1", offset: 1, width: 0.8, sillHeight: 0.9, height: 1)
            ])
        func statuses(_ item: PlacedItem) -> [RuleFinding.Status] {
            RuleCatalog.standard.evaluate(room: room, layout: makeLayout(items: [item], roomID: room.id))
                .findings("windowBlocking").map(\.status)
        }
        #expect(statuses(shelf(backAt: 0.25)) == [.pass])
        #expect(statuses(stool(x: 0.1)) == [.fail])
    }

    /// A walkway that comes no nearer than the far side of a partition does not reach a piece in the corridor (decision
    /// 1771): the widest way in is the corridor's own width.
    @Test func aWalkwayBeyondAPartitionDoesNotReachThePiece() throws {
        let room = try corridorRoom(corridor: 0.5)
        var item = shelf(backAt: 0)
        item.position.z = 2.6
        let context = RuleContext(room: room, layout: makeLayout(items: [item], roomID: room.id))
        let point = try #require(context.accessPoints.first)
        let width = try #require(context.widestPath(from: context.entries[0], to: point))
        #expect(abs(width - 0.5) <= 0.025, "\(width)")
        let failure = try onlyFailure(
            RuleCatalog.standard.evaluate(room: room, layout: context.layout), "passageConnectivity")
        #expect(failure.measurements.first?.key != "stepWidth")
    }

    /// Every access point names the edge its use zone starts at, also a desk's behind its chair.
    @Test(arguments: fixtureCatalog.rooms())
    func accessPointsNameTheEdgeTheyAreReachedAt(room: String) throws {
        for point in try fixtureContext(room, "good").accessPoints {
            let edge = try #require(point.accessedEdge)
            #expect(abs(edge.midpoint.distance(to: point.position) - 0.3) < 1e-9)
            #expect(
                point.useZone.shape.edges.contains { $0.distance(to: edge.a) < 1e-9 && $0.distance(to: edge.b) < 1e-9 })
        }
    }

    @Test func aPieceBeyondAPartitionDoesNotCrowdTheDoorway() throws {
        let room = try corridorRoom(
            corridor: 0.65,
            openings: [
                Opening(
                    id: "door-2", kind: .door, wallID: "wall-1", offset: 1, width: 0.8, sillHeight: 0, height: 2.03,
                    swing: DoorSwing(style: .sliding, hinge: .nearStart, direction: .inward))
            ])
        func beside(_ item: PlacedItem) -> [RuleFinding] {
            var item = item
            item.position.z = 2.35
            return RuleCatalog.standard.evaluate(room: room, layout: makeLayout(items: [item], roomID: room.id))
                .findings("doorwayUncrowded").filter { $0.openingIDs == ["door-2"] }
        }
        #expect(beside(shelf(backAt: 0.75)).isEmpty)
        #expect(beside(stool(x: 0.5)).map(\.itemIDs) == [["ottoman-1"]])
    }

    @Test func aDresserBeforeTheClosetDoorsFailsDoorApproachClear() throws {
        // bedroom-bay's closet doors are a closet-door opening in wall-1.
        let failure = try onlyFailure(try fixtureReport("bedroom-bay", "dresser-before-closet"), "doorApproachClear")
        #expect(failure.openingIDs == ["closet-1"])
        #expect(failure.featureIDs.isEmpty)
        #expect(failure.itemIDs == ["dresser-1"])
        #expect(try #require(failure.measurements.first).value < 0.76)
        expectAllPass(try fixtureReport("bedroom-bay", "good"), "doorApproachClear")
    }

    /// A 4 × 4 m room with a door in its top wall and, in its left wall, either a closet-door opening from z 1 to 2.8 or
    /// a built-in closet fixed feature standing on the same stretch of floor, its front toward +x.
    private func closetRoom(asOpening: Bool) throws -> Room {
        try makeRoom(
            outline: [Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 4, z: 4), Vec2(x: 4, z: 0)],
            openings: [
                Opening(
                    id: "door-1", kind: .door, wallID: "wall-4", offset: 0.5, width: 0.81, sillHeight: 0,
                    height: 2.03, swing: DoorSwing(style: .sliding, hinge: .nearStart, direction: .inward))
            ]
                + (asOpening
                    ? [
                        Opening(
                            id: "closet-1", kind: .closetDoor, wallID: "wall-1", offset: 1, width: 1.8, sillHeight: 0,
                            height: 2.03, swing: DoorSwing(style: .sliding, hinge: .nearStart, direction: .inward))
                    ] : []),
            fixedFeatures: asOpening
                ? []
                : [
                    FixedFeature(
                        id: "closet-1", kind: .closet,
                        footprint: OrientedBox(center: Vec2(x: 0.3, z: 1.9), width: 1.8, depth: 0.6, yawDegrees: 90),
                        height: 2.2, blocksFloor: true)
                ]
        ).validated()
    }

    /// A 0.5 m deep dresser standing `gap` meters off the left wall, facing +x, alongside the closet.
    private func dresserLayout(gap: Double, in room: Room) -> Layout {
        let dresser = makeItem(
            id: "dresser-1", kind: .dresser, size: ItemSize(width: 1.2, depth: 0.5, height: 0.8),
            position: Vec2(x: gap + 0.25, z: 1.9), yawDegrees: 90)
        return makeLayout(items: [dresser], roomID: room.id)
    }

    @Test(arguments: [0.1, 0.5, 0.75, 0.77, 1.2])
    func aFloorItemInFrontOfAClosetDoorFailsWithinItsApproach(gap: Double) throws {
        let room = try closetRoom(asOpening: true)
        let report = RuleCatalog.standard.evaluate(room: room, layout: dresserLayout(gap: gap, in: room))
        let closet = try #require(report.findings("doorApproachClear").first { $0.openingIDs == ["closet-1"] })
        #expect(closet.status == (gap < 0.76 ? .fail : .pass), "\(gap) m off the closet doors")
        if gap < 0.76 {
            #expect(isClose(try #require(closet.measurements.first).value, gap, within: 1e-9))
        }
    }

    /// A built-in closet as a fixed feature has no doors a rule knows of: a floor item beside or before it, clear of
    /// every opening, is judged only by `fixedFeatureClear`, which fails only when the item stands on it.
    @Test(arguments: [(0.7, false), (0.62, false), (0.5, true)])
    func aFloorItemBesideAClosetFeatureIsJudgedOnlyByFixedFeatureClear(gap: Double, onIt: Bool) throws {
        let room = try closetRoom(asOpening: false)
        let report = RuleCatalog.standard.evaluate(room: room, layout: dresserLayout(gap: gap, in: room))
        #expect(report.findings("doorApproachClear").allSatisfy { $0.featureIDs.isEmpty && $0.status != .fail })
        #expect(report.failures("fixedFeatureClear").isEmpty == !onIt, "\(gap) m off the wall")
    }

    // MARK: fireplaceClear

    @Test func fireplaceClearPassesOnTheLShapedLayout() throws {
        expectAllPass(try fixtureReport("living-l-shaped", "good"), "fireplaceClear")
    }

    @Test func ottomanAtFireplaceFailsFireplaceClear() throws {
        let failure = try onlyFailure(
            try fixtureReport("living-l-shaped", "ottoman-at-fireplace"), "fireplaceClear")
        #expect(failure.itemIDs == ["ottoman-1"])
        #expect(failure.featureIDs == ["fireplace-1"])
        #expect(try #require(failure.measurements.first).value < 0.91)
    }

    @Test func fireplaceFacingAWallIsJudgedFromTheWallItStandsOn() {
        // Not validated: the fireplace against the bottom wall faces into it, so its opening is taken to face the room.
        let fireplace = FixedFeature(
            id: "fireplace-1", kind: .fireplace,
            footprint: OrientedBox(center: Vec2(x: 2, z: 4.75), width: 1.5, depth: 0.5, yawDegrees: 0), height: 1.2,
            blocksFloor: true)
        let room = makeRoom(
            outline: [Vec2(x: 0, z: 0), Vec2(x: 0, z: 5), Vec2(x: 4, z: 5), Vec2(x: 4, z: 0)],
            fixedFeatures: [fireplace])
        let ottoman = makeItem(
            id: "ottoman-1", kind: .ottoman, size: ItemSize(width: 0.6, depth: 0.6, height: 0.43),
            position: Vec2(x: 2, z: 4.0))
        let findings = FireplaceClearRule().evaluate(
            RuleContext(room: room, layout: makeLayout(items: [ottoman])))
        #expect(findings.map(\.status) == [.fail])
        #expect(findings.first?.itemIDs == ["ottoman-1"])
        #expect(isClose(findings.first?.measurements.first?.value ?? 0, 0.2, within: 1e-6))
    }

    @Test func rugBeforeTheFireplaceIsExempt() throws {
        let room = try fixtureCatalog.room("living-l-shaped")
        let rug = makeItem(
            id: "rug-1", kind: .rug, size: ItemSize(width: 1.5, depth: 0.8, height: 0.01),
            position: Vec2(x: 3, z: 4.05))
        let report = RuleCatalog.standard.evaluate(room: room, layout: makeLayout(items: [rug], roomID: room.id))
        #expect(report.failures("fireplaceClear").isEmpty)
    }

    // MARK: passageConnectivity

    @Test func aShortfallWithinTheMeasurementsErrorSaysSoAndShowsTheDifference() {
        let accuracy = RuleConstants.standard.gridCellSize / 2
        func text(_ measured: Double, _ required: Double) -> String {
            PassageConnectivityRule.shortfall(measured, under: required, accuracy: accuracy)
        }
        // Equal in feet and inches: meters, with as many decimals as tell the two apart.
        #expect(text(0.6065, 0.61) == "0.607 m, under 0.610 m, within the measurement's ±2.5 cm")
        #expect(text(0.6096, 0.61) == "0.6096 m, under 0.6100 m, within the measurement's ±2.5 cm")
        #expect(text(0.5987, 0.61) == "1′ 11½″, under 2′ 0″, within the measurement's ±2.5 cm")
        #expect(text(0.51, 0.61) == "1′ 8″, under 2′ 0″")
        #expect(text(0.30, 0.35) == "1′ 0″, under 1′ 2″")
    }

    @Test func passageConnectivityPassesOnGoodLayouts() throws {
        for room in ["living-rect", "bedroom-rect", "office-small", "dining-rect"] {
            expectAllPass(try fixtureReport(room, "good"), "passageConnectivity")
        }
    }

    @Test func aRoomWithNoDoorOrPassageFailsPassageConnectivity() throws {
        let room = try makeRoom(
            outline: [Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 4, z: 4), Vec2(x: 4, z: 0)],
            openings: [
                Opening(
                    id: "window-1", kind: .window, wallID: "wall-1", offset: 1, width: 1.2, sillHeight: 0.8,
                    height: 1.2, swing: nil)
            ]
        ).validated()
        let sofa = makeItem(
            id: "sofa-1", kind: .sofa, size: ItemSize(width: 2.0, depth: 0.9, height: 0.85),
            position: Vec2(x: 2, z: 3.5), yawDegrees: 180)
        let report = RuleCatalog.standard.evaluate(room: room, layout: makeLayout(items: [sofa], roomID: room.id))
        let findings = report.findings("passageConnectivity")
        #expect(findings.count == 1)
        let finding = try #require(findings.first)
        #expect(finding.status == .fail)
        #expect(finding.itemIDs == ["sofa-1"])
        #expect(finding.message.contains("the room has no door or passage"), "\(finding.message)")
        #expect(!report.isValid)

        // Every layout in such a room is invalid until an entry is added, one with nothing to reach included (ruling
        // of 2026-09-28): a coffee table and a plant have no access point, and the finding names no item.
        let decor = [
            makeItem(
                id: "coffee-table-1", kind: .coffeeTable, size: ItemSize(width: 1.2, depth: 0.6, height: 0.45),
                position: Vec2(x: 2, z: 2)),
            makeItem(
                id: "plant-1", kind: .plant, size: ItemSize(width: 0.4, depth: 0.4, height: 1.0),
                position: Vec2(x: 0.5, z: 0.5)),
        ]
        let decorReport = RuleCatalog.standard.evaluate(room: room, layout: makeLayout(items: decor, roomID: room.id))
        let decorFinding = try #require(decorReport.findings("passageConnectivity").first)
        #expect(decorReport.findings("passageConnectivity").count == 1)
        #expect(decorFinding.status == .fail)
        #expect(decorFinding.itemIDs.isEmpty)
        #expect(decorFinding.message.contains("the room has no door or passage"), "\(decorFinding.message)")
        #expect(!decorReport.isValid)

        // In a room with a door, a layout with nothing to reach is still not judged.
        let doored = try makeRoom(
            outline: [Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 4, z: 4), Vec2(x: 4, z: 0)],
            openings: [
                Opening(
                    id: "door-1", kind: .door, wallID: "wall-4", offset: 1, width: 0.81, sillHeight: 0, height: 2.03,
                    swing: DoorSwing(style: .sliding, hinge: .nearStart, direction: .inward))
            ]
        ).validated()
        let doorReport = RuleCatalog.standard.evaluate(
            room: doored, layout: makeLayout(items: decor, roomID: doored.id))
        #expect(doorReport.findings("passageConnectivity").map(\.status) == [.notApplicable])
    }

    @Test func narrowWalkwayFailsPassageConnectivityAtTheSofa() throws {
        let report = try fixtureReport("living-rect", "walkway-20-inches")
        let failures = report.failures("passageConnectivity")
        let sofa = try #require(failures.first { $0.itemIDs == ["sofa-1"] })
        #expect(sofa.openingIDs == ["door-1"])
        let widest = try #require(sofa.measurements.first)
        #expect(widest.value < 0.61 && widest.value >= 0.48)
        #expect(widest.acceptable?.lowerBound == 0.61)
    }

    // MARK: Reaching an item (spec section 6)

    /// A 4 × 4 room with a door in the middle of its top wall.
    private func openRoom(width: Double = 4, depth: Double = 4) throws -> Room {
        try makeRoom(
            outline: [Vec2(x: 0, z: 0), Vec2(x: 0, z: depth), Vec2(x: width, z: depth), Vec2(x: width, z: 0)],
            openings: [
                Opening(
                    id: "door-1", kind: .door, wallID: "wall-4", offset: width / 2 - 0.45, width: 0.9, sillHeight: 0,
                    height: 2.03, swing: DoorSwing(style: .sliding, hinge: .nearStart, direction: .inward))
            ]
        ).validated()
    }

    private func block(_ id: String, _ minX: Double, _ minZ: Double, _ maxX: Double, _ maxZ: Double) -> PlacedItem {
        makeItem(
            id: id, kind: .other, size: ItemSize(width: maxX - minX, depth: maxZ - minZ, height: 1),
            position: Vec2(x: (minX + maxX) / 2, z: (minZ + maxZ) / 2))
    }

    private func connectivity(_ room: Room, _ items: [PlacedItem]) -> [RuleFinding] {
        PassageConnectivityRule().evaluate(RuleContext(room: room, layout: makeLayout(items: items, roomID: room.id)))
    }

    /// Only the hard rules, which is all the reachability tests need.
    private let hardRules = RuleCatalog(
        rules: RuleCatalog.standard.rules.filter { $0.severity == .hard && $0.id != "passageConnectivity" })

    @Test(arguments: [0.58, 0.60, 0.62, 0.68, 0.90, 0.925], [0.0, 0.01, 0.02, 0.03, 0.04])
    func corridorOfTrueWidthPassesFromSixtyTwoCentimeters(trueWidth: Double, offset: Double) throws {
        let room = try openRoom()
        let left = 1.5 + offset
        // The only way from the door to the armchair at the bottom is a corridor between two blocks.
        let items = [
            block("block-1", 0, 1, left, 2), block("block-2", left + trueWidth, 1, 4, 2),
            makeItem(
                id: "armchair-1", kind: .armchair, size: ItemSize(width: 0.8, depth: 0.8, height: 0.85),
                position: Vec2(x: 2, z: 3.6), yawDegrees: 180),
        ]
        let context = RuleContext(room: room, layout: makeLayout(items: items, roomID: room.id))
        let measured = context.field.widestPath(from: Vec2(x: 2, z: 0.5), to: Vec2(x: 2, z: 2.5), snapRadius: 0)
        #expect(abs(measured - trueWidth) <= 0.025, "measured \(measured)")
        let chair = try #require(connectivity(room, items).first { $0.itemIDs == ["armchair-1"] })
        if trueWidth >= 0.62 { #expect(chair.status == .pass, "\(chair.message)") }
        if trueWidth <= 0.58 { #expect(chair.status == .fail, "\(chair.message)") }
    }

    @Test func emptyRoomReachesASofaPlacedAnywhereAt91Centimeters() throws {
        let room = try fixtureCatalog.room("living-rect")
        let door = try #require(room.opening("door-1"))
        var checked = 0
        for x in stride(from: 1.2, through: 3.1, by: 0.475) {
            for z in stride(from: 0.6, through: 4.4, by: 0.475) {
                for yaw in [0.0, 90, 180, 270] {
                    let sofa = makeItem(
                        id: "sofa-1", kind: .sofa, size: ItemSize(width: 2.2, depth: 0.95, height: 0.85),
                        position: Vec2(x: x, z: z), yawDegrees: yaw)
                    let report = hardRules.evaluate(room: room, layout: makeLayout(items: [sofa], roomID: room.id))
                    // Valid places: passing the other hard rules, with 1 m of floor in front, flush against a wall or
                    // at least 0.95 m from it on every side (so no gap along a wall is narrower than the walkway), and
                    // 1 m from the door.
                    let context = RuleContext(room: room, layout: makeLayout(items: [sofa], roomID: room.id))
                    let shape = sofa.footprint.shape
                    let gaps = room.walls.map { distance(from: shape, to: $0.segment) }
                    let doorway = try #require(door.segment(in: room))
                    let box = sofa.footprint
                    let open = context.clearDistance(from: box.frontEdge, direction: box.forward, ignoring: ["sofa-1"])
                    guard report.isValid, open >= 1.0,
                        gaps.allSatisfy({ $0 < 0.05 || $0 >= 0.95 }), distance(from: shape, to: doorway) >= 1.0
                    else { continue }
                    let point = try #require(context.accessPoints.first)
                    #expect(context.reaches(from: door, to: point, width: 0.91), "\(x), \(z), \(yaw)")
                    checked += 1
                }
            }
        }
        #expect(checked > 12)
    }

    @Test(arguments: [(0.30, false), (0.36, true), (0.38, true), (0.43, true)])
    func sofaIsReachedPastItsCoffeeTableDownToThirtyFiveCentimeters(gap: Double, reached: Bool) throws {
        let room = try openRoom()
        let items = [
            makeItem(
                id: "sofa-1", kind: .sofa, size: ItemSize(width: 2.2, depth: 0.95, height: 0.85),
                position: Vec2(x: 2, z: 3.525), yawDegrees: 180),
            makeItem(
                id: "coffee-table-1", kind: .coffeeTable, size: ItemSize(width: 1.2, depth: 0.6, height: 0.43),
                position: Vec2(x: 2, z: 3.05 - gap - 0.3)),
        ]
        let sofa = try #require(connectivity(room, items).first { $0.itemIDs == ["sofa-1"] })
        #expect((sofa.status == .pass) == reached, "\(sofa.message)")
        if !reached {
            #expect(sofa.measurements.first?.name == "widest step to the access point")
        }
    }

    @Test(arguments: [(0.40, true), (0.48, false)], [0.0, 0.017, 0.033])
    func dresserBehindANarrowGapIsReachedOnlyWhenTheGapIsNearItsFront(
        gapDistance: (Double, Bool), phase: Double
    ) throws {
        // A dresser against the bottom wall faces the door; a barrier 0.3 m deep across the room leaves a 0.51 m gap
        // whose near face is `distance` from the dresser's front. The walkway must come within 0.905 m of the front
        // (0.6 m zone + 0.305 m), and at the gap's far mouth its center needs 0.167 m more to clear the gap's corners,
        // so the boundary is 0.905 − 0.3 − 0.167 = 0.438 m. Everything is shifted by `phase` against the grid.
        let (distance, reached) = gapDistance
        let room = try openRoom()
        let front = 4 - 0.5 - phase
        let near = front - distance
        let left = 1.745 + phase
        let items = [
            makeItem(
                id: "dresser-1", kind: .dresser, size: ItemSize(width: 1.2, depth: 0.5, height: 0.8),
                position: Vec2(x: 2 + phase, z: 3.75 - phase), yawDegrees: 180),
            block("block-1", 0, near - 0.3, left, near), block("block-2", left + 0.51, near - 0.3, 4, near),
        ]
        let dresser = try #require(connectivity(room, items).first { $0.itemIDs == ["dresser-1"] })
        #expect((dresser.status == .pass) == reached, "\(dresser.message)")
    }

    @Test(arguments: [(0.40, true), (0.38, true), (0.36, true), (0.34, false), (0.25, false)])
    func queenBedSideNearAWallIsReachedFromThirtySixCentimeters(side: Double, reached: Bool) throws {
        let room = try fixtureCatalog.room("bedroom-rect")
        let door = try #require(room.opening("door-1"))
        var widths: [Double] = []
        // The head from 0 to 4 cm off the wall, against the grid's phase.
        for headGap in [0.0, 0.01, 0.02, 0.03, 0.035, 0.04] {
            let bed = makeItem(
                id: "bed-1", kind: .bed, size: ItemSize(width: 1.52, depth: 2.03, height: 1.0),
                position: Vec2(x: 1.015 + headGap, z: side + 0.76), yawDegrees: 90)
            let layout = makeLayout(items: [bed], roomID: room.id)
            let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
            let sides = report.findings("passageConnectivity").filter { $0.itemIDs == ["bed-1"] }
            #expect(sides.allSatisfy { $0.status == .pass } == reached, "\(headGap): \(sides.map(\.message))")
            if reached {
                #expect(report.findings("bedSideAccess").first?.score == 0)
            }
            // The wall side is the bed's right side (local +x points up the page at yaw 90).
            let context = RuleContext(room: room, layout: layout)
            let wallSide = try #require(context.accessPoints.first { $0.side == .right })
            widths.append(context.reach(from: door, to: wallSide).walkwayWidth)
        }
        let spread = (widths.max() ?? 0) - (widths.min() ?? 0)
        #expect(spread <= 0.03, "walkway widths \(widths)")
    }

    /// A 4 × 4 m room with one door of `width` centered on its top wall (`wall-4`, z = 0).
    private func roomWithDoor(width: Double) throws -> Room {
        try makeRoom(
            outline: [Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 4, z: 4), Vec2(x: 4, z: 0)],
            openings: [
                Opening(
                    id: "door-1", kind: .door, wallID: "wall-4", offset: 2 - width / 2, width: width, sillHeight: 0,
                    height: 2.03, swing: DoorSwing(style: .sliding, hinge: .nearStart, direction: .inward))
            ]
        ).validated()
    }

    /// A use zone 0.4 m square around `point`, as an access point to walk to.
    private func probe(at point: Vec2) -> AccessPoint {
        AccessPoint(
            itemID: "probe", side: .front, position: point,
            useZone: OrientedBox(center: point, width: 0.4, depth: 0.4, yawDegrees: 0))
    }

    @Test(arguments: [0.70, 0.81, 0.91])
    func doorwayWidthDoesNotLimitTheWalkwayInside(_ doorWidth: Double) throws {
        // Walkways are measured inside the room, from 0.30 m in from the middle of the opening (spec section 6).
        let room = try roomWithDoor(width: doorWidth)
        let context = RuleContext(room: room, layout: makeLayout(roomID: room.id))
        let door = try #require(room.opening("door-1"))
        let width = try #require(context.widestPath(from: door, to: probe(at: Vec2(x: 2, z: 2))))
        #expect(width >= 0.91, "a \(doorWidth) m door measured \(width)")
    }

    @Test func aGapInsideTheRoomStillLimitsTheWalkway() throws {
        // Furniture 1.0 m inside the door leaves a 0.70 m gap between x = 1.65 and 2.35.
        let room = try roomWithDoor(width: 0.91)
        let items = [
            makeItem(
                id: "left", kind: .sideboard, size: ItemSize(width: 1.65, depth: 0.45, height: 0.8),
                position: Vec2(x: 0.825, z: 1.225)),
            makeItem(
                id: "right", kind: .sideboard, size: ItemSize(width: 1.65, depth: 0.45, height: 0.8),
                position: Vec2(x: 3.175, z: 1.225)),
        ]
        let context = RuleContext(room: room, layout: makeLayout(items: items, roomID: room.id))
        let door = try #require(room.opening("door-1"))
        let width = try #require(context.widestPath(from: door, to: probe(at: Vec2(x: 2, z: 3))))
        #expect(abs(width - 0.70) <= 0.03, "measured \(width)")
    }

    @Test func grownZoneAcrossTheNotchHoldsOnlyCellsNearTheZone() throws {
        // A thin use zone crossing the notch diagonally, so the room cuts it into two pieces.
        let room = try fixtureCatalog.room("living-l-shaped")
        let context = RuleContext(room: room, layout: makeLayout(roomID: room.id))
        let zone = OrientedBox(center: Vec2(x: 3.7, z: 2.0), width: 0.2, depth: 1.4, yawDegrees: 135)
        let point = AccessPoint(itemID: "probe", side: .front, position: zone.center, useZone: zone)
        let inside = context.outline.clipped(to: zone.shape)
        #expect(inside.area > 0.01)
        // Every cell of the grown zone must lie within 0.305 m (plus the cell's half-diagonal) of the zone's part
        // inside the room, sampled densely.
        var samples: [Vec2] = []
        for u in stride(from: -0.7, through: 0.7, by: 0.01) {
            for v in stride(from: -0.1, through: 0.1, by: 0.01) {
                let sample = zone.center + zone.forward * u + zone.right * v
                if context.outline.contains(sample) { samples.append(sample) }
            }
        }
        let cells = context.grownZoneCells(of: point)
        #expect(!cells.isEmpty)
        let reach = 0.305 + 0.05 * 0.5 * 2.squareRoot() + 0.01
        for cell in cells {
            let center = context.field.center(of: cell)
            #expect(samples.contains { $0.distance(to: center) <= reach }, "\(center)")
        }
    }

    @Test(arguments: ["legroom-36-cm", "legroom-38-cm", "good"])
    func legroomFromThirtySixCentimetersReachesTheSofa(variant: String) throws {
        let report = try fixtureReport("living-rect", variant)
        #expect(report.isValid, "\(report.failingHardRules)")
        let sofa = try #require(report.findings("passageConnectivity").first { $0.itemIDs == ["sofa-1"] })
        #expect(sofa.status == .pass)
    }

    @Test func thirtyCentimetersOfLegroomIsTooTightToStepPast() throws {
        let report = try fixtureReport("living-rect", "legroom-30-cm")
        let sofa = try #require(report.failures("passageConnectivity").first { $0.itemIDs == ["sofa-1"] })
        let step = try #require(sofa.measurements.first)
        #expect(step.name == "widest step to the access point")
        #expect(isClose(step.value, 0.30, within: 0.025))
    }

    @Test func bedTwentyFiveCentimetersFromAWallCannotBeReachedOnThatSide() throws {
        let report = try fixtureReport("bedroom-rect", "bed-25-cm-from-wall")
        #expect(report.failures("passageConnectivity").map(\.itemIDs) == [["bed-1"]])
        #expect(try fixtureReport("bedroom-rect", "bed-against-side-wall").isValid)
    }

    /// Review round 3, finding 2: a dresser whose access point sits in a pocket, reached over the top of a thin
    /// partition W. Inside the reach (the use zone grown by 0.305 m, up to z = 1.405) the best way over W is
    /// 2 × min(1.405 − wTop, 1.62 − 1.405): 0.33 m when W ends at 1.24, 0.41 m when it ends at 1.20.
    @Test(
        arguments: [(1.24, false), (1.20, true)],
        [
            Vec2(x: 0, z: 0), Vec2(x: 0.013, z: 0.027), Vec2(x: 0.025, z: 0.025), Vec2(x: 0.04, z: 0.01),
            Vec2(x: 0.02, z: 0.045),
        ])
    func lastStepIsMeasuredOnlyInsideTheReach(partition: (Double, Bool), phase: Vec2) throws {
        let (wTop, reached) = partition
        let room = try makeRoom(
            outline: [Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 4, z: 4), Vec2(x: 4, z: 0)],
            openings: [
                Opening(
                    id: "door-1", kind: .door, wallID: "wall-1", offset: 1.5, width: 1.0, sillHeight: 0, height: 2.03,
                    swing: DoorSwing(style: .sliding, hinge: .nearStart, direction: .inward))
            ]
        ).validated()
        let (x, z) = (phase.x, phase.z)
        let items = [
            makeItem(
                id: "dresser-1", kind: .dresser, size: ItemSize(width: 1.2, depth: 0.5, height: 0.8),
                position: Vec2(x: 2.5 + x, z: 0.25 + z)),
            block("block-w", 2.1 + x, 0.5 + z, 2.2 + x, wTop + z),
            block("block-t", 1.5 + x, 1.62 + z, 3.5 + x, 1.9 + z),
            block("block-r", 3.2 + x, 0.0, 3.5 + x, 1.9 + z),
        ]
        let dresser = try #require(connectivity(room, items).first { $0.itemIDs == ["dresser-1"] })
        #expect((dresser.status == .pass) == reached, "\(dresser.message)")
    }

    @Test func narrowWalkwayStillBlocksTheSeating() throws {
        let report = try fixtureReport("living-rect", "walkway-20-inches")
        let sofa = try #require(report.failures("passageConnectivity").first { $0.itemIDs == ["sofa-1"] })
        let widest = try #require(sofa.measurements.first)
        #expect(widest.name == "widest path from door-1")
        #expect(isClose(widest.value, 0.51, within: 0.025))
    }
}
