import Foundation

/// Clears a layout's hard failures by the nearest moves, and squares items turned a few degrees off the room's
/// directions, or rejects the layout and says why.
///
/// **What it returns.** The nearest layout that passes every hard rule, where nearer means fewer items moved, then less
/// total displacement, then less total rotation, then items earlier in the layout. It never moves or turns a `locked`
/// item (so never a kept one), never changes a size unless `RepairOptions.allowResize`, never returns a layout whose
/// soft score is below `softScoreFloor` × the input's, and never keeps a move that takes any soft finding from above 0
/// in the input to 0, whatever it names and whatever margin the floor leaves (the final review's I1: a coffee table
/// pushed flush against its sofa cleared a walkway within the floor of a low input). A kept repair lists every soft
/// finding it lowered (`RepairResult.softLosses`). When it cannot repair a layout it rejects it and names the rule, the
/// items and the reason.
///
/// **Ignored findings.** Every candidate carries the input's `ignoredFindings`, and every evaluation reads them, so a
/// hard failure the owner ignored is no failure and no item moves to clear it. A move that makes it worse brings it back
/// as a new failure, which turns the move down, and a move, settle or snap that makes an ignored soft finding worse is
/// refused (`IgnoredFindings.worsened`). The result keeps the ignores (decision 1409). With items in closets, each part
/// reads the ignores of its own region alone, and the joined layout keeps the input's list as it was (`ClosetRepair`).
///
/// **Order of work.**
/// 1. A room with no door or passage is rejected at once (`doorlessRoom`), since the rule engine reports an empty
///    layout valid there and every other layout invalid.
/// 2. Settling (decisions-log entry 196): each unlocked surface item that fails `surfaceSupported` is set on the top of
///    the floor or surface item under its center when that top lies within `RuleConstants.settleReach` (0.15 m) below or
///    above its elevation, judged as a clearing candidate is, and logged `shifted` with no displacement in plan.
/// 3. Snapping, when `RepairOptions.snap`: in item order, each unlocked item `alignment` judges (floor items other than
///    plants and floor lamps) is turned about its center onto the room's direction nearest the normal of the wall it
///    stands against, or else onto the nearest of the room's directions within `RoomDirections.snapTolerance`; a
///    coffee table turns with the sofa it serves. The turn is kept when no hard failure appears and the soft score
///    stays at or above the floor.
/// 4. Clearing, one hard failure at a time in catalog order (a failure is one rule's complaint about one item, pair,
///    opening or feature): candidate moves of the unlocked items it names, or for `passageConnectivity` of the unlocked
///    items nearest the blocked route's narrowest point on either side, are tried nearest first, on a 0.01 m grid out
///    to `maximumDisplacementPerItem` from where each item stood. The first that clears the failure, adds none, keeps
///    the soft score at or above the floor, and zeros no soft finding the input scored above 0 is taken. Moves: pull
///    inside the room until nothing is outside; push out of an overlap along the minimum translation until the two do
///    not penetrate at all; slide along the wall the item is against, both ways; step out of a door swing, approach
///    area or fireplace area across the zone's edges; for `passageConnectivity`, move across the route, away from its
///    narrowest point. Every one-item move is tried before any two-item move. An item that was against a wall stays
///    against it, and a pose already tried for an item is never tried again, so repair cannot oscillate.
/// 5. Candidates are judged in `.hardOnly` mode, the floor in `.scores` mode, and the result in `.full` mode.
public enum LayoutRepairer {
    /// Repairs a validated `layout` in the room `room` holds. Under `profile`, every evaluation reads it, so its
    /// deferrals apply to the floor, the screens and the result's report; the yaws snapping turns to are chosen by
    /// `options` (`snapsRugs`, `extraYaws`), which a caller sets from the same profile.
    ///
    /// A layout with items standing in closets (`ClosetRegions`) is repaired in parts (decision 1316): the room's items
    /// as today, and each closet whose items fail a hard rule as the small room `Closet.asRoom(in:)` builds, under the
    /// rules its items answer to; a part's rejection rejects the whole (`ClosetRepair`). No snap or clearing move takes
    /// an item from one region to another, so none puts a room item in an empty closet either.
    public static func repair(
        _ layout: Layout, in room: PreparedRoom, options: RepairOptions = .standard, profile: DesignProfile? = nil
    ) -> RepairResult {
        if let parts = ClosetRepair(layout: layout, prepared: room, options: options, profile: profile) {
            return parts.run(evaluationCap: nil, accepting: nil).result
        }
        var session = RepairSession(
            layout: layout, prepared: room, options: options, budgets: .standard, probe: nil, profile: profile,
            accepting: ClosetRepair.keepingRegions(of: layout, in: room.room, accepting: nil),
            keepsRegions: ClosetRepair.keepingRegions(of: layout, in: room.room, accepting: nil))
        return session.run()
    }

    /// `repair(_:in:options:)`, and how many rule evaluations it made (every mode counted as one), so a caller with an
    /// evaluation budget, such as the solver, can charge the repair what it cost. With `evaluationCap`, the repair makes
    /// at most that many (at least the one that judges the input): before each evaluation, or each candidate (which can
    /// take three), it stops when the cap would be passed, and rejects the layout with `evaluationBudget`.
    ///
    /// With `accepting`, a clearing or resizing candidate that would otherwise be taken is taken only when the
    /// predicate accepts the layout it makes; one it refuses is skipped and the next tried, and the evaluations that
    /// judged it count as made. The solver passes "no relation that held before the repair breaks", so a repair keeps a
    /// sofa on the wall point it is centered on and finds another move. `nil` changes nothing.
    public static func repairCounting(
        _ layout: Layout, in room: PreparedRoom, options: RepairOptions = .standard, evaluationCap: Int? = nil,
        profile: DesignProfile? = nil, accepting: (@Sendable (Layout) -> Bool)? = nil
    ) -> (result: RepairResult, evaluations: Int) {
        if let parts = ClosetRepair(layout: layout, prepared: room, options: options, profile: profile) {
            return parts.run(evaluationCap: evaluationCap, accepting: accepting)
        }
        var session = RepairSession(
            layout: layout, prepared: room, options: options, budgets: .standard, probe: nil,
            evaluationCap: evaluationCap, profile: profile,
            accepting: ClosetRepair.keepingRegions(of: layout, in: room.room, accepting: accepting),
            keepsRegions: ClosetRepair.keepingRegions(of: layout, in: room.room, accepting: nil))
        let result = session.run()
        return (result, session.evaluations.value)
    }

    /// `repair(_:in:options:)` with other `budgets`, calling `probe` with the items each candidate moves, before it is
    /// judged. For tests.
    static func repair(
        _ layout: Layout, in room: PreparedRoom, options: RepairOptions = .standard,
        budgets: RepairBudgets = .standard, probe: (([PlacedItem]) -> Void)? = nil
    ) -> RepairResult {
        var session = RepairSession(layout: layout, prepared: room, options: options, budgets: budgets, probe: probe)
        return session.run()
    }
}

/// How much work repair may spend on one hard failure, so a failure no move clears is rejected in bounded time.
/// Internal: tests lower them to keep rejections quick.
struct RepairBudgets: Sendable {
    /// The most one-item candidates judged before repair turns to two-item moves.
    var singles = 400
    /// The most targeted two-item candidates judged (the two sides of a walkway, and a second move for what a first
    /// bumped into), and again the most small moves of any two items.
    var pairs = 150
    /// How many of the nearest one-item moves that clear a failure but bump into another item get a second move for
    /// that item.
    var followUps = 5
    /// How many of each item's nearest one-item moves are combined with another item's for the small two-item moves.
    var combinationDepth = 20

    static let standard = RepairBudgets()
}

/// One hard failure: a rule's complaint about one item, one pair, or one item in one opening's or feature's zone.
struct RepairFailure: Sendable {
    var key: String
    var ruleID: RuleID
    /// The finding it comes from.
    var finding: RuleFinding
    /// Which finding of its rule it is, in report order.
    var findingIndex: Int
    /// The items the failure names.
    var itemIDs: [String]

    /// Every hard failure of `report`, in catalog order.
    static func all(in report: RuleReport) -> [RepairFailure] {
        var failures: [RepairFailure] = []
        var index: [RuleID: Int] = [:]
        for finding in report.findings where finding.severity == .hard {
            let position = index[finding.ruleID, default: 0]
            index[finding.ruleID] = position + 1
            guard finding.status == .fail else { continue }
            let rule = finding.ruleID.rawValue
            let zone = (finding.openingIDs + finding.featureIDs).joined(separator: ",")
            switch rule {
            case "doorSwingClear", "doorApproachClear", "fireplaceClear", "fixedFeatureClear":
                for item in finding.itemIDs {
                    failures.append(
                        RepairFailure(
                            key: "\(rule)|\(zone)|\(item)", ruleID: finding.ruleID, finding: finding,
                            findingIndex: position, itemIDs: [item]))
                }
            case "passageConnectivity":
                failures.append(
                    RepairFailure(
                        key: "\(rule)|\(finding.itemIDs.joined(separator: ","))", ruleID: finding.ruleID,
                        finding: finding, findingIndex: position, itemIDs: finding.itemIDs))
            default:
                failures.append(
                    RepairFailure(
                        key: "\(rule)|\(zone)|\(finding.itemIDs.joined(separator: ","))", ruleID: finding.ruleID,
                        finding: finding, findingIndex: position, itemIDs: finding.itemIDs))
            }
        }
        return failures
    }

    static func counts(_ failures: [RepairFailure]) -> [String: Int] {
        failures.reduce(into: [:]) { $0[$1.key, default: 0] += 1 }
    }
}

/// An item's pose, to the micrometer and microdegree, for remembering what was tried.
struct RepairPose: Hashable {
    var itemID: String
    var x: Int64
    var z: Int64
    var yaw: Int64
    var width: Int64
    var depth: Int64

    init(_ item: PlacedItem) {
        itemID = item.id
        x = Int64((item.position.x * 1e6).rounded())
        z = Int64((item.position.z * 1e6).rounded())
        yaw = Int64((item.yawDegrees * 1e6).rounded())
        width = Int64((item.size.width * 1e6).rounded())
        depth = Int64((item.size.depth * 1e6).rounded())
    }
}

/// A candidate: the items it changes, and how near the layout it makes is to the input.
struct RepairCandidate: Sendable {
    var items: [(index: Int, item: PlacedItem)]
    var itemsMoved: Int
    var displacement: Double
    var rotation: Double
    /// The layout indices of the items it changes, for the last tie-break.
    var order: [Int]
    /// Why each changed item moves: its rule and a phrase for the log.
    var reasons: [String: (ruleID: RuleID, phrase: String)]
    /// "item over piece" when the candidate leaves a wall-mounted item no longer over its piece; it is not judged.
    var strands: String? = nil

    static func nearer(_ a: RepairCandidate, _ b: RepairCandidate) -> Bool {
        if a.itemsMoved != b.itemsMoved { return a.itemsMoved < b.itemsMoved }
        if abs(a.displacement - b.displacement) > 1e-9 { return a.displacement < b.displacement }
        if abs(a.rotation - b.rotation) > 1e-9 { return a.rotation < b.rotation }
        return a.order.lexicographicallyPrecedes(b.order)
    }
}

/// One repair, from input to result.
struct RepairSession {
    let prepared: PreparedRoom
    let options: RepairOptions
    let original: Layout
    let directions: RoomDirections
    /// The rules every evaluation runs: the standard catalog, or a closet's rules when a closet's items are repaired
    /// as a small room (decision 1316).
    let catalog: RuleCatalog
    /// `catalog`'s hard rules that measure geometry alone (`geometricRules(of:)`).
    let geometric: RuleCatalog
    let probe: (([PlacedItem]) -> Void)?
    let budgets: RepairBudgets
    let inputReport: RuleReport
    let floor: Double
    /// The design profile every evaluation reads, so its deferrals apply to the floor, the screens and the result;
    /// `nil` for none.
    let profile: DesignProfile?

