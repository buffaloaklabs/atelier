import Foundation
import Testing

@testable import AtelierCore

/// The solver's contracts and its random numbers.
struct SolverContractsTests {
    @Test func seededGeneratorIsReproducibleAndSplitsIndependently() {
        // SplitMix64's published first output for seed 0.
        var zero = SeededGenerator(seed: 0)
        #expect(zero.next() == 0xE220_A839_7B1D_CDAF)

        var a = SeededGenerator(seed: 42)
        var b = SeededGenerator(seed: 42)
        let first = (0..<100).map { _ in a.next() }
        #expect(first == (0..<100).map { _ in b.next() })
        #expect(Set(first).count == 100)

        // Splitting derives streams from the state and the index, and does not advance the parent.
        let parent = SeededGenerator(seed: 7)
        var left = parent.split(0)
        var again = parent.split(0)
        var right = parent.split(1)
        let leftValues = (0..<50).map { _ in left.next() }
        #expect(leftValues == (0..<50).map { _ in again.next() })
        let rightValues = (0..<50).map { _ in right.next() }
        #expect(Set(leftValues).isDisjoint(with: rightValues))
        var untouched = parent
        var fresh = SeededGenerator(seed: 7)
        #expect(untouched.next() == fresh.next())
        var parentStream = SeededGenerator(seed: 7)
        #expect(Set((0..<50).map { _ in parentStream.next() }).isDisjoint(with: leftValues))

        // Unit draws lie in [0, 1).
        var unit = SeededGenerator(seed: 3)
        #expect((0..<1000).allSatisfy { _ in (0..<1).contains(unit.unit()) })
    }

    @Test func solverContractsRoundTrip() throws {
        func roundTrip<Value: Codable & Equatable>(_ value: Value) throws {
            let data = try ContractCoding.encoder.encode(value)
            #expect(try ContractCoding.decoder.decode(Value.self, from: data) == value)
        }
        try roundTrip(SolverOptions())
        try roundTrip(
            SolverOptions(
                count: 5, beamWidth: 8, posesPerItem: 12, hillClimbSteps: 50, evaluationBudget: 900,
                minimumDifference: 0.25, workers: 2))
        #expect(try ContractCoding.decoder.decode(SolverOptions.self, from: Data("{}".utf8)) == SolverOptions())
        #expect(
            try ContractCoding.decoder.decode(SolverOptions.self, from: Data(#"{"count": 1}"#.utf8))
                == SolverOptions(count: 1))

        let room = try fixtureCatalog.room("living-rect")
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        let scored = ScoredLayout(
            layout: layout, report: report,
            repairLog: [
                RepairEntry(
                    itemID: "sofa-1", action: .kept, ruleID: nil, displacement: 0, rotation: 0, note: "Kept.")
            ],
            droppedItemIDs: ["plant-1"], preferencesMet: 3, preferencesTotal: 4)
        try roundTrip(scored)
        let unplaced = UnplacedItem(
            itemID: "sofa-2", reason: "No wall is 7′ 3″ long.",
            largestFit: ItemSize(width: 1.8, depth: 0.9, height: 0.8))
        try roundTrip(unplaced)
        try roundTrip(UnplacedItem(itemID: "rug-1", reason: "Nothing to stand on."))
        let failed = FailedRelationship(index: 2, reason: "armchair-1 is not in a corner.")
        try roundTrip(failed)
        try roundTrip(
            SolverOutput(
                layouts: [scored], unplaced: [unplaced], failedRelationships: [failed], roomProblem: nil,
                evaluations: 812, seed: 0xFFFF_FFFF_FFFF_FFFF))
        try roundTrip(
            SolverOutput(
                layouts: [], unplaced: [], failedRelationships: [], roomProblem: "The room has no door or passage.",
                evaluations: 0, seed: 1))
    }
}
