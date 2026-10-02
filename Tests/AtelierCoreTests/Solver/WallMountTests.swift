import Foundation
import Testing

@testable import AtelierCore

/// A wall-mounted piece over furniture or a fixed feature on its wall: the solver hangs it where the rules accept it
/// (decisions-log entries 170 and 171).
struct WallMountTests {
    private typealias S = SolverFixtures

    /// `living-rect--family-movie-nights`'s hand intent with its TV hung on the wall over its stand, both pinned to
    /// `wall-2`: the case the Task 12 runs met eleven times.
    static func wallTVIntent() throws -> (Room, DesignIntent) {
        let room = try fixtureCatalog.room("living-rect")
        var intent = try fixtureCatalog.intent("living-rect--family-movie-nights")
        let tv = try #require(intent.items.firstIndex { $0.id == "tv-1" })
        intent.items[tv].mount = .wall
        intent.items[tv].depthRange = LengthRange(min: 0.03, max: 0.06)
        intent.items[tv].heightRange = LengthRange(min: 0.8, max: 0.95)
        intent.relationships.removeAll {
            if case .againstWall("tv-stand-1", _) = $0 { return true }
            return false
        }
        intent.relationships += [
            .againstWall(item: "tv-stand-1", wallID: "wall-2"), .againstWall(item: "tv-1", wallID: "wall-2"),
        ]
        return (room, try intent.validated(in: room, keptItems: []))
    }

    @Test func aWallTVHangsOverItsStand() throws {
        let (room, intent) = try Self.wallTVIntent()
        let output = try S.solve(intent, in: room)
        let best = try #require(output.layouts.first, "\(output.unplaced) \(output.notes)")
        #expect(best.report.isValid)
        #expect(RuleCatalog.standard.evaluate(room: room, layout: best.layout).isValid)
        let tv = try #require(best.layout.item("tv-1"))
        let stand = try #require(best.layout.item("tv-stand-1"))
        let wall = try #require(room.wall("wall-2"))
        // Both on wall-2, the TV within its stand's width of the stand's center along the wall.
        #expect(wall.segment.distance(to: tv.footprint.backEdge.a) <= 0.06)
        #expect(wall.segment.distance(to: stand.footprint.backEdge.a) <= 0.06)
        let direction = wall.segment.direction
        let offset = abs((tv.position - stand.position).dot(direction))
        #expect(offset <= stand.size.width / 2, "\(offset)")
        #expect(tv.elevation > stand.elevation + stand.size.height)
    }

    @Test func artCenteredOnAFireplaceHangsOverIt() throws {
        let room = try fixtureCatalog.room("living-l-shaped")
        let intent = S.intent(
            [
                S.item("armchair-1", .armchair),
                S.item("art-1", .wallArt, width: 0.8...1.0, depth: 0.03...0.04, height: 0.6...0.7, mount: .wall),
            ],
            [
                .faces(item: "armchair-1", target: .feature(id: "fireplace-1"), distanceRange: nil),
                .againstWall(item: "art-1", wallID: "wall-2"),
                .centeredOn(item: "art-1", target: .feature(id: "fireplace-1")),
            ])
        let validated = try intent.validated(in: room, keptItems: [])
        let output = try S.solve(validated, in: room)
        let best = try #require(output.layouts.first, "\(output.unplaced) \(output.notes)")
        #expect(!best.droppedItemIDs.contains("art-1"), "\(output.unplaced)")
        let art = try #require(best.layout.item("art-1"))
        let fireplace = try #require(room.fixedFeatures.first { $0.id == "fireplace-1" })
        let wall = try #require(room.wall("wall-2"))
        let offset = abs((art.position - fireplace.footprint.center).dot(wall.segment.direction))
        #expect(offset <= fireplace.footprint.width / 2, "\(offset)")
        #expect(RuleCatalog.standard.evaluate(room: room, layout: best.layout).isValid)
    }
}

/// Neighboring chairs around a table keep `diningChairGap` through the whole solve, not only in `around`'s own seats:
/// the floor sample and the climb may not set two side by side (decisions-log entry 172).
struct ChairSpacingTests {
    private typealias S = SolverFixtures