    var current: Layout
    /// For each item that others rest on, those items, directly or through another, in layout order. Read again after
    /// the settle, so a lamp set on its table moves with it.
    var carried: [String: [String]]
    /// The item each resting item rests on, read again after the settle.
    var restsOn: [String: String]
    /// Each unlocked item that carries a locked rider, directly or through other riders, and that rider: it is treated
    /// as locked, since a locked item never moves, whatever it stands on. Read again after the settle.
    var heldBy: [String: String]
    /// Each surface item the settle set on a piece, how far it moved up (positive) or down, and the piece.
    var settled: [String: (rise: Double, onto: String)] = [:]
    /// Each item that rests on a settled item and moved up or down with it, and that item.
    var settledWith: [String: String] = [:]
    /// Each surface item whose settle was judged and refused, and the rejection its `surfaceSupported` failure takes:
    /// the reason and message the refused outcome gives, as for any screened candidate.
    var settleRefusals: [String: RepairResult.Rejection] = [:]
    /// Each wall-mounted item hung over a floor piece, the piece, and how far the item's center stood from the piece's
    /// along the wall at the start.
    let hungOver: [(item: String, piece: String, offset: Double, gap: Double)]
    /// Items a snap moved as well as turned, turning with the piece they serve about its center, and that piece.
    var snapMoved: [String: String] = [:]
    /// Moves not judged because they would leave a wall-mounted item no longer over its piece, for the message.
    var strandedMoves: [String: Int] = [:]
    var tried: [String: Set<RepairPose>] = [:]
    var triedPairs: Set<[RepairPose]> = []
    var reasons: [String: (ruleID: RuleID, phrase: String)] = [:]
    var snapsRefusedForScore = 0
    /// The rule evaluations made so far, from every thread that judges a candidate.
    let evaluations = EvaluationCount()
    /// The most evaluations the session may make, or `nil` for no limit (`LayoutRepairer.repairCounting`).
    let evaluationCap: Int?
    /// Whether the session stopped short of a candidate or an evaluation because `evaluationCap` would be passed.
    var capReached = false
    /// The most evaluations judging one candidate takes: the geometric screen, the hard rules and the soft score.
    static let evaluationsPerCandidate = 3
    /// The caller's predicate on a layout a clearing or resizing candidate makes (`LayoutRepairer.repairCounting`);
    /// `nil` accepts every one.
    let accepting: (@Sendable (Layout) -> Bool)?
    /// Whether every item of a layout stands in the region it started in (`ClosetRepair.keepingRegions`), which a snap
    /// must keep too; `nil` in a room without closets. The caller's predicate is not asked of a snap.
    let keepsRegions: (@Sendable (Layout) -> Bool)?
    /// Clearing candidates the predicate refused for the failure being cleared, for the message.
    var refusedByPredicate = 0
    /// Clearing candidates not taken for the failure being cleared because an item would change regions.
    var refusedByRegion = 0

    init(
        layout: Layout, prepared: PreparedRoom, options: RepairOptions, budgets: RepairBudgets,
        probe: (([PlacedItem]) -> Void)?, evaluationCap: Int? = nil, profile: DesignProfile? = nil,
        accepting: (@Sendable (Layout) -> Bool)? = nil, keepsRegions: (@Sendable (Layout) -> Bool)? = nil,
        catalog: RuleCatalog = .standard, geometric: RuleCatalog = RepairSession.geometricRules
    ) {
        self.catalog = catalog
        self.geometric = geometric
        self.accepting = accepting
        self.keepsRegions = keepsRegions
        self.profile = profile
        self.evaluationCap = evaluationCap
        self.budgets = budgets
        self.prepared = prepared
        self.options = options
        let layout = layout.measurable
        self.original = layout
        self.current = layout
        self.directions = RoomDirections(prepared.room)
        self.probe = probe
        let report = catalog.evaluate(
            prepared: prepared, layout: layout, mode: .full, profile: profile, counting: evaluations)
        self.inputReport = report
        self.floor = options.softScoreFloor * report.softScore
        for item in layout.items { tried[item.id] = [RepairPose(item)] }
        (self.restsOn, self.carried, self.heldBy) = Self.stacks(
            in: layout, tolerance: prepared.constants.restingTolerance)
        self.hungOver = Self.wallItemsOverPieces(in: layout, tolerance: prepared.constants.restingTolerance)
    }

    /// What rests on what in `layout`: the item each resting item rests on; for each item others rest on, those items,
    /// directly or through another, in layout order; and each item carrying a locked rider, with that rider.
    static func stacks(in layout: Layout, tolerance: Double) -> (
        restsOn: [String: String], carried: [String: [String]], heldBy: [String: String]
    ) {
        let resting = restingItems(in: layout, tolerance: tolerance)
        var carried: [String: [String]] = [:]
        for item in layout.items where resting[item.id] != nil {
            var support = resting[item.id]
            var seen: Set<String> = [item.id]
            while let id = support, seen.insert(id).inserted {
                carried[id, default: []].append(item.id)
                support = resting[id]
            }
        }
        // An item carrying a locked rider, directly or through other riders, is itself held in place.
        var heldBy: [String: String] = [:]
        for (support, riders) in carried {
            if let locked = riders.first(where: { id in layout.items.first { $0.id == id }?.locked == true }) {
                heldBy[support] = locked
            }
        }
        return (resting, carried, heldBy)
    }

    // MARK: - The order of work

    /// Whether `count` more evaluations stay within `evaluationCap`; when not, `capReached` is set.
    private mutating func affords(_ count: Int) -> Bool {
        guard let evaluationCap, evaluations.value + count > evaluationCap else { return true }
        capReached = true
        return false
    }

    /// How many of `wanted` candidates `evaluationCap` leaves room for, each counted at `evaluationsPerCandidate`;
    /// when fewer than `wanted`, `capReached` is set.
    private mutating func affordable(_ wanted: Int) -> Int {
        guard let evaluationCap else { return wanted }
        let room = max(evaluationCap - evaluations.value, 0) / Self.evaluationsPerCandidate
        if room < wanted { capReached = true }
        return min(room, wanted)
    }

    /// The rejection when `evaluationCap` stops the repair, for `target` or for the input as a whole.
    private func capRejection(_ target: RepairFailure?) -> RepairResult.Rejection {
        RepairResult.Rejection(
            reason: .evaluationBudget, ruleID: target?.ruleID, itemIDs: target?.itemIDs ?? [],
            message:
                "The \(evaluationCap ?? 0) evaluations allowed for this repair were spent before "
                + (target.map { "\($0.ruleID) was cleared." } ?? "it finished."))
    }

    mutating func run() -> RepairResult {
        guard !prepared.entries.isEmpty else {
            return rejected(
                RepairResult.Rejection(
                    reason: .doorlessRoom, ruleID: "passageConnectivity", itemIDs: [],
                    message:
                        "The room has no door or passage, so nothing in it can be reached; add one to the room before "
                        + "repairing a layout."))
        }
        if let rejection = settle() { return rejected(rejection) }
        if options.snap { snap() }
        var passes = 0
        while true {
            guard affords(1) else { return rejected(capRejection(nil)) }
            let report = catalog.evaluate(
                prepared: prepared, layout: current, mode: .hardOnly, profile: profile, counting: evaluations)
            let failures = RepairFailure.all(in: report)
            guard let target = failures.first else { break }
            guard passes < options.maximumPasses else {
                let names = target.itemIDs.joined(separator: ", ")
                return rejected(
                    RepairResult.Rejection(
                        reason: .passesExhausted, ruleID: target.ruleID, itemIDs: target.itemIDs,
                        message:
                            "After \(options.maximumPasses) moves \(target.ruleID) still fails for \(names): "
                            + "\(message(of: target))"))
            }
            passes += 1
            if let rejection = clear(target, failures: failures, report: report) { return rejected(rejection) }
        }
        guard affords(1) else { return rejected(capRejection(nil)) }
        let report = catalog.evaluate(
            prepared: prepared, layout: current, mode: .full, profile: profile, counting: evaluations)
        guard report.softScore >= floor - 1e-9 else {
            return rejected(
                RepairResult.Rejection(
                    reason: .softScoreFloor, ruleID: nil, itemIDs: [],
                    message: floorMessage(after: report.softScore, clearing: nil)))
        }
        return finished(report)
    }

    /// Sets each unlocked surface item that fails `surfaceSupported` on the piece under it, in item order: the floor or
    /// surface item (not a rug, a ceiling light or something resting on it) whose footprint holds its center and whose
    /// top, or for an item a person placed whose seat, lies within `RuleConstants.settleReach` below or above its
    /// elevation, the nearest top first, the lower ID on a tie; for an item a person placed, also the built-in there
    /// (decision 1845). What rests on the item moves up or down with it. A ceiling light, an item that carries a locked
    /// rider and an item with no such piece under it are left for clearing, which has no move for `surfaceSupported`.
    ///
    /// The settled layout is judged as a clearing candidate is (`Judge`): kept only when it clears the item's failure,
    /// adds no hard failure, keeps the soft score at the floor, zeros no soft finding the input passed, makes no ignored
    /// one worse, and the caller's predicate accepts it. A settle changes elevations alone; no relation reads one.
    /// Afterwards, what rests on what is read again, so a settled lamp moves with its table. Returns a rejection only
    /// when `evaluationCap` is reached.
    private mutating func settle() -> RepairResult.Rejection? {
        let reach = prepared.constants.settleReach
        var attempted: Set<String> = []
        while true {
            // Nothing to settle costs no evaluation, so a repair of a layout whose surface items all rest on something
            // makes exactly the evaluations it made before the settle existed.
            let tolerance = prepared.constants.restingTolerance
            let supports = Resting.supports(of: current.items, tolerance: tolerance)
            guard
                current.items.contains(where: {
                    $0.mount == .surface && $0.kind != .ceilingLight && !$0.locked && supports[$0.id] == nil
                        && !attempted.contains($0.id)
                        && Resting.builtIn(under: $0, in: prepared.room, tolerance: tolerance) == nil
                })
            else { break }
            guard affords(1) else { return capRejection(nil) }
            let report = catalog.evaluate(
                prepared: prepared, layout: current, mode: .hardOnly, profile: profile, counting: evaluations)
            let failures = RepairFailure.all(in: report)
            var next: (target: RepairFailure, index: Int, top: Double, onto: String)?
            for failure in failures where failure.ruleID == "surfaceSupported" {
                guard let id = failure.itemIDs.first, attempted.insert(id).inserted,
                    let index = current.items.firstIndex(where: { $0.id == id })
                else { continue }
                let item = current.items[index]
                guard item.mount == .surface, item.kind != .ceilingLight, !item.locked, heldBy[id] == nil else {
                    continue
                }
                let riders = Set(carried[id] ?? [])
                var tops = current.items.compactMap { piece -> (top: Double, id: String)? in
                    guard piece.id != id, !riders.contains(piece.id), piece.kind != .rug, piece.kind != .ceilingLight,
                        piece.mount == .floor || piece.mount == .surface,
                        piece.footprint.shape.contains(item.position)
                    else { return nil }
                    let top = Stacking.level(of: piece, under: item)
                    return abs(top - item.elevation) <= reach + 1e-9 ? (top, piece.id) : nil
                }
                // What a person stood on a built-in follows its top when the room's answer changed it (decision 1845).
                if item.placedBy == .user, let builtIn = Stacking.builtIn(at: item.position, in: prepared.room),
                    abs(builtIn.top - item.elevation) <= reach + 1e-9
                {
                    tops.append((builtIn.top, builtIn.id))
                }
                guard
                    let best = tops.min(by: {
                        let (a, b) = (abs($0.top - item.elevation), abs($1.top - item.elevation))
                        return a < b - 1e-9 || (abs(a - b) <= 1e-9 && $0.id < $1.id)
                    })
                else { continue }
                next = (failure, index, best.top, best.id)
                break
            }
            guard let next else { break }
            let item = current.items[next.index]
            let rise = next.top - item.elevation
            var settledItem = item
            settledItem.elevation = next.top
            var items: [(index: Int, item: PlacedItem)] = [(next.index, settledItem)]
            for riderID in carried[item.id] ?? [] {
                guard let riderIndex = current.items.firstIndex(where: { $0.id == riderID }) else { continue }
                var rider = current.items[riderIndex]
                rider.elevation += rise
                items.append((riderIndex, rider))
            }
            let candidate = RepairCandidate(
                items: items, itemsMoved: 1, displacement: 0, rotation: 0, order: [next.index], reasons: [:])
            guard affordable(1) == 1 else { return capRejection(next.target) }
            let outcome = judge(for: next.target, counts: RepairFailure.counts(failures))(candidate, screen: true)
            guard case .accepted = outcome else {
                settleRefusals[item.id] = settleRefusal(outcome, item: item, onto: next.onto, target: next.target)
                continue
            }
            accept(candidate)
            settled[item.id] = (rise, next.onto)
            for (_, rider) in items.dropFirst() where settledWith[rider.id] == nil { settledWith[rider.id] = item.id }
            // What rests on what is read again after each settle, so an item set on a piece that still floats moves
            // down with it when that piece settles, and a locked item now resting on the piece holds it in place.
            (restsOn, carried, heldBy) = Self.stacks(in: current, tolerance: prepared.constants.restingTolerance)
        }
        return nil
    }

    /// The rejection a refused settle of `item` onto `onto` gives its `surfaceSupported` failure, by the outcome that
    /// refused it, as a clearing move refused the same way would: `zeroedSoftFinding` naming the finding,
    /// `softScoreFloor` with both scores, and `noMoveWithinLimit` saying the caller refused it or what hard rule it
    /// broke.
    private func settleRefusal(_ outcome: Outcome, item: PlacedItem, onto: String, target: RepairFailure)
        -> RepairResult.Rejection
    {
        let setting = "Setting \(item.name) on \(onto) clears surfaceSupported"
        let none = "; clearing has no other move for it. The original is kept with its failure named. "
        switch outcome {
        case .zeroes, .worsensIgnored:
            return RepairResult.Rejection(
                reason: .zeroedSoftFinding, ruleID: target.ruleID, itemIDs: target.itemIDs,
                message:
                    "\(setting) but \(outcome.refusal ?? ""), and clearing "
                    + "has no other move for it. The original is kept with its failure named. " + message(of: target))
        case .underFloor(let score, let cost):
            return RepairResult.Rejection(
                reason: .softScoreFloor, ruleID: target.ruleID, itemIDs: target.itemIDs,
                message: floorMessage(after: score, clearing: target.ruleID, nearestCost: cost))
        case .refused:
            return RepairResult.Rejection(
                reason: .noMoveWithinLimit, ruleID: target.ruleID, itemIDs: target.itemIDs,
                message: "\(setting), and the caller refused the layout it makes" + none + message(of: target))
        case .newFailures(_, _, let added):
            let rules = Array(Set(added.map(\.ruleID.rawValue))).sorted().joined(separator: ", ")
            return RepairResult.Rejection(
                reason: .noMoveWithinLimit, ruleID: target.ruleID, itemIDs: target.itemIDs,
                message: "\(setting) but breaks \(rules)" + none + message(of: target))
        case .accepted, .rejected, .setAside, .leavesRegion:
            return RepairResult.Rejection(
                reason: .noMoveWithinLimit, ruleID: target.ruleID, itemIDs: target.itemIDs,
                message: "Setting \(item.name) on \(onto) breaks another hard rule" + none + message(of: target))
        }
    }

