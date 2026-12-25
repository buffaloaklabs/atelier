import Foundation
import Testing

@testable import AtelierCore

/// What the solver tests solve, and what each solve returned.
///
/// Solving all sixteen intents with the default options is too long for `just test`, though a debug build's solves take
/// only about a third longer than a release build's (decision 1524). So in a debug build the property tests solve three
/// intents in small rooms with small options, and in a release build (`just solver-targets`) all sixteen with the
/// default options, where `solvesEveryFixtureIntent` also checks the targets.
enum SolverFixtures {
    static let isOptimized: Bool = {
        #if DEBUG
            false
        #else
            true
        #endif
    }()

    /// The intents the property tests solve.
    static let names: [String] =
        isOptimized
        ? IntentFixtures.names
        : ["office-small--video-calls", "office-small--keeping-the-desk", "living-rect--keeping-the-sofa"]

    /// The options the property tests solve with: the defaults in a release build, with a few workers so that test
    /// cases running at once stay inside `just test`'s width; small ones in a debug build.
    static let options: SolverOptions =
        isOptimized
        ? SolverOptions(workers: 3)
        : SolverOptions(
            count: 2, beamWidth: 8, posesPerItem: 10, hillClimbSteps: 15, evaluationBudget: 300, workers: 2)

    /// Small options for the tests that solve one made-up intent.
    static let small = SolverOptions(
        count: 2, beamWidth: 4, posesPerItem: 6, hillClimbSteps: 10, evaluationBudget: 150, workers: 2)

    static let date = Date(timeIntervalSince1970: 1_790_000_000)

    struct CaseScore: Decodable {
        var minimumSoftScore: Double
    }

    /// One solve of a fixture intent.
    struct Solved: Sendable {
        var room: PreparedRoom
        var intent: DesignIntent
        var kept: [PlacedItem]
        var minimumSoftScore: Double
        var output: SolverOutput
        var seconds: Double
    }

    static func input(_ name: String, options: SolverOptions = options, seed: UInt64 = 1) throws -> SolverInput {
        let (room, intent, kept) = try IntentFixtures.load(name)
        return SolverInput(
            room: room, intent: intent, keptItems: kept, seed: seed, createdAt: date, model: "hand-written",
            options: options)
    }

    static func solve(_ name: String, options: SolverOptions = options) throws -> Solved {
        let input = try input(name, options: options)
        let url = fixturesRoot.deletingLastPathComponent().appendingPathComponent("Evals/cases/\(name).case.json")
        let minimum = try ContractCoding.decoder.decode(CaseScore.self, from: Data(contentsOf: url)).minimumSoftScore
        let clock = ContinuousClock()
        var output: SolverOutput!
        let elapsed = clock.measure { output = SolverRun(input: input).run() }
        return Solved(
            room: input.room, intent: input.intent, kept: input.keptItems, minimumSoftScore: minimum,
            output: output,
            seconds: Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) * 1e-18)
    }

    /// Each intent solved once per test process with `options`, shared by every property test.
    static func solved(_ name: String) async throws -> Solved {
        try await cache.solved(name)
    }

    private static let cache = Cache()

    private actor Cache {
        var tasks: [String: Task<Solved, any Error>] = [:]

        func solved(_ name: String) async throws -> Solved {
            if let task = tasks[name] { return try await task.value }
            let task = Task.detached { try SolverFixtures.solve(name) }
            tasks[name] = task
            return try await task.value
        }
    }

    /// The one-minute load average.
    static var load: Double {
        var averages = [0.0, 0.0, 0.0]
        return getloadavg(&averages, 3) > 0 ? averages[0] : 0
    }

    /// An intent item with the kind's typical sizes unless given.
    static func item(
        _ id: String, _ kind: FurnitureKind, zone: String = "zone", width: ClosedRange<Double>? = nil,
        depth: ClosedRange<Double>? = nil, height: ClosedRange<Double>? = nil, required: Bool = true,
        anchor: Bool = false, mount: Mount = .floor
    ) -> ItemIntent {
        var item = IntentFixtures.intentItem(
            id, kind, zone: zone, width: width, depth: depth, height: height, mount: mount)
        item.required = required
        item.isAnchor = anchor
        return item
    }

    static func intent(
        _ items: [ItemIntent], _ relationships: [Relationship],
        zones: [ZoneIntent] = [
            ZoneIntent(id: "zone", purpose: .conversation)
        ]
    ) -> DesignIntent {
        DesignIntent(zones: zones, items: items, relationships: relationships, rationale: "A made-up intent.")
    }

    static func solve(
        _ intent: DesignIntent, in room: Room, kept: [PlacedItem] = [], options: SolverOptions = small,
        seed: UInt64 = 1
    ) throws -> SolverOutput {
        let input = SolverInput(
            room: try PreparedRoom(room), intent: intent, keptItems: kept, seed: seed, createdAt: date,
            options: options)
        return SolverRun(input: input).run()
    }
}

/// The solver over the fixture intents: every returned layout valid, validated, keeping its relations, its yaws and
/// its kept items, different from the others, and its hill-climb's gains robust.
struct SolverIntentTests {
    private typealias S = SolverFixtures

    /// The targets (`ARCHITECTURE.md`, "The search"): with the default options and seed 1, at least one valid layout,
    /// the best scoring at least 0.80 and at least the case's minimum, in under 5 seconds with the processor count's
    /// workers. Release builds only, one intent at a time. Other work on the machine only makes a solve slower, so a time
    /// under the target meets it at any load, and a time over it says something only on a quiet machine (decision 1555).
    /// Under `just solver-targets` (`ATELIER_SOLVER_TARGETS=1`, in a process of its own) an intent over the target while
    /// the load average is 10 or more is solved again for up to two minutes, and one that never comes in under it
    /// fails; elsewhere such a time is only printed. The intents in `knownSlow` are reported, not failed, over 5 s.
    /// The intents known to miss the 5 s target, with the reason; their time is printed as a warning, not failed, and
    /// one that comes in under `knownSlowPruneBelow` (4.0 s, a margin under the 5 s target, so an intent that sits on the
    /// line does not flap from run to run) fails the test until it is removed from here. The controller's ruling on Task 6b's
    /// fix round 2: the target stands, the budget is not cut (that changes results), and the clearance field, where the
    /// time goes, is M3's to make cheaper.
    /// The time under which an intent on `knownSlow` is reported for removal: 4.0 s (the controller's ruling on the
    /// Task 12 re-review's finding N3; `dinner-party-hosts` read 4.94 to 5.00 s across runs).
    static let knownSlowPruneBelow = 4.0

