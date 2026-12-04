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

    /// The review's I1: six chairs at a table whose range runs 1.2–2.4 m. Both lengths are candidates for each depth,
    /// the narrower pitch's first (1.2 m, two a side and one at each end) and then the book's (2.3 m, three a side)
    /// (decision 274).
    @Test func bothPitchesAreCandidates() {
        let gap = RuleConstants.standard.diningChairGap
        let pitch = RuleConstants.standard.diningChairPitch
        let chairs = (1...6).map { S.item("chair-\($0)", .diningChair, zone: "dining", width: 0.45...0.45) }
        let table = S.item("table-1", .diningTable, zone: "dining", width: 1.2...2.4, depth: 0.9...0.9)
        let sizes = SizeChooser.tableSizes(for: table, chairs: chairs, slots: [], gap: gap, pitch: pitch)
        #expect(sizes.map(\.width) == [1.2, 2.3], "\(sizes)")
    }

    /// The book's optimal place setting is the second length (decision 274): four chairs at a 0.9 m deep table need
    /// 1.52 m at 0.76 m each, two a side, where the chair's width plus the gap seats one a side and one at each end in
    /// 0.65 m; each depth lists the narrower length first, then the book's when the range holds it, and a range too
    /// short for the book's lists the narrower one alone.
    @Test func tableSizesListTheOptimalPlaceSettingSecond() {
        let gap = RuleConstants.standard.diningChairGap
        let pitch = RuleConstants.standard.diningChairPitch
        #expect(pitch == 0.76)
        let four = Self.chairs(4)
        #expect(abs(SizeChooser.seatingLength(chairs: four, tableDepth: 0.9, gap: gap, pitch: pitch) - 1.52) < 1e-9)
        #expect(abs(SizeChooser.seatingLength(chairs: four, tableDepth: 0.9, gap: gap) - 0.65) < 1e-9)
        let table = S.item("table-1", .diningTable, width: 1.0...2.2, depth: 0.9...0.9)
        #expect(
            SizeChooser.tableSizes(for: table, chairs: four, slots: [], gap: gap, pitch: pitch).map(\.width) == [
                1.0, 1.55,
            ])
        let short = S.item("table-2", .diningTable, width: 1.0...1.4, depth: 0.9...0.9)
        #expect(
            SizeChooser.tableSizes(for: short, chairs: four, slots: [], gap: gap, pitch: pitch).map(\.width) == [1.0])
        // A chair wider than the pitch less the gap keeps its own width plus the gap.
        let wide = Self.chairs(2, width: 0.65...0.65)
        #expect(abs(SizeChooser.seatingLength(chairs: wide, tableDepth: 0.5, gap: gap, pitch: pitch) - 0.8) < 1e-9)
    }
}

/// Run by `just solver-targets` with the other release-only solver tests.
extension SolverIntentTests {
    /// In a room 3 × 4 m with a passage in a corner, the six chairs' layout with the 1.2 m table scores 0.929 and the
    /// one with the 2.3 m table 0.648, each solved alone. Offered both, the narrower pitch's length first, the search
    /// takes the shorter table (decision 274). A full default solve, so it runs in a release build, in
    /// `just solver-targets`.
    @Test(.enabled(if: SolverFixtures.isOptimized))
    func aRoomTooSmallForTheLongerTableTakesTheShorterOne() throws {
        let chairs = (1...6).map {
            SolverFixtures.item("chair-\($0)", .diningChair, zone: "dining", width: 0.45...0.45)
        }
        let table = SolverFixtures.item(
            "table-1", .diningTable, zone: "dining", width: 1.2...2.4, depth: 0.9...0.9, anchor: true)
        let room = makeRoom(
            outline: [Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 3, z: 4), Vec2(x: 3, z: 0)],
            openings: [
                Opening(
                    id: "passage-1", kind: .passage, wallID: "wall-1", offset: 0.1, width: 0.8, sillHeight: 0,
                    height: 2.03)
            ])
        let intent = SolverFixtures.intent(
            [table] + chairs, [.around(items: chairs.map(\.id), target: .item(id: "table-1"))],
            zones: [ZoneIntent(id: "dining", purpose: .dining)])
        let output = try SolverFixtures.solve(intent, in: room, options: SolverOptions())
        let best = try #require(output.layouts.first, "\(output.unplaced) \(output.notes)")
        #expect(best.layout.item("table-1")?.size.width == 1.2, "\(best.layout.item("table-1")?.size as Any)")
    }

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
