import Foundation
import Testing

@testable import AtelierCore

/// A search that returns no valid layout runs once more with `retryBudgetFactor` times the budget (decisions-log entry
/// 177); one that succeeds is untouched by the retry, and one that ended at an item with no pose is not run again.
struct SolverRetryTests {
    private typealias S = SolverFixtures

    static func options(budget: Int, factor: Int) -> SolverOptions {
        var options = S.small
        options.evaluationBudget = budget
        options.retryBudgetFactor = factor
        return options
    }

    @Test func aSearchThatFailsIsRetriedWithFourTimesTheBudget() throws {
        // At 12 evaluations the beam cannot complete office-small--video-calls; at 48 it can.
        let alone = SolverRun(
            input: try S.input("office-small--video-calls", options: Self.options(budget: 12, factor: 1))
        )
        .run()
        #expect(alone.layouts.isEmpty)
        #expect(!alone.notes.contains { $0.contains("ran again") })

        let retried = SolverRun(
            input: try S.input("office-small--video-calls", options: Self.options(budget: 12, factor: 4))
        )
        .run()
        #expect(!retried.layouts.isEmpty, "\(retried.notes) \(retried.unplaced)")
        #expect(retried.notes.first?.contains("ran again with 48") == true, "\(retried.notes)")
        #expect(retried.evaluations > alone.evaluations)
        for scored in retried.layouts { #expect(scored.report.isValid) }
    }

    /// With this build, a search that succeeds returns the same output byte for byte whether the retry is on (factor
    /// 4) or off (factor 1). It compares two settings of the retry at one build; it does not say that the output is
    /// what builds before the repair charge returned.
    @Test func aSearchThatSucceedsIsTheSameWithTheRetryOnOrOff() throws {
        let once = SolverRun(
            input: try S.input("office-small--video-calls", options: Self.options(budget: 150, factor: 1))
        )
        .run()
        let withRetry = SolverRun(
            input: try S.input("office-small--video-calls", options: Self.options(budget: 150, factor: 4))
        ).run()
        #expect(!once.layouts.isEmpty)
        #expect(try ContractCoding.encoder.encode(once) == ContractCoding.encoder.encode(withRetry))
    }

    /// At the property tests' options (the defaults in a release build), a solve whose complete layouts need no repair
    /// returns the same output byte for byte with `retryBudgetFactor` 1 and 4, with the repair charge in place: nothing
    /// is repaired, so the charge costs it nothing, and it succeeds at the first search, so the retry never runs (fix
    /// round 3's M5).
    @Test func aFirstPassSolveThatRepairsNothingIsTheSameWithTheRetryOnOrOff() throws {
        var options = S.options
        options.retryBudgetFactor = 1
        let input = try S.input("office-small--video-calls", options: options)
        // The search's own first stages: the beam at its share of the budget, and every complete layout judged.
        let intent = try input.intent.validated(in: input.room.room, keptItems: input.keptItems)
        let search = SolverSearch(
            intent: intent, kept: input.keptItems, room: input.room, options: options, workers: options.workers,
            provenance: LayoutProvenance(path: .intent, model: input.model, createdAt: input.createdAt))
        var beamBudget = Int(Double(options.evaluationBudget) * LayoutSolver.beamBudgetShare)
        let beam = BeamSearch(search: search).run(
            order: SolverPlacementOrder.order(intent, kept: input.keptItems), budget: &beamBudget,
            generator: SeededGenerator(seed: input.seed).split(0))
        let valid = beam.complete.filter { state in
            RuleCatalog.standard.evaluate(prepared: input.room, layout: search.layout(state.items), mode: .full).isValid
        }.count
        let wanted = options.count * LayoutSolver.refinedPerReturned
        #expect(!beam.complete.isEmpty)
        #expect(valid >= wanted || valid == beam.complete.count, "\(valid) of \(beam.complete.count) valid")

        let off = SolverRun(input: input).run()
        var on = input
        on.options.retryBudgetFactor = 4
        let withRetry = SolverRun(input: on).run()
        #expect(!off.layouts.isEmpty)
        for scored in off.layouts { #expect(scored.repairLog.isEmpty) }
        #expect(!off.notes.contains { $0.contains("ran again") || $0.contains("Repair") }, "\(off.notes)")
        #expect(try ContractCoding.encoder.encode(off) == ContractCoding.encoder.encode(withRetry))
    }

    /// A search that ended at a required item no pose was proposed for, with the beam's budget left, is not run again,
    /// and its note says where it ended (fix round 3's M3). The skip is a heuristic, not a proof: a larger budget
    /// scores more poses per state and can reach other states, but none of the recorded searches that end this way
    /// solves at four times the budget, so the skip saves the second search.
    @Test func aSearchThatEndsAtAnItemWithNoPoseIsNotRetried() throws {
        let intent = SolverFixtures.intent(
            [SolverFixtures.item("sofa-1", .sofa, width: 9.0...9.5, anchor: true)],
            [.againstWall(item: "sofa-1", wallID: nil)])
        func solve(factor: Int) throws -> SolverOutput {
            let input = SolverInput(
                room: try PreparedRoom(try fixtureCatalog.room("living-rect")), intent: intent, keptItems: [], seed: 1,
                createdAt: SolverFixtures.date, options: Self.options(budget: 150, factor: factor))
            return SolverRun(input: input).run()
        }
        let once = try solve(factor: 1)
        let skipped = try solve(factor: 4)
        #expect(skipped.layouts.isEmpty)
        #expect(skipped.unplaced.map(\.itemID) == ["sofa-1"])
        #expect(!skipped.notes.contains { $0.contains("ran again") }, "\(skipped.notes)")
        #expect(
            skipped.notes.first?.contains("ended at sofa-1, for which no pose was proposed") == true,
            "\(skipped.notes)")
        #expect(skipped.notes.first?.contains("not run again") == true, "\(skipped.notes)")
        #expect(skipped.evaluations == once.evaluations)
    }

    @Test func anIntentThatCannotBeSolvedIsNotRetriedForItsRoomOrItsValidation() throws {
        // A doorless room is reported at once, not searched again.
        var room = try fixtureCatalog.room("office-small")
        room.openings.removeAll { $0.kind != .window }
        let intent = try fixtureCatalog.intent("office-small--video-calls")
        let input = SolverInput(
            room: try PreparedRoom(room), intent: intent, keptItems: [], seed: 1, createdAt: S.date,
            options: Self.options(budget: 150, factor: 4))
        let output = SolverRun(input: input).run()
        #expect(output.roomProblem != nil)
        #expect(output.evaluations == 0)
    }
}
