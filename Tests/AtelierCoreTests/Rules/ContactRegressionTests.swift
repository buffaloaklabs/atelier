import Foundation
import Testing

@testable import AtelierCore

/// The M0 re-review's scenarios for sweeps that graze a barrier (its F1, F2 and J1 to J5), each read against
/// `SweepReference`.
struct ContactRegressionTests {
    /// A desk 1.4 × 0.7 m in the 5 × 4 m room, at yaw `180 + degrees` so that its chair side (its front, facing up the
    /// page) sweeps toward the left wall, its nearest corner `gap` from that wall.
    static func desk(gap: Double, degrees: Double, shift: Double = 0) -> Layout {
        var desk = makeItem(
            id: "desk", kind: .desk, size: ItemSize(width: 1.4, depth: 0.7, height: 0.75), position: .zero,
            yawDegrees: Angle.normalized(180 + degrees))
        desk.position = Vec2(x: gap + shift - (desk.footprint.corners.map(\.x).min() ?? 0), z: 3.0)
        return makeLayout(items: [desk])
    }

    static let deskRules = RuleCatalog(rules: RuleCatalog.standard.rules.filter { $0.id == "deskChairClearance" })

    /// F1 and J4: the desk turned 4° with its corner 5 mm from the left wall read 2.608 m, the floor beyond the wall its
    /// strip cuts into, and moving it 0.2 mm raised `deskChairClearance` from 0 to 1. It now reads where the wall is
    /// 10 cm (the end inset of a 1.4 m edge) into the strip, `(0.005 + 0.1 × cos 4°) / sin 4°`, 1.50 m.
    @Test func theGrazingDeskReadsTheWallItMeets() throws {
        let room = try ContactContinuityTests.room()
        let layout = Self.desk(gap: 0.005, degrees: 4)
        let report = Self.deskRules.evaluate(room: room, layout: layout)
        let finding = try #require(report.findings("deskChairClearance").first)
        let reading = try #require(finding.measurements.first).value
        let box = layout.items[0].footprint
        let reference = SweepReference.reading(
            from: box.frontEdge, direction: box.forward,
            barriers: SweepReference.barriers(room: room, layout: layout, ignoring: ["desk"]))
        #expect(abs(reading - reference) <= 0.001, "reads \(reading), reference \(reference)")
        let angle = 4 * Double.pi / 180
        #expect(isClose(reading, (0.005 + 0.1 * cos(angle)) / sin(angle), within: 0.001), "\(reading)")
        #expect(finding.score == 1)

        var problems: [String] = []
        for degrees in stride(from: 1.0, through: 5.0, by: 0.5) {
            for step in 0...40 {
                let gap = Double(step) * 0.001
                func score(_ shift: Double) -> Double {
                    let report = Self.deskRules.evaluate(
                        room: room, layout: Self.desk(gap: gap, degrees: degrees, shift: shift))
                    return report.findings("deskChairClearance").first?.score ?? -1
                }
                let here = score(0)
                for shift in [-0.0002, 0.0002] where abs(score(shift) - here) > 0.1 {
                    problems.append("yaw \(180 + degrees), gap \(gap), moved \(shift): \(here) to \(score(shift))")
                }
            }
        }
        #expect(problems.isEmpty, "\(problems.count): \(problems.prefix(10))")
    }

    /// J2: J1's readings at gaps of 0.99 and 1.01 cm differ by no more than the reference's own change plus 2 cm.
    @Test(arguments: [0.2, 0.3, 0.5, 1, 2, 3, 4, 4.9])
    func noStepAtTheBandsEdge(degrees: Double) throws {
        let room = try ContactContinuityTests.room()
        let context = RuleContext(room: room, layout: makeLayout(roomID: room.id))
        let inside = ContactContinuityTests.j1Reading(context, gap: 0.0099, degrees: degrees)
        let outside = ContactContinuityTests.j1Reading(context, gap: 0.0101, degrees: degrees)
        let referenceChange = abs(
            SweepReference.straightWall(gap: 0.0101, degrees: degrees)
                - SweepReference.straightWall(gap: 0.0099, degrees: degrees))
        #expect(abs(outside - inside) <= referenceChange + 0.02, "\(inside), then \(outside)")
    }