    /// Why a `surfaceSupported` failure that clearing reaches cannot be cleared: clearing has no move for the rule, so
    /// the settle was the only way. A refused settle gives its own rejection (`settleRefusals`); a locked item, or one
    /// carrying a locked rider, gives `lockedItem`; a ceiling light through the ceiling, or an item with no piece under
    /// its center within `settleReach`, gives `noMoveWithinLimit` saying so.
    private func surfaceRejection(_ target: RepairFailure) -> RepairResult.Rejection {
        let id = target.itemIDs.first ?? ""
        if let refusal = settleRefusals[id] { return refusal }
        let item = current.item(id)
        let name = item?.name ?? id
        if item?.locked == true {
            let why =
                isHeld(id) ? ", and \(Self.leavesClosetItems)" : " and is locked; repair never moves a locked item"
            return RepairResult.Rejection(
                reason: .lockedItem, ruleID: target.ruleID, itemIDs: [id],
                message: "\(name) rests on nothing\(why). \(message(of: target))")
        }
        if let rider = heldBy[id] {
            let why =
                isHeld(id)
                ? "carries \(rider), and \(Self.leavesClosetItems)"
                : "carries the locked \(rider); repair never moves a locked item"
            return RepairResult.Rejection(
                reason: .lockedItem, ruleID: target.ruleID, itemIDs: [id],
                message: "\(name) rests on nothing and \(why). \(message(of: target))")
        }
        let why =
            item?.kind == .ceilingLight
            ? "\(name) rises through the ceiling, and repair does not move a ceiling light."
            : "No floor or surface item under the center of \(name) has its top within "
                + "\(Length.feetAndInches(prepared.constants.settleReach)) of its elevation, so repair cannot set it "
                + "down, and it does not carry a surface item to another piece."
        return RepairResult.Rejection(
            reason: .noMoveWithinLimit, ruleID: target.ruleID, itemIDs: [id], message: "\(why) \(message(of: target))")
    }

    /// Turns each item a few degrees off the room's directions onto them, in item order. Items that belong together
    /// snap together: a coffee table with the sofa it serves (`RuleContext.sofa(facing:)`), so that its gap is judged
    /// after both have turned. A snap is kept when it adds no hard failure and the layout's soft score stays at or above
    /// the floor, `softScoreFloor` × the input's, the same floor a move has (ruling of 2026-09-29 on the M2 chunk B
    /// review's finding 5), and when it makes no ignored finding worse; what rests on a turned item turns with it. In a
    /// room with closets, a snap that would take an item's center from the room into a closet, or out of one, is not made
    /// (decision 1316). Internal for its test.
    mutating func snap() {
        guard affords(1) else { return }
        var before = catalog.evaluate(
            prepared: prepared, layout: current, mode: .scores, profile: profile, counting: evaluations)
        let context = RuleContext(prepared: prepared, layout: current)
        var partner: [String: String] = [:]
        for table in current.items where table.kind == .coffeeTable && table.mount == .floor {
            guard let sofa = context.sofa(facing: table), partner[sofa.id] == nil else { continue }
            partner[table.id] = sofa.id
            partner[sofa.id] = table.id
        }
        var visited: Set<String> = []
        for item in current.items where !visited.contains(item.id) {
            let group = current.items.filter { $0.id == item.id || $0.id == partner[item.id] }.map(\.id)
            visited.formUnion(group)
            var layout = current
            var turnedAny: [PlacedItem] = []
            func free(_ member: PlacedItem) -> Bool {
                !member.locked && heldBy[member.id] == nil && member.mount == .floor && member.kind != .plant
                    && member.kind != .floorLamp
            }
            let members = group.compactMap { id in current.items.firstIndex { $0.id == id } }
            let targets = Dictionary(
                uniqueKeysWithValues: members.compactMap { index -> (Int, Double)? in
                    let member = current.items[index]
                    guard free(member), let yaw = snapTarget(for: member) else { return nil }
                    return (index, yaw)
                })
            // A sofa and its table, both free to move, turn as one body about the center of the sofa, the piece the
            // table serves, by the sofa's turn: the sofa turns in place, inside the footprint it had, and the table
            // stays where it stood across the sofa's front; each ends on its own allowed direction. Turning about the
            // pair's common center swung the sofa sideways, and in the recorded runs put its end through a wall (Task 6,
            // item 0).
            let sofaIndex = members.first { current.items[$0].kind.isSofa }
            var pivot: (center: Vec2, turn: Double, anchorID: String)?
            if members.count == 2, members.allSatisfy({ free(current.items[$0]) }), let sofaIndex,
                let sofaYaw = targets[sofaIndex]
            {
                let sofa = current.items[sofaIndex]
                pivot = (sofa.position, signedTurn(from: sofa.yawDegrees, to: sofaYaw), sofa.id)
            }
            for index in members where targets[index] != nil || pivot != nil {
                let member = current.items[index]
                var turned = member
                turned.yawDegrees = targets[index] ?? member.yawDegrees
                if let pivot {
                    turned.position = rounded(
                        pivot.center + (member.position - pivot.center).rotated(byDegrees: pivot.turn))
                    if turned.position != member.position { snapMoved[member.id] = pivot.anchorID }
                }
                guard turned != member else { continue }
                layout.items[index] = turned
                for (riderIndex, rider) in carry(member, to: turned, snapping: true) {
                    layout.items[riderIndex] = rider
                }
                turnedAny.append(turned)
            }
            guard !turnedAny.isEmpty else { continue }
            if let keepsRegions, !keepsRegions(layout) { continue }
            guard affords(1) else { return }
            let after = catalog.evaluate(
                prepared: prepared, layout: layout, mode: .scores, profile: profile, counting: evaluations)
            let failuresBefore = RepairFailure.counts(RepairFailure.all(in: before))
            let failuresAfter = RepairFailure.counts(RepairFailure.all(in: after))
            guard failuresAfter.allSatisfy({ $0.value <= failuresBefore[$0.key, default: 0] }) else { continue }
            guard after.softScore >= floor - 1e-9 else {
                snapsRefusedForScore += 1
                continue
            }
            guard IgnoredFindings.worsened(before: before.ignores, after: after.ignores) == nil else { continue }
            current = layout
            before = after
            for turned in turnedAny { tried[turned.id, default: []].insert(RepairPose(turned)) }
        }
    }

    /// The yaw snapping turns `item` to, or `nil` when it stays: an item against a wall (`RoomDirections.isAgainst`)
    /// turns onto the room's allowed direction nearest that wall's normal, as the solver places it (`PoseProposer`), so
    /// what stands flush on a wall stays within `RoomDirections.mergeTolerance` of it and every yaw repair sets is one
    /// of the room's directions; any other item turns to the nearest of the room's directions within
    /// `RoomDirections.snapTolerance`.
    ///
    /// A rug stays as it stands unless `RepairOptions.snapsRugs`. With `RepairOptions.extraYaws`, floor furniture with a
    /// front that stands against no wall turns instead to the nearest of its `ProfileYaws` set where it stands, within
    /// `snapTolerance`, and stays when it is already on one, so a chair on a 15° step, or turned toward its zone's focal
    /// point, keeps its turn.
    func snapTarget(for item: PlacedItem) -> Double? {
        if item.kind == .rug && !options.snapsRugs { return nil }
        if let wall = prepared.room.walls.first(where: {
            RoomDirections.isAgainst(item, $0, constants: prepared.constants)
        }) {
            let yaw = directions.nearest(to: RoomDirections.yaw(backTo: wall)).yaw
            return RoomDirections.difference(yaw, item.yawDegrees, period: 360) > 1e-9 ? yaw : nil
        }
        if options.extraYaws, ProfileYaws.gainsExtraYaws(item) {
            let zone = item.zoneID.flatMap { current.zone($0) }
            let yaws = ProfileYaws.yaws(for: item, zone: zone, in: prepared, layout: current, angled: true)
            var best = (yaw: item.yawDegrees, difference: Double.infinity)
            for yaw in yaws {
                let difference = RoomDirections.difference(yaw, item.yawDegrees, period: 360)
                if difference < best.difference - 1e-9 { best = (yaw, difference) }
            }
            guard best.difference > 1e-9, best.difference <= RoomDirections.snapTolerance + 1e-9 else { return nil }
            return best.yaw
        }
        return directions.snapped(item.yawDegrees)
    }

