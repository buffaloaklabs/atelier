import Foundation
import Testing

@testable import AtelierCore

/// Whether an ignore still covers a finding, or the finding has gotten worse (decision 1406).
struct IgnoredFindingMatchTests {
    static let date = Date(timeIntervalSince1970: 1_800_000_000)

    /// A layout built from `living-rect/chair-in-door-swing`, changed by `change`.
    static func layout(_ change: (inout Layout) throws -> Void = { _ in }) throws -> (Room, Layout) {
        let room = try fixtureCatalog.room("living-rect")
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "chair-in-door-swing")
        try change(&layout)
        return (room, layout)
    }

    static func move(_ id: String, in layout: inout Layout, x: Double = 0, z: Double = 0) throws {
        let index = try #require(layout.items.firstIndex { $0.id == id })
        layout.items[index].position.x += x
        layout.items[index].position.z += z
    }

    /// A copy of `plant-1` named `id`, standing at `x`, `z`.
    static func addPlant(_ id: String, x: Double, z: Double, to layout: inout Layout) throws {
        var plant = try #require(layout.items.first { $0.id == "plant-1" })
        plant.id = id
        plant.position = Vec2(x: x, z: z)
        layout.items.append(plant)
    }

    /// The first finding of `rule` in `layout`'s report that passes `test`, with its identity.
    static func finding(
        _ rule: RuleID, in room: Room, _ layout: Layout, where test: (RuleFinding) -> Bool = { _ in true }
    ) throws -> (finding: RuleFinding, identity: FindingIdentity?) {
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        let index = try #require(report.findings.firstIndex { $0.ruleID == rule && test($0) }, "no \(rule)")
        return (report.findings[index], report.findingIdentities[index])
    }

    /// An ignore of the first finding of `rule` in `layout`.
    static func ignore(_ rule: RuleID, in room: Room, _ layout: Layout) throws -> IgnoredFinding {
        let (finding, found) = try finding(rule, in: room, layout)
        let identity = try #require(found)
        let problems = try FindingProblems.problems(
            of: finding, identity: identity, in: PreparedRoom(room), layout: layout)
        return try #require(
            IgnoredFinding(finding, identity: identity, problems: problems, note: nil, at: date))
    }

    /// `ignore`'s verdict on the first finding of its rule in `layout`.
    static func verdict(_ ignore: IgnoredFinding, in room: Room, _ layout: Layout) throws -> IgnoredFindings.Verdict {
        let (finding, identity) = try finding(ignore.identity.ruleID, in: room, layout)
        guard let identity else { return .unrelated }
        let problems = try FindingProblems.problems(
            of: finding, identity: identity, in: PreparedRoom(room), layout: layout)
        return IgnoredFindings.verdict(
            ignore, on: finding, identity: identity, problems: problems, constants: .standard)
    }

    @Test func theFindingAsIgnoredIsCovered() throws {
        let (room, layout) = try Self.layout()
        let ignore = try Self.ignore("doorSwingClear", in: room, layout)
        #expect(try Self.verdict(ignore, in: room, layout) == .covered)
    }

    @Test func movingTheChairAnInchDeeperStaysCovered() throws {
        let (room, layout) = try Self.layout()
        let ignore = try Self.ignore("doorSwingClear", in: room, layout)
        let (_, deeper) = try Self.layout { try Self.move("armchair-1", in: &$0, z: -0.02) }
        let measurements = try Self.finding("doorSwingClear", in: room, deeper).finding.measurements
        let reach = try #require(measurements.first)
        let stored = try #require(ignore.value)
        #expect(reach.value > stored)
        #expect(try Self.verdict(ignore, in: room, deeper) == .covered)
    }

    @Test func movingItThreeInchesDeeperIsWorse() throws {
        let (room, layout) = try Self.layout()
        let ignore = try Self.ignore("doorSwingClear", in: room, layout)
        let (_, deeper) = try Self.layout { try Self.move("armchair-1", in: &$0, z: -0.08) }
        let measurements = try Self.finding("doorSwingClear", in: room, deeper).finding.measurements
        let reach = try #require(measurements.first)
        let stored = try #require(ignore.value)
        let then = Length.feetAndInches(stored)
        let now = Length.feetAndInches(reach.value)
        #expect(then != now)
        #expect(try Self.verdict(ignore, in: room, deeper) == .worse(reason: "it was \(then) and is now \(now)"))
    }

    @Test func movingTheChairOutAndBackIsCoveredAgain() throws {
        let (room, layout) = try Self.layout()
        let ignore = try Self.ignore("doorSwingClear", in: room, layout)
        let (_, out) = try Self.layout { try Self.move("armchair-1", in: &$0, z: 0.5) }
        let away = try Self.finding("doorSwingClear", in: room, out)
        #expect(away.finding.status == .pass)
        if let identity = away.identity {
            #expect(
                IgnoredFindings.verdict(
                    ignore, on: away.finding, identity: identity, problems: [], constants: .standard)
                    == .unrelated)
        }
        let (_, back) = try Self.layout { layout in
            try Self.move("armchair-1", in: &layout, z: 0.5)
            try Self.move("armchair-1", in: &layout, z: -0.5)
        }
        #expect(try Self.verdict(ignore, in: room, back) == .covered)
    }

    /// Review Focus: the value is no worse, yet a new item in the swing brings the finding back, by name.
    @Test func aSecondItemInTheSwingIsWorseEvenWhenShallower() throws {
        let (room, layout) = try Self.layout()
        let ignore = try Self.ignore("doorSwingClear", in: room, layout)
        let (_, crowded) = try Self.layout { try Self.addPlant("plant-2", x: 3.3, z: 0.8, to: &$0) }
        let finding = try Self.finding("doorSwingClear", in: room, crowded).finding
        #expect(finding.itemIDs.contains("plant-2"))
        #expect(finding.measurements.first?.value == ignore.value)
        let (_, alone) = try Self.layout { layout in
            layout.items.removeAll { $0.id == "armchair-1" }
            try Self.addPlant("plant-2", x: 3.3, z: 0.8, to: &layout)
        }
        let plantReach = try Self.finding("doorSwingClear", in: room, alone).finding.measurements.first?.value
        let stored = try #require(ignore.value)
        let shallower = try #require(plantReach)
        #expect(shallower < stored)
        #expect(try Self.verdict(ignore, in: room, crowded) == .worse(reason: "plant-2 is now in it too"))
    }

    @Test func anItemLeavingTheSwingStaysCovered() throws {
        let (room, crowded) = try Self.layout { try Self.addPlant("plant-2", x: 3.3, z: 0.8, to: &$0) }
        let ignore = try Self.ignore("doorSwingClear", in: room, crowded)
        #expect(ignore.acceptedItemIDs == ["armchair-1", "plant-2"])
        let (_, layout) = try Self.layout()
        #expect(try Self.verdict(ignore, in: room, layout) == .covered)
    }

    /// A ceiling light hung low, half over the coffee table, so its score blends its height with the share of it over
    /// furniture; then slid so less of it is over the table. The height, the ignore's key, does not change.
    @Test func aSoftFindingWhoseOtherMeasurementFallsIsWorse() throws {
        func hang(_ layout: inout Layout, z: Double) throws {
            let index = try #require(layout.items.firstIndex { $0.id == "ceiling-light-1" })
            layout.items[index].elevation = 2.03
            layout.items[index].position = Vec2(x: 1.8, z: z)
        }
        let (room, layout) = try Self.layout { try hang(&$0, z: 2.9) }
        let ignore = try Self.ignore("pendantHeadClearance", in: room, layout)
        #expect(ignore.identity.key == "bottomHeight")
        let then = try #require(ignore.score)
        let (_, slid) = try Self.layout { try hang(&$0, z: 2.75) }
        let (finding, identity) = try Self.finding("pendantHeadClearance", in: room, slid)
        #expect(identity == ignore.identity)
        let now = try #require(finding.score)
        #expect(now < then - 0.05)
        let reason = "it scored \(String(format: "%.2f", then)) and now scores \(String(format: "%.2f", now))"
        #expect(try Self.verdict(ignore, in: room, slid) == .worse(reason: reason))
    }

    /// `seatingFacesFocal` scores the worse of its angle and its offset, and its telling key is the lower-scoring one,
    /// so an offset that lowers the score below the angle's becomes the telling key: another finding, judged as written,
    /// never `worse` under the ignore of the angle.
    @Test func aSeatsOffsetOvertakingItsAngleIsAnotherFinding() throws {
        let c = RuleConstants.standard
        func seat(offset: Double) -> RuleFinding {
            let measurements = [
                RuleMeasurement(
                    key: "angle", name: "angle to the focal point", value: 20, unit: .degrees,
                    ideal: c.seatingFacingAngleIdeal, acceptable: c.seatingFacingAngleAcceptable),
                RuleMeasurement(
                    key: "offset", name: "sideways offset from the focal point", value: offset, unit: .meters,
                    ideal: 0...0.55, acceptable: 0...1.1),
            ]
            let score = min(
                SoftScore.score(20, ideal: c.seatingFacingAngleIdeal, acceptable: c.seatingFacingAngleAcceptable),
                SoftScore.score(offset, ideal: 0...0.55, acceptable: 0...1.1))
            return RuleFinding(
                ruleID: "seatingFacesFocal", status: .pass, severity: .soft(weight: 3), itemIDs: ["sofa-1"],
                measurements: measurements, score: score, message: "")
        }
        let before = seat(offset: 0.2)
        let identity = try #require(FindingIdentity(subjectOf: before))
        #expect(identity.key == "angle")
        let ignore = try #require(IgnoredFinding(before, identity: identity, note: nil, at: Self.date))
        let after = seat(offset: 0.9)
        let then = try #require(ignore.score)
        let now = try #require(after.score)
        #expect(now < then - 0.05)
        let moved = try #require(FindingIdentity(subjectOf: after))
        #expect(moved.key == "offset")
        #expect(IgnoredFindings.verdict(ignore, on: after, identity: moved, problems: [], constants: c) == .unrelated)
        #expect(IgnoredFindings.verdict(ignore, on: before, identity: identity, problems: [], constants: c) == .covered)
    }

    @Test func aTwoSidedRangeIsWorseOnEitherSide() throws {
        let (room, base) = try Self.layout()
        let measurements = try Self.finding("coffeeTableGap", in: room, base).finding.measurements
        let gap = try #require(measurements.first).value
        /// The layout with the coffee table moved so its gap from the sofa is `target`.
        func withGap(_ target: Double) throws -> Layout {
            try Self.layout { try Self.move("coffee-table-1", in: &$0, z: gap - target) }.1
        }
        let ignore = try Self.ignore("coffeeTableGap", in: room, try withGap(0.25))
        #expect(ignore.value == 0.25)
        #expect(try Self.verdict(ignore, in: room, try withGap(0.25)) == .covered)
        #expect(
            try Self.verdict(ignore, in: room, try withGap(0.20))
                == .worse(reason: "it was \(Length.feetAndInches(0.25)) and is now \(Length.feetAndInches(0.20))"))
        #expect(
            try Self.verdict(ignore, in: room, try withGap(0.60))
                == .worse(reason: "it was \(Length.feetAndInches(0.25)) and is now \(Length.feetAndInches(0.60))"))
        let fine = try Self.finding("coffeeTableGap", in: room, try withGap(0.40)).finding
        #expect(fine.score == 1)
        #expect(try Self.verdict(ignore, in: room, try withGap(0.40)) == .unrelated)
    }

    /// Review Focus: a finding with a non-finite measurement can be neither ignored nor covered.
    @Test func anUnmeasuredFindingIsNeverCovered() throws {
        let (room, layout) = try Self.layout()
        let ignore = try Self.ignore("doorSwingClear", in: room, layout)
        let (finding, found) = try Self.finding("doorSwingClear", in: room, layout)
        let identity = try #require(found)
        let reach = try #require(finding.measurements.first)
        let unmeasured = RuleFinding(
            ruleID: finding.ruleID, status: finding.status, severity: finding.severity, itemIDs: finding.itemIDs,
            openingIDs: finding.openingIDs,
            measurements: [
                RuleMeasurement(
                    key: reach.key, name: reach.name, value: .nan, unit: reach.unit, acceptable: reach.acceptable)
            ], message: finding.message)
        #expect(!unmeasured.canBeIgnored)
        #expect(IgnoredFinding(unmeasured, identity: identity, note: nil, at: Self.date) == nil)
        #expect(
            IgnoredFindings.verdict(ignore, on: unmeasured, identity: identity, problems: [], constants: .standard)
                == .worse(reason: "it could not be measured"))
    }

    @Test func anotherFindingIsUnrelated() throws {
        let (room, layout) = try Self.layout()
        let ignore = try Self.ignore("doorSwingClear", in: room, layout)
        let (finding, found) = try Self.finding("conversationDistance", in: room, layout)
        let identity = try #require(found)
        #expect(
            IgnoredFindings.verdict(ignore, on: finding, identity: identity, problems: [], constants: .standard)
                == .unrelated)
    }

    @Test func aWalkwaysToleranceIsOneCell() {
        let c = RuleConstants.standard
        #expect(c.ignoredFindingTolerance(rule: "primaryWalkway", key: "walkwayToZone", unit: .meters) == 0.05)
        #expect(c.ignoredFindingTolerance(rule: "passageConnectivity", key: "walkwayWidth", unit: .meters) == 0.05)
        #expect(c.ignoredFindingTolerance(rule: "doorSwingClear", key: "swingReach", unit: .meters) == 0.025)
        #expect(c.ignoredFindingTolerance(rule: "seatingFacesFocal", key: "angle", unit: .degrees) == 2)
        #expect(c.ignoredFindingTolerance(rule: "balance", key: "balance", unit: .ratio) == 0.02)
    }

    @Test func excessReadsTheAcceptableRangeForAHardFindingAndTheIdealForASoftOne() {
        let measurement = RuleMeasurement(
            key: "gap", name: "gap", value: 0.4, unit: .meters, ideal: 0.36...0.46, acceptable: 0.30...0.51)
        #expect(abs(IgnoredFindings.excess(measurement, value: 0.25, severity: .hard) - 0.05) < 1e-12)
        #expect(abs(IgnoredFindings.excess(measurement, value: 0.25, severity: .soft(weight: 1)) - 0.11) < 1e-12)
        #expect(abs(IgnoredFindings.excess(measurement, value: 0.60, severity: .soft(weight: 1)) - 0.14) < 1e-12)
        #expect(IgnoredFindings.excess(measurement, value: 0.40, severity: .soft(weight: 1)) == 0)
        let acceptableOnly = RuleMeasurement(key: "r", name: "r", value: 0, unit: .meters, acceptable: 0...0)
        #expect(abs(IgnoredFindings.excess(acceptableOnly, value: 0.1, severity: .soft(weight: 1)) - 0.1) < 1e-12)
        let unranged = RuleMeasurement(key: "s", name: "s", value: 0.3, unit: .ratio)
        #expect(IgnoredFindings.excess(unranged, value: 0.9, severity: .hard) == 0)
    }
}
