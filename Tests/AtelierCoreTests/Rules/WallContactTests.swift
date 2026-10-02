import Foundation
import Testing

@testable import AtelierCore

/// An item that `containment` accepts because it pokes less than its 1 cm tolerance into a wall is judged as if it
/// stood flush against that wall.
struct WallContactTests {
    /// A 5 × 4 m room with a sliding door in its top wall (`wall-4`, z = 0) between x = 2.1 and 3.0.
    private func room() throws -> Room {
        try makeRoom(
            outline: [Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 5, z: 4), Vec2(x: 5, z: 0)],
            openings: [
                Opening(
                    id: "door-1", kind: .door, wallID: "wall-4", offset: 2.0, width: 0.9, sillHeight: 0,
                    height: 2.03, swing: DoorSwing(style: .sliding, hinge: .nearStart, direction: .inward))
            ]
        ).validated()
    }

    /// Where an item stands and the wall it is pushed into.
    enum Wall: String, CaseIterable, Sendable {
        /// The bottom wall (z = 4), behind the item: it faces up the page.
        case behind
        /// The left wall (x = 0), beside the item, which stands in the bottom-left corner.
        case side
    }

    struct Piece: Sendable, CustomStringConvertible {
        var kind: FurnitureKind
        var size: ItemSize
        var description: String { kind.rawValue }
    }

    static let pieces = [
        Piece(kind: .bed, size: ItemSize(width: 1.0, depth: 2.0, height: 0.6)),
        Piece(kind: .bookshelf, size: ItemSize(width: 0.9, depth: 0.35, height: 1.8)),
        Piece(kind: .sofa, size: ItemSize(width: 2.1, depth: 0.95, height: 0.85)),
        Piece(kind: .desk, size: ItemSize(width: 1.4, depth: 0.7, height: 0.75)),
        Piece(kind: .diningTable, size: ItemSize(width: 1.8, depth: 0.9, height: 0.75)),
    ]

    /// The rules that measure from an item's edge to a wall. Others, such as `deadZone`, move smoothly with the item.
    static let wallRules: Set<RuleID> = [
        "passageConnectivity", "wallAnchoring", "bedSideAccess", "deskChairClearance", "diningClearance", "rugSizing",
        "furnitureScale",
    ]

    /// Expects `report` to agree with `reference`: `containment` passes, validity is the same, the scores of `rules`
    /// are within 0.01, and no finding says it could not measure.
    private func expectJudgedAlike(
        _ report: RuleReport, _ reference: RuleReport, rules: Set<RuleID>, _ label: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        #expect(report.failures("containment").isEmpty, "\(label)", sourceLocation: sourceLocation)
        #expect(
            report.isValid == reference.isValid, "\(label): \(report.failures("passageConnectivity").map(\.message))",
            sourceLocation: sourceLocation)
        for summary in reference.summaries where rules.contains(summary.ruleID) {
            let other = try #require(report.summary(summary.ruleID), sourceLocation: sourceLocation)
            switch (summary.score, other.score) {
            case (nil, nil):
                break
            case (let a?, let b?):
                #expect(
                    abs(a - b) <= 0.01, "\(summary.ruleID), \(label): \(a), then \(b)", sourceLocation: sourceLocation)
            default:
                Issue.record(
                    "\(summary.ruleID), \(label): \(String(describing: summary.score)), then \(String(describing: other.score))",
                    sourceLocation: sourceLocation)
            }
        }
        let unmeasured = report.findings.filter { $0.message.contains("Could not measure") }
        #expect(unmeasured.isEmpty, "\(label): \(unmeasured.map(\.message))", sourceLocation: sourceLocation)
    }

    /// The yaws of the re-review's poses: square to the walls, and turned 0.1°, 0.3° and 0.5° either way.
    static let turns = [180.0, 179.9, 180.1, 179.7, 180.3, 179.5, 180.5]

    /// `piece` facing up the page, turned to `yaw`, against `wall` with its deepest corner `depth` meters into it. In
    /// the `.side` case its back also touches the bottom wall.
    private func layout(_ piece: Piece, against wall: Wall, depth: Double, yaw: Double = 180, in room: Room)
        -> Layout
    {
        var item = PlacedItem(
            id: "\(piece.kind.rawValue)-1", kind: piece.kind, name: piece.kind.rawValue, size: piece.size,
            position: .zero, yawDegrees: yaw, elevation: 0, mount: .floor, locked: false, placedBy: .designer,
            zoneID: nil, rationale: nil)
        let corners = item.footprint.corners
        let maxZ = corners.map(\.z).max() ?? 0
        switch wall {
        case .behind: item.position = Vec2(x: 2.5, z: 4 + depth - maxZ)
        case .side: item.position = Vec2(x: -depth - (corners.map(\.x).min() ?? 0), z: 4 - maxZ)
        }
        return makeLayout(items: [item], roomID: room.id)
    }

    @Test(arguments: pieces, Wall.allCases)
    func anItemWithinToleranceOfAWallIsJudgedAsFlush(piece: Piece, wall: Wall) throws {
        let room = try room()
        let flush = RuleCatalog.standard.evaluate(room: room, layout: layout(piece, against: wall, depth: 0, in: room))
        #expect(flush.isValid, "\(flush.findings.filter { $0.status == .fail }.map(\.message))")
        for depth in [0.005, 0.009] {
            let report = RuleCatalog.standard.evaluate(
                room: room, layout: layout(piece, against: wall, depth: depth, in: room))
            try expectJudgedAlike(report, flush, rules: Self.wallRules, "\(depth) m into the wall")
        }
    }

    /// Finding 1 of the re-review (its defect N1): an item turned a fraction of a degree against the wall it touches
    /// reads as touching it, and the wall beside its other edges does not stop a sweep until it reaches the edge's end
    /// inset into the strip (rulings of 2026-09-28 and 2026-09-29). All 120 poses score as the square pose does. With
    /// a 1 cm inset, a bed's foot and a desk's chair side, 5 mm into the side wall and turned 0.5°, read 0.573 m and
    /// scored 0 (the M2 review's finding 4); with a tenth of the edge they read the floor beyond, which
    /// `theFootAndChairSideBesideATurnedWallReadTheFloorBeyond` pins.
    @Test(arguments: pieces, Wall.allCases)
    func anItemTurnedAFractionOfADegreeIsJudgedAsSquare(piece: Piece, wall: Wall) throws {
        let room = try room()
        let square = RuleCatalog.standard.evaluate(
            room: room, layout: layout(piece, against: wall, depth: 0, in: room))
        #expect(square.isValid, "\(square.findings.filter { $0.status == .fail }.map(\.message))")
        for yaw in Self.turns.dropFirst() {
            for depth in [0, 0.005] {
                let report = RuleCatalog.standard.evaluate(
                    room: room, layout: layout(piece, against: wall, depth: depth, yaw: yaw, in: room))
                try expectJudgedAlike(report, square, rules: Self.wallRules, "yaw \(yaw), \(depth) m into the wall")
            }
        }
    }

    /// The two poses of the M2 review's finding 4: a bed and a desk in the bottom-left corner, 5 mm into the side wall
    /// and turned 0.5° toward it. The bed's foot and the desk's chair side run up the page along that wall; the wall
    /// reaches their 10 cm end inset only 11.5 m on, so each reads the floor beyond, as square, and scores 1.
    @Test(arguments: [Piece(kind: .bed, size: ItemSize(width: 1.0, depth: 2.0, height: 0.6)), pieces[3]])
    func theFootAndChairSideBesideATurnedWallReadTheFloorBeyond(piece: Piece) throws {
        let room = try room()
        let layout = layout(piece, against: .side, depth: 0.005, yaw: 180.5, in: room)
        let context = RuleContext(room: room, layout: layout)
        let item = layout.items[0]
        let box = item.footprint
        let reading = expectReference(context, box.frontEdge, box.forward, ignoring: [item.id], "\(piece)")
        let floor = (box.frontEdge.a.z + box.frontEdge.b.z) / 2
        #expect(isClose(reading, floor, within: 0.01), "\(piece): \(reading), floor \(floor)")
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        let rule: RuleID = piece.kind == .bed ? "bedSideAccess" : "deskChairClearance"
        #expect(report.summary(rule)?.score == 1, "\(piece)")
    }

    /// Expects `clearDistance` from `edge` to agree with `SweepReference` within 1 mm.
    private func expectReference(
        _ context: RuleContext, _ edge: Segment, _ direction: Vec2, ignoring: Set<String>, _ label: String = "",
        sourceLocation: SourceLocation = #_sourceLocation
    ) -> Double {
        let reading = context.clearDistance(from: edge, direction: direction, ignoring: ignoring)
        let reference = SweepReference.reading(
            from: edge, direction: direction,
            barriers: SweepReference.barriers(room: context.room, layout: context.layout, ignoring: ignoring))
        #expect(
            abs(reading - reference) <= 0.001, "\(label): reads \(reading), reference \(reference)",
            sourceLocation: sourceLocation)
        return reading
    }

    /// The re-review's N1, scenario 1: a twin bed with its head on the bottom wall and its side 0.25 m from the left
    /// wall. At every yaw, with the head clear of the wall, touching it or 5 mm into it, the bed is reached from its
    /// open side and the layout is valid.
    @Test(arguments: [0.005, 0.002, 0, -0.005], turns)
    func aNarrowBedBesideAWallIsReachedFromItsOpenSide(headGap: Double, yaw: Double) throws {
        let room = try room()
        var bed = makeItem(
            id: "bed", kind: .bed, size: ItemSize(width: 1.0, depth: 2.0, height: 0.6), position: .zero,
            yawDegrees: yaw)
        let corners = bed.footprint.corners
        bed.position = Vec2(
            x: 0.25 - (corners.map(\.x).min() ?? 0), z: 4 - headGap - (corners.map(\.z).max() ?? 0))
        let layout = makeLayout(items: [bed], roomID: room.id)
        let context = RuleContext(room: room, layout: layout)
        let box = bed.footprint
        // Facing up the page, the bed's `right` points to −x, toward the left wall; its left side is the open one.
        let walled = context.clearDistance(from: box.rightEdge, direction: box.right, ignoring: ["bed"])
        // Turned toward the head wall, the open side's strip meets it only where it reaches the 10 cm end inset into
        // the strip, beyond the floor at these turns.
        let reference = expectReference(context, box.leftEdge, -box.right, ignoring: ["bed"], "open side at yaw \(yaw)")
        #expect(reference > 0.5, "open side at yaw \(yaw), head gap \(headGap)")
        // Its inset end stands 10 cm along the 2.0 m side, so the turn moves it up to 0.1 m × sin 0.5°, 0.87 mm.
        #expect(isClose(walled, 0.25, within: 1e-3), "wall side at yaw \(yaw), head gap \(headGap)")
        _ = expectReference(context, box.rightEdge, box.right, ignoring: ["bed"], "wall side at yaw \(yaw)")
        #expect(context.accessPoints.map(\.side) == [.left])
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        #expect(report.isValid, "\(report.failures("passageConnectivity").map(\.message))")
    }

    /// The re-review's N1, scenario 2: a sofa standing 0.40 m off the wall behind it, its side 5 mm clear of the left
    /// wall. The wall beside its back edge does not stop the sweep behind it.
    @Test(arguments: [180.0, 179.8, 180.2])
    func aSofaOffItsWallBesideASideWallReadsTheGapBehindIt(yaw: Double) throws {
        let room = try room()
        var sofa = makeItem(
            id: "sofa", kind: .sofa, size: ItemSize(width: 2.1, depth: 0.95, height: 0.85), position: .zero,
            yawDegrees: yaw)
        let corners = sofa.footprint.corners
        sofa.position = Vec2(x: 0.005 - (corners.map(\.x).min() ?? 0), z: 3.125)
        let layout = makeLayout(items: [sofa], roomID: room.id)
        let context = RuleContext(room: room, layout: layout)
        let box = sofa.footprint
        let gap = 4 - (box.corners.map(\.z).max() ?? 0)
        let behind = context.clearDistance(from: box.backEdge, direction: -box.forward, ignoring: ["sofa"])
        // The inset end, 10 cm along the 2.1 m edge from the corner nearest the wall, is 0.35 mm farther from it at 0.2°.
        #expect(isClose(behind, gap, within: 1e-3), "\(behind) behind, true gap \(gap)")
        _ = expectReference(context, box.backEdge, -box.forward, ignoring: ["sofa"])
        #expect(gap > 0.39)
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        #expect(report.summary("wallAnchoring")?.status == .fail)
        #expect(report.findings("wallAnchoring").allSatisfy { $0.score == 0 })
    }

    /// The converging twin of N1: a desk and its chair 4 mm clear of the left wall and turned 0.3° toward it. The wall
    /// beside the chair side's sweep reaches its 10 cm end inset only 19.9 m on, `(0.004 + 0.1) / sin 0.3°`, so the
    /// reading is the floor ahead, as square (it was cut short at 0.76 m before M0's fix, and with a 1 cm inset the
    /// test passed by 2.4 cm: the M2 review's finding 6).
    @Test func aSweepAlongAWallItStartsAgainstIsNotCutShortByIt() throws {
        let room = try room()
        func clearBehindChair(yaw: Double) -> Double {
            var desk = makeItem(
                id: "desk", kind: .desk, size: ItemSize(width: 1.4, depth: 0.7, height: 0.75), position: .zero,
                yawDegrees: yaw)
            desk.position = Vec2(x: 0.004 - (desk.footprint.corners.map(\.x).min() ?? 0), z: 3.0)
            var chair = makeItem(
                id: "chair", kind: .deskChair, size: ItemSize(width: 0.6, depth: 0.6, height: 0.9), position: .zero,
                yawDegrees: yaw)
            chair.position = desk.position + desk.footprint.forward * 0.75
            chair.position.x += 0.004 - (chair.footprint.corners.map(\.x).min() ?? 0)
            let layout = makeLayout(items: [desk, chair], roomID: room.id)
            let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
            let reading = report.findings("deskChairClearance").first?.measurements.first?.value ?? 0
            let box = desk.footprint
            let reference = SweepReference.reading(
                from: box.frontEdge, direction: box.forward,
                barriers: SweepReference.barriers(room: room, layout: layout, ignoring: ["desk", "chair"]))
            #expect(abs(reading - reference) <= 0.001, "yaw \(yaw): reads \(reading), reference \(reference)")
            return reading
        }
        let square = clearBehindChair(yaw: 180)
        for yaw in [179.7, 180.3] {
            #expect(abs(clearBehindChair(yaw: yaw) - square) < 0.02, "yaw \(yaw)")
        }
    }

    /// A 5 × 4 m room with a 2 m wide alcove at its bottom left, 1 m deep (bottom wall `wall-2`, z = 4, x 0…2), and a
    /// sliding door in its top wall.
    private func alcoveRoom() throws -> Room {
        try makeRoom(
            outline: [
                Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 2, z: 4), Vec2(x: 2, z: 3), Vec2(x: 5, z: 3),
                Vec2(x: 5, z: 0),
            ],
            openings: [
                Opening(
                    id: "door-1", kind: .door, wallID: "wall-6", offset: 2.0, width: 0.9, sillHeight: 0,
                    height: 2.03, swing: DoorSwing(style: .sliding, hinge: .nearStart, direction: .inward))
            ]
        ).validated()
    }

    /// The re-review's defect 1a: an item exactly as wide as its alcove, a few millimeters into the alcove's back wall,
    /// touches that wall.
    @Test(arguments: [FurnitureKind.wardrobe, .bookshelf, .sofa, .bed])
    func anItemExactlyAsWideAsItsAlcoveTouchesItsBackWall(kind: FurnitureKind) throws {
        let room = try alcoveRoom()
        func layout(depth: Double) -> Layout {
            let item = makeItem(
                id: "item", kind: kind, size: ItemSize(width: 2.0, depth: 0.6, height: 2.0),
                position: Vec2(x: 1.0, z: 3.7 + depth), yawDegrees: 180)
            return makeLayout(items: [item], roomID: room.id)
        }
        let flush = RuleCatalog.standard.evaluate(room: room, layout: layout(depth: 0))
        for depth in [0.005, 0.009] {
            let context = RuleContext(room: room, layout: layout(depth: depth))
            let box = try #require(context.layout.item("item")).footprint
            #expect(context.wallDistance(from: box.backEdge, direction: -box.forward) == 0)
            #expect(context.clearDistance(from: box.backEdge, direction: -box.forward, ignoring: ["item"]) == 0)
            #expect(context.wall(behind: context.layout.items[0])?.id == "wall-2")
            let report = RuleCatalog.standard.evaluate(room: room, layout: layout(depth: depth))
            try expectJudgedAlike(report, flush, rules: Self.wallRules, "\(kind) \(depth) m into the back wall")
        }
    }

    /// The same contact rule on the bay's 45° wall `wall-5` (x + z = 7.3, from (2.4, 4.9) to (3.0, 4.3)).
    @Test(arguments: [225.0, 224.9, 225.1, 224.7, 225.3, 224.5, 225.5])
    func anItemAgainstAFortyFiveDegreeWallTouchesItAndNotTheWallBeside(yaw: Double) throws {
        let room = try fixtureCatalog.room("bedroom-bay")
        // Yaw 225 faces (−1, −1)/√2, straight out of `wall-5`.
        let outward = Vec2(x: 1, z: 1) * (1 / 2.squareRoot())
        func layout(depth: Double, yaw: Double) -> Layout {
            var shelf = makeItem(
                id: "shelf", kind: .bookshelf, size: ItemSize(width: 0.6, depth: 0.3, height: 1.8), position: .zero,
                yawDegrees: yaw)
            // The corner deepest past the wall's line lies `depth` beyond it, the back centered on the wall.
            let deepest = shelf.footprint.corners.map { $0.dot(outward) }.max() ?? 0
            shelf.position = Vec2(x: 2.7, z: 4.6) + outward * (depth - deepest)
            return makeLayout(items: [shelf], roomID: room.id)
        }
        let square = RuleCatalog.standard.evaluate(room: room, layout: layout(depth: 0, yaw: 225))
        for depth in [0, 0.005] {
            let context = RuleContext(room: room, layout: layout(depth: depth, yaw: yaw))
            let shelf = context.layout.items[0]
            let box = shelf.footprint
            // Turned 0.5°, the back's inset end, 6 cm along the 0.6 m edge, stands 0.52 mm off the wall.
            #expect(context.clearDistance(from: box.backEdge, direction: -box.forward, ignoring: ["shelf"]) < 1e-3)
            #expect(context.wall(behind: shelf)?.id == "wall-5")
            // The sides sweep along `wall-5`, which runs beside them; each reaches past the end of the wall, 0.12 m on.
            for (edge, direction) in [(box.leftEdge, -box.right), (box.rightEdge, box.right)] {
                let reading = expectReference(context, edge, direction, ignoring: ["shelf"], "yaw \(yaw)")
                #expect(reading > 0.1)
            }
            let report = RuleCatalog.standard.evaluate(room: room, layout: layout(depth: depth, yaw: yaw))
            try expectJudgedAlike(report, square, rules: Self.wallRules, "yaw \(yaw), \(depth) m into wall-5")
        }
    }

    /// A chair squared to the room with one corner at the bay's 45° wall: that wall stands across both edges that meet
    /// at the corner, so both touch it once the corner reaches the wall's line.
    @Test(arguments: [0.0, 0.005, 0.009])
    func aCornerAtAFortyFiveDegreeWallTouchesIt(depth: Double) throws {
        let room = try fixtureCatalog.room("bedroom-bay")
        let shift = depth / 2.squareRoot()
        let chair = makeItem(
            id: "chair", kind: .armchair, size: ItemSize(width: 0.8, depth: 0.8, height: 0.8),
            position: Vec2(x: 2.3 + shift, z: 4.2 + shift), yawDegrees: 0)
        let context = RuleContext(room: room, layout: makeLayout(items: [chair], roomID: room.id))
        let box = chair.footprint
        // Yaw 0 faces +z and its right points to +x: the corner at (2.7, 4.6) is on the front and right edges. The wall
        // meets each edge's strip at 45°, so it reaches the end inset (8 cm, a tenth of the 0.8 m edge) into the strip
        // after at most 8 cm (the inset times the cotangent of 45°).
        for (edge, direction) in [(box.frontEdge, box.forward), (box.rightEdge, box.right)] {
            let reading = expectReference(context, edge, direction, ignoring: ["chair"], "\(depth) m in")
            #expect(reading <= 0.08 + 1e-9)
        }
    }

    /// The same contact rule at the reflex corner (3.5, 2) of `living-l-shaped`, whose notch walls are z = 2 (x 3.5…6)
    /// and x = 3.5 (z 0…2).
    @Test(arguments: [0.0, 359.9, 0.1, 359.7, 0.3, 359.5, 0.5])
    func anItemAtAReflexCornerTouchesTheWallItIsAgainstOnly(yaw: Double) throws {
        let room = try fixtureCatalog.room("living-l-shaped")
        // A sofa facing +z, backed onto the notch wall z = 2 and running 0.6 m past the corner, into the room.
        func sofaLayout(depth: Double, yaw: Double) -> Layout {
            var sofa = makeItem(
                id: "sofa", kind: .sofa, size: ItemSize(width: 2.1, depth: 0.95, height: 0.85),
                position: Vec2(x: 3.95, z: 0), yawDegrees: yaw)
            // The back edge's deepest point over the notch wall (x ≥ 3.5): its right end, or where it crosses x = 3.5.
            let back = sofa.footprint.backEdge
            let crossing = back.a.z + (3.5 - back.a.x) / (back.b.x - back.a.x) * (back.b.z - back.a.z)
            let end = back.a.x > back.b.x ? back.a.z : back.b.z
            sofa.position.z = 2 - depth - min(crossing, end)
            return makeLayout(items: [sofa], roomID: room.id)
        }
        let square = RuleCatalog.standard.evaluate(room: room, layout: sofaLayout(depth: 0, yaw: 0))
        for depth in [0, 0.005] {
            let context = RuleContext(room: room, layout: sofaLayout(depth: depth, yaw: yaw))
            let box = context.layout.items[0].footprint
            // Turned up to 0.5°, the back's inset end, 10 cm along it, stands at most 0.87 mm off the notch wall.
            #expect(context.clearDistance(from: box.backEdge, direction: -box.forward, ignoring: ["sofa"]) < 1e-3)
            // Yaw 0 faces +z and its right points to +x: 2.9 m to the left wall, 1.0 m to the right one, less where
            // the turn brings the notch wall behind it the end inset (a tenth of the side, at most 10 cm) into the strip.
            let left = expectReference(context, box.leftEdge, -box.right, ignoring: ["sofa"], "yaw \(yaw)")
            let right = expectReference(context, box.rightEdge, box.right, ignoring: ["sofa"], "yaw \(yaw)")
            #expect(min(left, right) > 0.5, "yaw \(yaw), \(depth) m in: \(left), \(right)")
            let report = RuleCatalog.standard.evaluate(room: room, layout: sofaLayout(depth: depth, yaw: yaw))
            try expectJudgedAlike(report, square, rules: Self.wallRules, "sofa at yaw \(yaw), \(depth) m in")
        }
        // An armchair facing −x, backed onto the notch wall x = 3.5 with its side 0.6 m short of the corner. Sweeping
        // that side along the wall, it slides past the corner into the room's other arm, to the fireplace 3.1 m on,
        // rather than stopping at the corner.
        for depth in [0, 0.005] {
            var chair = makeItem(
                id: "chair", kind: .armchair, size: ItemSize(width: 0.8, depth: 0.8, height: 0.8), position: .zero,
                yawDegrees: 270 + (yaw > 180 ? yaw - 360 : yaw))
            let corners = chair.footprint.corners
            chair.position = Vec2(
                x: 3.5 + depth - (corners.map(\.x).max() ?? 0), z: 1.4 - (corners.map(\.z).max() ?? 0))
            let context = RuleContext(room: room, layout: makeLayout(items: [chair], roomID: room.id))
            let box = chair.footprint
            #expect(context.clearDistance(from: box.backEdge, direction: -box.forward, ignoring: ["chair"]) < 1e-3)
            // Yaw 270 faces −x, so its right points to +z, toward the corner and the arm beyond it.
            let right = expectReference(context, box.rightEdge, box.right, ignoring: ["chair"], "yaw \(yaw)")
            #expect(right > (yaw == 0 ? 3.05 : 0.5), "yaw \(yaw), \(depth) m in: \(right)")
        }
    }

    /// The contact rule edge by edge, in the 5 × 4 m room: a barrier stops a sweep at once when the edge touches it or
    /// has crossed it by at most `containmentTolerance`, and one beside the edge stops it only where it reaches more
    /// than that into the strip.
    @Test func aSweepIsStoppedOnlyByABarrierItMovesInto() throws {
        let room = try room()
        let context = RuleContext(room: room, layout: makeLayout(roomID: room.id))
        let down = Vec2(x: 0, z: 1)
        func turned(_ degrees: Double) -> Vec2 { down.rotated(byDegrees: degrees) }
        func edge(z: Double, from x: Double = 1, to end: Double = 2) -> Segment {
            Segment(a: Vec2(x: x, z: z), b: Vec2(x: end, z: z))
        }
        // Flush with the bottom wall, and 5 mm past it: touching, square to it or turned 3°.
        for z in [4.0, 4.005] {
            for degrees in [0.0, 3, -3] {
                #expect(context.wallDistance(from: edge(z: z), direction: turned(degrees)) == 0, "z \(z) \(degrees)°")
            }
        }
        // 1.1 cm past it is beyond the tolerance: nothing ahead.
        #expect(context.wallDistance(from: edge(z: 4.011), direction: down) == .infinity)
        // 5 mm past it and moving back into the room: leaving the wall, so the top wall stops the edge.
        #expect(isClose(context.wallDistance(from: edge(z: 4.005), direction: -down), 4.005))
        // An edge whose end is 5 mm past, or 5 mm short of, the left wall, sweeping down along that wall and turned
        // 0.5° or 3° toward or away from it. Turned away, the left wall is beside the edge and the bottom wall stops
        // it; turned toward it, the left wall stops it where it reaches the end inset into the strip.
        let walls = SweepReference.wallSlabs(of: room.outlinePolygon)
        for x in [-0.005, 0.005] {
            for degrees in [0.5, -0.5, 3, -3] {
                let moving = edge(z: 3, from: x, to: 1)
                let distance = context.wallDistance(from: moving, direction: turned(degrees))
                let reference = SweepReference.reading(from: moving, direction: turned(degrees), barriers: walls)
                #expect(abs(distance - reference) <= 0.001, "end at x \(x), turned \(degrees)°: \(distance)")
                if degrees > 0 { #expect(distance > 0.99, "end at x \(x), turned \(degrees)°: \(distance)") }
            }
        }
        // 5 mm short of the left wall and converging on it at 10°: the wall reaches the 9.95 cm end inset of the 0.995 m
        // edge into the strip about 0.59 m on, where its first contact is 2.9 cm on.
        let converging = context.wallDistance(from: edge(z: 3, from: 0.005, to: 1), direction: turned(-10))
        let reference = SweepReference.reading(
            from: edge(z: 3, from: 0.005, to: 1), direction: turned(-10), barriers: walls)
        #expect(abs(converging - reference) <= 0.001, "\(converging), reference \(reference)")
    }

    @Test func aNarrowBedIntoItsSideWallIsReachedFromTheOpenSide() throws {
        let room = try room()
        let bed = Piece(kind: .bed, size: ItemSize(width: 1.0, depth: 2.0, height: 0.6))
        let context = RuleContext(room: room, layout: layout(bed, against: .side, depth: 0.005, in: room))
        // Facing up the page, the bed's local +x (its `right`) points to −x, into the left wall.
        #expect(context.accessPoints.map(\.side) == [.left])
    }

    @Test func aSweepStopsAtAWallJustBehindTheMovingEdge() throws {
        let room = try room()
        let context = RuleContext(room: room, layout: makeLayout(roomID: room.id))
        // An edge 5 mm beyond the bottom wall, moving further out: it is already against the wall.
        let edge = Segment(a: Vec2(x: 1, z: 4.005), b: Vec2(x: 2, z: 4.005))
        #expect(context.wallDistance(from: edge, direction: Vec2(x: 0, z: 1)) == 0)
        // 2 cm beyond it is past the tolerance, and nothing lies ahead.
        let far = Segment(a: Vec2(x: 1, z: 4.02), b: Vec2(x: 2, z: 4.02))
        #expect(context.wallDistance(from: far, direction: Vec2(x: 0, z: 1)) == .infinity)
    }

    @Test func itemsSideBySideDoNotHoldEachOthersEdges() throws {
        // Two pieces touching side by side, one 5 mm deeper: sweeping the shallower one's front edge forward is not
        // stopped by the other's corner behind it.
        let room = try room()
        let items = [
            makeItem(
                id: "a", kind: .sideboard, size: ItemSize(width: 1.0, depth: 0.45, height: 0.8),
                position: Vec2(x: 1.5, z: 2)),
            makeItem(
                id: "b", kind: .sideboard, size: ItemSize(width: 1.0, depth: 0.45, height: 0.8),
                position: Vec2(x: 2.5, z: 1.995)),
        ]
        let context = RuleContext(room: room, layout: makeLayout(items: items, roomID: room.id))
        let a = items[0].footprint
        #expect(isClose(context.clearDistance(from: a.frontEdge, direction: a.forward, ignoring: ["a"]), 1.775))
    }
}