    /// Clears `target`, the first hard failure, with the nearest acceptable move, or says why it cannot.
    private mutating func clear(
        _ target: RepairFailure, failures: [RepairFailure], report: RuleReport
    ) -> RepairResult.Rejection? {
        // Clearing has no move for `surfaceSupported`; the settle was its one way, and the rejection says why it failed.
        if target.ruleID == "surfaceSupported" { return surfaceRejection(target) }
        let counts = RepairFailure.counts(failures)
        capReached = false
        // Refused moves are counted for this failure only.
        strandedMoves = [:]
        refusedByPredicate = 0
        refusedByRegion = 0
        let context = RuleContext(prepared: prepared, layout: current)
        let moves = candidateMoves(for: target, report: report, context: context)
        var bestUnderFloor: Double?
        var nearestCost: String?
        // The nearest clearing move refused for what it costs: under the floor (`nil`), or zeroing a soft finding.
        var nearestRefusal: String??
        typealias FollowUp = (candidate: RepairCandidate, layout: Layout, report: RuleReport, newFailure: RepairFailure)

        // One item at a time, nearest first. A candidate the geometric hard rules turn down is set aside unjudged by
        // the route searches; it can only matter as a follow-up (it may have cleared the failure while bumping into
        // something), so those are judged in full, in order, only if no one-item move is taken.
        var singles = moves.singles.compactMap { candidate(changing: [$0]) }
        singles.sort(by: RepairCandidate.nearer)
        var spent = 0
        var setAside: [(order: Int, candidate: RepairCandidate)] = []
        var found: [(order: Int, followUp: FollowUp)] = []
        func record(_ outcome: Outcome, _ candidate: RepairCandidate, order: Int) {
            guard case .newFailures(let layout, let report, let added) = outcome, let other = added.first,
                added.allSatisfy({ $0.itemIDs.contains(where: { $0 != candidate.items[0].item.id }) })
            else { return }
            found.append((order, (candidate, layout, report, other)))
        }
        let judge = judge(for: target, counts: counts)
        // The candidates in the order they are judged: each pose once, none tried before, up to the budget.
        var planned: [RepairCandidate] = []
        var plannedPoses: Set<RepairPose> = []
        var singlesCut = false
        for candidate in singles {
            guard planned.count < budgets.singles else {
                singlesCut = true
                break
            }
            if let strands = candidate.strands {
                strandedMoves[strands, default: 0] += 1
                continue
            }
            let pose = RepairPose(candidate.items[0].item)
            guard !tried[pose.itemID, default: []].contains(pose), plannedPoses.insert(pose).inserted else { continue }
            planned.append(candidate)
        }
        for batch in stride(from: 0, to: planned.count, by: options.batchSize) {
            let wanted = min(batch + options.batchSize, planned.count) - batch
            let candidates = Array(planned[batch..<batch + affordable(wanted)])
            for (candidate, outcome) in zip(candidates, judge.all(candidates, screen: true)) {
                _ = remember(candidate)
                spent += 1
                switch outcome {
                case .accepted:
                    accept(candidate)
                    return nil
                case .underFloor(let score, let cost):
                    bestUnderFloor = max(bestUnderFloor ?? score, score)
                    if nearestCost == nil { nearestCost = cost }
                    if nearestRefusal == nil { nearestRefusal = .some(nil) }
                case .zeroes, .worsensIgnored:
                    if nearestRefusal == nil { nearestRefusal = outcome.refusal }
                case .setAside:
                    setAside.append((spent, candidate))
                case .refused:
                    refusedByPredicate += 1
                case .leavesRegion:
                    refusedByRegion += 1
                case .newFailures, .rejected:
                    record(outcome, candidate, order: spent)
                }
            }
            if capReached { return capRejection(target) }
        }
        for (order, candidate) in setAside {
            let earlier = found.filter { $0.order < order }.count
            guard earlier < budgets.followUps else { break }
            guard affordable(1) == 1 else { return capRejection(target) }
            record(judge(candidate, screen: false), candidate, order: order)
        }
        let followUps = found.sorted { $0.order < $1.order }.prefix(budgets.followUps).map(\.followUp)

        // Two items: the two sides of a narrow walkway, and a second move for what the first one bumped into.
        var pairs: [RepairCandidate] = []
        if let sides = moves.sides {
            pairs += sidePairs(sides)
        }
        for followUp in followUps {
            let first = followUp.candidate.items[0]
            let reason = followUp.candidate.reasons[first.item.id]
            let moved = Move(
                index: first.index, item: first.item, ruleID: reason?.ruleID ?? followUp.newFailure.ruleID,
                phrase: reason?.phrase ?? "")
            let context = RuleContext(prepared: prepared, layout: followUp.layout)
            let second = candidateMoves(for: followUp.newFailure, report: followUp.report, context: context)
            for move in second.singles where move.index != moved.index {
                if let pair = candidate(changing: [moved, move]) { pairs.append(pair) }
            }
        }
        pairs.sort(by: RepairCandidate.nearer)
        // Then small moves of any two of the items that may move, such as two chairs each pulled 1 cm further under
        // their table to widen the walkway beside it.
        var combinations: [RepairCandidate] = []
        let byItem = Dictionary(grouping: moves.singles, by: \.index)
        let nearest = byItem.mapValues { list in
            list.compactMap { move in candidate(changing: [move]).map { (move, $0) } }
                .sorted { RepairCandidate.nearer($0.1, $1.1) }.prefix(budgets.combinationDepth).map(\.0)
        }
        let indices = nearest.keys.sorted()
        for (position, a) in indices.enumerated() {
            for b in indices[(position + 1)...] {
                for first in nearest[a] ?? [] {
                    for second in nearest[b] ?? [] {
                        if let pair = candidate(changing: [first, second]) { combinations.append(pair) }
                    }
                }
            }
        }
        combinations.sort(by: RepairCandidate.nearer)
        pairs += combinations.prefix(budgets.pairs)
        var plannedPairs: [RepairCandidate] = []
        var plannedKeys: Set<[RepairPose]> = []
        // Small two-item moves beyond the budget were never listed.
        var pairsCut = combinations.count > budgets.pairs
        for candidate in pairs {
            guard plannedPairs.count < 2 * budgets.pairs else {
                pairsCut = true
                break
            }
            if let strands = candidate.strands {
                strandedMoves[strands, default: 0] += 1
                continue
            }
            let key = candidate.items.map { RepairPose($0.item) }
            guard !triedPairs.contains(key), plannedKeys.insert(key).inserted else { continue }
            plannedPairs.append(candidate)
        }
        for batch in stride(from: 0, to: plannedPairs.count, by: options.batchSize) {
            let wanted = min(batch + options.batchSize, plannedPairs.count) - batch
            let candidates = Array(plannedPairs[batch..<batch + affordable(wanted)])
            for (candidate, outcome) in zip(candidates, judge.all(candidates, screen: true)) {
                triedPairs.insert(candidate.items.map { RepairPose($0.item) })
                probe?(candidate.items.map(\.item))
                switch outcome {
                case .accepted:
                    accept(candidate)
                    return nil
                case .underFloor(let score, let cost):
                    bestUnderFloor = max(bestUnderFloor ?? score, score)
                    if nearestCost == nil { nearestCost = cost }
                    if nearestRefusal == nil { nearestRefusal = .some(nil) }
                case .zeroes, .worsensIgnored:
                    if nearestRefusal == nil { nearestRefusal = outcome.refusal }
                case .refused:
                    refusedByPredicate += 1
                case .leavesRegion:
                    refusedByRegion += 1
                default:
                    break
                }
            }
            if capReached { return capRejection(target) }
        }

        if options.allowResize,
            let resized = resize(
                target, counts: counts, bestUnderFloor: &bestUnderFloor, nearestRefusal: &nearestRefusal)
        {
            accept(resized)
            return nil
        }
        if capReached { return capRejection(target) }

        let names = target.itemIDs.map { current.item($0)?.name ?? $0 }.joined(separator: ", ")
        if moves.movable.isEmpty, !moves.locked.isEmpty {
            // An item the owner locked is the reason to give when there is one.
            let owners = moves.locked.filter { !isHeld($0) }
            let named = (owners.isEmpty ? moves.locked : owners).map { id in
                let name = current.item(id)?.name ?? id
                return heldBy[id].map { "\(name) (it carries \(owners.isEmpty ? "" : "the locked ")\($0))" } ?? name
            }.joined(separator: ", ")
            let why =
                owners.isEmpty
                ? "stays: \(Self.leavesClosetItems)" : "is locked; repair never moves a locked item"
            return RepairResult.Rejection(
                reason: .lockedItem, ruleID: target.ruleID, itemIDs: moves.locked,
                message:
                    "\(target.ruleID) fails, and the item in the way, \(named), \(why). \(message(of: target))")
        }
        if case .some(.some(let refusal)) = nearestRefusal {
            return RepairResult.Rejection(
                reason: .zeroedSoftFinding, ruleID: target.ruleID, itemIDs: target.itemIDs,
                message:
                    "The nearest move that clears \(target.ruleID) for \(names) \(refusal), and no other move clears "
                    + "the failure "
                    + "without breaking another hard rule or the floor. The original is kept with its failure named. "
                    + message(of: target))
        }
        if let bestUnderFloor {
            return RepairResult.Rejection(
                reason: .softScoreFloor, ruleID: target.ruleID, itemIDs: target.itemIDs,
                message: floorMessage(after: bestUnderFloor, clearing: target.ruleID, nearestCost: nearestCost))
        }
        let subject = moves.movable.first ?? target.itemIDs.first
        let slot = subject.map { slotReport(for: $0) }
        return RepairResult.Rejection(
            reason: .noMoveWithinLimit, ruleID: target.ruleID, itemIDs: target.itemIDs,
            message:
                "No move of one or two items within \(Length.feetAndInches(options.maximumDisplacementPerItem)) "
                + "clears \(target.ruleID) for \(names) without breaking another hard rule. \(message(of: target))"
                + lockedSentence(moves.locked) + strandedSentence() + refusedSentence()
                + (singlesCut || pairsCut
                    ? " The search stopped at its budget of \(budgets.singles) one-item and \(2 * budgets.pairs) two-item "
                        + "moves, so a move further down the order may exist." : "")
                + (slot.map(slotSentence) ?? ""),
            slot: slot)
    }

    enum Outcome: Sendable {
        case accepted
        /// The score under the floor, and the soft rule the move would cost most, as "rule a → b".
        case underFloor(Double, cost: String)
        /// The move takes a soft finding from above 0 in the input to 0: the finding, as "rule (items) a → b".
        case zeroes(String)
        /// The move makes a soft finding the input ignores worse: the finding and how, as "rule (items) worse (…)".
        case worsensIgnored(String)
        case newFailures(Layout, RuleReport, [RepairFailure])
        case rejected
        /// Turned down by the geometric hard rules alone, before the route searches.
        case setAside
        /// It would be taken, and the caller's predicate refuses the layout it makes.
        case refused
        /// It would be taken, and it moves an item into or out of a closet (`RepairSession.keepsRegions`).
        case leavesRegion

        /// For a move refused for what it does to one soft finding, what it does and the promise it breaks, as a clause;
        /// `nil` for any other outcome.
        var refusal: String? {
            switch self {
            case .zeroes(let loss): "takes \(loss); repair never takes a soft finding from passing to 0"
            case .worsensIgnored(let finding):
                "makes the ignored \(finding); repair never makes an ignored finding worse"
            default: nil
            }
        }
    }

    /// The hard rules that measure geometry alone, without routes: cheap to run before the full hard evaluation.
    static let geometricRules = geometricRules(of: .standard)

    /// `catalog`'s hard rules that measure geometry alone.
    static func geometricRules(of catalog: RuleCatalog) -> RuleCatalog {
        RuleCatalog(rules: catalog.rules.filter { $0.severity == .hard && $0.id != "passageConnectivity" })
    }

    /// Judges candidates for one failure against the layout as it stands: pure, so many can run at once.
    struct Judge: Sendable {
        let prepared: PreparedRoom
        /// The session's rules, and their geometric hard rules (`RepairSession.catalog`, `.geometric`).
        let catalog: RuleCatalog
        let geometric: RuleCatalog
        let base: Layout
        let target: RepairFailure
        let counts: [String: Int]
        let floor: Double
        /// Each soft rule's score on the input.
        let inputScores: [RuleID: Double]
        /// Each soft finding of the input that scores above 0, by `RepairSession.findingKey`, with its score.
        let passingFindings: [String: Double]
        /// The input's `RuleReport.ignores`; `nil` for a layout without ignores.
        let ignores: [RuleIgnore]?
        let evaluations: EvaluationCount
        /// The design profile every evaluation reads (`RepairSession.profile`).
        let profile: DesignProfile?
        /// The caller's predicate on the layout a candidate that would be taken makes (`RepairSession.accepting`).
        var accepting: (@Sendable (Layout) -> Bool)? = nil
        /// Whether every item of a layout stands in the region it started in (`RepairSession.keepsRegions`).
        var keepsRegions: (@Sendable (Layout) -> Bool)? = nil

        /// Whether `candidate` clears `target`, adds no hard failure, takes no soft finding from above 0 in the input
        /// to 0, makes no finding the input ignores worse, and keeps the soft score at the floor. A finding still
        /// ignored in the candidate may reach 0: it is out of the score, and the check for a worse one says how far it
        /// may drift (decisions 1409 and 1661).
        ///
        /// With `screen`, a candidate that adds a failure of a geometric hard rule is set aside before the route
        /// searches run: the full evaluation would turn it down too, since each rule's findings do not depend on the
        /// others, so only the time changes.
        func callAsFunction(_ candidate: RepairCandidate, screen: Bool) -> Outcome {
            var layout = base
            for (index, item) in candidate.items { layout.items[index] = item }
            if screen {
                let screened = RepairFailure.counts(
                    RepairFailure.all(
                        in: geometric.evaluate(
                            prepared: prepared, layout: layout, mode: .hardOnly, counting: evaluations)))
                if screened.contains(where: { $0.value > counts[$0.key, default: 0] }) { return .setAside }
            }
            let report = catalog.evaluate(
                prepared: prepared, layout: layout, mode: .hardOnly, profile: profile, counting: evaluations)
            let after = RepairFailure.all(in: report)
            let afterCounts = RepairFailure.counts(after)
            let cleared = afterCounts[target.key, default: 0] < counts[target.key, default: 0]
            let added = after.filter { afterCounts[$0.key, default: 0] > counts[$0.key, default: 0] }
            guard added.isEmpty else { return cleared ? .newFailures(layout, report, added) : .rejected }
            guard cleared else { return .rejected }
            let scores = catalog.evaluate(
                prepared: prepared, layout: layout, mode: .scores, profile: profile, counting: evaluations)
            guard scores.softScore < floor - 1e-9 else {
                // Nor may it make an ignored finding worse, whatever that does to the score.
                if let worse = IgnoredFindings.worsened(before: ignores, after: scores.ignores) {
                    return .worsensIgnored(RepairSession.worsening(worse))
                }
                // A move may not zero a soft finding the input passed, whatever it names, however much margin the
                // floor leaves: a coffee table pushed flush against its sofa clears a walkway and costs all the
                // legroom, and an ottoman moved onto a bookshelf's front costs the shelf its front.
                for now in RepairSession.softFindings(in: scores)
                where now.score <= 1e-9 && now.finding.status != .ignored {
                    guard let then = RepairSession.counterpart(of: now.finding, in: passingFindings) else { continue }
                    return .zeroes(RepairSession.loss(now.finding, from: then, to: now.score).description)
                }
                if let keepsRegions, !keepsRegions(layout) { return .leavesRegion }
                if let accepting, !accepting(layout) { return .refused }
                return .accepted
            }
            // The soft rule the move costs most: its weight times the score it loses.
            var costliest: (loss: Double, text: String)?
            for summary in scores.summaries {
                guard let weight = summary.severity.weight, let now = summary.score,
                    let then = inputScores[summary.ruleID], then - now > 1e-9
                else { continue }
                let loss = weight * (then - now)
                if loss > (costliest?.loss ?? 0) + 1e-9 {
                    costliest = (
                        loss, "\(summary.ruleID) \(String(format: "%.2f", then)) → \(String(format: "%.2f", now))"
                    )
                }
            }
            return .underFloor(scores.softScore, cost: costliest?.text ?? "")
        }

        /// `candidates` judged at once, their outcomes in the same order. Each is independent of the others, so the
        /// outcomes are what judging them one at a time gives.
        func all(_ candidates: [RepairCandidate], screen: Bool) -> [Outcome] {
            let outcomes = OutcomeBox(count: candidates.count)
            DispatchQueue.concurrentPerform(iterations: candidates.count) { index in
                outcomes.set(index, self(candidates[index], screen: screen))
            }
            return outcomes.values
        }
    }

    func judge(for target: RepairFailure, counts: [String: Int]) -> Judge {
        Judge(
            prepared: prepared, catalog: catalog, geometric: geometric, base: current, target: target, counts: counts,
            floor: floor,
            inputScores: Dictionary(
                inputReport.summaries.compactMap { summary in summary.score.map { (summary.ruleID, $0) } },
                uniquingKeysWith: { first, _ in first }),
            passingFindings: Dictionary(
                Self.softFindings(in: inputReport).filter { $0.score > 1e-9 }.map { ($0.key, $0.score) },
                uniquingKeysWith: { first, _ in first }),
            ignores: inputReport.ignores, evaluations: evaluations, profile: profile, accepting: accepting,
            keepsRegions: keepsRegions)
    }