    /// J3: with the end 5 mm short of the wall's line, on it and 5 mm past it, J1's readings at 5.00° and 5.01° differ by
    /// at most 2 cm.
    @Test(arguments: [0.005, 0, -0.005])
    func noStepAtTheGrazingAngle(gap: Double) throws {
        let room = try ContactContinuityTests.room()
        let context = RuleContext(room: room, layout: makeLayout(roomID: room.id))
        let below = ContactContinuityTests.j1Reading(context, gap: gap, degrees: 5.00)
        let above = ContactContinuityTests.j1Reading(context, gap: gap, degrees: 5.01)
        #expect(abs(above - below) <= 0.02, "\(below), then \(above)")
    }

    /// A twin bed (1.0 × 2.0 m) with its head toward the bottom wall and its side 0.25 m from the left wall, turned
    /// `degrees` so that its open side's sweep converges on the head wall (yaw 180 − `degrees`), the head corner on
    /// that side `headGap` from the head wall.
    static func twinBed(headGap: Double, degrees: Double) -> Layout {
        var bed = makeItem(
            id: "bed", kind: .bed, size: ItemSize(width: 1.0, depth: 2.0, height: 0.6), position: .zero,
            yawDegrees: Angle.normalized(180 - degrees))
        let corners = bed.footprint.corners
        bed.position = Vec2(x: 0.25 - (corners.map(\.x).min() ?? 0), z: 4 - headGap - (corners.map(\.z).max() ?? 0))
        return makeLayout(items: [bed])
    }

    /// J5: at each turn, the turned twin bed is judged the same, valid or not and reached from the same side, with its
    /// head corner 0.99 cm and 1.01 cm from the head wall.
    @Test(arguments: [3.0, 4, 4.9])
    func theTurnedTwinBedDoesNotFlipAcrossOneCentimeter(degrees: Double) throws {
        let room = try ContactContinuityTests.room()
        func judged(_ headGap: Double) -> (valid: Bool, sides: [AccessPoint.Side]) {
            let layout = Self.twinBed(headGap: headGap, degrees: degrees)
            let context = RuleContext(room: room, layout: layout)
            return (RuleCatalog.standard.evaluate(room: room, layout: layout).isValid, context.accessPoints.map(\.side))
        }
        let layout = Self.twinBed(headGap: 0.01, degrees: degrees)
        let box = layout.items[0].footprint
        // Facing up the page, the bed's `right` points toward the left wall, so its left side is the open one, and
        // turned this way that side's sweep runs down the page into the head wall.
        #expect((-box.right).z > 0)
        let inside = judged(0.0099)
        let outside = judged(0.0101)
        #expect(inside.valid == outside.valid, "\(degrees)°: valid \(inside.valid), then \(outside.valid)")
        #expect(inside.sides == outside.sides, "\(degrees)°: \(inside.sides), then \(outside.sides)")
    }

