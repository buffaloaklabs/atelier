import Foundation
import Testing

@testable import AtelierCore

/// `frontIsOpen`: what is used from its front has open floor in front of it.
struct FrontIsOpenRuleTests {
    static let rule = FrontIsOpenRule()

    static func finding(_ report: RuleReport, _ item: String) throws -> RuleFinding {
        try #require(report.findings("frontIsOpen").first { $0.itemIDs == [item] })
    }

    static func clear(_ finding: RuleFinding) throws -> Double {
        try #require(finding.measurements.first).value
    }

    /// `living-rect/good` with `change` applied, evaluated with `constants`.
    static func livingRoom(
        constants: RuleConstants = .standard, _ change: (inout Layout) -> Void = { _ in }
    ) throws -> RuleReport {
        let room = try fixtureCatalog.room("living-rect")
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        change(&layout)
        return RuleCatalog.standard.evaluate(room: room, layout: try layout.validated(in: room), constants: constants)
    }

    @Test func aSideTableFacingTheWallFails() throws {
        let report = try fixtureReport("living-rect", "side-table-facing-wall")
        #expect(report.isValid)
        let finding = try Self.finding(report, "side-table-1")
        #expect(finding.measurements.first?.key == "clearAheadOfDrawer")
        #expect(isClose(try Self.clear(finding), 0.05, within: 0.005))
        #expect(finding.score == 0 && finding.status == .fail)
        #expect(finding.measurements.first?.ideal == 0.40...Double.infinity)
        #expect(finding.measurements.first?.acceptable == 0.20...Double.infinity)
    }