    /// A soft finding's identity across two reports: its rule and what it names.
    static func findingKey(_ finding: RuleFinding, items: Bool = true) -> String {
        ([finding.ruleID.rawValue] + (items ? finding.itemIDs : []) + ["|"] + finding.openingIDs + ["|"]
            + finding.featureIDs).joined(separator: ",")
    }

    /// The score in `input` (by `findingKey`) of the finding `finding` is in a changed layout: the finding with the
    /// same rule and names, or else the one of the same rule, openings and features that names no item, since a finding
    /// such as `windowBlocking`'s for a window names the item only once one blocks it.
    static func counterpart(of finding: RuleFinding, in input: [String: Double]) -> Double? {
        input[findingKey(finding)] ?? (finding.itemIDs.isEmpty ? nil : input[findingKey(finding, items: false)])
    }

    /// Each scored soft finding of `report` once, in report order, with the lowest score of the findings that share its
    /// key.
    static func softFindings(in report: RuleReport) -> [(key: String, finding: RuleFinding, score: Double)] {
        var order: [String] = []
        var lowest: [String: (finding: RuleFinding, score: Double)] = [:]
        for finding in report.findings where finding.severity != .hard {
            guard let score = finding.score else { continue }
            let key = findingKey(finding)
            if let known = lowest[key] {
                if score < known.score { lowest[key] = (finding, score) }
            } else {
                order.append(key)
                lowest[key] = (finding, score)
            }
        }
        return order.compactMap { key in lowest[key].map { (key, $0.finding, $0.score) } }
    }

    static func loss(_ finding: RuleFinding, from before: Double, to after: Double) -> SoftLoss {
        SoftLoss(
            ruleID: finding.ruleID, itemIDs: finding.itemIDs, openingIDs: finding.openingIDs,
            featureIDs: finding.featureIDs, before: before, after: after)
    }

    /// "conversationDistance (armchair-1, sofa-1) worse (it was 6′ 11½″ and is now 7′ 1″)".
    static func worsening(_ ignore: RuleIgnore) -> String {
        let subject = ignore.identity.subjectText.map { " (\($0))" } ?? ""
        return "\(ignore.identity.ruleID)\(subject) worse" + (ignore.reason.map { " (\($0))" } ?? "")
    }

    /// Every soft finding `report` scores lower than the input did at the two decimals a loss is shown with, in report
    /// order. One ignored in `report` is out of its score, so it is not listed.
    private func softLosses(in report: RuleReport) -> [SoftLoss] {
        let then = Dictionary(
            Self.softFindings(in: inputReport).map { ($0.key, $0.score) }, uniquingKeysWith: { first, _ in first })
        var counted = report
        counted.findings.removeAll { $0.status == .ignored }
        return Self.softFindings(in: counted).compactMap { now in
            guard let before = Self.counterpart(of: now.finding, in: then), now.score < before - 1e-9,
                SoftLoss.shown(now.score) != SoftLoss.shown(before)
            else {
                return nil
            }
            return Self.loss(now.finding, from: before, to: now.score)
        }
    }

    private mutating func accept(_ candidate: RepairCandidate) {
        for (index, item) in candidate.items {
            current.items[index] = item
            if reasons[item.id] == nil, let reason = candidate.reasons[item.id] { reasons[item.id] = reason }
            tried[item.id, default: []].insert(RepairPose(item))
        }
    }

    /// Records a one-item candidate's pose as tried; false when it was tried before.
    private mutating func remember(_ candidate: RepairCandidate) -> Bool {
        let item = candidate.items[0].item
        let pose = RepairPose(item)
        guard !tried[item.id, default: []].contains(pose) else { return false }
        tried[item.id, default: []].insert(pose)
        probe?([item])
        return true
    }

    // MARK: - Candidate moves

    /// One item's move: the item at its new pose, and why.
    struct Move {
        var index: Int
        var item: PlacedItem
        var ruleID: RuleID
        var phrase: String
    }

    /// The two items on either side of a narrow walkway's narrowest point, and the ways each moves away from it.
    struct Sides {
        var first: (index: Int, direction: Vec2)
        var second: (index: Int, direction: Vec2)
        var ruleID: RuleID
        var phrase: String
    }

    struct Moves {
        var singles: [Move] = []
        var sides: Sides?
        /// The unlocked items that may move for this failure.
        var movable: [String] = []
        /// The locked items in the way.
        var locked: [String] = []
    }

    /// The candidate moves for `failure` from the current layout, with `context` its context.
    private func candidateMoves(for failure: RepairFailure, report: RuleReport, context: RuleContext) -> Moves {
        let room = prepared.room
        let layout = context.layout
        var moves = Moves()
        let axes = roomAxes()
        // Each item that may move, with the directions to try and when a step along one has cleared the zone.
        var plans: [(index: Int, directions: [Vec2], clear: ((OrientedBox) -> Bool)?, phrase: String)] = []
        func index(of id: String) -> Int? { layout.items.firstIndex { $0.id == id } }
        func add(_ id: String, _ directions: [Vec2], clear: ((OrientedBox) -> Bool)?, phrase: String) {
            guard let index = index(of: id) else { return }
            let item = layout.items[index]
            guard item.mount == .floor else { return }
            if item.locked || heldBy[id] != nil {
                if !moves.locked.contains(id) { moves.locked.append(id) }
                return
            }
            if !moves.movable.contains(id) { moves.movable.append(id) }
            plans.append((index, directions, clear, phrase))
        }
        let finding = failure.finding
        switch failure.ruleID.rawValue {
        case "containment":
            for id in failure.itemIDs {
                guard let item = layout.item(id) else { continue }
                let shape = item.footprint.shape
                let touching = room.walls.filter { distance(from: shape, to: $0.segment) <= 1e-6 }
                var directions = touching.map(\.inwardNormal)
                for (a, b) in pairs(of: touching) {
                    let sum = a.inwardNormal + b.inwardNormal
                    if sum.length > 1e-9 { directions.append(sum.normalized) }
                }
                add(
                    id, directions, clear: { context.outline.contains($0.shape, tolerance: 1e-6) },
                    phrase: "bring it inside the room")
            }
        case "noOverlap":
            for id in failure.itemIDs {
                guard let item = layout.item(id), let otherID = failure.itemIDs.first(where: { $0 != id }),
                    let other = layout.item(otherID)
                else { continue }
                let otherShape = other.footprint.shape
                let push = item.footprint.shape.minimumTranslation(awayFrom: otherShape)
                add(
                    id, push.map { [$0.normalized] } ?? [], clear: { !$0.shape.overlaps(otherShape) },
                    phrase: "clear \(otherID)")
            }
        case "fixedFeatureClear":
            let features = finding.featureIDs.compactMap { room.fixedFeature($0)?.footprint.shape }
            for id in failure.itemIDs {
                guard let item = layout.item(id) else { continue }
                let shape = item.footprint.shape
                let pushes = features.compactMap { shape.minimumTranslation(awayFrom: $0)?.normalized }
                add(
                    id, pushes, clear: { box in features.allSatisfy { !box.shape.overlaps($0) } },
                    phrase: "clear \(finding.featureIDs.joined(separator: ", "))")
            }
        case "doorSwingClear":
            let sectors = finding.openingIDs.flatMap { prepared.swingSectors[$0] ?? [] }
            let openings = finding.openingIDs.compactMap { room.opening($0) }
            let hinges = openings.compactMap { $0.segment(in: room) }.flatMap { [$0.a, $0.b] }
            let inward = openings.compactMap { $0.inwardNormal(in: room) }
            for id in failure.itemIDs {
                guard let item = layout.item(id) else { continue }
                let shape = item.footprint.shape
                var directions = sectors.compactMap { shape.minimumTranslation(awayFrom: $0)?.normalized }
                // Away from each end of the doorway, where a hinge may be, and further into the room.
                for hinge in hinges {
                    let away = (item.position - hinge).normalized
                    if away.length > 1e-9 { directions.append(away) }
                }
                directions += inward
                add(
                    id, directions,
                    clear: { box in sectors.allSatisfy { box.shape.minimumTranslation(awayFrom: $0) == nil } },
                    phrase: "clear the swing of \(finding.openingIDs.joined(separator: ", "))")
            }
        case "doorApproachClear":
            let areas = finding.openingIDs.compactMap { prepared.approachAreas[$0] }
            let zones = finding.openingIDs.compactMap {
                room.opening($0)?.approachZone(in: room, depth: prepared.constants.doorApproachDepth)
            }
            for id in failure.itemIDs {
                guard let item = layout.item(id) else { continue }
                add(
                    id, zoneDirections(item.footprint.shape, zones),
                    clear: { box in areas.allSatisfy { $0.clipped(to: box.shape).area <= 1e-9 } },
                    phrase: "clear the approach to \(finding.openingIDs.joined(separator: ", "))")
            }
        case "fireplaceClear":
            let fireplaces = finding.featureIDs.compactMap { prepared.fireplaceAreas[$0] }
            let zones = fireplaces.map { $0.box.zone(inFront: prepared.constants.fireplaceClearance).shape }
            for id in failure.itemIDs {
                guard let item = layout.item(id) else { continue }
                add(
                    id, zoneDirections(item.footprint.shape, zones),
                    clear: { box in fireplaces.allSatisfy { $0.area.clipped(to: box.shape).area <= 1e-9 } },
                    phrase: "clear the floor before \(finding.featureIDs.joined(separator: ", "))")
            }
        case "passageConnectivity":
            let from = finding.openingIDs.first ?? "the door"
            let phrase =
                finding.measurements.first?.key == "stepWidth"
                ? "widen the step to \(finding.itemIDs.first ?? "it")"
                : "widen the walkway from \(from) to \(finding.itemIDs.first ?? "it")"
            // The item itself may step back from the side it is used from, which widens what lies beside that side.
            if failure.findingIndex < context.accessPoints.count {
                let point = context.accessPoints[failure.findingIndex]
                if let item = layout.item(point.itemID) {
                    let box = item.footprint
                    let away: Vec2
                    switch point.side {
                    case .front: away = -box.forward
                    case .back: away = box.forward
                    case .left: away = box.right
                    case .right: away = -box.right
                    }
                    add(point.itemID, [away], clear: nil, phrase: phrase)
                }
            }
            if let blocked = blockedSides(of: failure, context: context) {
                var sides: [(index: Int, direction: Vec2)] = []
                for (id, direction) in blocked {
                    let before = plans.count
                    // Straight across the route, or along one of the room's axes that leads away from it.
                    add(id, [direction] + axes.filter { $0.dot(direction) > 0.2 }, clear: nil, phrase: phrase)
                    if plans.count > before, let last = plans.last { sides.append((last.index, direction)) }
                }
                if sides.count == 2 {
                    moves.sides = Sides(
                        first: sides[0], second: sides[1], ruleID: failure.ruleID, phrase: phrase)
                }
            }
            for (id, away) in pinchingItems(of: failure, context: context) {
                add(id, [away] + axes.filter { $0.dot(away) > 0.2 }, clear: nil, phrase: phrase)
            }
            // The items that hem in the use zone, such as the armchairs beside a sofa's legroom, may step away from it
            // along the room's axes: the route's narrowest point is only its first bottleneck.
            if failure.findingIndex < context.accessPoints.count {
                let point = context.accessPoints[failure.findingIndex]
                let zone = point.useZone.shape
                for item in context.floorItems where item.id != point.itemID {
                    let shape = item.footprint.shape
                    guard shape.distance(to: zone) <= prepared.constants.minimumPassageWidth + 1e-9 else { continue }
                    let away = (item.position - point.useZone.center).normalized
                    guard away.length > 1e-9 else { continue }
                    add(item.id, axes.filter { $0.dot(away) > 0.2 }, clear: nil, phrase: phrase)
                }
            }
        default:
            break
        }

        // Every item that may move may also slide along a wall it stands against, both ways.
        let constants = prepared.constants
        let step = 0.01
        let limit = Int((options.maximumDisplacementPerItem / step + 1e-9).rounded(.down))
        var seenPoses: Set<RepairPose> = []
        for plan in plans {
            let item = layout.items[plan.index]
            let walls = room.walls.filter { RoomDirections.isAgainst(item, $0, constants: constants) }
            var directions = plan.directions
            for wall in walls { directions += [wall.segment.direction, -wall.segment.direction] }
            var seen: [Vec2] = []
            for direction in directions where direction.length > 1e-9 {
                let unit = direction.normalized
                guard !seen.contains(where: { $0.dot(unit) > 1 - 1e-9 }) else { continue }
                seen.append(unit)
                guard let start = original.item(item.id)?.position else { continue }
                for k in 1...max(limit, 1) {
                    var moved = item
                    moved.position = rounded(item.position + unit * (Double(k) * step))
                    guard moved.position.distance(to: start) <= options.maximumDisplacementPerItem + 1e-9 else { break }
                    if let clear = plan.clear, !clear(moved.footprint) { continue }
                    guard walls.allSatisfy({ RoomDirections.isAgainst(moved, $0, constants: constants) }) else {
                        continue
                    }
                    guard seenPoses.insert(RepairPose(moved)).inserted else { continue }
                    moves.singles.append(
                        Move(index: plan.index, item: moved, ruleID: failure.ruleID, phrase: plan.phrase))
                }
            }
        }
        return moves
    }