    /// F2 and X2: an armchair spanning x 2.0 to 2.8 and z 1.0 to 1.8, facing +z, and a side table whose corner stands
    /// `depth` inside the chair's front right corner on both axes. The table stands beside both strips.
    @Test(arguments: [0.005, 0.009])
    func aCornerBesideTheStripDoesNotStopIt(depth: Double) throws {
        let room = try ContactContinuityTests.room()
        let chair = makeItem(
            id: "chair", kind: .armchair, size: ItemSize(width: 0.8, depth: 0.8, height: 0.8),
            position: Vec2(x: 2.4, z: 1.4))
        let table = makeItem(
            id: "table", kind: .sideTable, size: ItemSize(width: 0.5, depth: 0.5, height: 0.6),
            position: Vec2(x: 2.8 - depth + 0.25, z: 1.8 - depth + 0.25))
        let layout = makeLayout(items: [chair, table])
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        #expect(report.failures("noOverlap").isEmpty)
        let context = RuleContext(room: room, layout: layout)
        let barriers = SweepReference.barriers(room: room, layout: layout, ignoring: ["chair"])
        let box = chair.footprint
        for (edge, direction) in [(box.frontEdge, box.forward), (box.rightEdge, box.right)] {
            let reading = context.clearDistance(from: edge, direction: direction, ignoring: ["chair"])
            let reference = SweepReference.reading(from: edge, direction: direction, barriers: barriers)
            #expect(abs(reading - reference) <= 0.001, "reads \(reading), reference \(reference)")
            #expect(isClose(reading, 2.2, within: 0.025), "\(reading)")
        }
    }

    /// F2 and X1: in `living-l-shaped`'s outline, whose notch corner is (3.5, 2), a chair in the open quadrant beside it
    /// with its corner 5 mm into the notch on both axes. Its sweeps toward z = 0 and toward x = 6 pass the corner.
    @Test func aCornerClippingAReflexCornerDoesNotStopIt() throws {
        let room = try makeRoom(
            outline: lShapedOutline.vertices, openings: [ContactContinuityTests.door(in: "wall-1", offset: 2)]
        ).validated()
        let chair = makeItem(
            id: "chair", kind: .armchair, size: ItemSize(width: 0.8, depth: 0.8, height: 0.8),
            position: Vec2(x: 3.505 - 0.4, z: 1.995 + 0.4))
        let layout = makeLayout(items: [chair])
        #expect(RuleCatalog.standard.evaluate(room: room, layout: layout).failures("containment").isEmpty)
        let context = RuleContext(room: room, layout: layout)
        let barriers = SweepReference.barriers(room: room, layout: layout, ignoring: ["chair"])
        let box = chair.footprint
        // Yaw 0 faces +z, so its back edge faces z = 0 and its right edge faces x = 6.
        for (edge, direction, floor) in [(box.backEdge, -box.forward, 2.0), (box.rightEdge, box.right, 2.5)] {
            let reading = context.clearDistance(from: edge, direction: direction, ignoring: ["chair"])
            let reference = SweepReference.reading(from: edge, direction: direction, barriers: barriers)
            #expect(abs(reading - reference) <= 0.001, "reads \(reading), reference \(reference)")
            #expect(isClose(reading, floor, within: 0.025), "\(reading), floor \(floor)")
        }
    }

    /// A bookshelf flush on `bedroom-bay`'s 45° wall `wall-5`, from (2.4, 4.9) to (3.0, 4.3): its side sweep toward
    /// `wall-6` slides along `wall-5` and past the reflex corner (3.0, 4.3), where it used to stop at 0.124 m.
    @Test func anEndSlidingAlongAWallPassesItsFarCorner() throws {
        let room = try fixtureCatalog.room("bedroom-bay")
        let outward = Vec2(x: 1, z: 1) * (1 / 2.squareRoot())
        var shelf = makeItem(
            id: "shelf", kind: .bookshelf, size: ItemSize(width: 0.6, depth: 0.3, height: 1.8), position: .zero,
            yawDegrees: 225)
        let deepest = shelf.footprint.corners.map { $0.dot(outward) }.max() ?? 0
        shelf.position = Vec2(x: 2.7, z: 4.6) - outward * deepest
        let layout = makeLayout(items: [shelf], roomID: room.id)
        let context = RuleContext(room: room, layout: layout)
        let box = shelf.footprint
        let towardCorner = Vec2(x: 3.0, z: 4.3) - Vec2(x: 2.7, z: 4.6)
        let side = [(box.leftEdge, -box.right), (box.rightEdge, box.right)].first { $0.1.dot(towardCorner) > 0 }
        let (edge, direction) = try #require(side)
        let reading = context.clearDistance(from: edge, direction: direction, ignoring: ["shelf"])
        let reference = SweepReference.reading(
            from: edge, direction: direction,
            barriers: SweepReference.barriers(room: room, layout: layout, ignoring: ["shelf"]))
        #expect(abs(reading - reference) <= 0.001, "reads \(reading), reference \(reference)")
        #expect(reading > 0.3, "\(reading)")
    }