    /// The longest an intent's solve may take, in seconds.
    static let target = 5.0

    static let knownSlow: [String: String] = [
        "living-dining-open--dinner-party-hosts":
            "a three-entry intent in `living-dining-open`: the clearance field's cost; 13 to 15% more climb "
            + "evaluations after Task 6b; 4.8 to 5.0 s after M3 Task 8 (6.0 to 6.3 s before), under the target "
            + "but not the margin"
    ]

    @Test(.enabled(if: SolverFixtures.isOptimized), .serialized, arguments: IntentFixtures.names)
    func solvesEveryFixtureIntent(intent name: String) throws {
        let strict = ProcessInfo.processInfo.environment["ATELIER_SOLVER_TARGETS"] == "1"
        var load = S.load
        let solved = try S.solve(name, options: SolverOptions())
        var seconds = solved.seconds
        let best = try #require(solved.output.layouts.first, "\(solved.output)")
        #expect(best.report.isValid)
        #expect(best.report.softScore >= 0.80, "\(name): \(best.report.softScore)")
        #expect(best.report.softScore >= solved.minimumSoftScore, "\(name): \(best.report.softScore)")
        let scores = solved.output.layouts.map { String(format: "%.3f", $0.report.softScore) }
        print(
            "solve \(name): \(String(format: "%.2f", seconds)) s at load \(String(format: "%.1f", load)), "
                + "\(solved.output.evaluations) evaluations, scores \(scores), "
                + "unplaced \(solved.output.unplaced.map(\.itemID))")
        if let reason = Self.knownSlow[name] {
            if seconds < Self.knownSlowPruneBelow {
                Issue.record(
                    "\(name) took \(seconds) s, under \(Self.knownSlowPruneBelow) s: remove it from `knownSlow`")
            } else {
                print("warning: \(name) took \(seconds) s at load \(load), a known miss: \(reason)")
            }
            return
        }
        let retryUntil = ContinuousClock.now + .seconds(120)
        while strict && seconds >= Self.target && load >= 10 && ContinuousClock.now < retryUntil {
            Thread.sleep(forTimeInterval: 5)
            load = S.load
            seconds = min(seconds, try S.solve(name, options: SolverOptions()).seconds)
            print("solve \(name) again: best \(String(format: "%.2f", seconds)) s")
        }
        if strict || load < 10 {
            #expect(seconds < Self.target, "\(name) took \(seconds) s at its best, the last try at load \(load)")
        }
    }

    /// Byte-identical output with 1 and 12 workers at the default options, on the largest intent.
    @Test(.enabled(if: SolverFixtures.isOptimized))
    func outputDoesNotDependOnWorkerCountAtTheDefaults() throws {
        let one = try SolverRun(
            input: S.input("living-dining-open--dinner-party-hosts", options: SolverOptions(workers: 1))
        )
        .run()
        let twelve = try SolverRun(
            input: S.input("living-dining-open--dinner-party-hosts", options: SolverOptions(workers: 12))
        ).run()
        #expect(!one.layouts.isEmpty)
        #expect(try ContractCoding.encoder.encode(one) == ContractCoding.encoder.encode(twelve))
    }

    /// Three layouts the Task 9 review found with a gain the climb had left, from moving an item no imperfect finding
    /// names (a coffee table, a bookshelf, a coffee table). `target` is the score the review found under the rule catalog
    /// of the day, kept as a record; the test checks the property instead. Each item
    /// is `(id, x, z, yaw, width, depth, height, elevation)`; kind, mount and zone come from the intent.
    static let leftGains:
        [(intent: String, target: Double, items: [(String, Double, Double, Double, Double, Double, Double, Double)])] =
            [
                (
                    "living-dining-open--dinner-party-hosts", 0.958,
                    [
                        ("dining-table-1", 3.0127, 2.6575, 180, 2.1, 1, 0.75, 0),
                        ("dining-chair-1", 3.0127, 1.8825, 0, 0.5, 0.55, 0.95, 0),
                        ("dining-chair-2", 3.0127, 3.4325, 180, 0.5, 0.55, 0.95, 0),
                        ("dining-chair-3", 2.3127, 1.8825, 0, 0.5, 0.55, 0.95, 0),
                        ("dining-chair-4", 3.7127, 1.8825, 0, 0.5, 0.55, 0.95, 0),
                        ("dining-chair-5", 2.3127, 3.4325, 180, 0.5, 0.55, 0.95, 0),
                        ("dining-chair-6", 3.7127, 3.4325, 180, 0.5, 0.55, 0.95, 0),
                        ("sideboard-1", 3.095, 0.27, 0, 1.8, 0.5, 0.9, 0),
                        ("coffee-table-1", 5.82, 3.425, 90, 1.15, 0.6, 0.45, 0),
                        ("sofa-1", 6.955, 3.425, 270, 2.15, 0.95, 0.8, 0),
                        ("armchair-1", 4.72, 3.525, 90, 0.9, 0.9, 0.95, 0),
                        ("armchair-2", 5.82, 1.775, 0, 0.75, 0.75, 0.8, 0),
                        ("ceiling-light-1", 5.8163, 3.0125, 90, 0.6, 0.6, 0.2, 2.54),
                    ]
                ),
                (
                    "office-small--keeping-the-desk", 0.974,
                    [
                        ("desk-chair-1", 1.025, 1.55, 270, 0.65, 0.65, 1.1, 0),
                        ("bookshelf-1", 2.88, 1.62, 270, 0.8, 0.3, 1.6, 0),
                        ("armchair-1", 2.58, 2.88, 180, 0.9, 0.9, 0.95, 0),
                        ("floor-lamp-1", 1.96, 2.88, 180, 0.3, 0.3, 1.5, 0),
                        ("table-lamp-1", 0.35, 1.55, 90, 0.35, 0.35, 0.6, 0.75),
                        ("ceiling-light-1", 1.4183, 1.5733, 90, 0.6, 0.6, 0.2, 2.24),
                    ]
                ),
                (
                    "living-narrow--game-night", 0.881,
                    [
                        ("coffee-table-1", 1.78, 5.06, 270, 1.4, 0.8, 0.45, 0),
                        ("sofa-1", 0.495, 4.96, 90, 2.2, 0.95, 0.9, 0),
                        ("armchair-1", 1.88, 3.46, 0, 0.9, 0.9, 0.95, 0),
                        ("armchair-2", 0.5455, 1.8796, 0, 0.75, 0.75, 0.8, 0),
                        ("rug-1", 1.78, 5.06, 270, 1.8, 2.2, 0.005, 0),
                        ("console-1", 2.98, 1.51, 270, 1.2, 0.4, 0.85, 0),
                        ("ceiling-light-1", 1.1501, 3.8524, 90, 0.6, 0.6, 0.2, 2.24),
                    ]
                ),
            ]