    /// The four directions of the room's main axes (`RoomDirections.mainDirection`), as unit vectors.
    private func roomAxes() -> [Vec2] {
        let radians = directions.mainDirection * .pi / 180
        let along = Vec2(x: cos(radians), z: sin(radians))
        let across = Vec2(x: -along.z, z: along.x)
        return [along, across, -along, -across]
    }

    /// The outward normals of each zone's edges, and the shortest way out of each zone.
    private func zoneDirections(_ shape: ConvexShape, _ zones: [ConvexShape]) -> [Vec2] {
        var directions: [Vec2] = []
        for zone in zones {
            if let push = shape.minimumTranslation(awayFrom: zone) { directions.append(push.normalized) }
            // Across each edge, either way; stepping into the zone never clears it, so only the outward way is taken.
            for edge in zone.edges where edge.length > 1e-9 {
                let normal = Vec2(x: -edge.direction.z, z: edge.direction.x)
                directions += [normal, -normal]
            }
        }
        return directions
    }

    /// The items nearest the blocked route's narrowest point on either side of it, with the way each moves away from
    /// it; a side whose nearest obstacle is a wall or a feature has none. `nil` when no route is found.
    private func blockedSides(of failure: RepairFailure, context: RuleContext) -> [(String, Vec2)]? {
        let points = context.accessPoints
        // The passage finding at this index belongs to the access point at the same index.
        guard failure.findingIndex < points.count, !context.entries.isEmpty else { return nil }
        let point = points[failure.findingIndex]
        let entryID = failure.finding.openingIDs.first
        guard let entry = context.entries.first(where: { $0.id == entryID }) ?? context.entries.first,
            let route = context.widestRoute(from: entry, to: point)
        else {
            // No route leaves the entry: move the item itself.
            return nil
        }
        let across = Vec2(x: -route.direction.z, z: route.direction.x)
        let origin = route.narrowest
        var nearest: [Double: (distance: Double, id: String?)] = [1: (.infinity, nil), -1: (.infinity, nil)]
        func consider(_ point: Vec2, id: String?) {
            let offset = point - origin
            let side = offset.dot(across)
            guard abs(side) > 1e-9 else { return }
            let key: Double = side > 0 ? 1 : -1
            let distance = offset.length
            if distance < nearest[key]!.distance - 1e-9 { nearest[key] = (distance, id) }
        }
        for item in context.floorItems {
            consider(closestPoint(on: item.footprint.shape, to: origin), id: item.id)
        }
        for feature in prepared.blockingFeatures {
            consider(closestPoint(on: feature.footprint.shape, to: origin), id: nil)
        }
        for wall in prepared.room.walls { consider(wall.segment.closestPoint(to: origin), id: nil) }
        var sides: [(String, Vec2)] = []
        for key in [1.0, -1.0] {
            if let id = nearest[key]?.id { sides.append((id, across * key)) }
        }
        return sides
    }

    /// The items that pinch the widest route toward the failure's access point: every floor item within half a walkway
    /// and 5 cm of the route, with the way from the route to it, where it comes nearest. A walkway between two chairs
    /// in a row is as narrow beside each of them.
    private func pinchingItems(of failure: RepairFailure, context: RuleContext) -> [(String, Vec2)] {
        let points = context.accessPoints
        guard failure.findingIndex < points.count, !context.entries.isEmpty else { return [] }
        let point = points[failure.findingIndex]
        let entryID = failure.finding.openingIDs.first
        guard let entry = context.entries.first(where: { $0.id == entryID }) ?? context.entries.first,
            let route = context.widestRoute(from: entry, to: point)
        else { return [] }
        var samples: [Vec2] = []
        for (a, b) in zip(route.points, route.points.dropFirst()) {
            let steps = max(Int((a.distance(to: b) / 0.05).rounded(.up)), 1)
            for step in 0...steps { samples.append(a + (b - a) * (Double(step) / Double(steps))) }
        }
        let reach = prepared.constants.minimumPassageWidth / 2 + 0.05
        var pinching: [(String, Vec2)] = []
        for item in context.floorItems where item.id != point.itemID {
            let shape = item.footprint.shape
            var best: (distance: Double, away: Vec2)?
            for sample in samples {
                let nearest = closestPoint(on: shape, to: sample)
                let distance = nearest.distance(to: sample)
                guard distance <= reach, distance < (best?.distance ?? .infinity) - 1e-9 else { continue }
                let away = (nearest - sample).normalized
                if away.length > 1e-9 { best = (distance, away) }
            }
            if let best { pinching.append((item.id, best.away)) }
        }
        return pinching
    }

    private func sidePairs(_ sides: Sides) -> [RepairCandidate] {
        let step = 0.01
        let limit = Int((options.maximumDisplacementPerItem / step + 1e-9).rounded(.down))
        let a = current.items[sides.first.index]
        let b = current.items[sides.second.index]
        let constants = prepared.constants
        let wallsOfA = prepared.room.walls.filter { RoomDirections.isAgainst(a, $0, constants: constants) }
        let wallsOfB = prepared.room.walls.filter { RoomDirections.isAgainst(b, $0, constants: constants) }
        var pairs: [RepairCandidate] = []
        for total in 2...(2 * limit) {
            for k in max(1, total - limit)...min(limit, total - 1) {
                var movedA = a
                movedA.position = rounded(a.position + sides.first.direction * (Double(k) * step))
                var movedB = b
                movedB.position = rounded(b.position + sides.second.direction * (Double(total - k) * step))
                // An item that was against a wall stays against it.
                guard wallsOfA.allSatisfy({ RoomDirections.isAgainst(movedA, $0, constants: constants) }),
                    wallsOfB.allSatisfy({ RoomDirections.isAgainst(movedB, $0, constants: constants) })
                else { continue }
                let moves = [
                    Move(index: sides.first.index, item: movedA, ruleID: sides.ruleID, phrase: sides.phrase),
                    Move(index: sides.second.index, item: movedB, ruleID: sides.ruleID, phrase: sides.phrase),
                ]
                if let pair = candidate(changing: moves) { pairs.append(pair) }
            }
            if pairs.count >= budgets.pairs { break }
        }
        return pairs
    }

    /// The candidate that makes `moves` from the current layout, or `nil` when an item would end up further than
    /// `maximumDisplacementPerItem` from where it stood.
    private func candidate(changing moves: [Move]) -> RepairCandidate? {
        var layout = current
        var reasons: [String: (ruleID: RuleID, phrase: String)] = [:]
        var items: [(index: Int, item: PlacedItem)] = moves.map { ($0.index, $0.item) }
        for move in moves {
            layout.items[move.index] = move.item
            reasons[move.item.id] = (move.ruleID, move.phrase)
        }
        // What rests on a moved item moves with it, as one body.
        let movedIDs = Set(moves.map(\.item.id))
        for move in moves {
            for (index, moved) in carry(current.items[move.index], to: move.item) where !movedIDs.contains(moved.id) {
                layout.items[index] = moved
                items.append((index, moved))
            }
        }
        var moved = 0
        var displacement = 0.0
        var rotation = 0.0
        for (item, start) in zip(layout.items, original.items) where restsOn[item.id] == nil {
            let distance = item.position.distance(to: start.position)
            let turn = abs(signedTurn(from: start.yawDegrees, to: item.yawDegrees))
            if distance > 1e-9 || item.size != start.size { moved += 1 }
            if distance > options.maximumDisplacementPerItem + 1e-9 { return nil }
            displacement += distance
            rotation += turn
        }
        return RepairCandidate(
            items: items, itemsMoved: moved, displacement: displacement, rotation: rotation,
            order: moves.map(\.index).sorted(), reasons: reasons, strands: strandedItem(in: layout))
    }

    /// How far a piece may move out from under the wall-mounted item hung over it, along the wall, before the move is
    /// refused: 0.15 m (6″). A TV over its stand or art over a sofa is hung for that piece; repair does not move it,
    /// and a piece that slides further than this from under it leaves it hung over nothing. Source: interpretation
    /// (ruling of 2026-09-29 on the M2 chunk B review's finding 4).
    static let hangingTolerance = 0.15

    /// The first wall-mounted item that `layout` leaves more than `hangingTolerance` further from the piece it was hung
    /// over than it stood at the start, along its wall or from the piece's footprint, as "item over piece"; `nil` when there is none.
    private func strandedItem(in layout: Layout) -> String? {
        for (itemID, pieceID, offset, gap) in hungOver {
            guard let item = layout.item(itemID), let piece = layout.item(pieceID) else { continue }
            // Out from under it along the wall, or straight out from the wall.
            let along = abs((item.position - piece.position).dot(item.footprint.right))
            let away = closestPoint(on: piece.footprint.shape, to: item.position).distance(to: item.position)
            if along > offset + Self.hangingTolerance + 1e-9 || away > gap + Self.hangingTolerance + 1e-9 {
                return "\(itemID) over \(pieceID)"
            }
        }
        return nil
    }

    /// The items resting on `item`, directly or through another, moved and turned with it from where it stands to
    /// `moved`, with their layout indices.
    ///
    /// When `snapping`, a rider that was already on one of the room's directions keeps its turn, and any other takes its
    /// own snap target when it has one: a snap squares things, and must not turn a square lamp off square.
    private func carry(_ item: PlacedItem, to moved: PlacedItem, snapping: Bool = false) -> [(Int, PlacedItem)] {
        guard let riders = carried[item.id] else { return [] }
        let turn = signedTurn(from: item.yawDegrees, to: moved.yawDegrees)
        return riders.compactMap { id in
            guard let index = current.items.firstIndex(where: { $0.id == id }) else { return nil }
            var rider = current.items[index]
            let offset = (rider.position - item.position).rotated(byDegrees: turn)
            rider.position = rounded(moved.position + offset)
            if snapping, directions.nearest(to: rider.yawDegrees).difference <= 1e-9 {
                // Already square: it stays as it is.
            } else if snapping, let own = directions.snapped(rider.yawDegrees) {
                rider.yawDegrees = own
            } else {
                rider.yawDegrees = RoomDirections.clean(rider.yawDegrees + turn)
            }
            return (index, rider)
        }
    }

    /// Each surface item (not a ceiling light) that rests on another item, and that item, as `Resting.supports` reads
    /// it with `tolerance` (`RuleConstants.restingTolerance`), so repair carries a rider with the item `windowBlocking`
    /// counts it with.
    static func restingItems(in layout: Layout, tolerance: Double) -> [String: String] {
        Resting.supports(of: layout.items, tolerance: tolerance)
    }

    /// Each wall-mounted item hung over a floor piece (not a rug): the piece whose footprint comes within
    /// `hangingTolerance` of the item's center and whose top is at or below the item's bottom, nearest first; with how
    /// far the item's center stands from the piece's along the wall.
    static func wallItemsOverPieces(
        in layout: Layout, tolerance: Double
    ) -> [(item: String, piece: String, offset: Double, gap: Double)] {
        layout.items.filter { $0.mount == .wall }.compactMap { item in
            let pieces = layout.items.filter { piece in
                piece.mount == .floor && piece.kind != .rug
                    && piece.elevation + piece.size.height <= item.elevation + tolerance + 1e-9
            }.map {
                (piece: $0, gap: closestPoint(on: $0.footprint.shape, to: item.position).distance(to: item.position))
            }
            .filter { $0.gap <= hangingTolerance + 1e-9 }
            guard let nearest = pieces.min(by: { $0.gap < $1.gap - 1e-9 }) else { return nil }
            let along = abs((item.position - nearest.piece.position).dot(item.footprint.right))
            return (item.id, nearest.piece.id, along, nearest.gap)
        }
    }

    /// Makes the failure's items smaller, width first and then depth, in 0.05 m steps within their kind's typical
    /// sizes, for `RepairOptions.allowResize`.
    private mutating func resize(
        _ target: RepairFailure, counts: [String: Int], bestUnderFloor: inout Double?, nearestRefusal: inout String??
    ) -> RepairCandidate? {
        for id in target.itemIDs {
            guard let index = current.items.firstIndex(where: { $0.id == id }), !current.items[index].locked,
                heldBy[id] == nil,
                current.items[index].mount == .floor
            else { continue }
            for size in smallerSizes(of: current.items[index]) {
                let resized = resizedItem(current.items[index], to: size)
                guard
                    var candidate = candidate(changing: [
                        Move(index: index, item: resized, ruleID: target.ruleID, phrase: "resize")
                    ])
                else { continue }
                candidate.reasons[id] = (target.ruleID, "clear \(target.ruleID)")
                guard affordable(1) == 1 else { return nil }
                guard remember(candidate) else { continue }
                let outcome = judge(for: target, counts: counts)(candidate, screen: true)
                switch outcome {
                case .accepted: return candidate
                case .underFloor(let score, _):
                    bestUnderFloor = max(bestUnderFloor ?? score, score)
                    if nearestRefusal == nil { nearestRefusal = .some(nil) }
                case .zeroes, .worsensIgnored:
                    if nearestRefusal == nil { nearestRefusal = outcome.refusal }
                default: break
                }
            }
        }
        return nil
    }

    // MARK: - What would fit

