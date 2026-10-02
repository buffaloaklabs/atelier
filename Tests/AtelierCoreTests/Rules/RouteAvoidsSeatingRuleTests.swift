import Foundation
import Testing

@testable import AtelierCore

/// `routeAvoidsSeating`: the main routes between entries do not pass between a seat and what it faces.
struct RouteAvoidsSeatingRuleTests {
    static let rule = RouteAvoidsSeatingRule()

    static func finding(_ report: RuleReport, seat: String) throws -> RuleFinding {
        try #require(report.findings("routeAvoidsSeating").first { $0.itemIDs.first == seat })
    }

    static func length(_ finding: RuleFinding) throws -> Double {
        try #require(finding.measurements.first { $0.key == "routeInCorridor" }).value
    }

    @Test func aRouteBetweenTheSeatAndItsFocalItemFails() throws {
        let report = try fixtureReport("living-narrow", "route-through-seating")
        #expect(report.isValid, "\(report.failingHardRules)")
        let finding = try Self.finding(report, seat: "reading-chair-1")
        #expect(finding.itemIDs == ["reading-chair-1", "bookshelf-1"])
        #expect(finding.openingIDs == ["door-1", "passage-1"])
        let length = try Self.length(finding)
        #expect(isClose(length, 0.91, within: 0.02), "\(length)")
        #expect(finding.status == .fail && finding.score == 0)
        #expect(finding.message.hasPrefix("The route from door-1 to passage-1 runs 3′ 0″"), "\(finding.message)")
        #expect(finding.overlays.contains { $0.kind == .measurement })
        #expect(finding.overlays.contains { $0.kind == .clearance })
    }

    @Test func aRouteBesideTheSeatingPasses() throws {
        let report = try fixtureReport("living-narrow", "good")
        let finding = try Self.finding(report, seat: "sofa-1")
        #expect(try Self.length(finding) == 0)
        #expect(finding.score == 1)
        #expect(finding.message == "No route between entries passes between Three-seat sofa and 45-inch TV.")
    }

    /// A fireplace's corridor runs to the middle of its front.
    @Test func theCorridorToAFireplaceEndsAtItsFront() throws {
        let context = try fixtureContext("living-l-shaped", "good")
        let corridor = try #require(RouteAvoidsSeatingRule.corridors(in: context).first)
        #expect(corridor.shape.vertices.count == 3)
        #expect(corridor.shape.vertices.contains { isClose($0, Vec2(x: 3.0, z: 4.5), within: 1e-9) })
        #expect(corridor.isRoomFixed)
    }

    // MARK: What the room forces (fix round 2, A1)

    /// A made-up room 6 m by 5 m, a door in the middle of each long wall (`wall-4` above, `wall-2` below), and, with
    /// `hearth`, a fireplace on the short `wall-3`, facing into the room. The shortest way between the doors runs
    /// straight down the middle.
    static func hearthRoom(hearth: Bool = true, shift: Vec2 = Vec2(x: 0, z: 0)) throws -> Room {
        let outline = [Vec2(x: 0, z: 0), Vec2(x: 0, z: 5), Vec2(x: 6, z: 5), Vec2(x: 6, z: 0)].map { $0 + shift }
        let features =
            hearth
            ? [
                FixedFeature(
                    id: "fireplace-1", kind: .fireplace,
                    footprint: OrientedBox(
                        center: Vec2(x: 5.75, z: 2.5) + shift, width: 1.5, depth: 0.5, yawDegrees: 270),
                    height: 1.2, blocksFloor: true)
            ] : []
        return try makeRoom(
            outline: outline,
            openings: [
                Opening(
                    id: "door-1", kind: .door, wallID: "wall-4", offset: 2.55, width: 0.9, sillHeight: 0, height: 2),
                Opening(
                    id: "door-2", kind: .door, wallID: "wall-2", offset: 2.55, width: 0.9, sillHeight: 0, height: 2),
            ], fixedFeatures: features
        ).validated()
    }