    /// The property the widened phase guarantees, not a score (fix round 1 of Task 6b: the targets the review found
    /// were soft scores under the rule catalog of the day, which moves with every rule added): the climb was not cut
    /// short, and from where it stops no single move of any free item gains more than 0.02 and holds under the wiggle.
    @Test(.enabled(if: SolverFixtures.isOptimized), arguments: 0..<3)
    func theClimbFindsGainsNoFindingNames(case index: Int) throws {
        let (name, _, _) = Self.leftGains[index]
        let (layout, report, search) = try Self.leftGainLayout(index)
        #expect(report.isValid)
        var generator = SeededGenerator(seed: 1)
        let climber = HillClimb(search: search)
        let climb = climber.climb(layout, report: report, steps: 200, evaluationLimit: 4000, generator: &generator)
        #expect(!climb.exhausted, "\(name): the climb ran out of evaluations")
        #expect(climb.report.softScore >= report.softScore, "\(name): \(report.softScore) → \(climb.report.softScore)")
        let supports = Resting.supports(of: climb.layout.items, tolerance: search.room.constants.restingTolerance)
        let free = climb.layout.items.filter { climber.movable.contains($0.id) && !$0.locked }
        var left: [String] = []
        for item in free {
            for move in climber.moves(for: item, in: climb.layout, supports: supports) {
                guard let (trial, changed) = climber.apply(move, to: climb.layout, supports: supports),
                    climber.screens(trial, changed: changed, supports: supports, from: climb.layout)
                else { continue }
                let next = RuleCatalog.standard.evaluate(prepared: search.room, layout: trial, mode: .scores)
                guard climber.qualifies(next, score: next.softScore, over: climb.report, score: climb.report.softScore),
                    next.softScore > climb.report.softScore + 0.02
                else { continue }
                if !climber.fragile(trial, score: next.softScore, items: changed).0 {
                    left.append("\(move): \(climb.report.softScore) → \(next.softScore)")
                }
            }
        }
        #expect(left.isEmpty, "\(name): gains left \(left)")
    }

    /// The review's `dinner-party-hosts` layout 1 had its dining table where a 0.1° turn drops `diningClearance` from
    /// 1 to 0: its back edge's sweep, shortened a tenth at each end, ended at the sideboard's corner. The table is set
    /// where that happens (found by millimeters around the corner) and the end-of-solve wiggle steps it off the edge,
    /// within 5 cm, to where every wiggle holds.
    @Test(.enabled(if: SolverFixtures.isOptimized))
    func aTableOnAStepIsSteppedOff() throws {
        let (start, _, search) = try Self.leftGainLayout(0)
        let climber = HillClimb(search: search)
        let table = try #require(start.items.firstIndex { $0.id == "dining-table-1" })
        var found: (Layout, RuleReport)?
        for millimeters in -30...30 where found == nil {
            var layout = start
            // The sideboard's left end is at x 2.195; the table is 2.1 m wide, its sweep inset 0.21 m at each end.
            layout.items[table].position.x = 2.195 + 1.05 - 0.21 + Double(millimeters) / 1000
            let report = RuleCatalog.standard.evaluate(prepared: search.room, layout: layout, mode: .scores)
            if report.isValid && climber.fragile(layout, score: report.softScore, items: ["dining-table-1"]).0 {
                found = (layout, report)
            }
        }
        let (layout, report) = try #require(found, "no position near the sideboard's corner is on a step")
        let steady = climber.steady(
            layout, report: report, items: ["dining-table-1"], recheck: layout.items.map(\.id),
            evaluationLimit: 2000)
        #expect(steady.stepped == ["dining-table-1"], "\(steady.unsteady)")
        #expect(steady.unsteady.isEmpty)
        let before = try #require(layout.item("dining-table-1")).position
        let after = try #require(steady.layout.item("dining-table-1")).position
        #expect(before.distance(to: after) <= HillClimb.steadyReach + 1e-9)
        #expect(!climber.fragile(steady.layout, score: steady.report.softScore, items: layout.items.map(\.id)).0)
        #expect(steady.report.isValid)
        // The step goes to the side of the corner where the sweep still misses it (0.9313 in the re-review's case),
        // not the side where `diningClearance` falls to 0 (0.8313).
        #expect(steady.report.softScore >= report.softScore - 1e-9, "\(report.softScore) → \(steady.report.softScore)")
    }