    private func slotReport(for itemID: String) -> SlotReport {
        guard let index = current.items.firstIndex(where: { $0.id == itemID }) else {
            return SlotReport(itemID: itemID, largestFit: nil, freeSlots: [])
        }
        let item = current.items[index]
        var largest: ItemSize?
        for size in [item.size] + smallerSizes(of: item) {
            if let evaluationCap, evaluations.value >= evaluationCap { break }
            var layout = current
            layout.items[index] = resizedItem(item, to: size)
            let report = catalog.evaluate(
                prepared: prepared, layout: layout, mode: .hardOnly, profile: profile, counting: evaluations)
            let failing = report.findings.contains {
                $0.severity == .hard && $0.status == .fail && $0.itemIDs.contains(itemID)
            }
            if !failing {
                largest = size
                break
            }
        }
        let others = current.items.filter { $0.id != itemID && $0.occupiesFloor }.map(\.footprint)
        let shape = item.footprint.shape
        let slots = WallSlots.find(
            in: prepared, occupied: others, depth: item.size.depth, height: item.elevation + item.size.height
        ).filter { slot in
            guard let wall = prepared.room.wall(slot.wallID) else { return false }
            let run = Segment(a: wall.segment.point(at: slot.start), b: wall.segment.point(at: slot.end))
            return distance(from: shape, to: run) <= SlotReport.nearbyDistance + 1e-9
        }
        return SlotReport(itemID: itemID, largestFit: largest, freeSlots: slots)
    }

    /// The item's size inside its kind's typical sizes, then smaller: each width from its own down in 0.05 m steps,
    /// and for each width each depth from its own down, largest width first. The item's own size is not included.
    private func smallerSizes(of item: PlacedItem) -> [ItemSize] {
        let typical = item.kind.typicalSize
        func steps(from value: Double, in range: ClosedRange<Double>) -> [Double] {
            let top = min(max(value, range.lowerBound), range.upperBound)
            var values: [Double] = []
            var next = top
            while next >= range.lowerBound - 1e-9 {
                values.append((next * 1e6).rounded() / 1e6)
                next -= 0.05
            }
            return values
        }
        var sizes: [ItemSize] = []
        for width in steps(from: item.size.width, in: typical.width) {
            for depth in steps(from: item.size.depth, in: typical.depth) {
                let size = ItemSize(width: width, depth: depth, height: item.size.height)
                if size != item.size { sizes.append(size) }
            }
        }
        return sizes
    }

    /// `item` at `size`, the width shrunk about its center and the depth with its back kept where it is.
    private func resizedItem(_ item: PlacedItem, to size: ItemSize) -> PlacedItem {
        var resized = item
        resized.size = size
        let forward = item.footprint.forward
        resized.position = rounded(item.position + forward * ((size.depth - item.size.depth) / 2))
        return resized
    }

    /// " 3 moves that clear it were refused by the caller." and " 3 moves that clear it were not made, because they would
    /// take an item into or out of a closet.", each only when there are any.
    private func refusedSentence() -> String {
        func moves(_ count: Int) -> String {
            " \(count) move\(count == 1 ? " that clears it was" : "s that clear it were") "
        }
        var text = ""
        if refusedByPredicate > 0 { text += moves(refusedByPredicate) + "refused by the caller." }
        if refusedByRegion > 0 {
            text +=
                moves(refusedByRegion) + "not made, because \(refusedByRegion == 1 ? "it" : "they") would take an item "
                + "\(ClosetRegions.regionChange)."
        }
        return text
    }

    private func strandedSentence() -> String {
        guard !strandedMoves.isEmpty else { return "" }
        let parts = strandedMoves.sorted { $0.key < $1.key }.map { what, count in
            let pair = what.components(separatedBy: " over ")
            return "\(count) move\(count == 1 ? "" : "s") would leave \(pair[0]) no longer over \(pair.last ?? "")"
        }
        return " Not made: " + parts.joined(separator: "; ") + " (more than "
            + "\(Length.feetAndInches(Self.hangingTolerance)) out from under it)."
    }

    private func slotSentence(_ slot: SlotReport) -> String {
        var parts: [String] = []
        let item = slot.itemID
        if let fit = slot.largestFit {
            parts.append(
                " \(item) would fit where it stands at \(Length.feetAndInches(fit.width)) wide and "
                    + "\(Length.feetAndInches(fit.depth)) deep.")
        } else {
            parts.append(" No size of \(item)'s kind fits where it stands.")
        }
        let width = current.item(item)?.size.width ?? 0
        let runs = slot.freeSlots.filter { $0.length >= width - 1e-9 }.map {
            "\($0.wallID) from \(Length.feetAndInches($0.start)) to \(Length.feetAndInches($0.end))"
        }
        if !runs.isEmpty {
            parts.append(" Free wall within 6′ 7″ that \(item) would fit: \(runs.joined(separator: "; ")).")
        }
        return parts.joined()
    }

    // MARK: - Results

    private func message(of failure: RepairFailure) -> String {
        failure.finding.message
    }

    private func floorMessage(after score: Double, clearing ruleID: RuleID?, nearestCost: String? = nil) -> String {
        let what = ruleID.map { "Clearing \($0)" } ?? "The repaired layout"
        let cost = nearestCost.flatMap { $0.isEmpty ? nil : " The nearest refused move costs most in \($0)." } ?? ""
        return
            "\(what) would lower the soft score from \(format(inputReport.softScore)) to \(format(score)), under the "
            + "floor of \(format(floor)) (\(format(options.softScoreFloor * 100, digits: 0))% of the original); "
            + "the original is kept with its failure named." + cost
    }

    /// " sofa-1 is locked and not moved.", for the locked items in the way of a failure other items could not clear,
    /// and " dresser-2 stays: …" for those only this repair holds.
    private func lockedSentence(_ locked: [String]) -> String {
        let owners = locked.filter { !isHeld($0) }
        let held = locked.filter(isHeld)
        var sentences = ""
        if !owners.isEmpty {
            sentences += " \(owners.joined(separator: ", ")) \(owners.count == 1 ? "is" : "are") locked and not moved."
        }
        if !held.isEmpty {
            sentences +=
                " \(held.joined(separator: ", ")) \(held.count == 1 ? "stays" : "stay"): \(Self.leavesClosetItems)."
        }
        return sentences
    }

    /// Whether the caller, and not the owner, keeps this item where it stands, or the item it carries
    /// (`RepairOptions.heldItemIDs`).
    private func isHeld(_ id: String) -> Bool {
        options.heldItemIDs.contains(current.item(id)?.locked == true ? id : heldBy[id] ?? id)
    }

    private static let leavesClosetItems = "this repair leaves a closet's items where they stand"

    private func format(_ value: Double, digits: Int = 2) -> String {
        String(format: "%.\(digits)f", value)
    }

    private func rejected(_ rejection: RepairResult.Rejection) -> RepairResult {
        let log = original.items.map { item -> RepairEntry in
            if rejection.itemIDs.contains(item.id) {
                return RepairEntry(
                    itemID: item.id, action: .rejected, ruleID: rejection.ruleID, displacement: 0, rotation: 0,
                    note: rejection.message)
            }
            return RepairEntry(
                itemID: item.id, action: .kept, ruleID: nil, displacement: 0, rotation: 0, note: "Left where it was.")
        }
        return RepairResult(
            layout: nil, report: inputReport, log: log, itemsMoved: 0, itemsSnapped: 0, totalDisplacement: 0,
            softScoreBefore: inputReport.softScore, softScoreAfter: nil, rejection: rejection,
            snapsRefusedForScore: snapsRefusedForScore)
    }

    private func finished(_ report: RuleReport) -> RepairResult {
        var log: [RepairEntry] = []
        var moved = 0
        var snapped = 0
        var total = 0.0
        for (start, item) in zip(original.items, current.items) {
            let displacement = item.position.distance(to: start.position)
            let rotation = signedTurn(from: start.yawDegrees, to: item.yawDegrees)
            let turned = abs(rotation) > 1e-9
            // Set on the piece under it by the settle, or moved up or down with what it rests on, which was.
            // The whole vertical move, which for an item set on a piece that then settled itself is both steps.
            var vertical: String?
            let rise = item.elevation - start.elevation
            let verb = "\(rise < 0 ? "Lowered" : "Raised") \(Length.feetAndInches(abs(rise)))"
            if let settle = settled[item.id] {
                vertical = "\(verb) onto \(settle.onto) to rest on it"
            } else if let base = settledWith[item.id] {
                vertical = "\(verb) with \(base), which it rests on"
            }
            if let support = restsOn[item.id], displacement > 1e-9 || turned {
                // It moved with what it rests on, which the support's entry counts. The reason is the moved floor item's,
                // found by walking down the supports; a support only snapped gives `alignment`.
                var base = support
                var reason = reasons[base]
                while reason == nil, let below = restsOn[base] {
                    base = below
                    reason = reasons[base]
                }
                let note =
                    reason == nil
                    ? "Moved and turned with \(support), which it rests on, as that was squared to the room "
                        + "(\(Length.feetAndInches(displacement)))."
                    : "Moved with \(support), which it rests on (\(Length.feetAndInches(displacement)))."
                if let vertical {
                    // Set down by the settle, or with what was: the settle's entry, whatever its support did after.
                    if settled[item.id] != nil { moved += 1 }
                    log.append(
                        RepairEntry(
                            itemID: item.id, action: .shifted, ruleID: "surfaceSupported", displacement: displacement,
                            rotation: rotation,
                            note: "\(vertical). Then " + note.prefix(1).lowercased() + note.dropFirst()))
                    continue
                }
                log.append(
                    RepairEntry(
                        itemID: item.id, action: reason == nil ? .snapped : .shifted,
                        ruleID: reason?.ruleID ?? "alignment", displacement: displacement, rotation: rotation,
                        note: note))
                continue
            }
            if turned { snapped += 1 }
            total += displacement
            let turnNote =
                turned
                ? "turned \(degrees(abs(rotation)))° \(rotation < 0 ? "clockwise" : "counterclockwise") onto the "
                    + "room's direction at \(degrees(item.yawDegrees))°" : ""
            if displacement > 1e-9, reasons[item.id] == nil, let anchor = snapMoved[item.id] {
                // Turned with the piece it serves about that piece's center: a snap, which also moved it.
                snapped += turned ? 0 : 1
                let partnerNote = turned ? turnNote : "turned with \(anchor), which it serves"
                log.append(
                    RepairEntry(
                        itemID: item.id, action: .snapped, ruleID: "alignment", displacement: displacement,
                        rotation: rotation,
                        note:
                            partnerNote.prefix(1).uppercased() + partnerNote.dropFirst()
                            + ", about the center of \(anchor), which moved it \(Length.feetAndInches(displacement))."))
                continue
            }
            if item.size != start.size {
                moved += 1
                let reason = reasons[item.id]
                log.append(
                    RepairEntry(
                        itemID: item.id, action: .resized, ruleID: reason?.ruleID, displacement: displacement,
                        rotation: rotation,
                        note:
                            "Made \(Length.feetAndInches(item.size.width)) wide and "
                            + "\(Length.feetAndInches(item.size.depth)) deep, from "
                            + "\(Length.feetAndInches(start.size.width)) by \(Length.feetAndInches(start.size.depth)), "
                            + "to \(reason?.phrase ?? "clear a hard rule")."))
            } else if displacement > 1e-9 {
                moved += 1
                let reason = reasons[item.id]
                let direction = (item.position - start.position).normalized
                var note =
                    "Moved \(Length.feetAndInches(displacement)) \(heading(direction)) to "
                    + "\(reason?.phrase ?? "clear a hard rule")"
                if turned { note += ", after it was \(turnNote)" }
                if let vertical { note += ". \(vertical) first" }
                log.append(
                    RepairEntry(
                        itemID: item.id, action: .shifted, ruleID: reason?.ruleID, displacement: displacement,
                        rotation: rotation, note: note + "."))
            } else if turned {
                log.append(
                    RepairEntry(
                        itemID: item.id, action: .snapped, ruleID: "alignment", displacement: 0, rotation: rotation,
                        note: turnNote.prefix(1).uppercased() + turnNote.dropFirst() + "."))
            } else if let vertical {
                // A settle is a move straight up or down: shifted, with no displacement in plan.
                if settled[item.id] != nil { moved += 1 }
                log.append(
                    RepairEntry(
                        itemID: item.id, action: .shifted, ruleID: "surfaceSupported", displacement: 0, rotation: 0,
                        note: vertical + "."))
            } else {
                log.append(
                    RepairEntry(
                        itemID: item.id, action: .kept, ruleID: nil, displacement: 0, rotation: 0,
                        note: "Left where it was."))
            }
        }
        return RepairResult(
            layout: current, report: report, log: log, itemsMoved: moved, itemsSnapped: snapped,
            totalDisplacement: total, softScoreBefore: inputReport.softScore, softScoreAfter: report.softScore,
            rejection: nil, snapsRefusedForScore: snapsRefusedForScore, softLosses: softLosses(in: report))
    }

    /// Degrees for a person: to a tenth, without a trailing ".0".
    private func degrees(_ value: Double) -> String {
        let text = format(value, digits: 1)
        return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
    }

