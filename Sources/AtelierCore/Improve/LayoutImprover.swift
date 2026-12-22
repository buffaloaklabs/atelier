import Foundation

/// How hard `LayoutImprover` searches.
public struct ImproveOptions: Sendable, Equatable {
    /// The seed of the climb's random draws: the same seed, layout, room and profile give the same result.
    public var seed: UInt64
    /// The most rule evaluations the climb makes, moves and wiggles together, and the repair before it when the layout
    /// is invalid. 600 finishes in about a second on `living-rect` in a release build with two workers. Source:
    /// interpretation (decision 271).
    public var evaluationBudget: Int
    /// How many random moves the climb draws before it judges every move of every item at once
    /// (`SolverOptions.hillClimbSteps`).
    public var steps: Int
    /// How many evaluations run at once; the result never depends on it.
    public var workers: Int

    public init(seed: UInt64 = 1, evaluationBudget: Int = 600, steps: Int = 200, workers: Int = 2) {
        self.seed = seed
        self.evaluationBudget = evaluationBudget
        self.steps = steps
        self.workers = workers
    }

    public static let standard = ImproveOptions()
}

/// What `LayoutImprover` proposes: a hard-valid layout with a higher soft score than the one it started from.
public struct Improvement: Sendable, Equatable {
    /// One item the improvement moved or turned.
    public struct Move: Sendable, Equatable {
        public var itemID: String
        public var from: Vec2
        public var to: Vec2
        public var yawFrom: Double
        public var yawTo: Double

        public init(itemID: String, from: Vec2, to: Vec2, yawFrom: Double, yawTo: Double) {
            self.itemID = itemID
            self.from = from
            self.to = to
            self.yawFrom = yawFrom
            self.yawTo = yawTo
        }

        public var offset: Vec2 { to - from }
        public var isTurned: Bool { abs(Angle.normalized(yawTo - yawFrom)) > 1e-6 }
    }

    /// The improved layout, which passes every hard rule.
    public var layout: Layout
    /// Its full report under the profile.
    public var report: RuleReport
    /// The input's full report under the profile.
    public var reportBefore: RuleReport
    /// Every item moved or turned, from where it stood in the input, in layout order.
    public var moves: [Move]
    /// Whether the input was invalid and repaired first.
    public var repaired: Bool
    /// The rule evaluations made.
    public var evaluations: Int

    public init(
        layout: Layout, report: RuleReport, reportBefore: RuleReport, moves: [Move], repaired: Bool, evaluations: Int
    ) {
        self.layout = layout
        self.report = report
        self.reportBefore = reportBefore
        self.moves = moves
        self.repaired = repaired
        self.evaluations = evaluations
    }
}

/// Raises a layout's soft score by the solver's local search, for a layout a person placed (decision 271).
///
/// The layout is repaired first when it fails a hard rule (`LayoutRepairer`, under the profile, within the budget),
/// then refined by the solver's hill climb (`HillClimb`) from where it stands: 5 and 10 cm steps, turns to a
/// neighboring allowed direction and swaps of same-kind pieces, each kept only when the layout stays valid, the
/// objective (the soft score, less the profile's term under a profile) rises, no saturated finding is pushed further
/// out and the gain survives a wiggle. The layout has no design intent, so the climb keeps no relation. A locked item
/// never moves, and neither does an item that carries a locked rider, directly or through other riders, since a moved
/// support takes its riders with it; every other item may move. The result keeps the input's IDs, zones, style,
/// provenance and `ignoredFindings`. An ignored finding is out of the score, so no step is drawn to raise it, and a move
/// that makes one worse is refused (decision 1409).
public enum LayoutImprover {
    /// The improvement of `layout` in `prepared` under `profile`, or `nil` when repair rejects the layout, the climb
    /// finds no layout with a higher soft score, or the task is canceled. A result's soft score is always higher than
    /// the input's when the input is valid, and never lower than the repaired layout's when it is not; and so is the
    /// score without deferrals, which the studio shows, under a profile.
    ///
    /// Items standing in a closet are set aside: held as locked items are, so neither the repair nor the climb moves
    /// one and no move names one, and returned with their own `locked` (decision 1316).
    public static func improve(
        prepared: PreparedRoom, layout: Layout, profile: DesignProfile?, options: ImproveOptions = .standard
    ) -> Improvement? {
        let held = Set(ClosetRegions.closetItems(of: layout, in: prepared.room).map(\.id))
        guard !held.isEmpty else {
            return improveHolding(prepared: prepared, layout: layout, profile: profile, options: options)
        }
        var holding = layout
        for index in holding.items.indices where held.contains(holding.items[index].id) {
            holding.items[index].locked = true
        }
        guard var improvement = improveHolding(prepared: prepared, layout: holding, profile: profile, options: options)
        else { return nil }
        let locked = Dictionary(layout.items.map { ($0.id, $0.locked) }, uniquingKeysWith: { first, _ in first })
        for index in improvement.layout.items.indices {
            let id = improvement.layout.items[index].id
            if held.contains(id), let wasLocked = locked[id] { improvement.layout.items[index].locked = wasLocked }
        }
        return improvement
    }