    /// A nightstand half a millimeter inside a gap limit whose ideal and acceptable ranges meet (a step made for the
    /// test) is stepped toward the bed, where the score holds, not away from it, where it falls (the re-review's
    /// second case: 0.9073 against 0.8657).
    @Test(.enabled(if: SolverFixtures.isOptimized))
    func aNightstandOnAStepIsSteppedToTheBetterSide() throws {
        var constants = RuleConstants.standard
        constants.nightstandGapAcceptable = constants.nightstandGapIdeal
        let room = try PreparedRoom(try fixtureCatalog.room("bedroom-rect"), constants: constants)
        var layout = try fixtureCatalog.layout(room: "bedroom-rect", variant: "good")
        // nightstand-2, 0.5 m wide along z, carries table-lamp-2, and stands past the bed's far long side (z 2.89 since
        // Task 6b moved the bed 0.15 m toward the window).
        let bedSide = try #require(layout.item("bed-1")).footprint.corners.map(\.z).max() ?? 0
        for index in layout.items.indices where ["nightstand-2", "table-lamp-2"].contains(layout.items[index].id) {
            layout.items[index].position.z = bedSide + 0.0495 + 0.25
        }
        let items = layout.items.map { item in
            S.item(
                item.id, item.kind, zone: "zone", width: item.size.width...item.size.width,
                depth: item.size.depth...item.size.depth, height: item.size.height...item.size.height, mount: item.mount
            )
        }
        let search = SolverSearch(
            intent: S.intent(items, []), kept: [], room: room, options: S.small, workers: 3,
            provenance: LayoutProvenance(path: .intent, createdAt: S.date))
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .scores)
        let climber = HillClimb(search: search)
        #expect(climber.fragile(layout, score: report.softScore, items: ["nightstand-2"]).0)
        let steady = climber.steady(
            layout, report: report, items: ["nightstand-2"], recheck: ["nightstand-2"], evaluationLimit: 2000)
        #expect(steady.stepped == ["nightstand-2"], "\(steady.unsteady)")
        #expect(steady.report.softScore >= report.softScore - 1e-9, "\(report.softScore) → \(steady.report.softScore)")
        let bed = try #require(layout.item("bed-1")).footprint.shape
        let gap = try #require(steady.layout.item("nightstand-2")).footprint.shape.distance(to: bed)
        #expect(gap < 0.0495, "\(gap)")
    }

    /// One of `leftGains` as a layout, with its full report and a search over its intent.
    static func leftGainLayout(_ index: Int) throws -> (Layout, RuleReport, SolverSearch) {
        let (name, _, rows) = leftGains[index]
        let input = try SolverFixtures.input(name, options: SolverOptions(workers: 3))
        let byID = Dictionary(uniqueKeysWithValues: input.intent.items.map { ($0.id, $0) })
        let items = try rows.map { row -> PlacedItem in
            let intent = try #require(byID[row.0], "\(row.0)")
            return PlacedItem(
                id: row.0, kind: intent.kind, name: row.0,
                size: ItemSize(width: row.4, depth: row.5, height: row.6), position: Vec2(x: row.1, z: row.2),
                yawDegrees: row.3, elevation: row.7, mount: intent.mount, placedBy: .solver, zoneID: intent.zoneID)
        }
        let search = SolverSearch(
            intent: input.intent, kept: input.keptItems, room: input.room, options: input.options, workers: 3,
            provenance: LayoutProvenance(path: .intent, createdAt: SolverFixtures.date))
        let layout = search.layout(input.keptItems + items)
        return (layout, RuleCatalog.standard.evaluate(prepared: input.room, layout: layout, mode: .full), search)
    }

    @Test(arguments: SolverFixtures.names)
    func everyReturnedLayoutIsHardValid(intent name: String) async throws {
        let solved = try await S.solved(name)
        #expect(!solved.output.layouts.isEmpty, "\(solved.output)")
        for scored in solved.output.layouts {
            #expect(scored.report.isValid)
            let report = RuleCatalog.standard.evaluate(prepared: solved.room, layout: scored.layout, mode: .full)
            #expect(report == scored.report, "\(scored.layout.id): the stored report is not the layout's")
        }
    }

    @Test(arguments: SolverFixtures.names)
    func everyReturnedLayoutValidates(intent name: String) async throws {
        let solved = try await S.solved(name)
        let keptIDs = Set(solved.kept.map(\.id))
        for scored in solved.output.layouts {
            _ = try scored.layout.validated(in: solved.room.room)
            #expect(
                scored.layout.provenance == LayoutProvenance(path: .intent, model: "hand-written", createdAt: S.date))
            for item in scored.layout.items where !keptIDs.contains(item.id) {
                #expect(item.placedBy == .solver, "\(item.id)")
            }
        }
    }

    @Test(arguments: SolverFixtures.names)
    func everyReturnedLayoutKeepsItsHardRelations(intent name: String) async throws {
        let solved = try await S.solved(name)
        for scored in solved.output.layouts {
            for (index, relationship) in solved.intent.relationships.enumerated() {
                let check = RelationGeometry.check(
                    relationship, in: scored.layout, room: solved.room, directions: solved.room.directions,
                    constants: .standard)
                let namesDropped = relationship.itemIDs.contains(where: scored.droppedItemIDs.contains)
                #expect(
                    check.status == .holds || (check.status == .pending && namesDropped),
                    "\(name) \(scored.layout.id) relation \(index): \(check.reason ?? "pending")")
            }
        }
    }

    @Test(arguments: SolverFixtures.names)
    func everyReturnedYawIsAnAllowedDirection(intent name: String) async throws {
        let solved = try await S.solved(name)
        let keptIDs = Set(solved.kept.map(\.id))
        let yaws = solved.room.directions.yaws
        for scored in solved.output.layouts {
            for item in scored.layout.items where !keptIDs.contains(item.id) {
                #expect(yaws.contains { abs($0 - item.yawDegrees) < 1e-6 }, "\(item.id) at \(item.yawDegrees)°")
            }
        }
    }

    @Test(arguments: SolverFixtures.names)
    func keptAndLockedItemsNeverMove(intent name: String) async throws {
        let solved = try await S.solved(name)
        for scored in solved.output.layouts {
            for kept in solved.kept {
                #expect(scored.layout.item(kept.id) == kept, "\(kept.id) changed in \(scored.layout.id)")
            }
        }
    }

    @Test(arguments: SolverFixtures.names)
    func returnedLayoutsDifferByTheMinimum(intent name: String) async throws {
        let solved = try await S.solved(name)
        let layouts = solved.output.layouts
        let anchors = Set(solved.intent.items.filter(\.isAnchor).map(\.id))
        for i in layouts.indices {
            for j in layouts.indices where j > i {
                let difference = Diversity.difference(
                    layouts[i].layout, layouts[j].layout, room: solved.room, anchorIDs: anchors)
                #expect(difference >= S.options.minimumDifference, "\(i) and \(j): \(difference)")
            }
        }
        if layouts.count < S.options.count {
            #expect(solved.output.notes.contains { $0.contains("of the \(S.options.count) asked for") })
        }
    }

    /// For every solver-placed item of every returned layout, moving it 1 mm along x and along z and turning it 0.1°
    /// either way changes the layout's soft score by at most 0.02: no gain is a reading that jumps under a small move.
    /// A layout the solver could not make steady says so (`unsteadyItemIDs`) and ranks after every steady one.
    @Test(arguments: SolverFixtures.names)
    func hillClimbGainsSurviveAWiggle(intent name: String) async throws {
        let solved = try await S.solved(name)
        let keptIDs = Set(solved.kept.map(\.id))
        let steady = solved.output.layouts.map(\.unsteadyItemIDs.isEmpty)
        #expect(steady == steady.sorted { $0 && !$1 }, "\(name): an unsteady layout ranks before a steady one")
        for scored in solved.output.layouts where scored.unsteadyItemIDs.isEmpty {
            for id in scored.layout.items.map(\.id) where !keptIDs.contains(id) {
                let index = try #require(scored.layout.items.firstIndex { $0.id == id })
                let wiggles: [(Vec2, Double)] = [
                    (Vec2(x: 0.001, z: 0), 0), (Vec2(x: -0.001, z: 0), 0), (Vec2(x: 0, z: 0.001), 0),
                    (Vec2(x: 0, z: -0.001), 0), (Vec2(x: 0, z: 0), 0.1), (Vec2(x: 0, z: 0), -0.1),
                ]
                // Written out here rather than read from `HillClimb.wiggles`, so the test states the requirement.
                for (offset, turn) in wiggles {
                    var layout = scored.layout
                    layout.items[index].position = layout.items[index].position + offset
                    layout.items[index].yawDegrees = Angle.normalized(layout.items[index].yawDegrees + turn)
                    let report = RuleCatalog.standard.evaluate(prepared: solved.room, layout: layout, mode: .scores)
                    let change = abs(report.softScore - scored.report.softScore)
                    #expect(change <= 0.02, "\(name) \(id) moved \(offset) turned \(turn)°: \(change)")
                }
            }
        }
    }
}

