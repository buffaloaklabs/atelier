import Foundation
import Testing

@testable import AtelierCore

/// A table is sized for the chairs that go around it (decisions-log entry 178).
struct TableSizingTests {
    private typealias S = SolverFixtures

    static func chairs(_ count: Int, width: ClosedRange<Double> = 0.42...0.5) -> [ItemIntent] {
        (1...count).map { S.item("chair-\($0)", .diningChair, width: width) }
    }

    @Test func theLongSideSeatsTheChairsTheEndsCannot() {
        let gap = RuleConstants.standard.diningChairGap
        // 0.85 m deep: one 0.5 m chair at each end, clear of the corners by the gap; four chairs on the long sides,
        // two a side at a pitch of 0.65 m.
        #expect(abs(SizeChooser.seatingLength(chairs: Self.chairs(6), tableDepth: 0.85, gap: gap) - 1.3) < 1e-9)
        // 0.6 m deep: no end seat, so three a side.
        #expect(abs(SizeChooser.seatingLength(chairs: Self.chairs(6), tableDepth: 0.6, gap: gap) - 1.95) < 1e-9)
        // Two chairs fit at the ends alone.
        #expect(SizeChooser.seatingLength(chairs: Self.chairs(2), tableDepth: 0.9, gap: gap) == 0)
        // A depth that holds exactly one end chair, (0.7 − 0.15) / (0.4 + 0.15) = 1, counts it: four 0.4 m chairs need
        // one a side.
        let narrow = Self.chairs(4, width: 0.4...0.4)
        #expect(abs(SizeChooser.seatingLength(chairs: narrow, tableDepth: 0.7, gap: gap) - 0.55) < 1e-9)
    }

    @Test func aTableTakesTheNarrowestWidthThatSeatsItsChairs() {
        let gap = RuleConstants.standard.diningChairGap
        let table = S.item("table-1", .diningTable, width: 1.0...2.2, depth: 0.6...0.6)
        let sizes = SizeChooser.tableSizes(for: table, chairs: Self.chairs(6), slots: [], gap: gap)
        #expect(sizes.map(\.width) == [1.95], "\(sizes)")

        // A range too short for the chairs gets its largest width; the chairs that do not fit are left out.
        let short = S.item("table-2", .diningTable, width: 1.0...1.4, depth: 0.6...0.6)
        #expect(SizeChooser.tableSizes(for: short, chairs: Self.chairs(6), slots: [], gap: gap).map(\.width) == [1.4])
    }
}

/// Run by `just solver-targets` with the other release-only solver tests.
extension SolverIntentTests {
    /// The hand intent the chair gap first cost two chairs now seats all six (the controller's ruling on fix round 2).
    @Test(.enabled(if: SolverFixtures.isOptimized))
    func everydayDiningSeatsAllSixChairs() throws {
        let output = try LayoutSolverTestsSupport.solveDefault("dining-rect--everyday-dining")
        let best = try #require(output.layouts.first)
        #expect(best.layout.items.filter { $0.kind == .diningChair }.count == 6, "\(output.unplaced)")
        #expect(best.droppedItemIDs.isEmpty)
    }
}

/// A fixture intent solved with the default options, seed 1.
enum LayoutSolverTestsSupport {
    static func solveDefault(_ name: String) throws -> SolverOutput {
        SolverRun(input: try S.input(name, options: SolverOptions())).run()
    }

    private typealias S = SolverFixtures
}