    @Test func theGoodLivingRoomIsOpenInFront() throws {
        let report = try fixtureReport("living-rect", "good")
        let findings = report.findings("frontIsOpen")
        #expect(
            findings.map(\.itemIDs) == [
                ["tv-stand-1"], ["sofa-1"], ["armchair-1"], ["side-table-1"], ["reading-chair-1"], ["bookshelf-1"],
            ])
        #expect(findings.allSatisfy { $0.score == 1 }, "\(findings.map(\.message))")
    }

    /// The sofa's coffee table stands in front of it, so the sweep passes over it and reads the floor beyond, up to the
    /// TV stand.
    @Test func aSeatIsNotFailedForItsCoffeeTable() throws {
        let report = try fixtureReport("living-rect", "good")
        #expect(try Self.clear(Self.finding(report, "sofa-1")) > 2.5)
        // A table 0.25 m from the sofa is too close for `coffeeTableGap`, which judges it; `frontIsOpen` passes over it.
        let close = try Self.livingRoom { layout in
            let index = try! #require(layout.items.firstIndex { $0.id == "coffee-table-1" })
            layout.items[index].position.z = 4.405 - 0.475 - 0.25 - 0.3
        }
        #expect(try Self.finding(close, "sofa-1").score == 1)
        #expect(close.score("coffeeTableGap") == 0)
    }

    /// Fix round 1, A2: a seat's coffee table is passed over at any gap, so moving it 1 mm at a time across the edges of
    /// `coffeeTableGap`'s range changes the soft score only by what `coffeeTableGap` accounts for.
    @Test func movingTheCoffeeTableChangesTheScoreOnlyThroughCoffeeTableGap() throws {
        func report(gap: Double) throws -> RuleReport {
            // The sofa's front edge is at z 3.93; the table is 0.6 m deep.
            try Self.livingRoom { layout in
                let index = try! #require(layout.items.firstIndex { $0.id == "coffee-table-1" })
                layout.items[index].position.z = 3.93 - gap - 0.3
            }
        }
        for start in [0.29, 0.50] {
            var previous = try report(gap: start)
            for step in 1...20 {
                let gap = start + Double(step) * 0.001
                let current = try report(gap: gap)
                #expect(current.score("frontIsOpen") == previous.score("frontIsOpen"), "\(gap)")
                let weights = current.summaries.compactMap { summary in
                    summary.score == nil
                        ? nil : RuleCatalog.standard.rules.first { $0.id == summary.ruleID }?.severity.weight
                }.reduce(0, +)
                let byGap =
                    2 * ((current.score("coffeeTableGap") ?? 0) - (previous.score("coffeeTableGap") ?? 0)) / weights
                let residual = current.softScore - previous.softScore - byGap
                #expect(abs(residual) < 0.001, "\(gap): \(residual)")
                previous = current
            }
        }
    }

    /// Fix round 2, A2: sliding an ottoman or a coffee table sideways across a chair's front corner in 1 mm steps
    /// never changes `frontIsOpen` for the chair: they never block a lounge seat. The soft score moves by under 0.001
    /// a step (fix round 3).
    @Test func slidingAPieceAcrossAChairsFrontCornerChangesNothingHere() throws {
        let room = try fixtureCatalog.room("living-rect")
        let chair = makeItem(
            id: "armchair-1", kind: .armchair, size: ItemSize(width: 0.85, depth: 0.85, height: 0.85),
            position: Vec2(x: 3.0, z: 2.5), yawDegrees: 270)
        for (kind, width, depth, ahead) in [
            (FurnitureKind.ottoman, 0.45, 0.45, 0.1), (FurnitureKind.coffeeTable, 1.0, 0.5, 0.4),
        ] {
            var scores: Set<Double> = []
            var previousSoft: Double?
            for step in 0...60 {
                let offset = 0.40 + Double(step) * 0.001
                let piece = makeItem(
                    id: "piece-1", kind: kind, size: ItemSize(width: width, depth: depth, height: 0.42),
                    position: Vec2(x: 2.575 - ahead - depth / 2, z: 2.5 + offset), yawDegrees: 90)
                let layout = makeLayout(items: [chair, piece], roomID: room.id)
                let report = RuleCatalog.standard.evaluate(room: room, layout: try layout.validated(in: room))
                scores.insert(try #require(try Self.finding(report, "armchair-1").score))
                // The soft score moves only through rules that read the piece's place continuously, such as `balance`.
                if let previousSoft {
                    #expect(abs(report.softScore - previousSoft) < 0.001, "\(kind) \(offset)")
                }
                previousSoft = report.softScore
            }
            #expect(scores == [1], "\(kind): \(scores)")
        }
    }

    /// Fix round 2, A3: a focal item other than a TV (here a bookshelf 0.2 m ahead) is an obstacle like anything else.
    @Test func aSeatIsMarkedDownForABookshelfItFacesUpClose() throws {
        let room = try fixtureCatalog.room("living-rect")
        let chair = makeItem(
            id: "armchair-1", kind: .armchair, size: ItemSize(width: 0.85, depth: 0.85, height: 0.85),
            position: Vec2(x: 1.0, z: 2.5), yawDegrees: 270, zoneID: "reading")
        let shelf = makeItem(
            id: "bookshelf-1", kind: .bookshelf, size: ItemSize(width: 0.9, depth: 0.35, height: 1.8),
            position: Vec2(x: 0.175, z: 2.5), yawDegrees: 90, zoneID: "reading")
        let layout = makeLayout(
            items: [chair, shelf],
            zones: [Zone(id: "reading", purpose: .reading, focalPoint: .item(id: "bookshelf-1"))], roomID: room.id)
        let report = RuleCatalog.standard.evaluate(room: room, layout: try layout.validated(in: room))
        let finding = try Self.finding(report, "armchair-1")
        #expect(isClose(try Self.clear(finding), 0.225, within: 1e-4))
        #expect(try #require(finding.score) < 0.1)
    }

    @Test func aSeatIsNotFailedForAnOttomanInFrontOfIt() throws {
        let report = try Self.livingRoom { layout in
            layout.items.append(
                makeItem(
                    id: "ottoman-1", kind: .ottoman, size: ItemSize(width: 0.45, depth: 0.45, height: 0.42),
                    position: Vec2(x: 2.65, z: 3.425), yawDegrees: 270))
        }
        // The lounge chair at the sofa's end faces -x; the ottoman 0.03 m ahead of it is passed over.
        #expect(try Self.clear(Self.finding(report, "armchair-1")) > 1)
    }

    /// A seat's zone's focal item, with the stand under a TV, is passed over at any distance.
    @Test func aSeatIsNotFailedForTheTVItFaces() throws {
        // The armchair pulled up 0.4 m from the TV stand, facing it, in the media zone whose focal point is the TV.
        func report(_ constants: RuleConstants) throws -> RuleReport {
            try Self.livingRoom(constants: constants) { layout in
                let index = try! #require(layout.items.firstIndex { $0.id == "armchair-1" })
                layout.items[index].position = Vec2(x: 2.2, z: 0.45 + 0.4 + 0.425)
                layout.items[index].yawDegrees = 180
            }
        }
        // Passed over at 0.4 m, closer than `tvViewingDistance` accepts, the stand and TV leave the floor to wall-4.
        #expect(isClose(try Self.clear(Self.finding(report(.standard), "armchair-1")), 0.85, within: 1e-4))
    }

    /// Fix round 1, A5: a front edge that starts inside another item (an invalid pose) reads 0 wherever the room sits,
    /// since a sweep from inside an item is undefined. In `living-rect/good` with the side table pushed 0.15 m into the
    /// lounge chair, the table's front edge starts inside the chair. In `table-overlaps-sofa` the coffee table pushed
    /// into the sofa gave 1 or 0.21 by position before round 1; since fix round 2 a coffee table never blocks a sofa, and
    /// the reading is the same everywhere too.
    @Test func aFrontEdgeInsideAnotherItemReadsZeroWhereverTheRoomSits() throws {
        let room = try fixtureCatalog.room("living-rect")
        var pushed = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        for index in pushed.items.indices where ["side-table-1", "table-lamp-1"].contains(pushed.items[index].id) {
            pushed.items[index].position = Vec2(x: 3.3, z: 3.95)
        }
        let overlapping = try fixtureCatalog.layout(room: "living-rect", variant: "table-overlaps-sofa")
        for shift in [Vec2(x: 0, z: 0), Vec2(x: 3.137, z: -2.291), Vec2(x: 37.5, z: -12.25)] {
            var movedRoom = room
            movedRoom.outline = room.outline.map { $0 + shift }
            movedRoom.walls = room.walls.map {
                Wall(id: $0.id, start: $0.start + shift, end: $0.end + shift, height: $0.height)
            }
            let validRoom = try movedRoom.validated()
            func report(_ layout: Layout) throws -> RuleReport {
                var moved = layout
                moved.items = layout.items.map { item in
                    var item = item
                    item.position = item.position + shift
                    return item
                }
                return RuleCatalog.standard.evaluate(room: validRoom, layout: try moved.validated(in: validRoom))
            }
            let table = try Self.finding(try report(pushed), "side-table-1")
            #expect(try Self.clear(table) == 0 && table.score == 0, "\(shift)")
            #expect(try Self.finding(try report(overlapping), "sofa-1").score == 1, "\(shift)")
        }
    }

    @Test func eachKindHasItsUseDepth() {
        let c = RuleConstants.standard
        #expect(FrontIsOpenRule.useDepth(of: .bookshelf, c) == 0.76)
        #expect(FrontIsOpenRule.useDepth(of: .dresser, c) == 1.07)
        #expect(FrontIsOpenRule.useDepth(of: .sideTable, c) == 0.40)
        #expect(FrontIsOpenRule.useDepth(of: .nightstand, c) == 0.40)
        for kind in [FurnitureKind.sofa, .loveseat, .sectional, .armchair, .bench, .tvStand, .sideboard, .wardrobe] {
            #expect(FrontIsOpenRule.useDepth(of: kind, c) == c.accessZoneDepth, "\(kind)")
        }
        for kind in [
            FurnitureKind.desk, .deskChair, .diningChair, .bed, .coffeeTable, .consoleTable, .diningTable, .ottoman,
            .plant, .rug,
        ] {
            #expect(FrontIsOpenRule.useDepth(of: kind, c) == nil, "\(kind)")
        }
    }

    @Test func nothingUsedFromItsFrontIsNotApplicable() throws {
        let report = try Self.livingRoom { layout in
            layout.items.removeAll { FrontIsOpenRule.useDepth(of: $0.kind, .standard) != nil }
        }
        let findings = report.findings("frontIsOpen")
        #expect(findings.count == 1 && findings[0].status == .notApplicable)
    }

    @Test func thresholdsAndConstantsAreDeclared() {
        let c = RuleConstants.standard
        #expect(c.frontUseDepthShelving == 0.76 && c.frontUseDepthDresser == 1.07)
        #expect(c.frontUseDepthShelvingKnee == 0.61 && c.frontUseDepthDresserKnee == 0.91)
        #expect(c.frontUseDepthSmallTable == 0.40 && c.frontOpenAcceptableShare == 0.5)
        let thresholds = Self.rule.thresholds(c)
        #expect(
            thresholds.map(\.key) == ["clearAhead", "clearAheadOfShelf", "clearAheadOfDresser", "clearAheadOfDrawer"])
        #expect(thresholds[2].ideal == 1.07...Double.infinity && thresholds[2].acceptable == 0.455...Double.infinity)
        #expect(thresholds[2].knee == SoftScore.Knee(value: 0.91, score: 0.8))
        for name in [
            "frontUseDepthShelving", "frontUseDepthShelvingKnee", "frontUseDepthDresser", "frontUseDepthDresserKnee",
            "twoTierKneeScore", "frontUseDepthSmallTable", "frontOpenAcceptableShare", "accessZoneDepth",
        ] {
            #expect(Self.rule.constantsRead.contains(name), "\(name)")
        }
        // The other rules' ranges no longer decide what is passed over (fix round 1, A2).
        #expect(!Self.rule.constantsRead.contains("coffeeTableGapAcceptable"))
        #expect(Self.rule.severity == .soft(weight: 2))
        let ids = RuleCatalog.standard.rules.map(\.id)
        #expect(ids.firstIndex(of: "frontIsOpen") == ids.firstIndex(of: "wallAnchoring").map { $0 + 1 })
    }
}