    /// A twin bed placed as `twinBed(headGap:degrees:)` places it, with its side `sideGap` from the left wall.
    static func twinBedItem(headGap: Double, degrees: Double, sideGap: Double = 0.25) -> PlacedItem {
        var bed = makeItem(
            id: "bed", kind: .bed, size: ItemSize(width: 1.0, depth: 2.0, height: 0.6), position: .zero,
            yawDegrees: Angle.normalized(180 - degrees))
        let corners = bed.footprint.corners
        bed.position = Vec2(
            x: sideGap - (corners.map(\.x).min() ?? 0), z: 4 - headGap - (corners.map(\.z).max() ?? 0))
        return bed
    }

    /// The M2 review's B1 (finding 1): the J5 twin bed with its head from 5 mm off to 9 mm into the head wall, turned
    /// 0° to 15° either way. Every pose the other hard rules accept is valid and reached from its open side (its left),
    /// since a person gets in along the foot half of a side, which the head wall does not reach.
    @Test(arguments: [1.0, -1.0])
    func aTurnedNarrowBedIsReachedFromItsOpenSide(sign: Double) throws {
        let room = try ContactContinuityTests.room()
        let prepared = try PreparedRoom(room)
        let others = RuleCatalog(
            rules: RuleCatalog.standard.rules.filter { $0.severity == .hard && $0.id != "passageConnectivity" })
        var checked = 0
        for headGap in [0.005, 0.0, -0.005, -0.009] {
            for degrees in [0.0, 0.1, 0.5, 1, 2, 2.2, 2.5, 3, 4, 4.9, 5, 6, 8, 10, 15] {
                let layout = makeLayout(
                    items: [Self.twinBedItem(headGap: headGap, degrees: sign * degrees)], roomID: room.id)
                guard others.evaluate(prepared: prepared, layout: layout).isValid else { continue }
                checked += 1
                let context = RuleContext(prepared: prepared, layout: layout)
                let label = "head gap \(headGap), \(sign * degrees)°"
                #expect(context.accessPoints.map(\.side) == [.left], "\(label)")
                #expect(RuleCatalog.standard.evaluate(prepared: prepared, layout: layout).isValid, "\(label)")
            }
        }
        #expect(checked >= 40)
    }

    /// The M2 review's B3 (finding 1): a twin bed square to the room, 0 to 25 cm from the left wall, with a nightstand
    /// at its head on the open side, 0 to 5 cm from it. The nightstand stands where a person does not get in.
    @Test(arguments: [0.0, 0.02, 0.05, 0.10, 0.25])
    func aNightstandAtTheHeadDoesNotChooseTheSide(sideGap: Double) throws {
        let room = try ContactContinuityTests.room()
        for gap in [0.0, 0.02, 0.05] {
            let bed = Self.twinBedItem(headGap: 0, degrees: 0, sideGap: sideGap)
            let stand = makeItem(
                id: "nightstand", kind: .nightstand, size: ItemSize(width: 0.5, depth: 0.4, height: 0.55),
                position: Vec2(x: sideGap + 1.0 + gap + 0.25, z: 4 - 0.2), yawDegrees: 180)
            let layout = makeLayout(items: [bed, stand], roomID: room.id)
            let context = RuleContext(room: room, layout: layout)
            let label = "side gap \(sideGap), nightstand gap \(gap)"
            #expect(context.accessPoints.filter { $0.itemID == "bed" }.map(\.side) == [.left], "\(label)")
            let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
            #expect(report.isValid, "\(label): \(report.failures("passageConnectivity").map(\.message))")
        }
    }

