import Foundation
import Testing

@testable import AtelierCore

/// The solver makes new layouts, which carry no ignores (decision 1409).
struct SolverIgnoreTests {
    @Test func aSolveCarriesNoIgnores() throws {
        var input = try SolverFixtures.input("living-rect--keeping-the-sofa", options: SolverFixtures.small)
        // The kept items, in a layout whose first finding that can be ignored is ignored.
        var layout = RepairFixtures.layout(input.room.room, input.keptItems)
        let report = RuleCatalog.standard.evaluate(prepared: input.room, layout: layout)
        let ignore = try #require(
            zip(report.findings, report.findingIdentities).lazy.compactMap { finding, identity in
                identity.flatMap { IgnoredFinding(finding, identity: $0, note: nil, at: SolverFixtures.date) }
            }.first)
        layout.ignoredFindings = [ignore]
        // `SolverInput` takes items, not a layout, so only the kept items reach the solver.
        input.keptItems = layout.items
        let output = SolverRun(input: input).run()
        #expect(!output.layouts.isEmpty)
        for solved in output.layouts {
            #expect(solved.layout.ignoredFindings == nil)
            #expect(solved.report.ignores == nil)
        }
    }
}
