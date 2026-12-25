import Foundation
import Testing

@testable import AtelierCore

/// Made-up rooms and intents for the lookaheads (`SolverPlacementOrder.dependents`, `BeamSearch.roomFirst`), each of
/// the shape of a failure M2's runs showed; the recorded intents are private data and never enter the repo.
enum LookaheadFixtures {
    private typealias S = SolverFixtures

    /// A made-up 2.6 × 5 m room whose long `wall-1` holds a window 2.6 m wide across its middle (sill 0.9 m, 1.3 m
    /// tall), with a door in the short `wall-4`.
    static func roomWithAWindowOverTheLongWall() throws -> Room {
        try makeRoom(
            id: "window-over-long-wall",
            outline: [Vec2(x: 0, z: 0), Vec2(x: 0, z: 5), Vec2(x: 2.6, z: 5), Vec2(x: 2.6, z: 0)],
            openings: [
                Opening(
                    id: "window-1", kind: .window, wallID: "wall-1", offset: 1.0, width: 2.6, sillHeight: 0.9,
                    height: 1.3),
                Opening(
                    id: "door-1", kind: .door, wallID: "wall-4", offset: 0.2, width: 0.8, sillHeight: 0, height: 2.03,
                    swing: DoorSwing(style: .sliding, hinge: .nearStart, direction: .inward)),
            ]
        ).validated()
    }

    /// A TV stand against `wallID` and a TV hung on it, centered on the stand, with a sofa facing the TV.
    static func wallTVOverStand(wallID: String) -> DesignIntent {
        S.intent(
            [
                S.item("tv-stand-1", .tvStand, width: 1.6...1.8, depth: 0.4...0.45, height: 0.5...0.55, anchor: true),
                S.item("tv-1", .tv, width: 1.2...1.4, depth: 0.04...0.06, height: 0.7...0.8, mount: .wall),
            ],
            [
                .againstWall(item: "tv-stand-1", wallID: wallID),
                .againstWall(item: "tv-1", wallID: wallID),
                .centeredOn(item: "tv-1", target: .item(id: "tv-stand-1")),
            ],
            zones: [ZoneIntent(id: "zone", purpose: .media, focalPoint: .item(id: "tv-1"))])
    }

    /// `living-narrow` made 2.6 m wide, its door moved to the other end of `wall-4`: a sofa against either long wall
    /// leaves too little floor before it for the coffee table it faces once the passage's approach is kept clear.
    static func narrowLivingRoom() throws -> Room {
        let width = 2.6
        return try makeRoom(
            id: "narrow-living",
            outline: [Vec2(x: 0, z: 0), Vec2(x: 0, z: 6.5), Vec2(x: width, z: 6.5), Vec2(x: width, z: 0)],
            openings: [
                Opening(
                    id: "door-1", kind: .door, wallID: "wall-4", offset: width - 1.21, width: 0.91, sillHeight: 0,
                    height: 2.03, swing: DoorSwing(style: .hinged, hinge: .nearStart, direction: .inward)),
                Opening(
                    id: "passage-1", kind: .passage, wallID: "wall-1", offset: 2.5, width: 1.0, sillHeight: 0,
                    height: 2.13),
            ]
        ).validated()
    }

    /// A sofa against the wall, facing the fireplace, two armchairs facing the sofa, and a required rug under the
    /// fronts of all three whose range is no larger than a tight group needs.
    static func seatsOnARug() -> DesignIntent {
        S.intent(
            [
                S.item("sofa-1", .sofa, width: 1.8...2.0, depth: 0.85...0.9, anchor: true),
                S.item("armchair-1", .armchair, width: 0.75...0.8, depth: 0.75...0.8),
                S.item("armchair-2", .armchair, width: 0.75...0.8, depth: 0.75...0.8),
                S.item("rug-1", .rug, width: 2.4...2.8, depth: 1.8...2.4, height: 0.01...0.01),
            ],
            [
                .facesFocalPoint(item: "sofa-1", distanceRange: nil),
                .faces(item: "armchair-1", target: .item(id: "sofa-1"), distanceRange: nil),
                .faces(item: "armchair-2", target: .item(id: "sofa-1"), distanceRange: nil),
                .onRug(items: ["sofa-1", "armchair-1", "armchair-2"], rug: "rug-1", legs: .front),
            ],
            zones: [ZoneIntent(id: "zone", purpose: .conversation, focalPoint: .feature(id: "fireplace-1"))])
    }
}