    /// The M2 review's finding 2 (C1): a desk 1.4 m wide in a corner, its back on the bottom wall and its side flush
    /// with the left wall, turned 1° toward it, with 3.3 m of floor ahead. The wall takes 1.6 cm of the 1.4 m strip at
    /// 0.91 m, which does not stop it: the end inset is 10 cm. Its reading changes by less than 0.02 m for each
    /// millimeter the desk moves off the wall, where a 1 cm inset changed it 57 mm.
    @Test func aWallBesideAWideStripDoesNotCutItShort() throws {
        let room = try ContactContinuityTests.room()
        func reading(gap: Double) throws -> Double {
            let report = Self.deskRules.evaluate(room: room, layout: Self.corneredDesk(gap: gap, degrees: 1))
            let finding = try #require(report.findings("deskChairClearance").first)
            #expect(finding.score == 1, "gap \(gap)")
            return try #require(finding.measurements.first).value
        }
        let flush = try reading(gap: 0)
        #expect(flush > 3.2, "\(flush)")
        let layout = Self.corneredDesk(gap: 0, degrees: 1)
        let box = layout.items[0].footprint
        let reference = SweepReference.reading(
            from: box.frontEdge, direction: box.forward,
            barriers: SweepReference.barriers(room: room, layout: layout, ignoring: ["desk"]))
        #expect(abs(flush - reference) <= 0.001, "reads \(flush), reference \(reference)")
        #expect(abs(try reading(gap: 0.001) - flush) < 0.02)
    }

    /// A desk 1.4 × 0.7 m facing up the page from the bottom wall, turned `degrees` so its chair side converges on
    /// the left wall, its nearest corner `gap` from that wall and its back touching the bottom wall.
    static func corneredDesk(gap: Double, degrees: Double) -> Layout {
        var desk = makeItem(
            id: "desk", kind: .desk, size: ItemSize(width: 1.4, depth: 0.7, height: 0.75), position: .zero,
            yawDegrees: Angle.normalized(180 + degrees))
        let corners = desk.footprint.corners
        desk.position = Vec2(
            x: gap - (corners.map(\.x).min() ?? 0), z: 4 - (corners.map(\.z).max() ?? 0))
        return makeLayout(items: [desk])
    }

    /// The tie (the M2 review's finding 5): an armchair spanning x 2.0 to 2.8, facing +z, its front edge 0.8 m long
    /// and so inset 8 cm at each end, and a side table 0.5 m ahead whose left side stands `reach` inside the strip's
    /// right side. Exactly at the inset the table stops the sweep, so the tie reads short; a tenth of a millimeter less
    /// and the table stands beside the strip.
    @Test func aBarrierExactlyTheInsetIntoTheStripStopsIt() throws {
        let room = try ContactContinuityTests.room()
        func front(reach: Double) -> Double {
            let chair = makeItem(
                id: "chair", kind: .armchair, size: ItemSize(width: 0.8, depth: 0.8, height: 0.8),
                position: Vec2(x: 2.4, z: 1.4))
            let table = makeItem(
                id: "table", kind: .sideTable, size: ItemSize(width: 0.5, depth: 0.5, height: 0.6),
                position: Vec2(x: 2.8 - reach + 0.25, z: 1.8 + 0.5 + 0.25))
            let context = RuleContext(room: room, layout: makeLayout(items: [chair, table], roomID: room.id))
            let box = chair.footprint
            return context.clearDistance(from: box.frontEdge, direction: box.forward, ignoring: ["chair"])
        }
        #expect(isClose(front(reach: 0.08), 0.5, within: 1e-9), "\(front(reach: 0.08))")
        #expect(isClose(front(reach: 0.0799), 2.2, within: 1e-9), "\(front(reach: 0.0799))")
        #expect(isClose(front(reach: 0.0801), 0.5, within: 1e-9))
    }

