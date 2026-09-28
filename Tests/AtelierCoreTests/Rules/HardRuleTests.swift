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

    // MARK: noOverlap

    @Test func noOverlapPassesOnGoodLayout() throws {
        expectAllPass(try fixtureReport("living-rect", "good"), "noOverlap")
    }

    @Test func tableOverlappingSofaFailsNoOverlap() throws {
        let failure = try onlyFailure(try fixtureReport("living-rect", "table-overlaps-sofa"), "noOverlap")
        #expect(Set(failure.itemIDs) == ["sofa-1", "coffee-table-1"])
        #expect(try #require(failure.measurements.first).value > 0.2)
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

    @Test func rugBeforeTheFireplaceIsExempt() throws {
        let room = try fixtureCatalog.room("living-l-shaped")
        let rug = makeItem(
            id: "rug-1", kind: .rug, size: ItemSize(width: 1.5, depth: 0.8, height: 0.01),
            position: Vec2(x: 3, z: 4.05))
        let report = RuleCatalog.standard.evaluate(room: room, layout: makeLayout(items: [rug], roomID: room.id))
        #expect(report.failures("fireplaceClear").isEmpty)
    }

    // MARK: passageConnectivity

    @Test func passageConnectivityPassesOnGoodLayouts() throws {
        for room in ["living-rect", "bedroom-rect", "office-small", "dining-rect"] {
            expectAllPass(try fixtureReport(room, "good"), "passageConnectivity")
        }
    }

    @Test func narrowWalkwayFailsPassageConnectivityAtTheSofa() throws {
        let report = try fixtureReport("living-rect", "walkway-20-inches")
        let failures = report.failures("passageConnectivity")
        let sofa = try #require(failures.first { $0.itemIDs == ["sofa-1"] })
        #expect(sofa.openingIDs == ["door-1"])
        let widest = try #require(sofa.measurements.first)
        #expect(widest.value < 0.61 && widest.value >= 0.45)
        #expect(widest.acceptable?.lowerBound == 0.61)
    }

    @Test func emptyRoomConnectsItsDoorToEveryPointAt91Centimeters() throws {
        let room = try fixtureCatalog.room("living-rect")
        let context = RuleContext(room: room, layout: makeLayout(roomID: room.id))
        let door = try #require(room.opening("door-1"))
        for x in stride(from: 0.1, through: 4.2, by: 0.25) {
            for z in stride(from: 0.1, through: 4.8, by: 0.25) {
                #expect(context.reaches(from: door, to: Vec2(x: x, z: z), width: 0.91), "(\(x), \(z))")
            }
        }
    }

    @Test func pointBehindAClosedWallIsNotReached() throws {
        let room = try fixtureCatalog.room("living-rect")
        // A wall of bookshelves across the room at z 3.
        let shelves = (0..<5).map { index in
            makeItem(
                id: "bookshelf-\(index + 1)", kind: .bookshelf, size: ItemSize(width: 0.9, depth: 0.35, height: 1.8),
                position: Vec2(x: 0.45 + Double(index) * 0.85, z: 3))
        }
        let context = RuleContext(room: room, layout: makeLayout(items: shelves, roomID: room.id))
        let door = try #require(room.opening("door-1"))
        #expect(context.reaches(from: door, to: Vec2(x: 2, z: 2), width: 0.61))
        #expect(!context.reaches(from: door, to: Vec2(x: 2, z: 4), width: 0.61))
    }
}
