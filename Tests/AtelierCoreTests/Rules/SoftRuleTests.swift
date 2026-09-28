import Foundation
import Testing

@testable import AtelierCore

/// For every soft rule of spec section 6: a good layout that scores at least 0.9 on it, a broken variant whose
/// offending finding scores at most 0.3 (or fails, for a pass-or-fail rule) with its measured value, and a layout where
/// the rule does not apply.
struct SoftRuleTests {
    struct Case: Sendable, CustomTestStringConvertible {
        var rule: RuleID
        var weight: Double
        var good: (room: String, variant: String)
        var broken: (room: String, variant: String)
        /// The item, opening or zone subject the broken finding names, and its measurement.
        var brokenSubject: String
        var measurement: String?
        var measured: Double?
        /// A fixture layout the rule does not apply to, or `nil` for the empty layout.
        var notApplicable: (room: String, variant: String)?

        var testDescription: String { rule.rawValue }
    }

    static let cases: [Case] = [
        Case(
            rule: "primaryWalkway", weight: 3, good: ("living-rect", "good"),
            broken: ("living-rect", "walkway-20-inches"),
            brokenSubject: "sofa-1", measurement: "widest path from door-1", measured: 0.51, notApplicable: nil),
        Case(
            rule: "coffeeTableGap", weight: 2, good: ("living-rect", "good"),
            broken: ("living-rect", "coffee-table-30-inches"), brokenSubject: "coffee-table-1",
            measurement: "gap from the sofa", measured: 0.76, notApplicable: ("bedroom-rect", "good")),
        Case(
            rule: "conversationDistance", weight: 2, good: ("living-rect", "good"),
            broken: ("living-rect", "armchair-crowding-sofa"), brokenSubject: "armchair-1",
            measurement: "distance between front edges", measured: 1.21, notApplicable: ("bedroom-rect", "good")),
        Case(
            rule: "tvViewingDistance", weight: 2, good: ("living-rect", "good"),
            broken: ("living-rect", "tv-too-small-for-distance"),
            brokenSubject: "tv-1", measurement: "distance in screen diagonals", measured: 3.18,
            notApplicable: ("bedroom-rect", "good")),
        Case(
            rule: "seatingFacesFocal", weight: 3, good: ("living-rect", "good"),
            broken: ("living-rect", "sofa-off-center"), brokenSubject: "sofa-1",
            measurement: "sideways offset from the focal point", measured: 0.80,
            notApplicable: ("office-small", "good")),
        Case(
            rule: "focalPointDefined", weight: 2, good: ("living-rect", "good"),
            broken: ("living-rect", "no-focal-point"), brokenSubject: "media", measurement: nil, measured: nil,
            notApplicable: ("office-small", "good")),
        Case(
            rule: "bedSideAccess", weight: 3, good: ("bedroom-rect", "good"),
            broken: ("bedroom-rect", "bed-against-side-wall"), brokenSubject: "bed-1",
            measurement: "clear beside the right side", measured: 0.40, notApplicable: ("living-rect", "good")),
        Case(
            rule: "nightstandPairing", weight: 1, good: ("bedroom-rect", "good"),
            broken: ("bedroom-rect", "nightstand-adrift"), brokenSubject: "nightstand-2",
            measurement: "gap between nightstand-2 and the bed", measured: 0.26, notApplicable: ("living-rect", "good")),
        Case(
            rule: "rugSizing", weight: 2, good: ("living-rect", "good"), broken: ("living-rect", "rug-too-small"),
            brokenSubject: "rug-1", measurement: "under the front of sofa-1", measured: -0.24,
            notApplicable: ("office-small", "good")),
        Case(
            rule: "furnitureScale", weight: 2, good: ("living-rect", "good"),
            broken: ("living-rect", "coffee-table-too-small"), brokenSubject: "coffee-table-1",
            measurement: "length as a share of the sofa's", measured: 0.41, notApplicable: nil),
        Case(
            rule: "wallAnchoring", weight: 2, good: ("living-rect", "good"),
            broken: ("living-rect", "sofa-floating-awkward-gap"), brokenSubject: "sofa-1",
            measurement: "clear space behind", measured: 0.35, notApplicable: nil),
        Case(
            rule: "alignment", weight: 1, good: ("living-rect", "good"), broken: ("living-rect", "armchair-askew"),
            brokenSubject: "armchair-1", measurement: "turn from the walls", measured: 12, notApplicable: nil),
        Case(
            rule: "balance", weight: 1, good: ("living-rect", "good"),
            broken: ("living-rect", "everything-on-one-side"), brokenSubject: "",
            measurement: "offset of the furniture's center", measured: 0.25, notApplicable: nil),
        Case(
            rule: "deadZone", weight: 1, good: ("living-rect", "good"),
            broken: ("living-rect", "everything-on-one-side"), brokenSubject: "",
            measurement: "largest empty circle", measured: 0.37, notApplicable: nil),
        Case(
            rule: "windowBlocking", weight: 2, good: ("living-rect", "good"),
            broken: ("living-rect", "bookshelf-blocks-window"), brokenSubject: "window-1",
            measurement: "height over the sill", measured: 1.04, notApplicable: nil),
        Case(
            rule: "deskChairClearance", weight: 2, good: ("office-small", "good"),
            broken: ("office-small", "chair-boxed-in"), brokenSubject: "desk-1",
            measurement: "clear behind the chair side", measured: 0.70, notApplicable: ("living-rect", "good")),
        Case(
            rule: "deskGlare", weight: 1, good: ("office-small", "good"),
            broken: ("office-small", "desk-facing-window"),
            brokenSubject: "desk-1", measurement: "angle to window-1 off the desk's axis", measured: 16.70,
            notApplicable: ("living-rect", "good")),
        Case(
            rule: "diningClearance", weight: 3, good: ("dining-rect", "good"),
            broken: ("dining-rect", "table-too-close-to-wall"), brokenSubject: "dining-table-1",
            measurement: "clear around the table", measured: 0.50, notApplicable: ("living-rect", "good")),
        Case(
            rule: "lightingLayers", weight: 1, good: ("living-rect", "good"), broken: ("living-rect", "no-lamps"),
            brokenSubject: "reading-chair-1", measurement: nil, measured: nil, notApplicable: nil),
    ]