    @Test func everyChairAroundATableKeepsTheGapInTheSolvedLayout() throws {
        let room = try fixtureCatalog.room("dining-rect")
        let chairs = (1...4).map { S.item("chair-\($0)", .diningChair, width: 0.5...0.5, depth: 0.55...0.55) }
        let intent = S.intent(
            [S.item("table-1", .diningTable, width: 1.6...1.6, depth: 0.9...0.9, anchor: true)] + chairs,
            [.inRoom(item: "table-1"), .around(items: chairs.map(\.id), target: .item(id: "table-1"))],
            zones: [ZoneIntent(id: "zone", purpose: .dining)])
        let output = try S.solve(try intent.validated(in: room, keptItems: []), in: room)
        let best = try #require(output.layouts.first, "\(output.unplaced) \(output.notes)")
        for chair in best.layout.items where chair.kind == .diningChair {
            let gaps = ChairSpacing.gaps(
                of: chair, in: best.layout, relationships: intent.relationships, room: room)
            for (neighbor, gap) in gaps {
                #expect(gap >= RuleConstants.standard.diningChairGap - 1e-6, "\(chair.id) and \(neighbor): \(gap)")
            }
        }
    }

    @Test func aMoveMayNotCrowdChairsButMayLeaveACrowdedPairAsItWas() throws {
        let room = try fixtureCatalog.room("dining-rect")
        let table = SolverFixtureItems.placed("table-1", .diningTable, width: 1.6, depth: 0.9, x: 1.6, z: 2.0)
        let a = SolverFixtureItems.placed("chair-1", .diningChair, width: 0.5, depth: 0.55, x: 1.2, z: 2.75, yaw: 180)
        let b = SolverFixtureItems.placed("chair-2", .diningChair, width: 0.5, depth: 0.55, x: 1.9, z: 2.75, yaw: 180)
        let relationships: [Relationship] = [.around(items: ["chair-1", "chair-2"], target: .item(id: "table-1"))]
        let layout = SolverFixtureItems.layout(room, [table, a, b])
        func moved(_ x: Double) -> Layout {
            var trial = layout
            trial.items[2].position.x = x
            return trial
        }
        let gap = RuleConstants.standard.diningChairGap
        // 0.2 m apart: fine. Moved to 0.05 m: crowded. From 0.05 m to 0.1 m: allowed, it is no closer.
        #expect(
            !ChairSpacing.crowds(
                ["chair-2"], from: layout, to: moved(1.9), relationships: relationships, room: room, gap: gap))
        #expect(
            ChairSpacing.crowds(
                ["chair-2"], from: layout, to: moved(1.75), relationships: relationships, room: room, gap: gap))
        #expect(
            !ChairSpacing.crowds(
                ["chair-2"], from: moved(1.75), to: moved(1.8), relationships: relationships, room: room, gap: gap))
    }
}

extension ChairSpacingTests {
    /// The re-review's `keeping-the-table` case: an end chair slid toward the corner meets the side chair beside it.
    @Test func chairsOnAdjacentSidesKeepTheGapAtTheCorner() throws {
        let room = try fixtureCatalog.room("dining-rect")
        let table = SolverFixtureItems.placed("table-1", .diningTable, width: 1.6, depth: 0.9, x: 1.6, z: 2.0)
        let side = SolverFixtureItems.placed(
            "chair-1", .diningChair, width: 0.5, depth: 0.55, x: 2.1, z: 2.725, yaw: 180)
        let end = SolverFixtureItems.placed(
            "chair-2", .diningChair, width: 0.5, depth: 0.55, x: 2.675, z: 2.3, yaw: 270)
        let relationships: [Relationship] = [.around(items: ["chair-1", "chair-2"], target: .item(id: "table-1"))]
        let layout = SolverFixtureItems.layout(room, [table, side, end])
        let gap = RuleConstants.standard.diningChairGap
        let crowded = try #require(
            ChairSpacing.crowded(end, in: layout, relationships: relationships, room: room, gap: gap))
        #expect(crowded.neighbor == "chair-1")
        #expect(abs(crowded.gap - 0.05) < 1e-6, "\(crowded.gap)")
        // Slid back from the corner by 0.3 m, the pair keeps the gap.
        var apart = layout
        apart.items[2].position.z -= 0.3
        #expect(
            ChairSpacing.crowded(apart.items[2], in: apart, relationships: relationships, room: room, gap: gap) == nil)
    }
}

/// Placed items for the chair-spacing tests.
enum SolverFixtureItems {
    static func placed(
        _ id: String, _ kind: FurnitureKind, width: Double, depth: Double, x: Double, z: Double, yaw: Double = 0
    ) -> PlacedItem {
        PlacedItem(
            id: id, kind: kind, name: id, size: ItemSize(width: width, depth: depth, height: 0.8),
            position: Vec2(x: x, z: z), yawDegrees: yaw, elevation: 0, mount: .floor, placedBy: .solver)
    }

    static func layout(_ room: Room, _ items: [PlacedItem]) -> Layout {
        Layout(
            id: "chairs", roomID: room.id, name: "Chairs", items: items, zones: [],
            provenance: LayoutProvenance(path: .intent, createdAt: Date(timeIntervalSince1970: 0)))
    }
}