/// The solver's search, repair, refinement and choice on made-up intents.
struct LayoutSolverTests {
    private typealias S = SolverFixtures
    private typealias F = RelationFixtures

    @Test func preferencesBreakTies() {
        let keys: [LayoutSolver.RankKey] = [
            .init(hardFailures: 0, score: 0.900, preferences: 1),
            .init(hardFailures: 0, score: 0.897, preferences: 3),
            .init(hardFailures: 0, score: 0.880, preferences: 5),
            .init(hardFailures: 1, score: 0.990, preferences: 9),
        ]
        // 0.897 is within 0.005 of 0.900 and meets more preferences; 0.880 is not; a hard failure ranks last.
        #expect(LayoutSolver.rank(keys, limit: 4) == [1, 0, 2, 3])
        #expect(LayoutSolver.rank(keys, limit: 2) == [1, 0])
        let tied: [LayoutSolver.RankKey] = [
            .init(hardFailures: 0, score: 0.9, preferences: 2), .init(hardFailures: 0, score: 0.9, preferences: 2),
        ]
        #expect(LayoutSolver.rank(tied, limit: 2) == [0, 1])
    }

    @Test func anchorsComeAfterWhatTheyFace() throws {
        let (_, intent, kept) = try IntentFixtures.load("living-rect--family-movie-nights")
        let order = SolverPlacementOrder.order(intent, kept: kept).map(\.id)
        // The sofa faces the TV, which stands on its stand: both come first. The rug waits for what stands on it.
        #expect(Array(order.prefix(3)) == ["tv-stand-1", "tv-1", "sofa-1"], "\(order)")
        #expect(order.firstIndex(of: "rug-1")! > order.firstIndex(of: "coffee-table-1")!)
        let (_, party, _) = try IntentFixtures.load("living-dining-open--dinner-party-hosts")
        // The sofa faces the coffee table that stands in front of it: the anchor goes first.
        #expect(SolverPlacementOrder.order(party, kept: []).first?.id == "sofa-1")
    }

    @Test func sameSeedSameOutput() throws {
        let first = try SolverRun(input: S.input("office-small--video-calls", options: S.small)).run()
        let second = try SolverRun(input: S.input("office-small--video-calls", options: S.small)).run()
        #expect(!first.layouts.isEmpty)
        #expect(try ContractCoding.encoder.encode(first) == ContractCoding.encoder.encode(second))
    }

    @Test func outputDoesNotDependOnWorkerCount() throws {
        var one = S.small
        one.workers = 1
        var eight = S.small
        eight.workers = 8
        let first = try SolverRun(input: S.input("office-small--video-calls", options: one)).run()
        let second = try SolverRun(input: S.input("office-small--video-calls", options: eight)).run()
        #expect(!first.layouts.isEmpty)
        #expect(try ContractCoding.encoder.encode(first) == ContractCoding.encoder.encode(second))
    }