    /// Every soft variant, which must still pass every hard rule.
    static let softVariants: [(room: String, variant: String)] = [
        ("living-rect", "coffee-table-30-inches"), ("living-rect", "rug-too-small"), ("living-rect", "sofa-off-center"),
        ("living-rect", "tv-too-small-for-distance"), ("living-rect", "sofa-floating-awkward-gap"),
        ("living-rect", "bookshelf-blocks-window"), ("living-rect", "everything-on-one-side"),
        ("living-rect", "no-lamps"), ("living-rect", "armchair-crowding-sofa"), ("living-rect", "no-focal-point"),
        ("living-rect", "coffee-table-too-small"), ("living-rect", "armchair-askew"),
        ("bedroom-rect", "bed-against-side-wall"), ("bedroom-rect", "nightstand-adrift"),
        ("office-small", "desk-facing-window"), ("office-small", "chair-boxed-in"),
        ("dining-rect", "table-too-close-to-wall"), ("bedroom-bay", "armchair-blocks-bay-window"),
        ("living-narrow", "rug-wall-to-wall"),
    ]

    @Test func catalogHasTheNineteenSoftRulesWithTheirWeights() {
        let soft = RuleCatalog.standard.rules.filter { $0.severity != .hard }
        #expect(soft.map(\.id) == Self.cases.map(\.rule))
        for (rule, expected) in zip(soft, Self.cases) {
            #expect(rule.severity == .soft(weight: expected.weight), "\(rule.id)")
        }
    }

    @Test(arguments: cases)
    func goodLayoutScoresAtLeast09(_ testCase: Case) throws {
        let report = try fixtureReport(testCase.good.room, testCase.good.variant)
        let score = try #require(report.score(testCase.rule), "\(testCase.rule) does not apply")
        #expect(score >= 0.9, "\(report.findings(testCase.rule).map(\.message))")
    }