    /// "toward wall-2": the wall the move heads for.
    private func heading(_ direction: Vec2) -> String {
        let walls = prepared.room.walls
        guard let wall = walls.max(by: { (-$0.inwardNormal).dot(direction) < (-$1.inwardNormal).dot(direction) })
        else { return "" }
        return "toward \(wall.id)"
    }
}

/// Outcomes written from several threads, one slot each.
private final class OutcomeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var slots: [RepairSession.Outcome?]

    init(count: Int) {
        slots = Array(repeating: nil, count: count)
    }

    func set(_ index: Int, _ outcome: RepairSession.Outcome) {
        lock.withLock { slots[index] = outcome }
    }

    var values: [RepairSession.Outcome] {
        lock.withLock { slots.map { $0 ?? .rejected } }
    }
}

/// Every unordered pair of `values`, in order.
private func pairs<Value>(of values: [Value]) -> [(Value, Value)] {
    var result: [(Value, Value)] = []
    for i in values.indices {
        for j in values.indices where j > i { result.append((values[i], values[j])) }
    }
    return result
}

/// `point` rounded to the micrometer, so a moved item's position is a clean number.
private func rounded(_ point: Vec2) -> Vec2 {
    Vec2(x: (point.x * 1e6).rounded() / 1e6, z: (point.z * 1e6).rounded() / 1e6)
}

/// The signed turn from one yaw to another, in (−180, 180], counterclockwise positive.
func signedTurn(from start: Double, to end: Double) -> Double {
    var turn = (end - start).truncatingRemainder(dividingBy: 360)
    if turn > 180 { turn -= 360 }
    if turn <= -180 { turn += 360 }
    return turn
}

/// The point of `shape` nearest `point`: `point` itself when it is inside.
private func closestPoint(on shape: ConvexShape, to point: Vec2) -> Vec2 {
    if shape.contains(point) { return point }
    var best = point
    var nearest = Double.infinity
    for edge in shape.edges {
        let candidate = edge.closestPoint(to: point)
        let distance = candidate.distance(to: point)
        if distance < nearest {
            nearest = distance
            best = candidate
        }
    }
    return best
}

/// A count of rule evaluations, safe to add to from the threads that judge candidates at once.
final class EvaluationCount: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int { lock.withLock { count } }

    func add() { lock.withLock { count += 1 } }
}

extension RuleCatalog {
    /// `evaluate(prepared:layout:mode:profile:ignores:)`, counted in `count`.
    func evaluate(
        prepared: PreparedRoom, layout: Layout, mode: EvaluationMode, profile: DesignProfile? = nil,
        ignores: IgnorePolicy = .layout, counting count: EvaluationCount
    ) -> RuleReport {
        count.add()
        return evaluate(prepared: prepared, layout: layout, mode: mode, profile: profile, ignores: ignores)
    }
}

/// The repair of a layout with items standing in closets, in parts (decision 1316).
///
/// The room's items are repaired as a layout without closet items is, in the room. Each closet whose items the input
/// report fails on a hard rule is repaired by the same session over the closet as a small room (`PreparedRoom.closets`,
/// built by `Closet.asRoom(in:)`), its items alone, no zones, under the rules its items answer to (a walk-in's or a
/// reach-in's, `ClosetEvaluation`) and no profile, since no closet finding defers. Every snap and clearing candidate
/// of a part must keep each of its items in the region it stood in, and the caller's predicate judges the whole layout
/// a clearing candidate makes. The parts are joined in the input's item order and judged once more in the room, where a
/// hard failure rejects them (`jointRejection`); the first part rejected, the room's then each closet's in the room's
/// order, rejects the whole, a closet's reason starting "In <closet-id>: ".
///
/// Each part holds the ignored findings of its own region alone, a closet's without the closet's ID, since the closet is
/// the room there. So no part moves an item to clear a failure the owner ignored, and none makes an ignored finding
/// worse; the joined layout is held to the same, and keeps the input's list as it was (decision 1409).
struct ClosetRepair {
    let layout: Layout
    let prepared: PreparedRoom
    let options: RepairOptions
    let profile: DesignProfile?
    /// The room's items, and those of any closet that could not be prepared as a room, which the room checks.
    let roomLayout: Layout
    /// Each prepared closet holding items, in the room's closet order, with the layout of its items.
    let parts: [(closet: PreparedRoom.PreparedCloset, layout: Layout)]

    /// `nil` when no item stands in a closet the room prepares, so the caller repairs as before.
    init?(layout: Layout, prepared: PreparedRoom, options: RepairOptions, profile: DesignProfile?) {
        let regions = ClosetParts(layout, in: prepared)
        guard !regions.closets.isEmpty else { return nil }
        func ignores(of closetID: String?) -> [IgnoredFinding]? {
            let own = (layout.ignoredFindings ?? []).filter { $0.identity.closetID == closetID }.map { ignore in
                var ignore = ignore
                ignore.identity.closetID = nil
                return ignore
            }
            return own.isEmpty ? nil : own
        }
        var roomLayout = regions.room
        roomLayout.ignoredFindings = ignores(of: nil)
        let parts = regions.closets.map { part in
            var closetLayout = part.layout
            closetLayout.ignoredFindings = ignores(of: part.closet.closetID)
            return (closet: part.closet, layout: closetLayout)
        }
        self.layout = layout
        self.prepared = prepared
        self.options = options
        self.profile = profile
        self.roomLayout = roomLayout
        self.parts = parts
    }

    /// `accepting`, refusing first every layout in which an item of `layout` stands in another region than it does in
    /// `layout`; `accepting` itself in a room without closets.
    static func keepingRegions(of layout: Layout, in room: Room, accepting: (@Sendable (Layout) -> Bool)?)
        -> (@Sendable (Layout) -> Bool)?
    {
        guard room.closets?.isEmpty == false else { return accepting }
        let regions = Dictionary(
            layout.items.map { ($0.id, ClosetRegions.closetID(of: $0, in: room)) },
            uniquingKeysWith: { first, _ in first })
        return { candidate in
            candidate.items.allSatisfy { item in
                regions[item.id].map { ClosetRegions.closetID(of: item, in: room) == $0 } ?? true
            } && accepting?(candidate) != false
        }
    }

    /// The repair, and the evaluations it made: the input's report and the joined layout's in the room, and every
    /// part's. With `evaluationCap`, each part may make what the parts before it left, less the two in the room.
    func run(evaluationCap: Int?, accepting: (@Sendable (Layout) -> Bool)?) -> (result: RepairResult, evaluations: Int)
    {
        let catalog = RuleCatalog.standard
        let inputReport = catalog.evaluate(prepared: prepared, layout: layout, mode: .full, profile: profile)
        var evaluations = 1
        let original = layout
        func capLeft() -> Int? { evaluationCap.map { max($0 - evaluations - 1, 1) } }
        // `items` replaced in the input by ID: the whole layout a part's candidate makes.
        @Sendable func whole(_ items: [PlacedItem]) -> Layout {
            let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var joined = original
            joined.items = original.items.map { byID[$0.id] ?? $0 }
            return joined
        }
        // A part's candidate is judged as the whole layout it makes.
        let acceptsWhole = Self.keepingRegions(of: layout, in: prepared.room, accepting: accepting)
        let acceptsPart: @Sendable (Layout) -> Bool = { acceptsWhole?(whole($0.items)) != false }
        let keepsWhole = Self.keepingRegions(of: layout, in: prepared.room, accepting: nil)
        let keepsPart: @Sendable (Layout) -> Bool = { keepsWhole?(whole($0.items)) != false }

        var results: [(closetID: String?, result: RepairResult)] = []
        var room = RepairSession(
            layout: roomLayout, prepared: prepared, options: options, budgets: .standard, probe: nil,
            evaluationCap: capLeft(), profile: profile, accepting: acceptsPart, keepsRegions: keepsPart)
        results.append((nil, room.run()))
        evaluations += room.evaluations.value

        let failing = Set(
            inputReport.findings.filter { $0.severity == .hard && $0.status == .fail }.flatMap(\.itemIDs))
        for (closet, closetLayout) in parts where results.allSatisfy({ $0.result.rejection == nil }) {
            guard closetLayout.items.contains(where: { failing.contains($0.id) }) else { continue }
            let closetCatalog = RuleCatalog(
                rules: closet.isWalkIn
                    ? ClosetEvaluation.walkInRules(of: catalog) : ClosetEvaluation.reachInRules(of: catalog))
            var session = RepairSession(
                layout: closetLayout, prepared: closet.room, options: options, budgets: .standard, probe: nil,
                evaluationCap: capLeft(), profile: nil, accepting: acceptsPart, keepsRegions: keepsPart,
                catalog: closetCatalog, geometric: RepairSession.geometricRules(of: closetCatalog))
            results.append((closet.closetID, session.run()))
            evaluations += session.evaluations.value
        }

        // Every item's entry, in the input's order, from the part that holds it.
        var entries: [String: RepairEntry] = [:]
        for part in results {
            for var entry in part.result.log {
                if let closetID = part.closetID, entry.action == .rejected {
                    entry.note = ClosetRegions.messagePrefix(closetID) + entry.note
                }
                entries[entry.itemID] = entry
            }
        }
        let log = layout.items.map { item in
            entries[item.id]
                ?? RepairEntry(
                    itemID: item.id, action: .kept, ruleID: nil, displacement: 0, rotation: 0,
                    note: "Left where it was.")
        }
        let snapsRefused = results.reduce(0) { $0 + $1.result.snapsRefusedForScore }

        func rejected(_ rejection: RepairResult.Rejection) -> (result: RepairResult, evaluations: Int) {
            let kept = log.map { entry -> RepairEntry in
                guard rejection.itemIDs.contains(entry.itemID) else {
                    return RepairEntry(
                        itemID: entry.itemID, action: .kept, ruleID: nil, displacement: 0, rotation: 0,
                        note: "Left where it was.")
                }
                // Its part may have moved it, when only the joined layout is rejected.
                return entry.action == .rejected
                    ? entry
                    : RepairEntry(
                        itemID: entry.itemID, action: .rejected, ruleID: rejection.ruleID, displacement: 0,
                        rotation: 0, note: rejection.message)
            }
            return (
                RepairResult(
                    layout: nil, report: inputReport, log: kept, itemsMoved: 0, itemsSnapped: 0,
                    totalDisplacement: 0, softScoreBefore: inputReport.softScore, softScoreAfter: nil,
                    rejection: rejection, snapsRefusedForScore: snapsRefused),
                evaluations
            )
        }

        for part in results {
            guard var rejection = part.result.rejection else { continue }
            if let closetID = part.closetID {
                rejection.message = ClosetRegions.messagePrefix(closetID) + rejection.message
            }
            return rejected(rejection)
        }

        let joined = whole(results.flatMap { $0.result.layout?.items ?? [] })
        let report = catalog.evaluate(prepared: prepared, layout: joined, mode: .full, profile: profile)
        evaluations += 1
        // Each part kept the floor on its own score; the whole layout's is what a caller reads.
        let floor = options.softScoreFloor * inputReport.softScore
        let worsened = IgnoredFindings.worsened(before: inputReport.ignores, after: report.ignores)
        if let rejection = Self.jointRejection(
            of: report, from: inputReport.softScore, floor: floor, worsened: worsened)
        {
            return rejected(rejection)
        }
        return (
            RepairResult(
                layout: joined, report: report, log: log,
                itemsMoved: results.reduce(0) { $0 + $1.result.itemsMoved },
                itemsSnapped: results.reduce(0) { $0 + $1.result.itemsSnapped },
                totalDisplacement: results.reduce(0) { $0 + $1.result.totalDisplacement },
                softScoreBefore: inputReport.softScore, softScoreAfter: report.softScore, rejection: nil,
                snapsRefusedForScore: snapsRefused, softLosses: results.flatMap(\.result.softLosses)),
            evaluations
        )
    }

    /// Why the joined parts are no repair: `report`, the joined layout's in the room, still has a hard failure, makes the
    /// ignored finding `worsened` worse, or has a soft score under `floor`; `nil` when they are one. No part leaves a hard
    /// failure of its own, so a first rejection means the parts and the whole were judged differently.
    static func jointRejection(
        of report: RuleReport, from before: Double, floor: Double, worsened: RuleIgnore? = nil
    ) -> RepairResult.Rejection? {
        guard report.isValid else {
            let failure = RepairFailure.all(in: report).first
            return RepairResult.Rejection(
                reason: .noMoveWithinLimit, ruleID: failure?.ruleID, itemIDs: failure?.itemIDs ?? [],
                message: ClosetRegions.jointRepairOpening + " still break a hard rule: "
                    + (failure?.finding.message ?? "the original is kept."))
        }
        if let worsened {
            return RepairResult.Rejection(
                reason: .zeroedSoftFinding, ruleID: worsened.identity.ruleID, itemIDs: worsened.identity.itemIDs,
                message: ClosetRegions.jointRepairOpening
                    + " would make the ignored \(RepairSession.worsening(worsened)); the original is kept.")
        }
        guard report.softScore >= floor - 1e-9 else {
            return RepairResult.Rejection(
                reason: .softScoreFloor, ruleID: nil, itemIDs: [],
                message: ClosetRegions.jointRepairOpening
                    + String(
                        format: " would lower the soft score from %.2f to "
                            + "%.2f, under the floor of %.2f; the original is kept with its failure named.",
                        before, report.softScore, floor))
        }
        return nil
    }
}