    /// The seed drives the proposer's floor samples and the climb's draws. The climb ends at a local optimum it finds
    /// by judging every move, which a fixture intent in a small room reaches from any seed; an item placed only by
    /// `inRoom`, from seeded floor points, shows the seed at work.
    @Test func differentSeedsCanDiffer() throws {
        let intent = S.intent(
            [S.item("table-1", .coffeeTable, anchor: true), S.item("plant-1", .plant)],
            [.inRoom(item: "table-1"), .inRoom(item: "plant-1")])
        let room = try fixtureCatalog.room("living-rect")
        let outputs = try [1, 2, 3].map { seed in try S.solve(intent, in: room, seed: UInt64(seed)) }
        let encoded = try outputs.map { try ContractCoding.encoder.encode($0.layouts.map(\.layout)) }
        #expect(Set(encoded).count > 1)
        for output in outputs { #expect(!output.layouts.isEmpty) }
    }

    enum Unsatisfiable: String, CaseIterable, Sendable {
        case sofaWiderThanAnyWall
        case bedAndNightstandsWiderThanTheRoom
        case relationNamingAMissingItem
        case cornerTakenByDoorsEverywhere
    }

    @Test(arguments: Unsatisfiable.allCases)
    func unsatisfiableIntentReportsWhatFailed(_ variation: Unsatisfiable) throws {
        let output: SolverOutput
        switch variation {
        case .sofaWiderThanAnyWall:
            let intent = S.intent(
                [S.item("sofa-1", .sofa, width: 9.0...9.5, anchor: true)], [.againstWall(item: "sofa-1", wallID: nil)])
            output = try S.solve(intent, in: fixtureCatalog.room("living-rect"))
            #expect(output.unplaced.map(\.itemID) == ["sofa-1"], "\(output)")
            #expect(output.unplaced.first?.reason.contains("No pose for sofa-1") == true, "\(output)")
        case .bedAndNightstandsWiderThanTheRoom:
            let intent = S.intent(
                [
                    S.item("bed-1", .bed, zone: "sleep", width: 3.3...3.4, depth: 2.0...2.1, anchor: true),
                    S.item("nightstand-1", .nightstand, zone: "sleep", width: 0.5...0.6),
                    S.item("nightstand-2", .nightstand, zone: "sleep", width: 0.5...0.6),
                ],
                [
                    .againstWall(item: "bed-1", wallID: nil),
                    .flanking(items: ["nightstand-1", "nightstand-2"], target: .item(id: "bed-1")),
                ], zones: [ZoneIntent(id: "sleep", purpose: .sleeping)])
            output = try S.solve(intent, in: fixtureCatalog.room("bedroom-rect"))
            let unplaced = try #require(output.unplaced.first, "\(output)")
            #expect(["bed-1", "nightstand-1", "nightstand-2"].contains(unplaced.itemID))
            #expect(unplaced.reason.contains("No pose for \(unplaced.itemID)"), "\(unplaced.reason)")
        case .relationNamingAMissingItem:
            let intent = S.intent(
                [S.item("sofa-1", .sofa, anchor: true)],
                [
                    .againstWall(item: "sofa-1", wallID: nil),
                    .faces(item: "sofa-1", target: .item(id: "tv-9"), distanceRange: nil),
                ])
            output = try S.solve(intent, in: fixtureCatalog.room("living-rect"))
            #expect(output.failedRelationships.map(\.index) == [1], "\(output)")
            #expect(output.intentProblems.contains { $0.contains("/relationships/1") }, "\(output.intentProblems)")
            #expect(output.evaluations == 0)
        case .cornerTakenByDoorsEverywhere:
            var room = try fixtureCatalog.room("office-small")
            let door = try #require(room.openings.first { $0.kind == .door })
            room.openings = room.walls.enumerated().map { index, wall in
                var opening = door
                opening.id = "door-\(index + 1)"
                opening.wallID = wall.id
                opening.offset = 0.05
                return opening
            }
            room.fixedFeatures = []
            let intent = S.intent(
                [S.item("chair-1", .armchair, anchor: true)], [.inCorner(item: "chair-1", wallIDs: nil)])
            output = try S.solve(intent, in: room)
            #expect(output.unplaced.map(\.itemID) == ["chair-1"], "\(output)")
            #expect(output.unplaced.first?.reason.contains("No pose for chair-1") == true, "\(output)")
        }
        #expect(output.layouts.isEmpty)
        #expect(output.roomProblem == nil)
    }

    @Test func doorlessRoomReturnsNoLayoutAndSaysWhy() throws {
        var room = try fixtureCatalog.room("living-rect")
        room.openings.removeAll { $0.kind == .door || $0.kind == .passage }
        let intent = S.intent(
            [S.item("sofa-1", .sofa, anchor: true)], [.againstWall(item: "sofa-1", wallID: nil)])
        let output = try S.solve(intent, in: room)
        #expect(output.layouts.isEmpty)
        #expect(output.roomProblem?.contains("no door or passage") == true, "\(output)")
        #expect(output.evaluations == 0)
    }

    /// An optional table in the middle of a small room leaves no wall deep enough for the required desk; the search
    /// runs again with the optional item last, and drops it.
    @Test func optionalItemsAreDroppedToMakeRoom() throws {
        let intent = S.intent(
            [
                S.item("table-1", .diningTable, width: 1.8...1.8, depth: 2.1...2.1, required: false, anchor: true),
                S.item("desk-1", .desk, width: 1.0...1.2, depth: 0.7...0.75),
            ],
            [.inRoom(item: "table-1"), .againstWall(item: "desk-1", wallID: nil)],
            zones: [ZoneIntent(id: "zone", purpose: .work)])
        let output = try S.solve(intent, in: fixtureCatalog.room("office-small"))
        let best = try #require(output.layouts.first, "\(output)")
        #expect(best.report.isValid)
        #expect(best.droppedItemIDs == ["table-1"])
        #expect(best.layout.item("desk-1") != nil)
        #expect(best.layout.item("table-1") == nil)
        #expect(output.unplaced.map(\.itemID) == ["table-1"], "\(output)")
    }

    @Test(arguments: [24, 40, 120])
    func evaluationBudgetIsRespected(budget: Int) throws {
        var options = S.small
        options.evaluationBudget = budget
        let output = try SolverRun(input: S.input("office-small--video-calls", options: options)).run()
        #expect(output.evaluations <= budget, "\(output.evaluations)")
        // Complete layouts the budget could not judge are counted and said.
        #expect(
            (output.unjudgedCompleteLayouts > 0) == output.notes.contains { $0.contains("dropped unjudged") },
            "\(output.unjudgedCompleteLayouts) \(output.notes)")
        print("budget \(budget): unjudged \(output.unjudgedCompleteLayouts), \(output.evaluations) evaluations")
    }

    /// A complete layout with a sofa through a wall is repaired and returned with its log; one repair rejects (a locked
    /// chair in the door's swing) is discarded with the reason.
    @Test func invalidStatesAreRepairedBeforeTheyAreDiscarded() throws {
        let room = try PreparedRoom(try fixtureCatalog.room("living-rect"))
        func search(for layout: Layout, kept: [PlacedItem] = []) -> SolverSearch {
            let keptIDs = Set(kept.map(\.id))
            let items = layout.items.filter { !keptIDs.contains($0.id) }.map { item in
                S.item(
                    item.id, item.kind, zone: "zone", width: item.size.width...item.size.width,
                    depth: item.size.depth...item.size.depth, height: item.size.height...item.size.height,
                    mount: item.mount)
            }
            let intent = S.intent(items, [])
            return SolverSearch(
                intent: intent, kept: kept, room: room, options: S.small, workers: 2,
                provenance: LayoutProvenance(path: .intent, createdAt: S.date))
        }
        let broken = try fixtureCatalog.layout(room: "living-rect", variant: "sofa-through-wall")
        #expect(!RuleCatalog.standard.evaluate(prepared: room, layout: broken).isValid)
        let repairable = search(for: broken)
        var budget = EvaluationBudget(total: 100)
        let state = BeamState(items: broken.items, dropped: [], hardFailures: 1, score: 0, preferences: 0)
        let finished = repairable.finish([state], wanted: 3, budget: &budget)
        let candidate = try #require(finished.candidates.first, "\(finished.rejections)")
        #expect(candidate.report.isValid)
        #expect(candidate.repairLog.contains { $0.itemID == "sofa-1" && $0.action == .shifted })
        // The judging of the complete layout, and the repair charged the evaluations it made.
        #expect(budget.used > 2)

        // With the budget spent, the complete layouts left over are counted, not judged.
        var spent = EvaluationBudget(total: 1)
        let good = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let states = [good, good].map {
            BeamState(items: $0.items, dropped: [], hardFailures: 0, score: 0, preferences: 0)
        }
        let short = search(for: good).finish(states, wanted: 0, budget: &spent)
        #expect(short.unjudged == 1)
        #expect(spent.used == 1)

        let swing = try fixtureCatalog.layout(room: "living-rect", variant: "chair-in-door-swing")
        var chair = try #require(swing.item("armchair-1"))
        chair.locked = true
        chair.placedBy = .user
        let rejecting = search(for: swing, kept: [chair])
        let rejected = rejecting.finish(
            [
                BeamState(
                    items: swing.items.filter { $0.id != "armchair-1" } + [chair], dropped: [], hardFailures: 1,
                    score: 0, preferences: 0)
            ], wanted: 3, budget: &budget)
        #expect(rejected.candidates.isEmpty)
        #expect(rejected.rejections.contains { $0.contains("lockedItem") }, "\(rejected.rejections)")
    }

