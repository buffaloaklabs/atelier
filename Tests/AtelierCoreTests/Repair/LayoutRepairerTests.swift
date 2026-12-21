import Foundation
import Testing

@testable import AtelierCore

struct LayoutRepairerTests {
    static let hardRules: [RuleID] = [
        "containment", "noOverlap", "fixedFeatureClear", "doorSwingClear", "doorApproachClear", "fireplaceClear",
        "passageConnectivity",
    ]

    /// A layout with an item a person turned 15° off the room's directions is repaired, not refused (decision 1398).
    @Test func aFreeYawIsRepairedNotRefused() throws {
        let room = try fixtureCatalog.room("living-rect")
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "chair-in-door-swing").validated(in: room)
        let index = try #require(layout.items.firstIndex { $0.id == "reading-chair-1" })
        layout.items[index].yawDegrees = Angle.normalized(layout.items[index].yawDegrees + 15)
        let prepared = try PreparedRoom(room)
        let result = LayoutRepairer.repair(layout, in: prepared)
        let repaired = try #require(result.layout, "rejected: \(result.rejection?.message ?? "")")
        #expect(RuleCatalog.standard.evaluate(prepared: prepared, layout: repaired).isValid)
    }

    static func entry(_ result: RepairResult, _ id: String) throws -> RepairEntry {
        try #require(result.log.first { $0.itemID == id })
    }

    static func moved(_ result: RepairResult) -> [String] {
        result.log.filter { $0.action != .kept }.map(\.itemID)
    }

    /// The result is valid, its report is the repaired layout's full report, and it keeps the soft-score floor.
    static func expectRepaired(
        _ result: RepairResult, _ input: Layout, _ prepared: PreparedRoom, _ comment: Comment? = nil,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let layout = try #require(
            result.layout, "rejected: \(result.rejection?.message ?? "")", sourceLocation: sourceLocation)
        let report = RuleCatalog.standard.evaluate(prepared: prepared, layout: layout)
        #expect(report.isValid, "\(report.failingHardRules)", sourceLocation: sourceLocation)
        #expect(result.report == report, sourceLocation: sourceLocation)
        #expect(result.softScoreAfter == report.softScore, sourceLocation: sourceLocation)
        #expect(
            report.softScore >= 0.95 * result.softScoreBefore - 1e-9, "\(report.softScore)",
            sourceLocation: sourceLocation)
        #expect(result.log.map(\.itemID) == input.items.map(\.id), sourceLocation: sourceLocation)
        for (before, after) in zip(input.items, layout.items) {
            if before.locked { #expect(before == after, sourceLocation: sourceLocation) }
            #expect(before.size == after.size, sourceLocation: sourceLocation)
            #expect(
                after.position.distance(to: before.position) <= 0.75 + 1e-9, "\(after.id)",
                sourceLocation: sourceLocation)
        }
    }

    @Test func aNarrowWalkwayIsWidenedByTheShortfall() throws {
        let (prepared, layout) = try RepairFixtures.narrowWalkway()
        let before = RuleCatalog.standard.evaluate(prepared: prepared, layout: layout)
        let failure = try #require(before.failures("passageConnectivity").first)
        let width = try #require(failure.measurements.first { $0.key == "walkwayWidth" })
        #expect(isClose(width.value, 0.45, within: 0.025), "\(width.value)")

        let result = try RepairFixtures.repairedNarrowWalkway()
        try Self.expectRepaired(result, layout, prepared)
        #expect(Self.moved(result).count == 1, "\(result.log)")
        let entry = try #require(result.log.first { $0.action == .shifted })
        #expect(entry.ruleID == "passageConnectivity")
        #expect(isClose(entry.displacement, 0.16, within: 0.025), "\(entry.displacement)")
        // Across the walkway, which runs down the page through the gap: the move is along x.
        let after = try #require(result.layout?.item(entry.itemID))
        let start = try #require(layout.item(entry.itemID))
        #expect(abs(after.position.z - start.position.z) < 1e-9)
        #expect(result.log.filter { $0.itemID != entry.itemID }.allSatisfy { $0.action == .kept })
    }

    @Test func aDresserInADoorsApproachSlidesAlongItsWall() throws {
        let (prepared, layout) = try RepairFixtures.dresserInDoorApproach()
        let before = RuleCatalog.standard.evaluate(prepared: prepared, layout: layout)
        #expect(before.failingHardRules == ["doorApproachClear"])
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        try Self.expectRepaired(result, layout, prepared)
        let entry = try Self.entry(result, "dresser-1")
        #expect(entry.action == .shifted && entry.ruleID == "doorApproachClear")
        #expect(entry.displacement >= 0.10 - 1e-9 && entry.displacement <= 0.11 + 1e-9, "\(entry.displacement)")
        let wall = try #require(prepared.room.wall("wall-3"))
        let dresser = try #require(result.layout?.item("dresser-1"))
        #expect(RoomDirections.isAgainst(dresser, wall, constants: .standard))
    }

    @Test func anItemOutsideAWallIsPulledIn() throws {
        let (prepared, layout) = try RepairFixtures.itemOutsideAWall()
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        try Self.expectRepaired(result, layout, prepared)
        let entry = try Self.entry(result, "armchair-1")
        #expect(entry.action == .shifted && entry.ruleID == "containment")
        #expect(isClose(entry.displacement, 0.03, within: 0.005), "\(entry.displacement)")
        let chair = try #require(result.layout?.item("armchair-1"))
        #expect(prepared.room.outlinePolygon.contains(chair.footprint.shape, tolerance: 1e-6))
    }

    /// The twelve fixture variants that fail a hard rule, what each fails, and what repair does with it: the items it
    /// moves (each named by a failing finding, or beside a blocked walkway's narrowest point), or the reason it
    /// rejects.
    static let variants: [(room: String, variant: String, rules: [String], outcome: VariantOutcome)] = [
        ("living-rect", "chair-in-door-swing", ["doorSwingClear"], .moves(["armchair-1"])),
        ("living-rect", "sofa-through-wall", ["containment"], .moves(["sofa-1"])),
        // The table must move 0.42 m to clear the sofa and 0.35 m more for the step to it: over 0.75 m.
        ("living-rect", "table-overlaps-sofa", ["noOverlap"], .rejected(.noMoveWithinLimit)),
        ("living-rect", "plant-in-door-approach", ["doorApproachClear"], .moves(["plant-1"])),
        // The table flush against the sofa, which zeros its gap, is refused; the table 4″ clears the sofa's walkway,
        // and then every move that clears the bookshelf's step is under the floor (`aRepairThatZerosASoftFinding…`).
        ("living-rect", "walkway-20-inches", ["passageConnectivity"], .rejected(.softScoreFloor)),
        ("living-rect", "legroom-30-cm", ["passageConnectivity"], .moves(["coffee-table-1"])),
        // Pulled in across the notch's wall, the chair lands in door-1's swing; diagonally, on the sofa.
        ("living-l-shaped", "armchair-in-notch", ["containment"], .rejected(.noMoveWithinLimit)),
        // Clear of the hearth, the ottoman blocks the step to the sofa, and the sofa cannot back into the notch.
        ("living-l-shaped", "ottoman-at-fireplace", ["fireplaceClear"], .rejected(.noMoveWithinLimit)),
        ("living-dining-open", "sideboard-on-column", ["fixedFeatureClear"], .moves(["sideboard-1"])),
        // The sofa 10½″ toward its table, the nearest move, takes `coffeeTableGap` to 0 and is refused.
        ("living-narrow", "walkway-50-cm", ["passageConnectivity"], .moves(["sofa-1", "coffee-table-1"])),
        // The bed steps away from the wall and pushes its nightstand along with it, a two-item move; the lamp on the
        // nightstand moves with it.
        (
            "bedroom-rect", "bed-25-cm-from-wall", ["passageConnectivity"],
            .moves(["bed-1", "nightstand-2", "table-lamp-2"])
        ),
        // The dresser stands 0.10 m off the wall across the closet; clearing the doors takes it 0.66 m into the room.
        ("bedroom-bay", "dresser-before-closet", ["doorApproachClear"], .rejected(.softScoreFloor)),
    ]

    enum VariantOutcome: Sendable {
        case moves([String])
        case rejected(RepairResult.Rejection.Reason)
    }

    @Test(arguments: variants.indices)
    func fixtureVariantsRepairOrRejectAsPinned(index: Int) throws {
        let (room, variant, rules, outcome) = Self.variants[index]
        let prepared = try RepairFixtures.prepared(room)
        let layout = try fixtureCatalog.layout(room: room, variant: variant)
        let before = RuleCatalog.standard.evaluate(prepared: prepared, layout: layout)
        #expect(before.failingHardRules == rules)
        // Every variant runs at the standard budgets, which is what the pins are about: with fewer candidates a floor
        // rejection can turn into no move, and a rejection into a repair the other way round.
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        let summary = result.log.filter { $0.action != .kept }.map {
            "\($0.itemID) \($0.action) \(String(format: "%.3f", $0.displacement)) m \($0.rotation)°: \($0.note)"
        }
        switch outcome {
        case .moves(let items):
            try Self.expectRepaired(result, layout, prepared, "\(room)/\(variant)")
            #expect(Self.moved(result) == items, "\(room)/\(variant): \(summary)")
            #expect(result.log.allSatisfy { $0.action == .kept || $0.action == .shifted })
        case .rejected(let reason):
            #expect(result.layout == nil)
            #expect(result.rejection?.reason == reason, "\(room)/\(variant): \(result.rejection?.message ?? "")")
        }
    }

    /// A repair given an evaluation cap makes at most that many evaluations and rejects with `evaluationBudget` when
    /// the cap stops it; a cap it does not reach changes nothing (the controller's ruling on fix round 3's M1).
    @Test func aRepairStaysWithinItsEvaluationCap() throws {
        let prepared = try RepairFixtures.prepared("living-rect")
        let rejected = try fixtureCatalog.layout(room: "living-rect", variant: "table-overlaps-sofa")
        let free = LayoutRepairer.repairCounting(rejected, in: prepared)
        #expect(free.evaluations > 40)
        let capped = LayoutRepairer.repairCounting(rejected, in: prepared, evaluationCap: 40)
        #expect(capped.evaluations <= 40)
        #expect(capped.result.layout == nil)
        #expect(capped.result.rejection?.reason == .evaluationBudget, "\(capped.result.rejection?.message ?? "")")

        let repairable = try fixtureCatalog.layout(room: "living-rect", variant: "chair-in-door-swing")
        let uncapped = LayoutRepairer.repairCounting(repairable, in: prepared)
        let roomy = LayoutRepairer.repairCounting(repairable, in: prepared, evaluationCap: uncapped.evaluations)
        #expect(roomy.evaluations == uncapped.evaluations)
        #expect(roomy.result.layout == uncapped.result.layout)
        #expect(roomy.result.layout != nil)
    }

    @Test func validLayoutOnTheRoomsDirectionsIsReturnedUntouched() throws {
        for room in fixtureCatalog.rooms() {
            let prepared = try RepairFixtures.prepared(room)
            let layout = try fixtureCatalog.layout(room: room, variant: "good")
            let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
            #expect(result.log.allSatisfy { $0.action == .kept }, "\(room)")
            let encoded = try ContractCoding.encoder.encode(try #require(result.layout))
            #expect(encoded == (try ContractCoding.encoder.encode(layout)), "\(room)")
            #expect(result.itemsMoved == 0 && result.itemsSnapped == 0 && result.totalDisplacement == 0)
        }
    }

    @Test func lockedItemInADoorSwingIsNotMovedAndTheLayoutIsRejected() throws {
        let (prepared, layout) = try RepairFixtures.lockedChairInDoorSwing()
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        #expect(result.layout == nil)
        let rejection = try #require(result.rejection)
        #expect(rejection.reason == .lockedItem)
        #expect(rejection.ruleID == "doorSwingClear")
        #expect(rejection.itemIDs == ["armchair-1"])
        #expect(try Self.entry(result, "armchair-1").action == .rejected)
        #expect(result.report == RuleCatalog.standard.evaluate(prepared: prepared, layout: layout))
    }

    /// The eval cases that keep an item, the item as the case's brief gives it.
    static func keptCases() throws -> [(room: String, kept: PlacedItem)] {
        struct CaseFile: Decodable {
            var room: String
            var brief: DesignBrief
        }
        let cases = fixturesRoot.deletingLastPathComponent().appendingPathComponent("Evals/cases")
        return try [
            "bedroom-rect--keeping-the-bed", "dining-rect--keeping-the-table", "living-rect--keeping-the-sofa",
            "office-small--keeping-the-desk",
        ].map { name in
            let data = try Data(contentsOf: cases.appendingPathComponent("\(name).case.json"))
            let decoded = try ContractCoding.decoder.decode(CaseFile.self, from: data)
            return (decoded.room, try #require(decoded.brief.keptItems.first))
        }
    }

    /// A side table beside the right end of `kept`, its back in line with the kept item's, 0.2 m into it: where no
    /// sweep of the kept item reads it once it is pushed clear. (A made-up item in front of a bed or a desk, pushed
    /// just clear, reads as a blocked foot or chair side, and the soft-score floor, measured against an input whose
    /// overlapping sweeps read nothing, turns the repair down.)
    /// For a dining table, a dining chair at its long side, facing it, pushed 0.2 m too far in, since anything else
    /// beside a table narrows the room `diningClearance` keeps around it.
    static func madeUp(beside kept: PlacedItem) -> PlacedItem {
        let box = kept.footprint
        if kept.kind == .diningTable {
            let center = box.center + box.forward * (box.depth / 2 + 0.55 / 2 - 0.2)
            return RepairFixtures.item(
                "made-up-1", .diningChair, width: 0.5, depth: 0.55, height: 0.9, x: center.x, z: center.z,
                yaw: Angle.normalized(kept.yawDegrees + 180))
        }
        let center = box.center + box.right * (box.width / 2 + 0.25 - 0.2) - box.forward * ((box.depth - 0.5) / 2)
        return RepairFixtures.item(
            "made-up-1", .sideTable, width: 0.5, depth: 0.5, height: 0.6, x: center.x, z: center.z,
            yaw: kept.yawDegrees)
    }

    @Test func keptItemsNeverMove() throws {
        let cases = try Self.keptCases()
        #expect(cases.map(\.kept.id) == ["oak-bed", "family-table", "gray-sofa", "walnut-desk"])
        for (room, kept) in cases {
            #expect(kept.locked && kept.placedBy == .user)
            let prepared = try RepairFixtures.prepared(room)
            let madeUp = Self.madeUp(beside: kept)
            let layout = RepairFixtures.layout(prepared.room, [kept, madeUp])
            let before = RuleCatalog.standard.evaluate(prepared: prepared, layout: layout)
            let overlap = try #require(before.failures("noOverlap").first?.measurements.first?.value)
            #expect(isClose(overlap, 0.2, within: 1e-6), "\(room)")
            let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
            try Self.expectRepaired(result, layout, prepared, "\(room)")
            #expect(result.layout?.item(kept.id) == kept, "\(room)")
            #expect(Self.moved(result) == ["made-up-1"], "\(room): \(result.log)")
        }
    }

    /// Re-review ruling 2: the library judges one candidate at a time unless asked for more, since a solver runs many
    /// repairs at once; the command line asks for one per processor (`RepairCommandTests`), and the tests of that path
    /// for batches of more than one.
    @Test func theLibraryJudgesOneCandidateAtATimeByDefault() {
        #expect(RepairOptions.standard.batchSize == 1)
        #expect(RepairOptions().batchSize == 1)
        #expect(RepairOptions.parallel.batchSize > 1)
    }

    /// A rejection whose search ran out of candidates before running out of moves says so.
    @Test func aRejectionSaysWhenTheSearchStoppedAtItsBudget() throws {
        let prepared = try RepairFixtures.prepared("living-rect")
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "table-overlaps-sofa")
        let small = RepairBudgets(singles: 5, pairs: 2, followUps: 1, combinationDepth: 2)
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard, budgets: small)
        let message = try #require(result.rejection?.message)
        #expect(message.contains("The search stopped at its budget of 5 one-item and 4 two-item moves"), "\(message)")
    }

    /// Three shelves in a row along the top wall, the first 0.05 m through the side wall. It pokes past the end of the
    /// top wall, so it is not against that wall, and the only moves that clear the side wall either push it into the
    /// second shelf (a chain along the wall needs three moves) or take it off the top wall into the room, which costs
    /// the score: rejected with `softScoreFloor`, the original kept. Repaired at the standard budgets, once in batches
    /// with the pose probe and once one candidate at a time: the same bytes, and no pose tried twice.
    @Test func chainReactionIsRejectedDeterministicallyAndNeverRevisitsAPose() throws {
        let (prepared, layout) = try RepairFixtures.chainAgainstAWall()
        let before = RuleCatalog.standard.evaluate(prepared: prepared, layout: layout)
        #expect(before.failingHardRules == ["containment"])
        let seen = PoseLog()
        let result = LayoutRepairer.repair(layout, in: prepared, options: .parallel) { seen.add($0) }
        #expect(result.layout == nil)
        let rejection = try #require(result.rejection)
        #expect(rejection.reason == .softScoreFloor, "\(rejection.message)")
        #expect(rejection.ruleID == "containment")
        #expect(rejection.itemIDs == ["shelf-1"])
        #expect(result.report == before)
        #expect(result.log.filter { $0.action != .kept }.map(\.itemID) == ["shelf-1"])
        #expect(seen.repeats.isEmpty, "\(seen.repeats)")
        #expect(seen.count > 10)
        let oneAtATime = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        #expect(try ContractCoding.encoder.encode(oneAtATime) == ContractCoding.encoder.encode(result))
    }

    /// The walkway fixture repaired a second time, with the probe, and a third judging one candidate at a time: the same
    /// bytes as the first repair each time, and no pose tried twice.
    @Test func repairIsDeterministicAndNeverRevisitsAPose() throws {
        let (prepared, layout) = try RepairFixtures.narrowWalkway()
        let seen = PoseLog()
        let again = LayoutRepairer.repair(layout, in: prepared, options: .parallel) { seen.add($0) }
        #expect(
            try ContractCoding.encoder.encode(again)
                == ContractCoding.encoder.encode(try RepairFixtures.repairedNarrowWalkway()))
        #expect(seen.repeats.isEmpty, "\(seen.repeats)")
        #expect(seen.count > 10)
        // Judged one candidate at a time rather than in batches: the same bytes.
        #expect(
            try ContractCoding.encoder.encode(LayoutRepairer.repair(layout, in: prepared, options: .standard))
                == ContractCoding.encoder.encode(again))
        // Snapping alone, twice.
        let (sofaRoom, turned) = try RepairFixtures.turnedSofaAndTable()
        #expect(
            try ContractCoding.encoder.encode(LayoutRepairer.repair(turned, in: sofaRoom, options: .parallel))
                == ContractCoding.encoder.encode(LayoutRepairer.repair(turned, in: sofaRoom, options: .parallel)))
    }

    @Test func aRepairBelowTheSoftScoreFloorIsRejected() throws {
        let (prepared, layout) = try RepairFixtures.repairCostsTooMuch()
        let before = RuleCatalog.standard.evaluate(prepared: prepared, layout: layout)
        #expect(before.failingHardRules == ["noOverlap", "passageConnectivity"])
        let seen = PoseLog()
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard) {
            seen.add($0)
        }
        #expect(seen.repeats.isEmpty, "\(seen.repeats)")
        #expect(result.layout == nil)
        let rejection = try #require(result.rejection)
        #expect(rejection.reason == .softScoreFloor, "\(rejection.message)")
        #expect(rejection.ruleID == "noOverlap")
        #expect(rejection.itemIDs == ["sofa-1", "coffee-table-1"])
        #expect(result.layout?.item("coffee-table-1") == nil)
        #expect(rejection.message.contains(String(format: "%.2f", before.softScore)), "\(rejection.message)")
        #expect(rejection.message.contains("under the floor"), "\(rejection.message)")
        // The review's finding 9: the rejection names the soft rule the nearest refused move would cost most. Backing
        // the sofa away from the table leaves a gap behind it too narrow to walk, which `wallAnchoring` scores 0.21.
        #expect(
            rejection.message.contains("The nearest refused move costs most in wallAnchoring 1.00 → 0.21"),
            "\(rejection.message)")
        #expect(result.softScoreAfter == nil)
        #expect(result.softScoreBefore == before.softScore)
    }

    /// The final review's I1: clearing `walkway-20-inches`'s walkways by moving the coffee table flush against the sofa
    /// took `coffeeTableGap` from its ideal to 0, within the floor of an input that already scored low, and the repair
    /// was kept. Repair now refuses a move within the floor that zeros a soft finding that passed in the input: that
    /// move, the table 0.10 m left and 0.43 m down, is refused for the gap, and with it gone every move that clears the
    /// bookshelf's step is under the floor, the nearest costing most in `coffeeTableGap`. The layout is rejected and
    /// the table stays at its gap of about 0.43 m from the sofa.
    @Test func aRepairThatZerosASoftFindingOfAMovedItemIsRejected() throws {
        let prepared = try RepairFixtures.prepared("living-rect")
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "walkway-20-inches")
        let before = RuleCatalog.standard.evaluate(prepared: prepared, layout: layout)
        let gapBefore = try #require(before.findings.first { $0.ruleID == "coffeeTableGap" })
        #expect(gapBefore.itemIDs.contains("coffee-table-1"))
        #expect((gapBefore.score ?? 0) > 0)
        let gap = try #require(gapBefore.measurements.first { $0.key == "gap" })
        #expect(isClose(gap.value, 0.43, within: 0.01), "\(gap.value)")

        // The review's move clears both walkways, adds no hard failure and keeps the floor, and leaves no gap at all.
        var flush = layout
        let tableIndex = try #require(flush.items.firstIndex { $0.id == "coffee-table-1" })
        flush.items[tableIndex].position = Vec2(x: 1.10, z: 3.63)
        let flushReport = RuleCatalog.standard.evaluate(prepared: prepared, layout: flush)
        #expect(flushReport.isValid, "\(flushReport.failingHardRules)")
        #expect(flushReport.softScore >= 0.95 * before.softScore)
        let gapFlush = try #require(flushReport.findings.first { $0.ruleID == "coffeeTableGap" })
        #expect(gapFlush.score == 0)
        let flushGap = try #require(gapFlush.measurements.first { $0.key == "gap" })
        #expect(flushGap.value < 0.005, "\(flushGap.value)")
        // Judged as a repair of the first failure, it is refused for the gap.
        let session = RepairSession(
            layout: layout, prepared: prepared, options: .standard, budgets: .standard, probe: nil)
        let failures = RepairFailure.all(
            in: RuleCatalog.standard.evaluate(prepared: prepared, layout: layout, mode: .hardOnly))
        let target = try #require(failures.first)
        let candidate = RepairCandidate(
            items: [(tableIndex, flush.items[tableIndex])], itemsMoved: 1,
            displacement: flush.items[tableIndex].position.distance(to: layout.items[tableIndex].position),
            rotation: 0, order: [tableIndex], reasons: [:])
        let outcome = session.judge(for: target, counts: RepairFailure.counts(failures))(candidate, screen: false)
        guard case .zeroes(let loss) = outcome else {
            Issue.record("The flush table was not refused for zeroing a soft finding: \(outcome)")
            return
        }
        #expect(loss == "coffeeTableGap (sofa-1, coffee-table-1) 1.00 → 0.00")

        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        #expect(result.layout == nil)
        let rejection = try #require(result.rejection)
        #expect(rejection.reason == .softScoreFloor, "\(rejection.message)")
        #expect(rejection.ruleID == "passageConnectivity")
        #expect(rejection.itemIDs == ["bookshelf-1"])
        #expect(rejection.message.contains("costs most in coffeeTableGap 1.00 → 0.00"), "\(rejection.message)")
        // The table is where it stood, its gap to the sofa as it was.
        #expect(result.report == before)
        #expect(result.log.allSatisfy { $0.displacement == 0 && $0.rotation == 0 })
    }

    /// When the nearest move that clears a failure is refused for zeroing a soft finding the input passed, and no
    /// other clears it, the rejection is `zeroedSoftFinding`, naming the finding's rule and items with both scores.
    /// `walkway-20-inches` with no floor at all: the refusal alone rejects it, since every move that clears the
    /// bookshelf's step zeros a finding, the nearest the coffee table's gap.
    @Test func aRejectionForAZeroedFindingNamesTheRuleAndTheItems() throws {
        let prepared = try RepairFixtures.prepared("living-rect")
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "walkway-20-inches")
        let result = LayoutRepairer.repair(layout, in: prepared, options: RepairOptions(softScoreFloor: 0))
        #expect(result.layout == nil)
        let rejection = try #require(result.rejection)
        #expect(rejection.reason == .zeroedSoftFinding, "\(rejection.message)")
        #expect(rejection.ruleID == "passageConnectivity")
        #expect(rejection.itemIDs == ["bookshelf-1"])
        #expect(
            rejection.message.contains("takes coffeeTableGap (sofa-1, coffee-table-1) 1.00 → 0.00"),
            "\(rejection.message)")
        #expect(result.report == RuleCatalog.standard.evaluate(prepared: prepared, layout: layout))
    }

    /// The final fix wave's re-review, N1: the screen covers every soft finding the input passed, whatever it names. In
    /// `living-rect/good` without its plant, with a second bookshelf flush on `wall-3` and an ottoman in door-1's
    /// swing, the nearest move that clears the swing, the ottoman 2′ 1″ toward `wall-2`, stands it against the shelf's
    /// front and takes the shelf's `frontIsOpen` from 1 to 0, though the shelf does not move. Repair kept that move
    /// before; now it is refused for the shelf's front, and a farther move that leaves the front at 0.22 is taken.
    @Test func aMoveThatZerosAFindingOfAnItemItDoesNotMoveIsRefused() throws {
        let prepared = try RepairFixtures.prepared("living-rect")
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        layout.items.removeAll { $0.id == "plant-1" }
        layout.items.append(
            RepairFixtures.item(
                "shelf-2", .bookshelf, width: 0.9, depth: 0.35, height: 1.8, x: 4.27 - 0.175, z: 1.7, yaw: 270))
        layout.items.append(
            RepairFixtures.item("chair-9", .ottoman, width: 0.6, depth: 0.6, height: 0.45, x: 3.5, z: 0.6))
        let before = RuleCatalog.standard.evaluate(prepared: prepared, layout: layout)
        #expect(before.failingHardRules.contains("doorSwingClear"), "\(before.failingHardRules)")
        let front = try #require(before.findings.first { $0.ruleID == "frontIsOpen" && $0.itemIDs == ["shelf-2"] })
        #expect(front.score == 1)

        // The review's move, judged as a repair of the first failure: it clears it and keeps the floor, and is refused
        // for the shelf's front, the reason naming the rule and the shelf.
        let index = try #require(layout.items.firstIndex { $0.id == "chair-9" })
        var moved = layout.items[index]
        moved.position = Vec2(x: 3.34689, z: 1.210212)
        let session = RepairSession(
            layout: layout, prepared: prepared, options: .standard, budgets: .standard, probe: nil)
        let failures = RepairFailure.all(
            in: RuleCatalog.standard.evaluate(prepared: prepared, layout: layout, mode: .hardOnly))
        let target = try #require(failures.first)
        #expect(target.itemIDs.contains("chair-9"))
        let candidate = RepairCandidate(
            items: [(index, moved)], itemsMoved: 1,
            displacement: moved.position.distance(to: layout.items[index].position),
            rotation: 0, order: [index], reasons: [:])
        let outcome = session.judge(for: target, counts: RepairFailure.counts(failures))(candidate, screen: false)
        guard case .zeroes(let loss) = outcome else {
            Issue.record("The ottoman against the shelf was not refused for zeroing its front: \(outcome)")
            return
        }
        #expect(loss == "frontIsOpen (shelf-2) 1.00 → 0.00")

        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        try Self.expectRepaired(result, layout, prepared)
        #expect(Self.moved(result) == ["chair-9"], "\(result.log)")
        let ottoman = try #require(result.layout?.item("chair-9"))
        #expect(ottoman.position.distance(to: moved.position) > 0.01)
        #expect(result.softLosses.allSatisfy { $0.after > 0 }, "\(result.softLosses)")
        #expect(result.softLosses.map(\.description).contains("frontIsOpen (shelf-2) 1.00 → 0.18"))
    }

    /// A kept repair names every soft finding it took below its input value, with both values.
    @Test func aKeptRepairNamesTheSoftFindingsItLowered() throws {
        let prepared = try RepairFixtures.prepared("living-narrow")
        let layout = try fixtureCatalog.layout(room: "living-narrow", variant: "walkway-50-cm")
        let before = RuleCatalog.standard.evaluate(prepared: prepared, layout: layout)
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        try Self.expectRepaired(result, layout, prepared)
        #expect(
            result.softLosses.map(\.description) == [
                "coffeeTableGap (sofa-1, coffee-table-1) 1.00 → 0.83", "balance 0.85 → 0.84",
            ])
        // Every finding of the input that the result scores lower is listed, and nothing else.
        func key(_ finding: RuleFinding) -> String {
            ([finding.ruleID.rawValue] + finding.itemIDs + ["|"] + finding.openingIDs + ["|"] + finding.featureIDs)
                .joined(separator: ",")
        }
        func scores(_ report: RuleReport) -> [String: Double] {
            var scores: [String: Double] = [:]
            for finding in report.findings where finding.severity != .hard {
                guard let score = finding.score else { continue }
                scores[key(finding)] = min(scores[key(finding)] ?? score, score)
            }
            return scores
        }
        let then = scores(before)
        let now = scores(result.report)
        // A loss is listed only when it shows at the two decimals it is printed with (the final fix wave's N2).
        let lowered = then.filter { name, value in
            now[name].map { $0 < value - 1e-9 && SoftLoss.shown($0) != SoftLoss.shown(value) } ?? false
        }
        #expect(result.softLosses.count == lowered.count, "\(result.softLosses)")
        for loss in result.softLosses {
            #expect(loss.before > loss.after)
            #expect(loss.after >= 0)
            #expect(SoftLoss.shown(loss.before) != SoftLoss.shown(loss.after), "\(loss.description)")
        }
    }

    @Test func fewerItemsBeatSmallerMoves() throws {
        // A sofa and a console table 0.41 m apart across living-rect, the widest of three gaps on the only way to an
        // armchair: moving one of them 0.20 m clears the walkway, as would moving both 0.10 m. One moves.
        var (prepared, layout) = try RepairFixtures.narrowWalkway()
        for index in layout.items.indices where layout.items[index].id == "console-1" {
            layout.items[index].size.width = 1.3
            layout.items[index].position.x = 2.91 + 0.65
        }
        prepared = try RepairFixtures.prepared("living-rect")
        let before = RuleCatalog.standard.evaluate(prepared: prepared, layout: layout)
        let width = try #require(before.failures("passageConnectivity").first?.measurements.first?.value)
        #expect(isClose(width, 0.41, within: 0.025), "\(width)")
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        try Self.expectRepaired(result, layout, prepared)
        #expect(Self.moved(result).count == 1, "\(result.log)")
        let entry = try #require(result.log.first { $0.action == .shifted })
        #expect(isClose(entry.displacement, 0.20, within: 0.03), "\(entry.displacement)")
    }

    @Test func rejectionReportsTheLargestFit() throws {
        // A sofa against the top wall of a 2.5 m wide room, a column 0.08 m into its front toward its left end. Against
        // its wall it can only slide, and both ends meet the side walls, so no move clears the column; narrower, it
        // still stands on it; with its back kept on the wall, 0.85 m deep clears it.
        let room = try makeRoom(
            outline: [Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 2.5, z: 4), Vec2(x: 2.5, z: 0)],
            openings: [
                Opening(id: "door-1", kind: .door, wallID: "wall-2", offset: 0.8, width: 0.9, sillHeight: 0, height: 2)
            ],
            fixedFeatures: [
                FixedFeature(
                    id: "column-1", kind: .column,
                    footprint: OrientedBox(center: Vec2(x: 0.6, z: 1.07), width: 0.4, depth: 0.4, yawDegrees: 0),
                    height: 2.4, blocksFloor: true)
            ]
        ).validated()
        let prepared = try PreparedRoom(room)
        let sofa = RepairFixtures.item("sofa-1", .sofa, width: 2.4, depth: 0.95, height: 0.85, x: 1.25, z: 0.475)
        let layout = RepairFixtures.layout(room, [sofa])
        #expect(
            RuleCatalog.standard.evaluate(prepared: prepared, layout: layout).failingHardRules == [
                "fixedFeatureClear"
            ])
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        let rejection = try #require(result.rejection)
        #expect(rejection.reason == .noMoveWithinLimit, "\(rejection.message)")
        let slot = try #require(rejection.slot)
        #expect(slot.itemID == "sofa-1")
        #expect(slot.largestFit == ItemSize(width: 2.4, depth: 0.85, height: 0.85))
        #expect(rejection.message.contains("sofa-1 would fit where it stands at 7′ 10½″ wide"), "\(rejection.message)")
        // Free wall is listed only where the sofa itself would fit.
        #expect(!rejection.message.contains("Free wall") || slot.freeSlots.contains { $0.length >= 2.4 })
    }

    @Test func doorlessRoomIsRejectedWithoutMoves() throws {
        let room = try makeRoom(outline: rectangle(width: 4, depth: 4).vertices).validated()
        let prepared = try PreparedRoom(room)
        let layout = RepairFixtures.layout(
            room, [RepairFixtures.item("armchair-1", .armchair, width: 0.8, depth: 0.8, x: 2, z: 2)])
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        #expect(result.layout == nil)
        #expect(result.rejection?.reason == .doorlessRoom)
        #expect(result.rejection?.ruleID == "passageConnectivity")
        #expect(result.log.allSatisfy { $0.displacement == 0 && $0.rotation == 0 })
        #expect(result.itemsMoved == 0)
        let empty = LayoutRepairer.repair(RepairFixtures.layout(room, []), in: prepared, options: .standard)
        #expect(empty.rejection?.reason == .doorlessRoom)
    }

    @Test func logNotesAreInFeetAndInches() throws {
        var results = [try RepairFixtures.repairedNarrowWalkway()]
        for (prepared, layout) in [try RepairFixtures.dresserInDoorApproach(), try RepairFixtures.itemOutsideAWall()] {
            results.append(LayoutRepairer.repair(layout, in: prepared, options: .standard))
        }
        for result in results {
            for entry in result.log where entry.action == .shifted {
                #expect(entry.note.contains("″"), "\(entry.note)")
                #expect(!entry.note.contains(" m "), "\(entry.note)")
                #expect(entry.note.hasPrefix("Moved "), "\(entry.note)")
            }
        }
        let note = try #require(try RepairFixtures.repairedNarrowWalkway().log.first { $0.action == .shifted }?.note)
        #expect(note.contains("to widen the walkway from door-1 to sofa-1"), "\(note)")
    }
}

/// Collects the poses a repair tries, to check that none is tried twice.
final class PoseLog: @unchecked Sendable {
    private var seen: Set<[RepairPose]> = []
    private(set) var repeats: [[RepairPose]] = []
    private(set) var count = 0
    /// Every candidate's items, in the order they were tried.
    private(set) var sequence: [[PlacedItem]] = []

    func add(_ items: [PlacedItem]) {
        let key = items.map(RepairPose.init)
        count += 1
        sequence.append(items)
        if !seen.insert(key).inserted { repeats.append(key) }
    }
}