    /// A 2.2 m sofa facing +x with its back `gap` off `wall-1`, in a conversation zone facing `focal`.
    static func sofa(gap: Double, shift: Vec2 = Vec2(x: 0, z: 0)) -> PlacedItem {
        makeItem(
            id: "sofa-1", kind: .sofa, size: ItemSize(width: 2.2, depth: 0.95, height: 0.85),
            position: Vec2(x: gap + 0.475, z: 2.5) + shift, yawDegrees: 90, zoneID: "conversation")
    }

    static func facingTheHearth(
        gap: Double, extra: [PlacedItem] = [], focal: FocalPoint = .feature(id: "fireplace-1"), hearth: Bool = true,
        zones extraZones: [Zone] = [], shift: Vec2 = Vec2(x: 0, z: 0), reversed: Bool = false
    ) throws -> (PreparedRoom, RuleReport) {
        let room = try hearthRoom(hearth: hearth, shift: shift)
        let prepared = try PreparedRoom(room)
        var items = [sofa(gap: gap, shift: shift)] + extra
        if reversed { items.reverse() }
        let layout = makeLayout(
            items: items, zones: [Zone(id: "conversation", purpose: .conversation, focalPoint: focal)] + extraZones,
            roomID: room.id)
        return (prepared, RuleCatalog.standard.evaluate(prepared: prepared, layout: try layout.validated(in: room)))
    }

    /// The re-review's N1: moving the sofa's back from 0.50 m to 0.70 m off the wall in 1 cm steps changes the soft
    /// score only through the ramp, with no step at a walkway's width.
    @Test func theWayBehindASeatRampsTheMarkdownWithoutAStep() throws {
        var previous: RuleReport?
        var scores: [Double] = []
        for step in 0...20 {
            let gap = 0.50 + Double(step) * 0.01
            let (_, report) = try Self.facingTheHearth(gap: gap)
            #expect(report.isValid, "\(gap): \(report.failingHardRules)")
            let score = try #require(report.score("routeAvoidsSeating"))
            scores.append(score)
            if let previous {
                // The ramp runs over 0.26 m (0.35 m to 0.61 m), so 1 cm moves the rule's score at most 1 / 26.
                #expect(abs(score - (previous.score("routeAvoidsSeating") ?? 0)) <= 0.01 / 0.26 + 0.002, "\(gap)")
                #expect(abs(report.softScore - previous.softScore) < 0.01, "\(gap)")
            }
            previous = report
        }
        // A share that is not exactly 1 never prints as 100%.
        let (_, nearlyAll) = try Self.facingTheHearth(gap: 0.609)
        let message = try Self.finding(nearlyAll, seat: "sofa-1").message
        #expect(!message.contains("100%"), "\(message)")
        // At 0.50 m the layout answers for part of the crossing; from 0.61 m, for all of it.
        #expect(scores.first! > 0 && scores.first! < 1, "\(scores)")
        #expect(scores.last! == scores[11], "\(scores)")
    }