    /// `improve(prepared:layout:profile:options:)` with every closet item already held.
    private static func improveHolding(
        prepared: PreparedRoom, layout: Layout, profile: DesignProfile?, options: ImproveOptions
    ) -> Improvement? {
        let before = RuleCatalog.standard.evaluate(prepared: prepared, layout: layout, mode: .full, profile: profile)
        var evaluations = 1
        var start = layout
        var startReport = before
        var repaired = false
        if !before.isValid {
            let repairOptions = RepairOptions(
                batchSize: options.workers, snapsRugs: profile?.allowsRugsOffDirections != true,
                extraYaws: profile?.allowsAngledFurniture == true)
            let (result, used) = LayoutRepairer.repairCounting(
                layout, in: prepared, options: repairOptions, evaluationCap: options.evaluationBudget / 2,
                profile: profile)
            evaluations += used
            guard let fixed = result.layout else { return nil }
            start = fixed
            startReport = RuleCatalog.standard.evaluate(
                prepared: prepared, layout: fixed, mode: .full, profile: profile)
            evaluations += 1
            repaired = true
        }
        // A caller that no longer wants the result (the studio, when the layout changed) stops it before the climb.
        if Task.isCancelled { return nil }
        let fixed = fixedItems(in: start, tolerance: prepared.constants.restingTolerance)
        let search = SolverSearch(
            intent: intent(of: start, fixed: fixed), kept: start.items.filter { fixed.contains($0.id) }, room: prepared,
            options: SolverOptions(hillClimbSteps: options.steps, workers: options.workers),
            workers: max(options.workers, 1), provenance: start.provenance, profile: profile)
        var generator = SeededGenerator(seed: options.seed)
        let climb = HillClimb(search: search).climb(
            start, report: startReport, steps: options.steps,
            evaluationLimit: max(options.evaluationBudget - evaluations - 1, 0), generator: &generator)
        evaluations += climb.evaluations
        if Task.isCancelled { return nil }
        let report = RuleCatalog.standard.evaluate(
            prepared: prepared, layout: climb.layout, mode: .full, profile: profile)
        evaluations += 1
        guard report.isValid else { return nil }
        // The score under the profile, and the one without deferrals that the studio shows, may each never fall.
        func shown(_ report: RuleReport) -> Double { report.softScoreWithoutDeferrals ?? report.softScore }
        if repaired {
            guard report.softScore >= startReport.softScore, shown(report) >= shown(startReport) else { return nil }
        } else {
            guard climb.layout != layout, report.softScore > before.softScore, shown(report) >= shown(before) else {
                return nil
            }
        }
        return Improvement(
            layout: climb.layout, report: report, reportBefore: before, moves: moves(from: layout, to: climb.layout),
            repaired: repaired, evaluations: evaluations)
    }

    /// The items the climb may not move: the locked ones, and every item that carries a locked rider, directly or
    /// through other riders (`RepairSession.stacks`, as repair holds them).
    static func fixedItems(in layout: Layout, tolerance: Double) -> Set<String> {
        let held = RepairSession.stacks(in: layout, tolerance: tolerance).heldBy.keys
        return Set(layout.items.filter(\.locked).map(\.id)).union(held)
    }

    /// A design intent of `layout`'s items other than `fixed`, at their own sizes, in their zones, with no relation:
    /// what the hill climb reads to know which items may move.
    static func intent(of layout: Layout, fixed: Set<String>) -> DesignIntent {
        let items = layout.items.filter { !fixed.contains($0.id) }.map { item in
            ItemIntent(
                id: item.id, kind: item.kind, zoneID: item.zoneID ?? "",
                widthRange: LengthRange(min: item.size.width, max: item.size.width),
                depthRange: LengthRange(min: item.size.depth, max: item.size.depth),
                heightRange: LengthRange(min: item.size.height, max: item.size.height), required: true,
                isAnchor: false, mount: item.mount)
        }
        return DesignIntent(zones: [], items: items, relationships: [], style: layout.style, rationale: "")
    }

    /// The items whose position or yaw differs between `before` and `after`, in `after`'s order.
    static func moves(from before: Layout, to after: Layout) -> [Improvement.Move] {
        after.items.compactMap { item in
            guard let earlier = before.item(item.id),
                earlier.position != item.position || earlier.yawDegrees != item.yawDegrees
            else { return nil }
            return Improvement.Move(
                itemID: item.id, from: earlier.position, to: item.position, yawFrom: earlier.yawDegrees,
                yawTo: item.yawDegrees)
        }
    }
}