    /// The repairs of complete layouts share what is left of the budget as their caps, so `finish` never spends more
    /// than its budget, and a repair the cap stops is rejected with `evaluationBudget` (the controller's ruling on fix
    /// round 3's M1).
    @Test func repairsInsideTheSearchStayWithinTheBudget() throws {
        let room = try PreparedRoom(try fixtureCatalog.room("living-rect"))
        let broken = try fixtureCatalog.layout(room: "living-rect", variant: "table-overlaps-sofa")
        let items = broken.items.map { item in
            S.item(
                item.id, item.kind, zone: "zone", width: item.size.width...item.size.width,
                depth: item.size.depth...item.size.depth, height: item.size.height...item.size.height,
                mount: item.mount)
        }
        let search = SolverSearch(
            intent: S.intent(items, []), kept: [], room: room, options: S.small, workers: 2,
            provenance: LayoutProvenance(path: .intent, createdAt: S.date))
        #expect(LayoutRepairer.repairCounting(broken, in: room).evaluations > 41)
        let state = BeamState(items: broken.items, dropped: [], hardFailures: 1, score: 0, preferences: 0)
        // The final reports of the layouts refined later, at most `wanted` (3), are kept back from the repairs (the
        // Task 12 fix round 3 re-review's M1): the two complete layouts are judged, and the repairs share what is left
        // after the 3, so the search stays within its budget once the final reports are charged.
        for total in [20, 41] {
            var budget = EvaluationBudget(total: total)
            let finished = search.finish([state, state], wanted: 3, budget: &budget)
            #expect(budget.used <= total - 3, "\(total): \(budget.used) used")
            #expect(finished.candidates.isEmpty)
            #expect(
                finished.rejections.contains { $0.contains("evaluationBudget") }, "\(total): \(finished.rejections)")
        }
        // With no more than the final reports left after judging, no repair is started; and the judging itself leaves
        // them, dropping the complete layouts it cannot judge.
        var budget = EvaluationBudget(total: 5)
        let finished = search.finish([state, state], wanted: 3, budget: &budget)
        #expect(budget.used == 2)
        #expect(finished.candidates.isEmpty && finished.rejections.isEmpty, "\(finished.rejections)")
        var tight = EvaluationBudget(total: 4)
        let dropped = search.finish([state, state], wanted: 3, budget: &tight)
        #expect(tight.used == 1)
        #expect(dropped.unjudged == 1)
    }

    @Test func hillClimbNeverLowersTheScoreOrBreaksValidity() throws {
        var options = S.small
        options.hillClimbSteps = 0
        let input = try S.input("office-small--video-calls", options: options)
        let start = try #require(SolverRun(input: input).run().layouts.first)
        let search = SolverSearch(
            intent: input.intent, kept: input.keptItems, room: input.room, options: options, workers: 1,
            provenance: start.layout.provenance)
        var generator = SeededGenerator(seed: 5)
        let climb = HillClimb(search: search).climb(
            start.layout, report: start.report, steps: 60, evaluationLimit: 200, generator: &generator)
        #expect(climb.evaluations <= 200)
        #expect(climb.report.isValid)
        #expect(climb.report.softScore >= start.report.softScore)
        #expect(!HillClimb.worsensSaturated(before: start.report, after: climb.report))
        #expect(search.brokenRelation(in: climb.layout) == nil)
        let report = RuleCatalog.standard.evaluate(prepared: input.room, layout: climb.layout, mode: .scores)
        #expect(report == climb.report)
        if climb.moved.isEmpty { #expect(climb.layout == start.layout) }
    }

    @Test func aSaturatedFindingMayNotBePushedFurtherOut() {
        func report(_ value: Double, score: Double) -> RuleReport {
            let measurement = RuleMeasurement(
                key: "centers", name: "distance", value: value, unit: .meters, ideal: 1.2...2.4, acceptable: 0.9...3.0)
            let finding = RuleFinding(
                ruleID: "conversationDistance", status: score > 0 ? .pass : .fail, severity: .soft(weight: 1),
                itemIDs: ["sofa-1", "armchair-1"], measurements: [measurement], score: score, message: "")
            return RuleReport(findings: [finding], isValid: true, hardFailureCount: 0, softScore: score, summaries: [])
        }
        #expect(HillClimb.worsensSaturated(before: report(3.2, score: 0), after: report(3.3, score: 0)))
        #expect(!HillClimb.worsensSaturated(before: report(3.2, score: 0), after: report(3.1, score: 0)))
        #expect(!HillClimb.worsensSaturated(before: report(2.9, score: 0.1), after: report(3.3, score: 0)))
    }

    /// A saturated `seatingFacesFocal` finding whose angle is far out does not hide an offset that grows.
    @Test func eachSaturatedMeasurementIsComparedWithItself() {
        func report(angle: Double, offset: Double) -> RuleReport {
            let finding = RuleFinding(
                ruleID: "seatingFacesFocal", status: .fail, severity: .soft(weight: 1), itemIDs: ["sofa-1"],
                measurements: [
                    RuleMeasurement(
                        key: "angle", name: "angle", value: angle, unit: .degrees, ideal: 0...15, acceptable: 0...30),
                    RuleMeasurement(
                        key: "offset", name: "offset", value: offset, unit: .meters, ideal: 0...0.3,
                        acceptable: 0...0.6),
                ], score: 0, message: "")
            return RuleReport(findings: [finding], isValid: true, hardFailureCount: 0, softScore: 0.5, summaries: [])
        }
        #expect(
            HillClimb.worsensSaturated(before: report(angle: 40, offset: 0.9), after: report(angle: 39, offset: 1.1)))
        #expect(
            !HillClimb.worsensSaturated(before: report(angle: 40, offset: 0.9), after: report(angle: 39, offset: 0.8)))
    }

    /// Each pair is swapped once, and two items of one kind and size never: that swap only exchanges their IDs.
    @Test func swapsAreJudgedOnceAndNeverBetweenTwins() throws {
        let room = try PreparedRoom(try fixtureCatalog.room("living-rect"))
        let chairs = [
            F.item("chair-1", .armchair, width: 0.8, depth: 0.8, x: 1, z: 2),
            F.item("chair-2", .armchair, width: 0.8, depth: 0.8, x: 2.5, z: 2),
            F.item("chair-3", .armchair, width: 0.9, depth: 0.9, x: 2, z: 3.5),
        ]
        let items = chairs.map { S.item($0.id, .armchair, width: $0.size.width...$0.size.width) }
        let search = SolverSearch(
            intent: S.intent(items, []), kept: [], room: room, options: S.small, workers: 1,
            provenance: LayoutProvenance(path: .intent, createdAt: S.date))
        let layout = F.layout(room.room, chairs)
        let climber = HillClimb(search: search)
        func swaps(_ id: String) -> [String] {
            climber.moves(for: layout.item(id)!, in: layout, supports: [:]).compactMap { move in
                if case .swap(let a, let b) = move { return "\(a)-\(b)" }
                return nil
            }
        }
        #expect(swaps("chair-1") == ["chair-1-chair-3"])
        #expect(swaps("chair-2") == ["chair-2-chair-3"])
        #expect(swaps("chair-3").isEmpty)
    }

    @Test func diversityChoosesTheBestThenTheDifferent() throws {
        let room = try PreparedRoom(try fixtureCatalog.room("living-rect"))
        func scored(_ x: Double, _ score: Double) -> ScoredLayout {
            let layout = F.layout(room.room, [F.item("chair-1", .armchair, width: 0.8, depth: 0.8, x: x, z: 2)])
            let report = RuleReport(findings: [], isValid: true, hardFailureCount: 0, softScore: score, summaries: [])
            return ScoredLayout(
                layout: layout, report: report, repairLog: [], droppedItemIDs: [], preferencesMet: 0,
                preferencesTotal: 0)
        }
        let layouts = [scored(1.0, 0.9), scored(1.2, 0.89), scored(2.0, 0.8), scored(3.0, 0.7)]
        let chosen = Diversity.choose(layouts, count: 3, minimumDifference: 0.5)
        #expect(chosen.map { $0.layout.items[0].position.x } == [1.0, 2.0, 3.0])
        #expect(Diversity.choose(layouts, count: 3, minimumDifference: 5).count == 1)
        // An anchor against another wall adds 1 m.
        let left = F.layout(room.room, [F.item("sofa-1", .sofa, width: 2, depth: 0.9, x: 0.47, z: 2.4, yaw: 90)])
        let right = F.layout(room.room, [F.item("sofa-1", .sofa, width: 2, depth: 0.9, x: 0.6, z: 2.4, yaw: 90)])
        let apart = Diversity.difference(left, right, room: room, anchorIDs: ["sofa-1"])
        #expect(abs(apart - 1.13) < 1e-9, "\(apart)")
        #expect(abs(Diversity.difference(left, right) - 0.13) < 1e-9)
    }

    /// A sofa against a room's 45° wall, and a sofa facing the fireplace across `living-l-shaped`'s inside corner. The
    /// bay room's own 45° walls are 0.85 m long, shorter than any sofa, so the first room is a made-up one with a 4.2 m
    /// wall at 45° (a sofa 0.9 m deep against a wall whose neighbors turn 135° has the wall's length less 1.8 m).
    @Test func solvesInABayRoomAndAnLShapedRoom() throws {
        let bay = makeRoom(
            outline: [Vec2(x: 0, z: 0), Vec2(x: 0, z: 3), Vec2(x: 3, z: 6), Vec2(x: 7, z: 6), Vec2(x: 7, z: 0)],
            openings: [
                Opening(
                    id: "door-1", kind: .door, wallID: "wall-5", offset: 0.5, width: 0.91, sillHeight: 0, height: 2.03,
                    swing: DoorSwing(style: .hinged, hinge: .nearStart, direction: .inward))
            ])
        let angled = S.intent(
            [S.item("sofa-1", .sofa, width: 1.8...2.0, anchor: true)], [.againstWall(item: "sofa-1", wallID: "wall-2")])
        let bayOutput = try S.solve(angled, in: bay)
        let sofa = try #require(bayOutput.layouts.first?.layout.item("sofa-1"), "\(bayOutput)")
        let prepared = try PreparedRoom(bay)
        let wall = try #require(prepared.room.walls.first { $0.id == "wall-2" })
        #expect(RoomDirections.isAgainst(sofa, wall, constants: .standard), "\(sofa)")
        #expect(bayOutput.layouts.allSatisfy { $0.report.isValid })

        let lShaped = try fixtureCatalog.room("living-l-shaped")
        let hearth = S.intent(
            [
                S.item("sofa-1", .sofa, zone: "conversation", width: 1.8...2.0, anchor: true),
                S.item("coffee-table-1", .coffeeTable, zone: "conversation"),
            ],
            [
                .facesFocalPoint(item: "sofa-1", distanceRange: nil),
                .inFrontOf(item: "coffee-table-1", target: .item(id: "sofa-1"), gapRange: nil),
            ], zones: [ZoneIntent(id: "conversation", purpose: .conversation, focalPoint: .feature(id: "fireplace-1"))])
        let lOutput = try S.solve(hearth, in: lShaped)
        let best = try #require(lOutput.layouts.first, "\(lOutput)")
        #expect(best.report.isValid)
        let facing = best.report.findings.filter { $0.ruleID == "seatingFacesFocal" && $0.itemIDs.contains("sofa-1") }
        #expect(!facing.isEmpty && facing.allSatisfy { $0.status == .pass }, "\(facing)")
    }
}