    /// Fix round 3, A1: the way around is measured with the seat squared to the room, so turning the sofa up to 3°
    /// either way of its allowed yaw (toward the wall behind it or away) changes neither W nor the rule's score, since
    /// the crossing is longer than the acceptable range at every turn.
    @Test func turningTheSeatAFewDegreesGainsNothing() throws {
        var readings: [(score: Double, wayAround: Double)] = []
        for turn in [-3.0, -2, -1, 0, 1, 2, 3] {
            var seat = Self.sofa(gap: 0.55)
            seat.yawDegrees = 90 + turn
            let room = try Self.hearthRoom()
            let layout = makeLayout(
                items: [seat],
                zones: [Zone(id: "conversation", purpose: .conversation, focalPoint: .feature(id: "fireplace-1"))],
                roomID: room.id)
            let report = RuleCatalog.standard.evaluate(room: room, layout: try layout.validated(in: room))
            let finding = try Self.finding(report, seat: "sofa-1")
            #expect(try Self.length(finding) > 0.3, "\(turn)")
            let wayAround = try #require(finding.measurements.first { $0.key == "wayAround" }).value
            readings.append((try #require(finding.score), wayAround))
        }
        #expect(readings.allSatisfy { $0.wayAround == readings[3].wayAround }, "\(readings)")
        #expect(readings.allSatisfy { abs($0.score - readings[3].score) < 1e-9 }, "\(readings)")
        #expect(readings[3].score > 0 && readings[3].score < 1, "\(readings)")
    }

    /// The way around is measured in the room with only the seat and its corridor: items that close the way behind
    /// the sofa buy nothing.
    @Test func closingTheWayBehindWithOtherItemsChangesNothing() throws {
        let plants = [0.8, 1.6, 2.4, 3.2, 4.0].enumerated().map { index, z in
            makeItem(
                id: "plant-\(index + 1)", kind: .plant, size: ItemSize(width: 0.4, depth: 0.4, height: 1.0),
                position: Vec2(x: 0.45, z: z))
        }
        let (_, open) = try Self.facingTheHearth(gap: 0.9)
        let (_, closed) = try Self.facingTheHearth(gap: 0.9, extra: plants)
        let judged = try Self.finding(open, seat: "sofa-1")
        #expect(judged.score == 0, "\(judged.message)")
        #expect(try Self.finding(closed, seat: "sofa-1").score == judged.score)
    }

    /// The re-review's N2: a point on a wall is the layout's choice and is judged exactly as the TV hung there.
    @Test func aWallPointBehindATVIsJudgedAsTheTV() throws {
        let tv = makeItem(
            id: "tv-1", kind: .tv, size: ItemSize(width: 1.2, depth: 0.05, height: 0.7),
            position: Vec2(x: 5.975, z: 2.5),
            yawDegrees: 270, elevation: 1.2, mount: .wall, zoneID: "conversation")
        let (_, onTheTV) = try Self.facingTheHearth(gap: 0.1, extra: [tv], focal: .item(id: "tv-1"), hearth: false)
        let (_, onTheWall) = try Self.facingTheHearth(
            gap: 0.1, extra: [tv], focal: .wallPoint(wallID: "wall-3", offset: 2.5), hearth: false)
        let tvFinding = try Self.finding(onTheTV, seat: "sofa-1")
        #expect(tvFinding.score == 0, "\(tvFinding.message)")
        #expect(try Self.finding(onTheWall, seat: "sofa-1").score == 0)
        #expect(onTheTV.score("routeAvoidsSeating") == onTheWall.score("routeAvoidsSeating"))
    }

    /// The re-review's N5: every seat gets its finding, whether the room forces its crossing or not.
    @Test func everySeatGetsAFinding() throws {
        let chair = makeItem(
            id: "armchair-1", kind: .armchair, size: ItemSize(width: 0.85, depth: 0.85, height: 0.85),
            position: Vec2(x: 4.8, z: 4.4), yawDegrees: 180, zoneID: "reading")
        let (_, report) = try Self.facingTheHearth(
            gap: 0.1, extra: [chair],
            zones: [Zone(id: "reading", purpose: .reading, focalPoint: .wallPoint(wallID: "wall-4", offset: 1.2))])
        let findings = report.findings("routeAvoidsSeating")
        #expect(findings.map { $0.itemIDs.first } == ["sofa-1", "armchair-1"], "\(findings.map(\.message))")
        #expect(findings.allSatisfy { $0.status == .pass })
        let forced = try Self.finding(report, seat: "sofa-1")
        #expect(forced.score == 1)
        #expect(forced.message.contains("no way around its view is left"), "\(forced.message)")
        #expect(forced.measurements.contains { $0.key == "wayAround" })
    }

    /// The L-shaped room's main area is 3.0 m deep with the hearth on its long wall: a sofa facing it squarely leaves
    /// no way between the door and the passage around its view, and the finding scores 1 and says why.
    @Test func theLShapedRoomsHearthScoresOneWithTheReason() throws {
        let report = try fixtureReport("living-l-shaped", "good")
        let finding = try Self.finding(report, seat: "sofa-1")
        #expect(finding.score == 1, "\(finding.message)")
        #expect(finding.message.contains("no way around its view is left"), "\(finding.message)")
        let wayAround = try #require(finding.measurements.first { $0.key == "wayAround" })
        #expect(wayAround.value < 0.35)
    }

    @Test func theResultDoesNotDependOnWhereTheRoomSitsOrTheItemOrder() throws {
        let plant = makeItem(
            id: "plant-1", kind: .plant, size: ItemSize(width: 0.4, depth: 0.4, height: 1.0),
            position: Vec2(x: 1.0, z: 4.5))
        // Forced (0.1 m), on the ramp (0.5 m) and judged in full (0.9 m); shifted by an odd amount, by half a cell and
        // by a whole one.
        for gap in [0.1, 0.5, 0.9] {
            let (_, here) = try Self.facingTheHearth(gap: gap, extra: [plant])
            let wayHere = try Self.finding(here, seat: "sofa-1").measurements.first { $0.key == "wayAround" }?.value
            for shift in [Vec2(x: 3.137, z: -2.291), Vec2(x: 0.025, z: 0.025), Vec2(x: 0.05, z: -0.05)] {
                var moved = plant
                moved.position = moved.position + shift
                let (_, there) = try Self.facingTheHearth(gap: gap, extra: [moved], shift: shift, reversed: true)
                #expect(here.score("routeAvoidsSeating") == there.score("routeAvoidsSeating"), "\(gap) \(shift)")
                let wayThere = try Self.finding(there, seat: "sofa-1").measurements.first { $0.key == "wayAround" }?
                    .value
                #expect(wayHere == wayThere, "\(gap) \(shift)")
            }
        }
    }

    /// The re-review's N9: the way around is searched once per seat pose, focal point and pair, only when the route
    /// crosses the corridor, and the prepared room keeps it across layouts that leave the seat where it is.
    @Test func theWayAroundIsSearchedOnceAndOnlyWhenARouteCrosses() throws {
        let room = try Self.hearthRoom()
        let prepared = try PreparedRoom(room)
        func evaluate(_ items: [PlacedItem], focal: FocalPoint = .feature(id: "fireplace-1")) throws {
            let layout = makeLayout(
                items: items, zones: [Zone(id: "conversation", purpose: .conversation, focalPoint: focal)],
                roomID: room.id)
            _ = RuleCatalog.standard.evaluate(prepared: prepared, layout: try layout.validated(in: room))
        }
        try evaluate([Self.sofa(gap: 0.5)])
        #expect(prepared.wayAroundSearches == 1)
        let plant = makeItem(
            id: "plant-1", kind: .plant, size: ItemSize(width: 0.4, depth: 0.4, height: 1.0),
            position: Vec2(x: 1.0, z: 4.5))
        try evaluate([Self.sofa(gap: 0.5), plant])
        #expect(prepared.wayAroundSearches == 1)
        try evaluate([Self.sofa(gap: 0.6)])
        #expect(prepared.wayAroundSearches == 2)
        // A sofa by the far wall, facing the hearth from beside the door: the route does not cross its corridor.
        var aside = Self.sofa(gap: 0.5)
        aside.position = Vec2(x: 4.7, z: 4.4)
        aside.yawDegrees = 180
        try evaluate([aside])
        #expect(prepared.wayAroundSearches == 2)
    }

    @Test func oneEntryIsNotApplicable() throws {
        let report = try fixtureReport("living-rect", "good")
        let findings = report.findings("routeAvoidsSeating")
        #expect(findings.count == 1 && findings[0].status == .notApplicable)
        #expect(findings[0].message == "The room has fewer than two entries, so no route crosses it.")
    }

    @Test func noSeatWithAFocalPointIsNotApplicable() throws {
        let room = try fixtureCatalog.room("living-narrow")
        var layout = try fixtureCatalog.layout(room: "living-narrow", variant: "route-through-seating")
        for index in layout.zones.indices { layout.zones[index].focalPoint = nil }
        layout.items.removeAll { $0.kind == .tv }
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        let findings = report.findings("routeAvoidsSeating")
        #expect(findings.count == 1 && findings[0].status == .notApplicable)
        #expect(findings[0].message == "No seat faces a focal point.")
    }

    /// The route is the one `primaryWalkway` draws, searched once per pair of entries and shared.
    @Test func theRouteIsTheOnePrimaryWalkwayDrawsAndIsSearchedOnce() throws {
        for mode in [EvaluationMode.full, .scores] {
            let prepared = try PreparedRoom(fixtureCatalog.room("living-dining-open"))
            let layout = try fixtureCatalog.layout(room: "living-dining-open", variant: "good")
            let context = RuleContext(prepared: prepared, layout: layout, buildsDetail: mode == .full)
            _ = RuleCatalog.standard.evaluate(context: context, mode: mode)
            // Three entries, three pairs, each route searched once.
            #expect(context.mainRouteSearches == 3, "\(mode)")
        }
        let report = try fixtureReport("living-narrow", "route-through-seating")
        let failing = try Self.finding(report, seat: "reading-chair-1")
        let walkway = try #require(
            report.findings("primaryWalkway").first { $0.openingIDs == Array(failing.openingIDs.prefix(2)) })
        let drawn = walkway.overlays.first { $0.kind == .walkway }?.geometry
        #expect(drawn != nil && drawn == failing.overlays.first { $0.kind == .walkway }?.geometry)
    }

    @Test func aCorridorClipsARouteExactly() {
        let square = ConvexShape.hull(of: [
            Vec2(x: 0, z: 0), Vec2(x: 2, z: 0), Vec2(x: 2, z: 2), Vec2(x: 0, z: 2), Vec2(x: 1, z: 1),
        ])
        #expect(square.vertices.count == 4)
        #expect(isClose(square.lengthInside(Segment(a: Vec2(x: -1, z: 1), b: Vec2(x: 3, z: 1))), 2, within: 1e-12))
        #expect(isClose(square.lengthInside(Segment(a: Vec2(x: 1, z: 1), b: Vec2(x: 1, z: 5))), 1, within: 1e-12))
        #expect(square.lengthInside(Segment(a: Vec2(x: 3, z: 0), b: Vec2(x: 3, z: 2))) == 0)
        // A route that clips the corner runs a short way inside.
        let clip = square.lengthInside(Segment(a: Vec2(x: 1.7, z: -0.1), b: Vec2(x: 2.1, z: 0.3)))
        #expect(isClose(clip, 0.2 * 2.0.squareRoot(), within: 1e-12))
        let route = [Vec2(x: -1, z: 0.5), Vec2(x: 1, z: 0.5), Vec2(x: 1, z: 3)]
        #expect(isClose(RouteAvoidsSeatingRule.length(of: route, inside: square), 2.5, within: 1e-12))
    }

    @Test func thresholdsAndConstantsAreDeclared() {
        let c = RuleConstants.standard
        #expect(c.routeInCorridorIdeal == 0...0 && c.routeInCorridorAcceptable == 0...0.30)
        let thresholds = Self.rule.thresholds(c)
        #expect(thresholds.map(\.key) == ["routeInCorridor", "wayAround"])
        #expect(
            thresholds[0].ideal == c.routeInCorridorIdeal && thresholds[0].acceptable == c.routeInCorridorAcceptable)
        #expect(Self.rule.constantsRead.contains("routeInCorridorIdeal"))
        #expect(Self.rule.constantsRead.contains("routeInCorridorAcceptable"))
        #expect(Self.rule.constantsRead.contains("minimumPassageWidth"))
        #expect(Self.rule.severity == .soft(weight: 2))
        let ids = RuleCatalog.standard.rules.map(\.id)
        #expect(ids.firstIndex(of: "routeAvoidsSeating") == ids.firstIndex(of: "primaryWalkway").map { $0 + 1 })
    }
}