/// The lookaheads: an item is placed where what depends on it can still stand.
struct LookaheadTests {
    private typealias S = SolverFixtures
    private typealias F = LookaheadFixtures

    static func solve(_ room: Room, _ intent: DesignIntent, options: SolverOptions = SolverFixtures.small)
        async throws -> SolverOutput
    {
        let prepared = try PreparedRoom(room)
        let validated = try intent.validated(in: room, keptItems: [])
        return await LayoutSolver.solve(
            SolverInput(
                room: prepared, intent: validated, keptItems: [], seed: 1, createdAt: S.date, options: options))
    }

    @Test func dependentsComeInTheirOrder() throws {
        let intent = try fixtureCatalog.intent("living-l-shaped--fireplace-gathering")
        let byID = Dictionary(uniqueKeysWithValues: intent.items.map { ($0.id, $0) })
        // Each seat on the rug has it as a dependent, checked for the seats standing then; floor-lamp-1 stands only
        // beside armchair-1, so it comes first.
        let second = try #require(byID["armchair-2"])
        let placed: Set<String> = ["sofa-1", "coffee-table-1", "armchair-1"]
        #expect(SolverPlacementOrder.dependents(of: second, in: intent, placed: placed).map(\.id) == ["rug-1"])
        let first = try #require(byID["armchair-1"])
        #expect(
            SolverPlacementOrder.dependents(of: first, in: intent, placed: ["sofa-1", "coffee-table-1"]).map(\.id)
                == ["floor-lamp-1", "rug-1"])
        #expect(SolverPlacementOrder.dependents(of: second, in: intent, placed: placed.union(["rug-1"])).isEmpty)
        // A seat placed before its focal item: the circle case.
        let night = try fixtureCatalog.intent("living-narrow--game-night")
        let sofa = try #require(night.items.first { $0.id == "sofa-1" })
        #expect(SolverPlacementOrder.dependents(of: sofa, in: night, placed: []).map(\.id) == ["coffee-table-1"])
        // Chairs around a table: the rest of them.
        let dining = try fixtureCatalog.intent("dining-rect--everyday-dining")
        let chair = try #require(dining.items.first { $0.id == "dining-chair-5" })
        let seated = Set(["dining-table-1"] + (1...4).map { "dining-chair-\($0)" })
        #expect(SolverPlacementOrder.dependents(of: chair, in: dining, placed: seated).map(\.id) == ["dining-chair-6"])
        // A wall TV centered on its stand.
        let tv = F.wallTVOverStand(wallID: "wall-1")
        let stand = try #require(tv.items.first { $0.id == "tv-stand-1" })
        #expect(SolverPlacementOrder.dependents(of: stand, in: tv, placed: []).map(\.id) == ["tv-1"])
    }

    @Test func aSeatPlacedFirstLeavesRoomForItsFocalItem() async throws {
        // The hand-written `game-night` intent: `sofa-1` faces `coffee-table-1`, which stands in front of it.
        let output = try await Self.solve(F.narrowLivingRoom(), fixtureCatalog.intent("living-narrow--game-night"))
        #expect(!output.layouts.isEmpty, "\(output.unplaced) \(output.notes) \(output.failedRelationships)")
        let prepared = try PreparedRoom(F.narrowLivingRoom())
        for scored in output.layouts {
            #expect(scored.layout.item("coffee-table-1") != nil)
            let check = RelationGeometry.check(
                .facesFocalPoint(item: "sofa-1", distanceRange: nil), in: scored.layout, room: prepared,
                directions: prepared.directions, constants: prepared.constants)
            #expect(check.status == .holds, "\(check.reason ?? "")")
            #expect(scored.report.isValid)
        }
        #expect(output.notes.allSatisfy { !$0.contains("ran again") }, "\(output.notes)")
    }

    @Test func aWallTVLeavesRoomAboveItsStand() async throws {
        let output = try await Self.solve(
            F.roomWithAWindowOverTheLongWall(), F.wallTVOverStand(wallID: "wall-1"))
        let best = try #require(output.layouts.first, "\(output.unplaced) \(output.notes)")
        let tv = try #require(best.layout.item("tv-1"))
        #expect(tv.mount == .wall)
        #expect(best.report.isValid)
        #expect(output.notes.allSatisfy { !$0.contains("ran again") }, "\(output.notes)")
    }

    @Test func seatsLeaveRoomForTheirRug() async throws {
        let output = try await Self.solve(fixtureCatalog.room("living-l-shaped"), F.seatsOnARug())
        #expect(!output.layouts.isEmpty, "\(output.unplaced) \(output.notes)")
        for scored in output.layouts {
            #expect(scored.layout.item("rug-1") != nil)
            #expect(scored.report.isValid)
        }
    }

    /// Two of the three small intents the debug property tests solve, at those tests' small options: their outputs are
    /// the ones pinned before the lookaheads (`SolverProfileTests.baseline`'s debug digests), since no dependent of
    /// theirs leaves a candidate without a pose. The third, `living-rect--keeping-the-sofa`, has one: its kept sofa
    /// faces the coffee table the search places, so a table pose that breaks the facing ranks after those that keep
    /// it, and its output changed (its best layout did not).
    @Test(arguments: ["office-small--video-calls", "office-small--keeping-the-desk"])
    func lookaheadsChangeNothingWhereNoDependentWaits(intent name: String) throws {
        let options = SolverOptions(
            count: 2, beamWidth: 8, posesPerItem: 10, hillClimbSteps: 15, evaluationBudget: 300, workers: 2)
        let output = try SolverRun(input: S.input(name, options: options)).run()
        let data = try ContractCoding.encoder.encode(output)
        #expect(
            SolverProfileTests.digest(data) == Self.smallBaseline[name],
            "\(name): \(String(SolverProfileTests.digest(data), radix: 16))")
    }

    /// `SolverProfileTests.baseline`'s debug digests at Task 6's base, which those intents solved with the small
    /// options give, updated by Task 9 as `SolverProfileTests.baseline` is (the reports gain `surfaceSupported`) and by
    /// Task 10, whose `beside` preference reorders the poses of `keeping-the-desk`'s floor lamp beside its armchair, and
    /// by decisions 272 and 275, whose two tiers rescore their shelves and whose pendant rule adds a summary, and by the
    /// review's M7, which prints a knee's score as a ratio.
    static let smallBaseline: [String: UInt64] = [
        "office-small--keeping-the-desk": 0x43c5_28fb_8315_e2bb,
        "office-small--video-calls": 0xf8e3_dbfe_c823_4c1e,
    ]

    /// Six chairs around a table, an optional plant placed before them and a required shelf too long for any wall
    /// placed after them: the first beam pass ends at the shelf, and the second places the optional plant last. Both
    /// passes seat the chairs and judge them in the lookahead, and together they stay within the budget, the
    /// lookahead's judgments included.
    @Test(arguments: [160, 300, 600])
    func theReorderedBeamStaysWithinTheBudget(budget: Int) throws {
        let chairs = (1...6).map { S.item("chair-\($0)", .diningChair, width: 0.45...0.5, depth: 0.5...0.55) }
        let intent = S.intent(
            [
                S.item("table-1", .diningTable, width: 1.6...1.8, depth: 0.9...1.0, anchor: true),
                S.item("a-plant", .plant, required: false),
                S.item("z-shelf", .bookshelf, width: 6.0...6.0, depth: 0.3...0.35),
            ] + chairs,
            [
                .around(items: chairs.map(\.id), target: .item(id: "table-1")),
                .near(item: "a-plant", target: .item(id: "table-1"), maxDistance: 2.0),
                .againstWall(item: "z-shelf", wallID: nil),
            ])
        let order = SolverPlacementOrder.order(intent, kept: []).map(\.id)
        #expect(order.firstIndex(of: "a-plant")! < order.firstIndex(of: "chair-1")!, "\(order)")
        #expect(order.firstIndex(of: "chair-6")! < order.firstIndex(of: "z-shelf")!, "\(order)")
        var options = SolverFixtures.small
        options.evaluationBudget = budget
        options.retryBudgetFactor = 1
        let output = try S.solve(intent, in: fixtureCatalog.room("dining-rect"), options: options)
        #expect(output.layouts.isEmpty)
        #expect(output.unplaced.map(\.itemID) == ["z-shelf"], "\(output.unplaced)")
        #expect(output.evaluations <= budget, "\(output.evaluations) of \(budget)")
    }

    /// A beam pass given a `lookaheadBudget` spends at most that on judging seated chairs, where the same pass without
    /// one spends more: the cap the reordered second pass gets, so it fits in what the search has left.
    @Test func aBeamPassKeepsItsLookaheadWithinItsBudget() throws {
        let room = try PreparedRoom(fixtureCatalog.room("dining-rect"))
        let chairs = (1...6).map { S.item("chair-\($0)", .diningChair, width: 0.45...0.5, depth: 0.5...0.55) }
        let intent = S.intent(
            [S.item("table-1", .diningTable, width: 1.6...1.8, depth: 0.9...1.0, anchor: true)] + chairs,
            [.around(items: chairs.map(\.id), target: .item(id: "table-1"))])
        let search = SolverSearch(
            intent: try intent.validated(in: room.room, keptItems: []), kept: [], room: room, options: S.small,
            workers: 2, provenance: LayoutProvenance(path: .intent, createdAt: S.date))
        let order = SolverPlacementOrder.order(search.intent, kept: [])
        var free = 400
        let unbounded = BeamSearch(search: search).run(
            order: order, budget: &free, generator: SeededGenerator(seed: 1))
        #expect(unbounded.lookaheadEvaluations > 3, "\(unbounded.lookaheadEvaluations)")
        var capped = 400
        let bounded = BeamSearch(search: search).run(
            order: order, budget: &capped, generator: SeededGenerator(seed: 1), lookaheadBudget: 3)
        #expect(bounded.lookaheadEvaluations <= 3, "\(bounded.lookaheadEvaluations)")
    }

    /// A longer list for an item of one size holds more poses, the shorter list's first: the lookahead's `more`
    /// (`lookaheadPoseFactor`) finds poses the first list did not hold.
    @Test func aLongerListOfOneSizeHoldsMorePoses() throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let shelf = S.item("shelf-1", .bookshelf, width: 0.8...0.8, depth: 0.3...0.3, height: 1.8...1.8)
        let intent = S.intent([shelf], [.againstWall(item: "shelf-1", wallID: nil)])
        var options = S.small
        options.posesPerItem = 2
        let search = SolverSearch(
            intent: try intent.validated(in: room.room, keptItems: []), kept: [], room: room, options: options,
            workers: 1, provenance: LayoutProvenance(path: .intent, createdAt: S.date))
        let beam = BeamSearch(search: search)
        let state = BeamState(items: [], dropped: [], hardFailures: 0, score: 1, preferences: 0)
        #expect(beam.sizes(of: shelf, placed: []).count == 1)
        let short = beam.expand(state, item: shelf, limit: 2, generator: SeededGenerator(seed: 1)).candidates
        let long = beam.expand(state, item: shelf, limit: 6, generator: SeededGenerator(seed: 1)).candidates
        #expect(short.count == 2)
        #expect(long.count == 6)
        #expect(Array(long.prefix(2)) == short)
    }

    /// `dining-rect--everyday-dining`'s hand intent at budgets 4000, 8000 and 12000: all six chairs are seated, and
    /// the larger budgets score at least what 4000 does. Release builds only (`just solver-targets`).
    @Test(.enabled(if: SolverFixtures.isOptimized))
    func theSixthChairIsSeated() throws {
        var scores: [Int: Double] = [:]
        for budget in [4000, 8000, 12000] {
            var options = SolverOptions(workers: 3)
            options.evaluationBudget = budget
            let output = try SolverRun(input: S.input("dining-rect--everyday-dining", options: options)).run()
            let best = try #require(output.layouts.first, "\(budget): \(output.notes)")
            let chairs = best.layout.items.filter { $0.kind == .diningChair }.count
            #expect(chairs == 6, "\(budget): \(chairs) chairs, unplaced \(output.unplaced), notes \(output.notes)")
            scores[budget] = best.report.softScore
            print("everyday-dining at \(budget): \(String(format: "%.3f", best.report.softScore)), \(chairs) chairs")
        }
        #expect((scores[8000] ?? 0) >= (scores[4000] ?? 1) - 1e-9, "\(scores)")
        #expect((scores[12000] ?? 0) >= (scores[4000] ?? 1) - 1e-9, "\(scores)")
    }
}
