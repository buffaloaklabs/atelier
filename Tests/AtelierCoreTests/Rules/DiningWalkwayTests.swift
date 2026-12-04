import Foundation
import Testing

@testable import AtelierCore

/// `diningClearance` where a walkway passes behind the diners (decision 273): the room's own routes between its
/// entries, through the floor behind a chair, raise the table's side to Panero and Zelnik's 1.22 m in two tiers.
struct DiningWalkwayTests {
    static let rule = DiningClearanceRule()

    /// In `dining-rect`, whose two passages meet near the corner at the origin, a 1.2 × 0.9 m table whose back edge
    /// stands `back` from the wall at z = 0, with one chair at that edge centered at `chairX` and one at its front. The
    /// room's route between the passages runs diagonally across the corner, about 0.55 m from that wall at x = 1.3.
    static func layout(back: Double, chairX: Double = 1.3) throws -> (Room, Layout) {
        let room = try fixtureCatalog.room("dining-rect")
        let tableZ = back + 0.45
        let items = [
            makeItem(
                id: "table-1", kind: .diningTable, size: ItemSize(width: 1.2, depth: 0.9, height: 0.75),
                position: Vec2(x: 1.675, z: tableZ)),
            makeItem(
                id: "chair-1", kind: .diningChair, size: ItemSize(width: 0.45, depth: 0.52, height: 0.9),
                position: Vec2(x: chairX, z: back - 0.26), yawDegrees: 0),
            makeItem(
                id: "chair-2", kind: .diningChair, size: ItemSize(width: 0.45, depth: 0.52, height: 0.9),
                position: Vec2(x: 1.675, z: tableZ + 0.45 + 0.26), yawDegrees: 180),
        ]
        let layout = try Layout(
            id: "walkway", roomID: room.id, name: "Walkway", items: items, zones: [],
            provenance: LayoutProvenance(path: .handAuthored, createdAt: Date(timeIntervalSince1970: 0))
        ).validated(in: room)
        return (room, layout)
    }

    /// The room prepared once, so the many evaluations below find its routes once.
    static let prepared = Result { try PreparedRoom(fixtureCatalog.room("dining-rect")) }

    static func finding(back: Double, chairX: Double = 1.3) throws -> RuleFinding {
        let (_, layout) = try layout(back: back, chairX: chairX)
        return try #require(rule.evaluate(RuleContext(prepared: prepared.get(), layout: layout)).first)
    }

    /// The room's routes between entries are found once, from the room alone.
    @Test func theRoomsRoutesJoinItsEntries() throws {
        let prepared = try PreparedRoom(fixtureCatalog.room("dining-rect"))
        let routes = prepared.entryRoutes
        #expect(routes.count == 1)
        let route = try #require(routes.first)
        #expect(route.count >= 2)
        #expect(try PreparedRoom(fixtureCatalog.room("living-rect")).entryRoutes.isEmpty)
    }

    /// With the walkway behind its chair, the back side scores 1 at 1.22 m, 0.8 at 0.91 m and 0 at 0.76 m.
    @Test(arguments: [(1.22, 1.0), (1.065, 0.9), (0.91, 0.8), (0.835, 0.4), (0.76, 0.0)])
    func aWalkwayBehindTheDinersScoresInTwoTiers(back: Double, expected: Double) throws {
        let finding = try Self.finding(back: back)
        #expect(isClose(finding.score ?? -1, expected, within: 2e-3), "\(back): \(finding.message)")
        let behind = try #require(finding.measurements.first { $0.key == "clearBehindDiners" })
        #expect(isClose(behind.value, back, within: 1e-3))
        #expect(behind.ideal == 1.22...Double.infinity && behind.acceptable == 0.76...Double.infinity)
        #expect(behind.knee == SoftScore.Knee(value: 0.91, score: 0.8))
        #expect(!finding.measurements.contains { $0.key == "walkwayShare" }, "the share is 1")
    }

    /// A table whose chairs stand `back` from the built-in along the far wall, away from the passages: no walkway passes behind a diner,
    /// so the side is judged as before, 1 from 0.91 m, with only the plain measurement.
    @Test func aSideNoWalkwayPassesKeepsTheEarlierFigure() throws {
        let room = try fixtureCatalog.room("dining-rect")
        let back = 0.91
        let builtIn = 4.27 - 0.4
        let tableZ = builtIn - back - 0.45
        let items = [
            makeItem(
                id: "table-1", kind: .diningTable, size: ItemSize(width: 1.2, depth: 0.9, height: 0.75),
                position: Vec2(x: 1.675, z: tableZ)),
            makeItem(
                id: "chair-1", kind: .diningChair, size: ItemSize(width: 0.45, depth: 0.52, height: 0.9),
                position: Vec2(x: 1.675, z: builtIn - back + 0.26), yawDegrees: 180),
            makeItem(
                id: "chair-2", kind: .diningChair, size: ItemSize(width: 0.45, depth: 0.52, height: 0.9),
                position: Vec2(x: 1.675, z: tableZ - 0.45 - 0.26)),
        ]
        let layout = try Layout(
            id: "quiet", roomID: room.id, name: "Quiet", items: items, zones: [],
            provenance: LayoutProvenance(path: .handAuthored, createdAt: Date(timeIntervalSince1970: 0))
        ).validated(in: room)
        let finding = try #require(Self.rule.evaluate(RuleContext(room: room, layout: layout)).first)
        #expect(finding.score == 1, "\(finding.message)")
        #expect(finding.measurements.map(\.key) == ["clearAround"])
        #expect(isClose(finding.measurements[0].value, back, within: 1e-3))
    }

    /// Sliding the chair behind the route along the edge and off the table's end, in 1 mm steps, fades the walkway's
    /// share from 1 to 0: the score rises from 0.8 to 1 with no step.
    @Test func theWalkwayReadingHasNoStep() throws {
        var previous: Double?
        var largest = 0.0
        var shares: [Double] = []
        for step in 0...1300 {
            let finding = try Self.finding(back: 0.91, chairX: 1.3 + Double(step) * 0.001)
            let score = try #require(finding.score)
            if let previous { largest = max(largest, abs(score - previous)) }
            previous = score
            if let share = finding.measurements.first(where: { $0.key == "walkwayShare" }) {
                shares.append(share.value)
            }
        }
        #expect(isClose(try Self.finding(back: 0.91).score ?? -1, 0.8, within: 2e-3))
        #expect(previous == 1)
        #expect(largest <= 0.01, "\(largest)")
        #expect(shares.contains { $0 > 0.05 && $0 < 0.95 }, "the share passes through the blend")
    }

    /// Moving the table toward the wall in 1 mm steps changes the score with no step.
    @Test func theTableMovesWithNoStep() throws {
        var previous: Double?
        var largest = 0.0
        for step in 0...500 {
            let score = try #require(try Self.finding(back: 0.76 + Double(step) * 0.001).score)
            if let previous { largest = max(largest, abs(score - previous)) }
            previous = score
        }
        #expect(largest <= 0.01, "\(largest)")
    }

    @Test func theThresholdsShowTheWalkwayTier() throws {
        let thresholds = Self.rule.thresholds(.standard)
        let behind = try #require(thresholds.first { $0.key == "clearBehindDiners" })
        #expect(behind.ideal == 1.22...Double.infinity)
        #expect(behind.knee == SoftScore.Knee(value: 0.91, score: 0.8))
        #expect(thresholds.first { $0.key == "clearAround" }?.knee == nil)
        #expect(thresholds.contains { $0.key == "walkwayShare" && $0.unit == .ratio })
    }
}
