import Foundation
import Testing

@testable import AtelierCore

/// Repair with a predicate on the layouts it would take (`LayoutRepairer.repairCounting(…accepting:)`): a clearing
/// move the caller refuses is skipped for the next, as the solver refuses one that breaks a relation that held.
struct RepairPredicateTests {
    private typealias R = RepairFixtures

    /// The point on `wall-2` the sofa is centered on.
    static let sofaOnItsPoint = Relationship.centeredOn(
        item: "sofa-1", target: .wallPoint(wallID: "wall-2", offset: 1.2))

    /// A made-up `living-narrow` layout: a sofa centered on a point of `wall-2`, facing it, and a side table beside
    /// it, with gaps of 0.30, 0.45 and 0.20 m between `wall-1`, the sofa, the table and `wall-3` across the only way
    /// from `door-1` to the armchair beyond them. Widening the middle gap to 0.61 m takes the sofa or the table 0.17 m
    /// apart; the sofa, earlier in the layout, is nearer by the tie-break, and moving it takes it off its point.
    static func sofaCenteredOnAWallPoint() throws -> (PreparedRoom, Layout) {
        let prepared = try R.prepared("living-narrow")
        let items = [
            R.item("sofa-1", .sofa, width: 1.8, depth: 0.9, height: 0.85, x: 1.2, z: 4.5, yaw: 0, zoneID: "seating"),
            R.item("side-table-1", .sideTable, width: 0.45, depth: 0.45, height: 0.55, x: 2.775, z: 4.5, yaw: 0),
            R.item(
                "armchair-1", .armchair, width: 0.8, depth: 0.85, height: 0.85, x: 1.2, z: 6.0, yaw: 180,
                zoneID: "seating"),
        ]
        return (prepared, R.layout(prepared.room, items, zones: [Zone(id: "seating", purpose: .conversation)]))
    }

    static func holds(_ relationship: Relationship, in layout: Layout, _ prepared: PreparedRoom) -> Bool {
        RelationGeometry.check(
            relationship, in: layout, room: prepared, directions: prepared.directions, constants: prepared.constants
        ).status == .holds
    }

    /// The layout repaired without a predicate and with one that keeps the sofa on its point, made once per test run.
    static let repairs:
        (plain: (result: RepairResult, evaluations: Int), kept: (result: RepairResult, evaluations: Int))? = {
            guard let (prepared, layout) = try? sofaCenteredOnAWallPoint() else { return nil }
            let relation = sofaOnItsPoint
            return (
                LayoutRepairer.repairCounting(layout, in: prepared),
                LayoutRepairer.repairCounting(layout, in: prepared, accepting: { holds(relation, in: $0, prepared) })
            )
        }()

    @Test func aRepairKeepsTheSofaOnItsWallPoint() throws {
        let (prepared, layout) = try Self.sofaCenteredOnAWallPoint()
        #expect(!RuleCatalog.standard.evaluate(prepared: prepared, layout: layout).isValid)
        #expect(Self.holds(Self.sofaOnItsPoint, in: layout, prepared))
        let repairs = try #require(Self.repairs)

        // Without the predicate, the first clearing move is taken, as before: the sofa slides off its point.
        let slid = try #require(repairs.plain.result.layout, "\(repairs.plain.result.rejection?.message ?? "")")
        #expect(RuleCatalog.standard.evaluate(prepared: prepared, layout: slid).isValid)
        #expect(!Self.holds(Self.sofaOnItsPoint, in: slid, prepared))

        // With it, the sofa stays on its point's normal and another item moves.
        let kept = repairs.kept.result
        let repaired = try #require(kept.layout, "\(kept.rejection?.message ?? "")")
        #expect(RuleCatalog.standard.evaluate(prepared: prepared, layout: repaired).isValid)
        #expect(Self.holds(Self.sofaOnItsPoint, in: repaired, prepared))
        let start = try #require(layout.item("sofa-1"))
        let sofa = try #require(repaired.item("sofa-1"))
        let wall = try #require(prepared.room.wall("wall-2"))
        let along = abs((sofa.position - start.position).dot(wall.segment.direction))
        #expect(along <= prepared.constants.gridCellSize + 1e-9, "\(kept.log)")
        let others = repaired.items.filter { item in item.id != "sofa-1" && layout.item(item.id) != item }
        #expect(others.map(\.id) == ["side-table-1"], "\(kept.log)")
    }

    @Test func aNilPredicateIsByteIdentical() throws {
        let (prepared, layout) = try Self.sofaCenteredOnAWallPoint()
        let plain = try #require(Self.repairs).plain
        let none = LayoutRepairer.repairCounting(layout, in: prepared, accepting: nil)
        let all = LayoutRepairer.repairCounting(layout, in: prepared, accepting: { _ in true })
        let encoded = try ContractCoding.encoder.encode(plain.result)
        #expect(try ContractCoding.encoder.encode(none.result) == encoded)
        #expect(try ContractCoding.encoder.encode(all.result) == encoded)
        #expect(none.evaluations == plain.evaluations && all.evaluations == plain.evaluations)
    }

    @Test func refusedCandidatesAreCounted() throws {
        let (prepared, layout) = try Self.sofaCenteredOnAWallPoint()
        let repairs = try #require(Self.repairs)
        // The sofa's slide is judged, refused and charged; the table's move is judged after it.
        #expect(
            repairs.kept.evaluations > repairs.plain.evaluations,
            "\(repairs.kept.evaluations) against \(repairs.plain.evaluations)")
        // Refusing every layout takes every refused candidate's evaluations, up to the cap, and keeps nothing.
        let cap = repairs.kept.evaluations + 30
        let none = LayoutRepairer.repairCounting(layout, in: prepared, evaluationCap: cap, accepting: { _ in false })
        #expect(none.result.layout == nil)
        #expect(none.evaluations > repairs.kept.evaluations && none.evaluations <= cap, "\(none.evaluations)")
    }
}