    @Test(arguments: cases)
    func brokenVariantScoresAtMost03(_ testCase: Case) throws {
        let report = try fixtureReport(testCase.broken.room, testCase.broken.variant)
        let findings = report.findings(testCase.rule).filter { $0.status != .notApplicable }
        let subject = testCase.brokenSubject
        let finding = try #require(
            findings.first {
                subject.isEmpty || $0.itemIDs.contains(subject) || $0.openingIDs.contains(subject)
                    || $0.message.contains("'\(subject)'")
            }, "\(testCase.rule): \(findings.map(\.message))")
        #expect(try #require(finding.score) <= 0.3, "\(finding.message)")
        #expect(try #require(report.score(testCase.rule)) <= 0.3, "the rule's score")
        if let name = testCase.measurement {
            let measurement = try #require(
                finding.measurements.first { $0.name == name }, "\(finding.measurements.map(\.name))")
            if let measured = testCase.measured {
                #expect(isClose(measurement.value, measured, within: 0.005), "\(measurement.value)")
            }
        }
        if testCase.measured == nil && testCase.measurement == nil {
            #expect(finding.status == .fail)
        }
    }

    @Test(arguments: cases)
    func ruleDoesNotApplyWithoutItsSubject(_ testCase: Case) throws {
        let report: RuleReport
        if let layout = testCase.notApplicable {
            report = try fixtureReport(layout.room, layout.variant)
        } else {
            // Not empty, so the catalog runs the rule: only a ceiling light and art on a wall.
            let room = try fixtureCatalog.room("living-rect")
            let decor = [
                makeItem(
                    id: "ceiling-light-1", kind: .ceilingLight, size: ItemSize(width: 0.5, depth: 0.5, height: 0.15),
                    position: Vec2(x: 2.1, z: 2.4), elevation: 2.29, mount: .surface),
                makeItem(
                    id: "art-1", kind: .wallArt, size: ItemSize(width: 1.0, depth: 0.04, height: 0.7),
                    position: Vec2(x: 2, z: 4.86), yawDegrees: 180, elevation: 1.4, mount: .wall),
            ]
            report = RuleCatalog.standard.evaluate(room: room, layout: makeLayout(items: decor, roomID: room.id))
            #expect(report.findings.contains { $0.status != .notApplicable }, "the catalog ran the rules")
        }
        #expect(report.summary(testCase.rule)?.status == .notApplicable)
        #expect(report.score(testCase.rule) == nil)
    }

    @Test func goodLayoutsScoreAtLeast085() throws {
        for room in fixtureCatalog.rooms() {
            let report = try fixtureReport(room, "good")
            #expect(report.isValid, "\(room)")
            #expect(report.softScore >= 0.85, "\(room): \(report.softScore)")
        }
    }

    @Test(arguments: softVariants.indices)
    func brokenSoftVariantsRemainHardValid(index: Int) throws {
        let (room, variant) = Self.softVariants[index]
        let report = try fixtureReport(room, variant)
        #expect(report.isValid, "\(room)/\(variant): \(report.failingHardRules)")
    }

    @Test func brokenSoftVariantsScoreBelowTheirGoodLayout() throws {
        for (room, variant) in Self.softVariants {
            let good = try fixtureReport(room, "good").softScore
            #expect(try fixtureReport(room, variant).softScore < good, "\(room)/\(variant)")
        }
    }

    @Test func anArmchairInTheBayBlocksItsWindows() throws {
        let report = try fixtureReport("bedroom-bay", "armchair-blocks-bay-window")
        let failures = report.failures("windowBlocking")
        #expect(failures.contains { $0.openingIDs == ["window-2"] && $0.itemIDs == ["reading-chair-1"] })
        #expect(try #require(report.score("windowBlocking")) <= 0.3)
    }

    @Test func aRugWallToWallLeavesNoBorder() throws {
        let finding = try #require(try fixtureReport("living-narrow", "rug-wall-to-wall").failures("rugSizing").first)
        let border = try #require(finding.measurements.first { $0.name == "bare floor to the nearest wall" })
        #expect(border.value < 0.005)
    }

    @Test func balanceAndDeadZoneBothFailWhenEverythingIsOnOneSide() throws {
        let report = try fixtureReport("living-rect", "everything-on-one-side")
        #expect(try #require(report.score("balance")) <= 0.3)
        #expect(try #require(report.score("deadZone")) <= 0.3)
    }

    @Test func sofaWithAWalkwayBehindItIsAnchored() throws {
        // The open plan's sofa floats with the walkway to the patio door behind it.
        let report = try fixtureReport("living-dining-open", "good")
        let sofa = try #require(report.findings("wallAnchoring").first { $0.itemIDs == ["sofa-1"] })
        #expect(try #require(sofa.score) >= 0.9)
    }

    // MARK: Pairing (review findings 5 and 6)

    private func evaluate(_ rule: some DesignRule, room: String, items: [PlacedItem], zones: [Zone] = [])
        throws -> [RuleFinding]
    {
        let room = try fixtureCatalog.room(room)
        return rule.evaluate(RuleContext(room: room, layout: makeLayout(items: items, zones: zones, roomID: room.id)))
    }

    @Test func seatsTurnedAwayFromEachOtherAreNotConversationPartners() throws {
        let zone = Zone(id: "conversation", purpose: .conversation)
        func chair(_ id: String, x: Double, yaw: Double) -> PlacedItem {
            makeItem(
                id: id, kind: .armchair, size: ItemSize(width: 0.85, depth: 0.85, height: 0.85),
                position: Vec2(x: x, z: 2.4), yawDegrees: yaw, zoneID: "conversation")
        }
        // Facing each other across 1.6 m: a pair.
        let facing = try evaluate(
            ConversationDistanceRule(), room: "living-rect",
            items: [chair("armchair-1", x: 1.2, yaw: 90), chair("armchair-2", x: 3.0, yaw: 270)], zones: [zone])
        #expect(facing.first?.status != .notApplicable)
        // Back to back: facings differ by 180°, but each faces away from the other.
        let away = try evaluate(
            ConversationDistanceRule(), room: "living-rect",
            items: [chair("armchair-1", x: 1.2, yaw: 270), chair("armchair-2", x: 3.0, yaw: 90)], zones: [zone])
        #expect(away.map(\.status) == [.notApplicable])
    }

    /// The fixture's queen bed with one nightstand at `position`.
    private func nightstandFindings(at position: Vec2) throws -> [RuleFinding] {
        let bed = makeItem(
            id: "bed-1", kind: .bed, size: ItemSize(width: 1.52, depth: 2.03, height: 1.0),
            position: Vec2(x: 1.215, z: 1.98), yawDegrees: 90)
        let nightstand = makeItem(
            id: "nightstand-1", kind: .nightstand, size: ItemSize(width: 0.5, depth: 0.4, height: 0.6),
            position: position, yawDegrees: 90)
        return try evaluate(NightstandPairingRule(), room: "bedroom-rect", items: [bed, nightstand])
    }

    @Test func nightstandBesideTheHeadIsPaired() throws {
        // The bed's head is at x = 0.2 and its long sides at z = 1.22 and 2.74.
        let finding = try #require(try nightstandFindings(at: Vec2(x: 0.4, z: 0.95)).first)
        #expect(finding.status == .pass)
        #expect(finding.score == 1)
    }

    @Test(arguments: [
        Vec2(x: 0.4, z: 1.98 - 0.5),  // under the bed's head, not beside a long side
        Vec2(x: 1.9, z: 0.95),  // beside a long side, but at the foot end
    ])
    func nightstandNotBesideTheHeadIsNotPaired(position: Vec2) throws {
        let finding = try #require(try nightstandFindings(at: position).first)
        #expect(finding.status == .fail, "\(finding.message)")
        #expect(finding.score == 0)
    }

    @Test func nightstandBehindTheHeadboardIsNotPaired() throws {
        // Against the wall behind the head: its center lies before the head edge.
        let bed = makeItem(
            id: "bed-1", kind: .bed, size: ItemSize(width: 1.52, depth: 2.03, height: 1.0),
            position: Vec2(x: 1.515, z: 1.98), yawDegrees: 90)
        let nightstand = makeItem(
            id: "nightstand-1", kind: .nightstand, size: ItemSize(width: 0.5, depth: 0.4, height: 0.6),
            position: Vec2(x: 0.25, z: 1.98), yawDegrees: 90)
        let finding = try #require(
            try evaluate(NightstandPairingRule(), room: "bedroom-rect", items: [bed, nightstand]).first)
        #expect(finding.status == .fail, "\(finding.message)")
    }

    // MARK: Alignment on angled walls (final review, finding 6)

    /// An armchair 0.8 m square in `bedroom-bay`, whose bay has two walls at 45°.
    private func bayChairAlignment(at position: Vec2, yaw: Double) throws -> RuleFinding {
        let chair = makeItem(
            id: "armchair-1", kind: .armchair, size: ItemSize(width: 0.8, depth: 0.8, height: 0.85),
            position: position, yawDegrees: yaw)
        return try #require(try evaluate(AlignmentRule(), room: "bedroom-bay", items: [chair]).first)
    }

    @Test func aChairSquaredToTheRoomBesideTheBayIsAligned() throws {
        // In the bay, nearest to the 45° wall-3, but square to the room's other walls.
        let finding = try bayChairAlignment(at: Vec2(x: 1.9, z: 4.2), yaw: 0)
        #expect(finding.score == 1, "\(finding.message)")
    }

    @Test func aChairParallelToANearbyBaySegmentIsAligned() throws {
        // Nearest to wall-2, but turned to match wall-3, the bay segment within 1 m of it.
        let finding = try bayChairAlignment(at: Vec2(x: 0.7, z: 3.7), yaw: 45)
        #expect(finding.score == 1, "\(finding.message)")
        #expect(finding.message.contains("wall-3"), "\(finding.message)")
    }

    @Test func aChairAtTwentyDegreesToEverythingIsNotAligned() throws {
        let finding = try bayChairAlignment(at: Vec2(x: 2.0, z: 2.0), yaw: 20)
        #expect(finding.status == .fail, "\(finding.message)")
        let turn = try #require(finding.measurements.first { $0.name == "turn from the walls" })
        #expect(isClose(turn.value, 20, within: 1e-6))
    }

    @Test func theDominantWallDirectionIgnoresShortAngledWalls() throws {
        let room = try fixtureCatalog.room("bedroom-bay")
        let direction = try #require(RuleContext(room: room, layout: makeLayout(roomID: room.id)).dominantWallDirection)
        #expect(misalignment(of: direction, with: Vec2(x: 1, z: 0)) < 1e-9)
    }
}