    /// The M2 fix-round re-review's N1: a room 4 × 4.5 m with a sliding door in its top wall, a twin bed with its head on
    /// the bottom wall and 0.4 m from the left wall, and beside its open side, 5 cm off, a wardrobe 0.6 m deep covering
    /// the side's head half and `overhang` of its foot half.
    static func bedBesideAWardrobe(overhang: Double) throws -> (room: Room, layout: Layout) {
        let room = try makeRoom(
            outline: [Vec2(x: 0, z: 0), Vec2(x: 0, z: 4.5), Vec2(x: 4, z: 4.5), Vec2(x: 4, z: 0)],
            openings: [ContactContinuityTests.door(in: "wall-4", offset: 1.0)]
        ).validated()
        var bed = makeItem(
            id: "bed", kind: .bed, size: ItemSize(width: 1.0, depth: 2.0, height: 0.6), position: .zero,
            yawDegrees: 180)
        let corners = bed.footprint.corners
        bed.position = Vec2(x: 0.4 - (corners.map(\.x).min() ?? 0), z: 4.5 - (corners.map(\.z).max() ?? 0))
        let open = bed.footprint.corners.map(\.x).max() ?? 0
        let length = 1.0 + overhang
        let wardrobe = makeItem(
            id: "wardrobe", kind: .wardrobe, size: ItemSize(width: length, depth: 0.6, height: 2.0),
            position: Vec2(x: open + 0.05 + 0.3, z: 4.5 - length / 2), yawDegrees: 90)
        return (room, makeLayout(items: [bed, wardrobe], roomID: room.id))
    }

    /// N1: the side a narrow bed is reached from is chosen along its foot half, and its access point and use zone sit at
    /// the middle of that foot half, so the floor chosen is the floor checked. While the wardrobe leaves the open side's
    /// foot half clear to within its 10 cm end inset, the open side (the bed's left) is chosen and reached; past that the
    /// wall side, 0.4 m wide, is chosen and reached. The layout is valid throughout. Once the wardrobe covers the middle
    /// of the open foot half, the open side's access point cannot be reached.
    @Test(arguments: [0.0, 0.05, 0.0999, 0.1001, 0.2])
    func aWardrobeBesideTheHeadHalfLeavesTheBedReachable(overhang: Double) throws {
        let (room, layout) = try Self.bedBesideAWardrobe(overhang: overhang)
        let context = RuleContext(room: room, layout: layout)
        let sides = context.accessPoints.filter { $0.itemID == "bed" }.map(\.side)
        #expect(sides == [overhang < 0.1 ? .left : .right], "overhang \(overhang): \(sides)")
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        #expect(report.isValid, "overhang \(overhang): \(report.failures("passageConnectivity").map(\.message))")
        let bed = layout.items[0]
        let box = bed.footprint
        let point = try #require(context.accessPoints.first { $0.itemID == "bed" })
        let half = point.side == .left ? box.leftFootHalf : box.rightFootHalf
        let outward = point.side == .left ? -box.right : box.right
        #expect(isClose(point.position, half.midpoint + outward * RuleConstants.standard.accessPointOffset))
    }

    /// N1: a wardrobe running 0.6 m into the open side's foot half covers the half's middle, where the access point
    /// sits, so that side cannot be reached (and the wall side is chosen).
    @Test func aWardrobeOverTheMiddleOfTheFootHalfBlocksThatSide() throws {
        let (room, layout) = try Self.bedBesideAWardrobe(overhang: 0.6)
        let context = RuleContext(room: room, layout: layout)
        let open = AccessPoint.onFootHalf(.left, of: layout.items[0], constants: .standard)
        #expect(context.entries.contains { !context.reach(from: $0, to: open).isReached })
    }
}
