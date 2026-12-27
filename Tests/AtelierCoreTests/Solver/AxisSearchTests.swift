import Foundation
import Testing

@testable import AtelierCore

/// The pooled search under a profile that seeks the focal axis (decision 1881).
struct AxisSearchTests {
    static let constants = RuleConstants.standard

    static func classical() throws -> DesignProfile {
        let playbook = try Playbook.load(from: PlaybookTestSupport.repositoryPlaybook)
        return try #require(playbook.profile(id: "classical-symmetry"))
    }

    @Test func aProfileSeeksTheAxisByItsTargetsAlone() throws {
        func seeks(_ tendency: Tendency) -> Bool { ProfileTestSupport.profile(tendencies: [tendency]).seeksAxis }
        #expect(seeks(Tendency(measure: .symmetry, minimum: 0.75, maximum: nil)))
        #expect(seeks(Tendency(measure: .focalAxisOffset, minimum: nil, maximum: 0.15)))
        #expect(!seeks(Tendency(measure: .symmetry, minimum: nil, maximum: 0.6)))
        #expect(!seeks(Tendency(measure: .floated, minimum: 1, maximum: nil)))
        #expect(try Self.classical().seeksAxis)
        // The profiles whose solves are pinned take the one search they took.
        let playbook = try Playbook.load(from: PlaybookTestSupport.repositoryPlaybook)
        for id in ["japandi", "mid-century-modern", "eclectic-bohemian"] {
            #expect(try #require(playbook.profile(id: id)).seeksAxis == false, "\(id)")
        }
    }

    /// `living-rect/good` as a scored layout with a made-up offset from the axis and objective.
    private func scored(
        _ id: String, objective: Double, offset: Double?, dropped: [String] = [], unsteady: [String] = []
    ) throws -> ScoredLayout {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        layout.id = id
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .full)
        let target = Tendency(measure: .focalAxisOffset, minimum: nil, maximum: 0.15)
        let reading = TendencyReading(
            measure: .focalAxisOffset, value: offset, target: target, inside: offset.map { $0 <= 0.15 },
            miss: offset.map { min(max($0 - 0.15, 0), 1) })
        let fit = ProfileFit(
            profileID: "made-up", readings: [reading], inside: 0, targeted: offset == nil ? 0 : 1, share: nil, miss: 0)
        return ScoredLayout(
            layout: layout, report: report, repairLog: [], droppedItemIDs: dropped, preferencesMet: 0,
            preferencesTotal: 0, steppedItemIDs: [], unsteadyItemIDs: unsteady, fit: fit, objective: objective)
    }

    @Test func theMostCenteredLayoutWithinTheMarginComesFirst() throws {
        let ranked = AxisSearch.rank(
            [
                try scored("best", objective: 0.95, offset: 0.9), try scored("near", objective: 0.94, offset: 0.4),
                try scored("centered", objective: 0.932, offset: 0.1),
                try scored("too-low", objective: 0.92, offset: 0),
            ], constants: Self.constants)
        #expect(ranked.map(\.layout.id) == ["centered", "best", "near", "too-low"])
    }

    @Test func aCenteredLayoutThatDropsAnItemOrJumpsDoesNotComeFirst() throws {
        let ranked = AxisSearch.rank(
            [
                try scored("best", objective: 0.95, offset: 0.9),
                try scored("drops", objective: 0.95, offset: 0, dropped: ["plant-1"]),
                try scored("jumps", objective: 0.95, offset: 0, unsteady: ["sofa-1"]),
            ], constants: Self.constants)
        #expect(ranked.first?.layout.id == "best")
    }

    @Test func layoutsWithNoMainGroupKeepTheirOrder() throws {
        let ranked = AxisSearch.rank(
            [try scored("second", objective: 0.9, offset: nil), try scored("first", objective: 0.95, offset: nil)],
            constants: Self.constants)
        #expect(ranked.map(\.layout.id) == ["first", "second"])
    }

    static let cases =
        SolverFixtures.isOptimized ? SolverProfilePinTests.mainGroupCases : ["living-rect--keeping-the-sofa"]

    /// The first layout under Classical scores within the margin of the best that the three searches find; it misses the
    /// axis no more than any of their layouts within the margin that is as steady and drops as few items; and every
    /// layout is a valid one of the profile, the same on any number of workers.
    @Test(arguments: AxisSearchTests.cases)
    func theFirstLayoutIsCenteredWithoutCostingMoreThanTheMargin(name: String) async throws {
        let profile = try Self.classical()
        var input = try SolverFixtures.input(
            name, options: SolverFixtures.isOptimized ? SolverFixtures.options : SolverFixtures.small)
        let plain = SolverRun(input: input).run()
        input.profile = profile
        let own = SolverRun(input: input).run().layouts
        let centered = SolverRun(input: input, keepsAxis: true).run().layouts
        let output = await LayoutSolver.solve(input)
        let first = try #require(output.layouts.first, "\(output.unplaced) \(output.notes)")
        let objective = try #require(first.objective)
        let miss = try #require(first.fit?.axisMiss(constants: Self.constants))
        let judged = plain.layouts.map { scored in
            var scored = scored
            let report = RuleCatalog.standard.evaluate(
                prepared: input.room, layout: scored.layout, mode: .full, profile: profile)
            let fit = ProfileFit.measure(scored.layout, in: input.room, profile: profile)
            scored.fit = fit
            scored.objective =
                report.softScore - Self.constants.profileTermWeight * fit.searchMiss(constants: Self.constants)
            return scored
        }
        let found = (own + judged + centered).filter {
            $0.unsteadyItemIDs.isEmpty && $0.droppedItemIDs.count <= first.droppedItemIDs.count
        }
        let best = try #require(found.compactMap(\.objective).max())
        // The rank breaks ties within its own margin by preferences met, so the head may lie that far below the best.
        let margin = LayoutSolver.axisPreferenceMargin
        #expect(objective >= best - margin - LayoutSolver.rankingTieMargin - 1e-9, "\(objective) against \(best)")
        for scored in found where (scored.objective ?? 0) >= best - margin {
            let other = try #require(scored.fit?.axisMiss(constants: Self.constants))
            #expect(miss <= other + 1e-9, "\(miss) against \(other) at \(scored.objective ?? 0) of \(best)")
        }
        #expect(output.layouts.map(\.layout.id) == output.layouts.indices.map { "solution-\($0 + 1)" })
        for scored in output.layouts {
            #expect(scored.report.isValid)
            #expect(scored.report.profileID == profile.id && scored.layout.provenance.profileID == profile.id)
            #expect(scored.fit == ProfileFit.measure(scored.layout, in: input.room, profile: profile))
        }
        if !SolverFixtures.isOptimized {
            input.options.workers = 1
            #expect(
                try ContractCoding.encoder.encode(await LayoutSolver.solve(input))
                    == ContractCoding.encoder.encode(output))
        }
    }
}
