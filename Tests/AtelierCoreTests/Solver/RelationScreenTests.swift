import Foundation
import Testing

@testable import AtelierCore

/// A relation's sense is judged on the layouts the solver returns, and the climb's screens refuse a move that breaks a
/// relation that held, a move of a zone's focal item included, while letting one already broken stay broken or be
/// mended (decisions-log entry 180).
struct RelationScreenTests {
    private typealias S = SolverFixtures

    /// `living-rect`'s good layout as an intent whose `media` zone faces `tv-1`, with `relationships`.
    private static func media(_ relationships: [Relationship]) throws -> (Layout, SolverSearch) {
        let room = try PreparedRoom(try fixtureCatalog.room("living-rect"))
        let good = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let items = good.items.map { item in
            S.item(
                item.id, item.kind, zone: "media", width: item.size.width...item.size.width,
                depth: item.size.depth...item.size.depth, height: item.size.height...item.size.height,
                mount: item.mount)
        }
        let intent = S.intent(
            items, relationships, zones: [ZoneIntent(id: "media", purpose: .media, focalPoint: .item(id: "tv-1"))])
        let search = SolverSearch(
            intent: intent, kept: [], room: room, options: S.small, workers: 1,
            provenance: LayoutProvenance(path: .intent, createdAt: S.date))
        let layout = search.layout(
            good.items.map { item in
                var item = item
                item.zoneID = "media"
                return item
            })
        return (layout, search)
    }

    private static let faces = Relationship.facesFocalPoint(item: "sofa-1", distanceRange: nil)

    /// Whether the climb's screens pass moving `tv-1` by `offset` from `base`.
    private static func screens(_ climber: HillClimb, _ base: Layout, moving offset: Vec2) throws -> Bool {
        let supports = Resting.supports(of: base.items, tolerance: climber.search.room.constants.restingTolerance)
        let (trial, changed) = try #require(climber.apply(.translate("tv-1", offset), to: base, supports: supports))
        return climber.screens(trial, changed: changed, supports: supports, from: base)
    }

    @Test func movingTheFocalItemChecksTheSeatsThatFaceIt() throws {
        let (layout, search) = try Self.media([Self.faces])
        #expect(search.relatedIDs(of: Self.faces) == ["sofa-1", "tv-1"])
        #expect(search.brokenRelation(in: layout) == nil)
        // Sliding the TV 1.2 m along its wall takes it off the sofa's center line: refused with the relation, and
        // passed without it, so the relation alone refuses it.
        let offset = Vec2(x: 1.2, z: 0)
        #expect(try !Self.screens(HillClimb(search: search), layout, moving: offset))
        let (_, unrelated) = try Self.media([])
        #expect(try Self.screens(HillClimb(search: unrelated), layout, moving: offset))
    }

    @Test func aMoveMayLeaveABrokenFacingBrokenOrMendIt() throws {
        let (layout, search) = try Self.media([Self.faces])
        let climber = HillClimb(search: search)
        let supports = Resting.supports(of: layout.items, tolerance: search.room.constants.restingTolerance)
        let (broken, _) = try #require(
            climber.apply(.translate("tv-1", Vec2(x: 1.2, z: 0)), to: layout, supports: supports))
        #expect(search.brokenRelation(in: broken)?.index == 0)
        // Still broken after a small step: allowed, as the facing was broken before it.
        #expect(try Self.screens(climber, broken, moving: Vec2(x: 0.05, z: 0)))
        // Back onto the center line: mended, allowed.
        #expect(try Self.screens(climber, broken, moving: Vec2(x: -1.2, z: 0)))
    }

    /// A complete layout that breaks a relation's sense goes on to the climb, which may mend it; a final layout that
    /// still breaks one is not returned, though every rule passes it.
    @Test func aLayoutThatBreaksARelationIsClimbedButNotReturned() throws {
        let table = "coffee-table-1"
        let (layout, search) = try Self.media([.againstWall(item: table, wallID: nil)])
        var budget = EvaluationBudget(total: 100)
        let state = BeamState(items: layout.items, dropped: [], hardFailures: 0, score: 0, preferences: 0)
        let finished = search.finish([state], wanted: 3, budget: &budget)
        let candidate = try #require(finished.candidates.first)
        #expect(finished.failedRelationships.isEmpty)

        let scored = ScoredLayout(
            layout: candidate.layout, report: candidate.report, repairLog: [], droppedItemIDs: [], preferencesMet: 0,
            preferencesTotal: 0)
        let (layouts, broken, _) = search.returnable([scored])
        #expect(layouts.isEmpty)
        #expect(broken.map(\.index) == [0])
        // Without the relation, the same layout is returned.
        let (_, free) = try Self.media([])
        #expect(free.returnable([scored]).layouts.count == 1)
    }
}
