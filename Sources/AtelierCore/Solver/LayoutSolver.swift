import Foundation

/// Turns a design intent into up to `SolverOptions.count` layouts, best first and different from each other
/// (`ARCHITECTURE.md`, "The search"). Each is valid, but for one case: kept items standing in a closet are rejoined
/// after the search, and a hard rule they fail in the closet fails in the returned report too (decision 1316), so a
/// caller that needs a valid layout reads `report.isValid`.
///
/// 1. A room with no door or passage returns no layout and says so in `roomProblem`: the rule engine reports an empty
///    layout valid in every room and every other layout invalid in that one, so nothing could be returned. An intent
///    that does not validate returns no layout and names each problem.
/// 2. `BeamSearch` places the items one at a time in `SolverPlacementOrder`, keeping the best `beamWidth` partial
///    layouts, scored in `.scores` mode. When every partial layout ends at a required item and optional items were
///    placed before it, the search runs again with the optional items placed last, so they are dropped when they leave
///    no room.
/// 3. Every complete layout is evaluated in `.full`; one that fails a hard rule goes through `LayoutRepairer` with
///    `RepairOptions.standard` and a predicate that skips any clearing move breaking a relation's sense that held
///    before the repair, so repair tries the next move; a repaired layout that still breaks one is discarded with its
///    reason.
/// 4. `HillClimb` refines the best valid layouts by small moves, turns and swaps, and every solver-placed item of
///    each is wiggled and stepped off any reading that jumps (`HillClimb.steady`). A move may not break a relation
///    that held before it; it may leave an already broken one broken, or mend it.
/// 5. The refined layouts are evaluated in `.full`; one that breaks a relation's sense is discarded, the rest are
///    ranked by `RankKey` (hard failures, then the soft score less
///    `RuleConstants.droppedItemPenalty` per dropped optional item, with ties within `rankingTieMargin` broken by
///    preferences met), with every layout that could not be made steady after the steady ones, and `Diversity`
///    chooses the returned ones.
///
/// Every evaluation the solver makes of the whole catalog (`.scores` or `.full`) counts toward
/// `SolverOptions.evaluationBudget`, and a repair counts as the evaluations it made: the final reports are kept back
/// from the start, and the repairs of complete layouts share what is left of the budget after them equally as their
/// caps, so a search never spends more than its budget, the final reports included. When a search
/// returns no valid layout (and the room and the intent are sound), it runs once more from the start with
/// `retryBudgetFactor` times the budget; the output then says so in a note and counts both searches' evaluations. A
/// search that ended at a required item no pose was proposed for, while the beam had budget left, is not run again, and
/// its note says why it ended. Under a profile that `seeksAxis`, three searches run, each within the budget, and their
/// layouts are pooled (`AxisSearch`; decision 1881). The output never depends on `workers`: parallel work draws from its own split of the
/// seeded generator and its results are merged in a fixed order.
public enum LayoutSolver {
    /// Two soft scores closer than this are a tie, broken by the preferences met: 0.005. Source: the plan (Task 7).
    public static let rankingTieMargin = 0.005

    /// The share of the evaluation budget the beam search may spend on partial layouts: 0.35; the rest goes to complete
    /// layouts, repair, hill-climbing and the final reports. Source: interpretation.
    public static let beamBudgetShare = 0.35

    /// How many of the best valid complete layouts are refined by hill-climbing, per layout returned: 2. Source:
    /// interpretation.
    public static let refinedPerReturned = 2

    /// How many rounds a climb gets in all: its equal share, then once more, when that share cut it short, with an equal
    /// share of what the others left. Source: interpretation (the controller's ruling of 2026-09-30 on the Task 9
    /// re-review's finding N3; a third round changed no fixture intent's result and lengthens the longest climb).
    static let climbRounds = 2

    /// How far below the best objective a more centered layout may score and still come first under a profile that seeks
    /// the focal axis: 0.02 (`AxisSearch`). Source: interpretation (decision 1881).
    public static let axisPreferenceMargin = 0.02

    /// The note a solve its task canceled returns, with no layout.
    public static let canceledNote = "The solve was canceled before it finished."

    /// Solves `input`. It is `async` because its callers (Task 10's intent path) are; the search itself does not
    /// suspend. A canceled calling task ends it promptly: between the beam's items, and between its stages and climb
    /// rounds, it returns no layout and the note `canceledNote`, so a canceled solve never returns a partial result. It
    /// runs on the calling task for its whole length (seconds), spreading its work over `workers` threads with
    /// `DispatchQueue.concurrentPerform`, so a caller on an actor should call it from a detached task.
    ///
    /// Kept items that stand in a closet (`ClosetRegions`) are set aside: the search places the intent around the
    /// room's kept items alone and proposes poses in the room's outline only, and every layout it returns has the
    /// closet items rejoined at their poses, its report and objective those of the rejoined layout (decision 1316).
    public static func solve(_ input: SolverInput) async -> SolverOutput {
        let closetItems = input.keptItems.filter { ClosetRegions.closetID(of: $0, in: input.room.room) != nil }
        guard !closetItems.isEmpty else { return AxisSearch.solve(input) }
        return solve(input, settingAside: closetItems)
    }

    /// `solve(_:)` with `closetItems`, kept items standing in closets, set aside and rejoined (decision 1316). An intent
    /// that does not validate against every kept item is answered as `SolverRun` answers it. The search's budget keeps
    /// back one evaluation per layout asked for, for the rejoined layouts' final reports, which `evaluations` counts.
    static func solve(_ input: SolverInput, settingAside closetItems: [PlacedItem]) -> SolverOutput {
        guard (try? input.intent.validated(in: input.room.room, keptItems: input.keptItems)) != nil else {
            return SolverRun(input: input).run()
        }
        let closetIDs = Set(closetItems.map(\.id))
        var roomInput = input
        roomInput.keptItems = input.keptItems.filter { !closetIDs.contains($0.id) }
        roomInput.options.evaluationBudget = max(input.options.evaluationBudget - max(input.options.count, 0), 0)
        var output = AxisSearch.solve(roomInput)
        let constants = input.room.constants
        for index in output.layouts.indices {
            var scored = output.layouts[index]
            scored.layout = ClosetRegions.rejoin(scored.layout, closetItems)
            scored.report = RuleCatalog.standard.evaluate(
                prepared: input.room, layout: scored.layout, mode: .full, profile: input.profile)
            // The fit reads the room's items alone (`TendencyReadings.measure`), so only the report's term changes.
            if let fit = scored.fit {
                scored.objective =
                    scored.report.softScore - constants.profileTermWeight * fit.searchMiss(constants: constants)
            }
            output.layouts[index] = scored
        }
        output.evaluations += output.layouts.count
        return output
    }

    /// What a candidate is ranked by: its hard failures, fewest first; then its score, with ties broken by the
    /// preferences met. The score is the soft score less `RuleConstants.droppedItemPenalty` for each optional item
    /// dropped (`init(hardFailures:softScore:dropped:preferences:constants:)`), in the beam and in the final choice
    /// alike, so the two stages agree.
    struct RankKey: Sendable, Equatable {
        var hardFailures: Int
        var score: Double
        var preferences: Int

        init(hardFailures: Int, score: Double, preferences: Int) {
            self.hardFailures = hardFailures
            self.score = score
            self.preferences = preferences
        }

        init(hardFailures: Int, softScore: Double, dropped: Int, preferences: Int, constants: RuleConstants) {
            self.init(
                hardFailures: hardFailures, score: softScore - constants.droppedItemPenalty * Double(dropped),
                preferences: preferences)
        }
    }

    /// The indices of `keys`, best first, at most `limit`: fewer hard failures first; among those, the best remaining
    /// soft score, where every score within `rankingTieMargin` of it is a tie broken by more preferences met, then the
    /// higher score, then the lower index.
    static func rank(_ keys: [RankKey], limit: Int) -> [Int] {
        var remaining = keys.indices.sorted { a, b in
            let (x, y) = (keys[a], keys[b])
            if x.hardFailures != y.hardFailures { return x.hardFailures < y.hardFailures }
            if x.score != y.score { return x.score > y.score }
            return a < b
        }
        var result: [Int] = []
        while !remaining.isEmpty && result.count < limit {
            let head = keys[remaining[0]]
            var best = 0
            var position = 1
            while position < remaining.count {
                let key = keys[remaining[position]]
                guard key.hardFailures == head.hardFailures, key.score >= head.score - rankingTieMargin else { break }
                let current = keys[remaining[best]]
                if key.preferences > current.preferences
                    || (key.preferences == current.preferences && key.score > current.score)
                {
                    best = position
                }
                position += 1
            }
            result.append(remaining.remove(at: best))
        }
        return result
    }
}

/// The order a search places an intent's items in. Anchors come first, by their zone's order in the intent and then
/// by ID, each after the items it waits for (`needs`), which are placed first in turn when nothing they wait for waits
/// on them; where a wait goes round in a circle (a sofa facing the coffee table that stands in front of it), the anchor
/// goes first. Then, one at a time, an item whose relations relate it to something already placed (or to the room) and
/// whose items it waits for are placed, the most constrained first (the most relations naming it); then the rest.
/// Ties break by item ID. Kept items are placed before all of these.
enum SolverPlacementOrder {
    static func order(_ intent: DesignIntent, kept: [PlacedItem]) -> [ItemIntent] {
        let zoneIndex = Dictionary(
            intent.zones.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        let byID = Dictionary(intent.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let anchors = intent.items.filter(\.isAnchor).sorted { a, b in
            let (za, zb) = (zoneIndex[a.zoneID] ?? Int.max, zoneIndex[b.zoneID] ?? Int.max)
            return za != zb ? za < zb : a.id < b.id
        }
        var placed = Set(kept.map(\.id))
        var result: [ItemIntent] = []
        // Places `id` after what it waits for; an item other than the anchor being placed is left for later when
        // what it waits for waits on it.
        func place(_ id: String, waiting: Set<String>, isRoot: Bool) -> Bool {
            if placed.contains(id) { return true }
            guard !waiting.contains(id), let item = byID[id] else { return false }
            var ready = true
            for need in needs(item, in: intent).sorted() where !placed.contains(need) {
                if !place(need, waiting: waiting.union([id]), isRoot: false) { ready = false }
            }
            guard ready || isRoot else { return false }
            placed.insert(id)
            result.append(item)
            return true
        }
        for anchor in anchors { _ = place(anchor.id, waiting: [], isRoot: true) }
        var remaining = intent.items.filter { !placed.contains($0.id) }.sorted { $0.id < $1.id }
        let naming = Dictionary(
            grouping: intent.relationships.flatMap { relationship in
                Set(relationship.itemIDs).map { ($0, relationship) }
            }, by: \.0
        ).mapValues { $0.map(\.1) }
        func constraint(_ item: ItemIntent) -> Int { naming[item.id]?.count ?? 0 }
        while !remaining.isEmpty {
            let ready = remaining.filter { needs($0, in: intent).isSubset(of: placed) }
            let related = ready.filter { isRelatedToPlaced($0, in: intent, placed: placed) }
            let pool = !related.isEmpty ? related : !ready.isEmpty ? ready : remaining
            let next = pool.min { a, b in
                let (ca, cb) = (constraint(a), constraint(b))
                return ca != cb ? ca > cb : a.id < b.id
            }!
            result.append(next)
            placed.insert(next.id)
            remaining.removeAll { $0.id == next.id }
        }
        return result
    }

    /// The intent items `item` waits for: those its own relations name, except that a seat does not wait for its rug
    /// (a rug waits for what stands on it), members of `flanking` and `around` wait only for their target, and a seat
    /// facing its zone's focal point waits for that item.
    static func needs(_ item: ItemIntent, in intent: DesignIntent) -> Set<String> {
        let ids = Set(intent.items.map(\.id))
        return Set(
            intent.relationships.filter { $0.subjects.contains(item.id) }
                .flatMap { relationship -> [String] in
                    var names = relationship.itemIDs.filter { $0 != item.id && ids.contains($0) }
                    switch relationship {
                    case .onRug(_, let rug, _) where rug != item.id: names.removeAll()
                    case .flanking(_, .item(let target)), .around(_, .item(let target)):
                        names = ids.contains(target) ? [target] : []
                    case .facesFocalPoint:
                        names = []
                        if case .item(let focal) = intent.zones.first(where: { $0.id == item.zoneID })?.focalPoint,
                            ids.contains(focal)
                        {
                            names = [focal]
                        }
                    default: break
                    }
                    return names
                })
    }

    /// Whether `item` is placed only beside or flanking the item `targetID` (`beside` and `flanking` naming it as a
    /// subject and `targetID` as the target, standing on a rug aside): the proposer then offers it nothing elsewhere.
    static func isPlacedOnlyBeside(_ item: ItemIntent, of targetID: String, in intent: DesignIntent) -> Bool {
        let placing = intent.relationships.filter { relationship in
            guard relationship.subjects.contains(item.id) else { return false }
            if case .onRug(_, let rug, _) = relationship { return rug == item.id }
            return true
        }
        return !placing.isEmpty
            && placing.allSatisfy { relationship in
                switch relationship {
                case .beside(_, .item(let target), _, _), .flanking(_, .item(let target)): target == targetID
                default: false
                }
            }
    }

    /// What a lookahead checks for one dependent of an item about to be placed (`dependentChecks(of:in:placed:)`).
    enum Lookahead: Equatable {
        /// A pose for an item placed only beside or flanking it.
        case beside
        /// A pose for the seat's focal item at which the seat's `facesFocalPoint` holds.
        case focal(seatID: String)
        /// A pose for each unplaced member of an `around`, placed one after another, adding no hard failure.
        case around
        /// A pose for a wall-mounted item `centeredOn` it.
        case wallPiece
        /// A pose for a rug under the members of its `onRug` relations that stand once it is placed.
        case rug
    }

    /// The unplaced items whose pose depends on where `item` stands, in the order a lookahead checks them, without
    /// duplicates: those placed only beside or flanking it (`isPlacedOnlyBeside`); when `item` is a seat facing its
    /// zone's focal point and that point is an unplaced item, that focal item (the circle case: the seat was placed
    /// before what it faces); the unplaced members of each `around` `item` belongs to, as a member or as the table they
    /// go around, in the relation's order; each wall-mounted item `centeredOn` `item`; and each unplaced required rug an `onRug` relation stands
    /// `item` on. An optional rug is left out: one that finds no pose is dropped at `droppedItemPenalty`, while seats
    /// set close for it can cost the layout more (in `dinner-party-hosts` the rug's lookahead took the best layout
    /// from 0.97 without the rug to 0.83 with it); a required one with no pose ends the search. The rug is checked for the members standing once `item` is, not only when `item` is the last of them: the
    /// rectangle a rug must cover only grows as members join it, so a first armchair set too far from its sofa for any
    /// rug in range leaves no second armchair that could mend it. `placed` holds the IDs already standing, kept items
    /// among them, and not `item`'s.
    static func dependents(of item: ItemIntent, in intent: DesignIntent, placed: Set<String>) -> [ItemIntent] {
        dependentChecks(of: item, in: intent, placed: placed).map(\.item)
    }

    /// `dependents(of:in:placed:)`, each with what its lookahead checks.
    static func dependentChecks(of item: ItemIntent, in intent: DesignIntent, placed: Set<String>)
        -> [(item: ItemIntent, check: Lookahead)]
    {
        let byID = Dictionary(intent.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func unplaced(_ id: String) -> Bool { id != item.id && !placed.contains(id) && byID[id] != nil }
        var result: [(item: ItemIntent, check: Lookahead)] = []
        func add(_ id: String, _ check: Lookahead) {
            guard unplaced(id), let dependent = byID[id], !result.contains(where: { $0.item.id == id }) else { return }
            result.append((dependent, check))
        }
        for dependent in intent.items where isPlacedOnlyBeside(dependent, of: item.id, in: intent) {
            add(dependent.id, .beside)
        }
        let facesFocal = intent.relationships.contains { relationship in
            if case .facesFocalPoint(let id, _) = relationship { return id == item.id }
            return false
        }
        if facesFocal, case .item(let focal)? = intent.zones.first(where: { $0.id == item.zoneID })?.focalPoint {
            add(focal, .focal(seatID: item.id))
        }
        for relationship in intent.relationships {
            guard case .around(let members, let target) = relationship,
                members.contains(item.id) || target == .item(id: item.id)
            else { continue }
            for member in members { add(member, .around) }
        }
        for relationship in intent.relationships {
            guard case .centeredOn(let id, .item(let target)) = relationship, target == item.id,
                byID[id]?.mount == .wall
            else { continue }
            add(id, .wallPiece)
        }
        let rugs = intent.relationships.compactMap { relationship -> String? in
            guard case .onRug(let members, let rug, _) = relationship, members.contains(item.id) else { return nil }
            return rug
        }
        for rug in rugs where byID[rug]?.required == true { add(rug, .rug) }
        return result
    }

    /// Whether one of `item`'s relations refers to a placed item or to the room (an opening, a fixed feature, a point on
    /// a wall, or its zone's focal point when that is not an unplaced item).
    static func isRelatedToPlaced(_ item: ItemIntent, in intent: DesignIntent, placed: Set<String>) -> Bool {
        intent.relationships.contains { relationship in
            guard relationship.itemIDs.contains(item.id) else { return false }
            if relationship.itemIDs.contains(where: { $0 != item.id && placed.contains($0) }) { return true }
            if case .facesFocalPoint = relationship,
                let focal = intent.zones.first(where: { $0.id == item.zoneID })?.focalPoint
            {
                if case .item(let id) = focal { return placed.contains(id) }
                return true
            }
            switch relationship.target {
            case .opening, .feature, .wallPoint: return true
            default: return false
            }
        }
    }
}

/// One run of the solver.
struct SolverRun {
    let input: SolverInput
    let room: PreparedRoom
    let options: SolverOptions
    let workers: Int
    let generator: SeededGenerator
    /// Whether half of the beam and half of the layouts refined are kept for those nearest the main group's focal axis
    /// (`SolverSearch.reservingAxis`; decision 1881).
    let keepsAxis: Bool

    init(input: SolverInput, keepsAxis: Bool = false) {
        self.input = input
        self.keepsAxis = keepsAxis
        room = input.room
        options = input.options
        workers =
            input.options.workers > 0
            ? input.options.workers : max(ProcessInfo.processInfo.activeProcessorCount, 1)
        generator = SeededGenerator(seed: input.seed)
    }

    /// The search, and once more with `retryBudgetFactor` times the budget when it returns no valid layout for a room
    /// with an entry and an intent that validates, unless it ended at a required item no pose was proposed for while
    /// the beam had budget left: then the retry is skipped, and its note says so. The skip is a heuristic: a larger
    /// budget scores more poses per state and can reach states that have a pose for the item, but none of the recorded
    /// searches that end this way solves at the larger budget, and the skip saves the second search.
    func run() -> SolverOutput {
        var choice: [String] = []
        return run(choice: &choice)
    }

    /// `run()`, with the notes that describe the layouts it chose (`choiceNotes`) also given in `choice`, for a caller
    /// that chooses again.
    func run(choice: inout [String]) -> SolverOutput {
        var noPose: NoPose?
        var first = search(noPose: &noPose, choice: &choice)
        guard first.layouts.isEmpty, first.roomProblem == nil, first.intentProblems.isEmpty, !Task.isCancelled,
            !first.notes.contains(LayoutSolver.canceledNote), options.retryBudgetFactor > 1,
            options.evaluationBudget > 0
        else { return first }
        if let noPose {
            first.notes.insert(
                "The search ended at \(noPose.itemID), for which no pose was proposed, with \(noPose.left) of the "
                    + "beam's \(noPose.share) evaluations left, so it was not run again with a larger budget.", at: 0)
            return first
        }
        var larger = input
        larger.options.evaluationBudget = options.evaluationBudget * options.retryBudgetFactor
        var ignored: NoPose?
        var second = SolverRun(input: larger, keepsAxis: keepsAxis).search(noPose: &ignored, choice: &choice)
        second.evaluations += first.evaluations
        second.notes.insert(
            "No valid layout with \(options.evaluationBudget) evaluations budgeted (\(first.evaluations) spent), so "
                + "the search ran again with \(larger.options.evaluationBudget) budgeted.", at: 0)
        return second
    }

    /// A required item the beam ended at because no pose was proposed for it in any state, while the beam had
    /// evaluations left (`left` of its `share`).
    struct NoPose {
        var itemID: String
        var left: Int
        var share: Int
    }

    /// One search within `options.evaluationBudget`; `noPose` is set when it ended at an item with no pose while the
    /// beam had budget left, and `choice` holds the notes on the layouts chosen, which `notes` holds too.
    func search(noPose: inout NoPose?, choice: inout [String]) -> SolverOutput {
        func output(
            layouts: [ScoredLayout] = [], unplaced: [UnplacedItem] = [],
            failedRelationships: [FailedRelationship] = [], roomProblem: String? = nil,
            intentProblems: [String] = [], evaluations: Int = 0, notes: [String] = [], unjudged: Int = 0
        ) -> SolverOutput {
            SolverOutput(
                layouts: layouts, unplaced: unplaced, failedRelationships: failedRelationships,
                roomProblem: roomProblem, intentProblems: intentProblems, evaluations: evaluations,
                seed: input.seed, notes: notes, unjudgedCompleteLayouts: unjudged)
        }
        guard !room.entries.isEmpty else {
            return output(
                roomProblem:
                    "The room has no door or passage, so no layout in it can be valid (passageConnectivity): "
                    + "every layout fails until an entry is added.")
        }
        let intent: DesignIntent
        do {
            intent = try input.intent.validated(in: room.room, keptItems: input.keptItems)
        } catch {
            return invalidIntent(error)
        }
        var budget = EvaluationBudget(total: max(options.evaluationBudget, 0))
        let search = SolverSearch(
            intent: intent, kept: input.keptItems, room: room, options: options, workers: workers,
            provenance: LayoutProvenance(
                path: .intent, model: input.model, createdAt: input.createdAt, profileID: input.profile?.id),
            profile: input.profile, ignoredFindings: input.ignoredFindings, keepsAxis: keepsAxis)

        // The beam search, and again with optional items last when every partial layout ended at a required item.
        let order = SolverPlacementOrder.order(intent, kept: input.keptItems)
        let share = Int(Double(budget.total) * LayoutSolver.beamBudgetShare)
        var beamBudget = share
        var beamShare = share
        var beam = BeamSearch(search: search).run(
            order: order, budget: &beamBudget, generator: generator.split(0))
        // The lookaheads' judging of seated `around` members is charged too, outside the beam's share.
        budget.used += share - beamBudget + beam.lookaheadEvaluations
        if Task.isCancelled { return output(evaluations: budget.used, notes: [LayoutSolver.canceledNote]) }
        if beam.complete.isEmpty, let ended = beam.ended,
            let at = order.firstIndex(where: { $0.id == ended.itemID }),
            order[..<at].contains(where: { !$0.required })
        {
            let reordered = order.filter(\.required) + order.filter { !$0.required }
            let again = min(share, budget.remaining)
            beamBudget = again
            beamShare = again
            // Its lookaheads may spend only what the search has left after the pass's own budget, so the two passes
            // together stay within the search's budget.
            let second = BeamSearch(search: search).run(
                order: reordered, budget: &beamBudget, generator: generator.split(1),
                lookaheadBudget: max(budget.remaining - again, 0))
            budget.used += again - beamBudget + second.lookaheadEvaluations
            beam = second
            if Task.isCancelled { return output(evaluations: budget.used, notes: [LayoutSolver.canceledNote]) }
        }
        guard !beam.complete.isEmpty else {
            // No state had a pose for the item, with beam budget left. A larger budget scores more poses per state and
            // can reach other states, which may have one, so the retry is skipped not because it cannot help but
            // because none of the recorded searches that end this way solves at four times the budget, and the skip
            // saves the second search (entry 182).
            if let ended = beam.ended, beamBudget > 0 {
                noPose = NoPose(itemID: ended.itemID, left: beamBudget, share: beamShare)
            }
            var unplaced: [UnplacedItem] = []
            if let ended = beam.ended { unplaced.append(UnplacedItem(itemID: ended.itemID, reason: ended.reason)) }
            var notes: [String] = []
            if beam.ended == nil {
                notes.append("The evaluation budget of \(budget.total) was spent before any layout was complete.")
            }
            return output(unplaced: unplaced, evaluations: budget.used, notes: notes)
        }

        // Complete layouts: judged in full, repaired when a hard rule fails.
        let refineLimit = max(options.count, 1) * LayoutSolver.refinedPerReturned
        let finished = search.finish(beam.complete, wanted: refineLimit, budget: &budget)
        if Task.isCancelled { return output(evaluations: budget.used, notes: [LayoutSolver.canceledNote]) }
        var budgetNotes: [String] = []
        if finished.unjudged > 0 {
            budgetNotes.append(
                "\(finished.unjudged) complete layout\(finished.unjudged == 1 ? " was" : "s were") dropped unjudged: "
                    + "the evaluation budget of \(budget.total) was spent.")
        }
        guard !finished.candidates.isEmpty else {
            return output(
                unplaced: [], failedRelationships: finished.failedRelationships, evaluations: budget.used,
                notes: finished.rejections + budgetNotes, unjudged: finished.unjudged)
        }

        // Refinement of the best valid layouts, then the final reports, ranking and choice.
        let refined = search.refine(
            finished.candidates, budget: &budget, generator: generator.split(2),
            limit: refineLimit)
        if Task.isCancelled { return output(evaluations: budget.used, notes: [LayoutSolver.canceledNote]) }
        // Every solver-placed item of each refined layout is wiggled, and stepped off a reading that jumps.
        let keptIDs = Set(input.keptItems.map(\.id))
        let climber = HillClimb(search: search)
        // First every wiggle of every item of every layout at once, spread over the workers; then the few layouts with
        // an item on a jump are steadied one by one.
        let checks: [(layout: Int, item: String)] = refined.indices.flatMap { index in
            refined[index].layout.items.map(\.id).filter { !keptIDs.contains($0) }.map { (index, $0) }
        }
        let wiggleCount = HillClimb.wiggles.count
        let objectives = refined.map { search.objective($0.report, of: $0.layout) }
        // The final reports are kept back.
        let affordable = min(checks.count, max(budget.remaining - refined.count, 0) / max(wiggleCount, 1))
        let shaky = ParallelWork.map(affordable * wiggleCount, workers: workers) { job -> Bool in
            let (index, id) = checks[job / wiggleCount]
            let candidate = refined[index]
            return climber.moves(
                candidate.layout, id, by: HillClimb.wiggles[job % wiggleCount], from: candidate.report,
                score: objectives[index])
        }
        budget.used += affordable * wiggleCount
        var suspects = Array(repeating: [String](), count: refined.count)
        for (position, check) in checks.enumerated() {
            let shaken =
                position >= affordable || shaky[position * wiggleCount..<(position + 1) * wiggleCount].contains(true)
            if shaken && !suspects[check.layout].contains(check.item) { suspects[check.layout].append(check.item) }
        }
        let steadyLimit = refined.isEmpty ? 0 : max(budget.remaining - refined.count, 0) / refined.count
        let steadied = ParallelWork.map(refined.count, workers: workers) { index -> HillClimb.Steady in
            let candidate = refined[index]
            guard !suspects[index].isEmpty else {
                return HillClimb.Steady(
                    layout: candidate.layout, report: candidate.report, stepped: [], unsteady: [], evaluations: 0)
            }
            return climber.steady(
                candidate.layout, report: candidate.report, items: suspects[index],
                recheck: candidate.layout.items.map(\.id).filter { !keptIDs.contains($0) },
                evaluationLimit: steadyLimit)
        }
        budget.used += steadied.reduce(0) { $0 + $1.evaluations }
        let finals = ParallelWork.map(refined.count, workers: workers) { index -> ScoredLayout in
            let candidate = refined[index]
            let steady = steadied[index]
            let report = search.evaluate(steady.layout, mode: .full)
            let fit = search.fit(steady.layout)
            return ScoredLayout(
                layout: steady.layout, report: report, repairLog: candidate.repairLog,
                droppedItemIDs: candidate.dropped, preferencesMet: search.preferences(in: steady.layout),
                preferencesTotal: search.preferencesTotal(in: steady.layout), steppedItemIDs: steady.stepped,
                unsteadyItemIDs: steady.unsteady, fit: fit,
                objective: fit.map { _ in search.objective(report, fit: fit) })
        }
        budget.used += finals.count
        let (valid, brokenAtEnd, yawReasons) = search.returnable(finals)
        // Ranked as the beam ranks, with every layout that could not be made steady after those that could.
        let byScore = LayoutSolver.rank(
            valid.map {
                .init(
                    hardFailures: 0, softScore: $0.objective ?? $0.report.softScore, dropped: $0.droppedItemIDs.count,
                    preferences: $0.preferencesMet, constants: room.constants)
            },
            limit: valid.count
        ).map { valid[$0] }
        let ranked =
            byScore.filter { $0.unsteadyItemIDs.isEmpty } + byScore.filter { !$0.unsteadyItemIDs.isEmpty }
        var chosen = Diversity.choose(
            ranked, count: max(options.count, 0), minimumDifference: options.minimumDifference, room: room,
            anchorIDs: search.anchorIDs)
        for index in chosen.indices {
            chosen[index].layout.id = "solution-\(index + 1)"
            chosen[index].layout.name = "Solution \(index + 1)"
        }
        var notes = finished.rejections + budgetNotes
        // Under a profile, a layout dropped for a yaw its profile does not allow says so; none is dropped without one.
        notes += yawReasons.prefix(3)
        if chosen.isEmpty { notes += brokenAtEnd.prefix(3).map(\.reason) }
        choice = Self.choiceNotes(chosen, ranked: ranked.count, options: options)
        notes += choice
        if budget.used >= budget.total {
            notes.append("The evaluation budget of \(budget.total) was spent.")
        }
        let unplaced = (chosen.first?.droppedItemIDs ?? []).map { id in
            UnplacedItem(itemID: id, reason: beam.dropReasons[id] ?? "Dropped so the required items would fit.")
        }
        var failed: [FailedRelationship] = []
        if chosen.isEmpty {
            for relation in finished.failedRelationships + brokenAtEnd
            where !failed.contains(where: { $0.index == relation.index }) {
                failed.append(relation)
            }
        }
        return output(
            layouts: chosen, unplaced: unplaced, failedRelationships: failed, evaluations: budget.used, notes: notes,
            unjudged: finished.unjudged)
    }

    /// What a solve says of the layouts it chose from `ranked` ones: fewer than asked for, and those stepped off or left
    /// on a reading that jumps.
    static func choiceNotes(_ chosen: [ScoredLayout], ranked: Int, options: SolverOptions) -> [String] {
        var notes: [String] = []
        if chosen.count < options.count {
            let alike = ranked - chosen.count
            notes.append(
                "\(chosen.count) layout\(chosen.count == 1 ? "" : "s") of the \(options.count) asked for: "
                    + (alike > 0
                        ? "\(alike) other\(alike == 1 ? " was" : "s were") within "
                            + "\(Length.feetAndInches(options.minimumDifference)) of a chosen one."
                        : "no other valid layout was found."))
        }
        let stepped = chosen.filter { !$0.steppedItemIDs.isEmpty }.count
        let unsteady = chosen.filter { !$0.unsteadyItemIDs.isEmpty }.count
        if stepped > 0 {
            notes.append(
                "\(stepped) layout\(stepped == 1 ? " had items" : "s had items") stepped off a reading that jumps "
                    + "under a 1 mm move or a 0.1° turn.")
        }
        if unsteady > 0 {
            notes.append(
                "\(unsteady) layout\(unsteady == 1 ? " has" : "s have") an item on a reading that jumps under a 1 mm "
                    + "move or a 0.1° turn, and rank\(unsteady == 1 ? "s" : "") after the steady ones.")
        }
        return notes
    }

    /// No layout for an intent that does not validate: each problem of a relation as a failed relation, each problem
    /// of an item as an unplaced item, and every problem in `intentProblems` with its path.
    private func invalidIntent(_ error: ValidationError) -> SolverOutput {
        var failed: [FailedRelationship] = []
        var unplaced: [UnplacedItem] = []
        for issue in error.issues {
            let parts = issue.path.split(separator: "/")
            guard parts.count >= 2, let index = Int(parts[1]) else { continue }
            if parts[0] == "relationships", index < input.intent.relationships.count {
                failed.append(FailedRelationship(index: index, reason: issue.problem))
            } else if parts[0] == "items", index < input.intent.items.count {
                unplaced.append(UnplacedItem(itemID: input.intent.items[index].id, reason: issue.problem))
            }
        }
        return SolverOutput(
            layouts: [], unplaced: unplaced, failedRelationships: failed, roomProblem: nil,
            intentProblems: error.issues.map(\.description), evaluations: 0, seed: input.seed)
    }
}

/// How many evaluations of the whole catalog the solver has made, of how many it may.
struct EvaluationBudget {
    var total: Int
    var used = 0

    var remaining: Int { max(total - used, 0) }
}

/// What every stage of one search reads: the intent, the room, the options and the layouts it builds.
struct SolverSearch: Sendable {
    let intent: DesignIntent
    let kept: [PlacedItem]
    let room: PreparedRoom
    let options: SolverOptions
    let workers: Int
    /// What every layout records of where it came from: the intent path, the intent's model and `createdAt`.
    let provenance: LayoutProvenance
    let zones: [Zone]
    /// The intent's anchors, whose walls `Diversity` compares.
    let anchorIDs: Set<String>
    /// The design profile the search works within; `nil` for none (`SolverInput.profile`).
    let profile: DesignProfile?
    /// The ignored findings every layout carries; `nil` for none (`SolverInput.ignoredFindings`).
    let ignoredFindings: [IgnoredFinding]?
    /// Whether half of the beam and of the layouts refined are kept for those nearest the axis (`reservingAxis`).
    let keepsAxis: Bool

    init(
        intent: DesignIntent, kept: [PlacedItem], room: PreparedRoom, options: SolverOptions, workers: Int,
        provenance: LayoutProvenance, profile: DesignProfile? = nil, ignoredFindings: [IgnoredFinding]? = nil,
        keepsAxis: Bool = false
    ) {
        self.profile = profile
        self.keepsAxis = keepsAxis
        self.ignoredFindings = ignoredFindings
        self.intent = intent
        self.kept = kept
        self.room = room
        self.options = options
        self.workers = workers
        self.provenance = provenance
        zones = intent.zones.map { Zone(id: $0.id, purpose: $0.purpose, focalPoint: $0.focalPoint) }
        anchorIDs = Set(intent.items.filter(\.isAnchor).map(\.id))
    }

    /// A layout of `items`, the kept items first as given and then the intent's in the intent's order.
    func layout(_ items: [PlacedItem]) -> Layout {
        let keptIDs = Set(kept.map(\.id))
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ordered = kept + intent.items.compactMap { byID[$0.id] }
        let intentIDs = Set(intent.items.map(\.id))
        let extra = items.filter { !keptIDs.contains($0.id) && !intentIDs.contains($0.id) }
        return Layout(
            id: "solution", roomID: room.room.id, name: "Solution", items: ordered + extra, zones: zones,
            style: intent.style, rationale: intent.rationale, provenance: provenance,
            ignoredFindings: ignoredFindings)
    }

    /// `kept` (indices into `candidates`, best first) as it is; when the search `keepsAxis`, with half its places given
    /// to those candidates `eligible` accepts whose items miss the focal axis least (`ProfileFit.axisMiss`), the rest
    /// of `kept` keeping theirs in order. Candidates with no main group to read take no place.
    func reservingAxis(_ kept: [Int], of candidates: [[PlacedItem]], eligible: (Int) -> Bool) -> [Int] {
        let reserve = keepsAxis ? kept.count / 2 : 0
        guard reserve > 0, candidates.count > kept.count else { return kept }
        let pool = candidates.indices.filter(eligible)
        let misses = ParallelWork.map(pool.count, workers: workers) {
            fit(layout(candidates[pool[$0]]), complete: false)?.axisMiss(constants: room.constants)
        }
        var measured: [(index: Int, miss: Double)] = []
        for (index, miss) in zip(pool, misses) {
            if let miss { measured.append((index, miss)) }
        }
        measured.sort { a, b in a.miss != b.miss ? a.miss < b.miss : a.index < b.index }
        let nearest: [Int] = measured.prefix(reserve).map { $0.index }
        let added = nearest.filter { !kept.contains($0) }
        let staying = kept.filter { nearest.contains($0) }
        let others = kept.filter { !nearest.contains($0) }
        let places = max(kept.count - staying.count - added.count, 0)
        var result: [Int] = staying
        result += others.prefix(places)
        result += added
        return result.sorted()
    }

    /// Whether the search's profile `allowsAngledFurniture`, so `faces` and `facesFocalPoint` accept an item's
    /// `ProfileYaws` (`RelationGeometry.check(…angledFurniture:)`); `false` with no profile.
    var angledFurniture: Bool { profile?.allowsAngledFurniture == true }

    /// `layout` judged by the rule catalog in `mode`, under the search's profile: every evaluation the search makes.
    func evaluate(_ layout: Layout, mode: EvaluationMode) -> RuleReport {
        RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: mode, profile: profile)
    }

    /// The fit of `layout` to the search's profile, `nil` with none. A partial layout (`complete` false) is judged on
    /// the pose measures alone (`TendencyMeasure.isPoseMeasure`), whose value on it estimates the complete layout's;
    /// the counts and `openFloor` read what the intent places, so they enter only on complete layouts.
    func fit(_ layout: Layout, complete: Bool = true) -> ProfileFit? {
        guard let profile else { return nil }
        let readings = TendencyReadings.measure(layout, in: room)
        return ProfileFit.fit(
            complete ? readings : readings.poseMeasuresOnly(), profile: profile, constants: room.constants)
    }

    /// What the search maximizes for `layout`, whose report under the profile is `report`: the soft score less
    /// `RuleConstants.profileTermWeight` × the fit's graded miss (`ProfileFit.searchMiss`, the reported miss with a
    /// bounded tail past its cap), so the term is at most the weight × (1 + `profileMissTailShare`), 0.048, below
    /// `droppedItemPenalty`; a term, never a screen, since a room may not meet a profile at all. With no profile it is
    /// the soft score itself.
    func objective(_ report: RuleReport, of layout: Layout, complete: Bool = true) -> Double {
        objective(report, fit: fit(layout, complete: complete))
    }

    /// `objective(_:of:complete:)` with the fit already measured.
    func objective(_ report: RuleReport, fit: ProfileFit?) -> Double {
        guard let fit else { return report.softScore }
        return report.softScore - room.constants.profileTermWeight * fit.searchMiss(constants: room.constants)
    }

    /// Whether `item`'s yaw is one the search may return under the profile: one of the room's allowed yaws; for a rug
    /// under a profile that `allowsRugsOffDirections`, also one turned `profileRugTurn` either way from them; and for
    /// floor furniture with a front under a profile that `allowsAngledFurniture`, a yaw of its `ProfileYaws` set where
    /// it stands (the room's yaws, the 15° steps the set keeps, and for a lounge seat the yaw facing its zone's focal
    /// point), the one set every reader checks against. Within 1e-6°.
    func yawIsAllowed(_ item: PlacedItem, in layout: Layout) -> Bool {
        func on(_ yaws: [Double]) -> Bool {
            yaws.contains { RoomDirections.difference($0, item.yawDegrees, period: 360) <= 1e-6 }
        }
        let roomYaws = room.directions.yaws
        if on(roomYaws) { return true }
        guard let profile else { return false }
        if item.kind == .rug {
            guard profile.allowsRugsOffDirections else { return false }
            let turn = room.constants.profileRugTurn
            return on(roomYaws.flatMap { [$0 + turn, $0 - turn] })
        }
        guard profile.allowsAngledFurniture, ProfileYaws.gainsExtraYaws(item) else { return false }
        let zone = item.zoneID.flatMap { layout.zone($0) }
        return on(ProfileYaws.yaws(for: item, zone: zone, in: room, layout: layout, angled: true))
    }

    /// The first item not kept whose yaw `yawIsAllowed` refuses, with a reason; `nil` with no profile, which leaves
    /// every yaw on the room's allowed directions.
    func yawProblem(in layout: Layout) -> (itemID: String, reason: String)? {
        guard profile != nil else { return nil }
        let keptIDs = Set(kept.map(\.id))
        for item in layout.items where !keptIDs.contains(item.id) && !yawIsAllowed(item, in: layout) {
            return (
                item.id,
                "\(item.id) stands at " + String(format: "%.1f°", item.yawDegrees)
                    + ", not a yaw its profile allows where it stands."
            )
        }
        return nil
    }

    /// Under a profile that `allowsAngledFurniture`, turns each lounge seat not kept or locked whose yaw a move left
    /// off its allowed yaws (one that faced its focal point from where it stood, or the focal item moved) to the yaw of
    /// its set nearest the yaw facing the focal point from where it stands now, and adds it to `changed`; nothing with
    /// any other profile or none. What rests on the seat, followed through stacks, turns with it about its center and is
    /// added too (decision 2000); a seat that carries a kept or locked item stays, as that item does. The climb, steadying
    /// and the repairs inside the search re-aim this way, and the turn is judged with the move that caused it.
    func reaim(_ layout: inout Layout, changed: inout [String]) {
        guard let profile, profile.allowsAngledFurniture else { return }
        let keptIDs = Set(kept.map(\.id))
        // Read before anything turns, and only when a seat does.
        var stacks: [String: [String]]?
        for index in layout.items.indices {
            let item = layout.items[index]
            guard !keptIDs.contains(item.id), !item.locked, item.kind.isLoungeSeat, ProfileYaws.gainsExtraYaws(item),
                !yawIsAllowed(item, in: layout)
            else { continue }
            let zone = item.zoneID.flatMap { layout.zone($0) }
            guard let focal = ProfileYaws.focalYaw(for: item, zone: zone, in: room, layout: layout) else { continue }
            let yaws = ProfileYaws.yaws(for: item, zone: zone, in: room, layout: layout, angled: true)
            guard let nearest = ProfileYaws.nearest(to: focal, in: yaws) else { continue }
            let carried =
                stacks ?? RepairSession.stacks(in: layout, tolerance: room.constants.restingTolerance).carried
            stacks = carried
            let riders = layout.items.indices.filter { carried[item.id]?.contains(layout.items[$0].id) == true }
            guard !riders.contains(where: { layout.items[$0].locked || keptIDs.contains(layout.items[$0].id) })
            else { continue }
            layout.items[index].yawDegrees = nearest
            if !changed.contains(item.id) { changed.append(item.id) }
            let turn = nearest - item.yawDegrees
            for rider in riders {
                let offset = layout.items[rider].position - item.position
                layout.items[rider].position = item.position + offset.rotated(byDegrees: turn)
                layout.items[rider].yawDegrees = Angle.normalized(layout.items[rider].yawDegrees + turn)
                if !changed.contains(layout.items[rider].id) { changed.append(layout.items[rider].id) }
            }
        }
    }

    /// The preferences the intent's relations meet in `layout`.
    func preferences(in layout: Layout) -> Int {
        intent.relationships.reduce(0) { total, relationship in
            total
                + RelationGeometry.check(
                    relationship, in: layout, room: room, directions: room.directions, constants: room.constants,
                    angledFurniture: angledFurniture
                ).preferencesMet
        }
    }

    /// How many preferences the intent's relations carry in `layout` (a pending relation carries none).
    func preferencesTotal(in layout: Layout) -> Int {
        intent.relationships.reduce(0) { total, relationship in
            total
                + RelationGeometry.check(
                    relationship, in: layout, room: room, directions: room.directions, constants: room.constants,
                    angledFurniture: angledFurniture
                ).preferencesTotal
        }
    }

    /// The first relation whose sense `layout` breaks, with its index and reason; `nil` when every one holds or is
    /// pending.
    func brokenRelation(in layout: Layout) -> (index: Int, reason: String)? {
        for (index, relationship) in intent.relationships.enumerated() {
            let check = RelationGeometry.check(
                relationship, in: layout, room: room, directions: room.directions, constants: room.constants,
                angledFurniture: angledFurniture)
            if check.status == .broken { return (index, check.reason ?? "its sense is not met") }
        }
        return nil
    }

    /// The layouts of `finals` the solver may return, in order: valid, validated, and keeping every relation's sense
    /// (a relation broken when the layout was completed, which the climb could not mend, discards it here); and the
    /// relations the discarded ones broke, the first each broke, once per relation.
    func returnable(_ finals: [ScoredLayout]) -> (
        layouts: [ScoredLayout], broken: [FailedRelationship], yawReasons: [String]
    ) {
        var broken: [FailedRelationship] = []
        var yawReasons: [String] = []
        let layouts = finals.filter { scored in
            guard scored.report.isValid, (try? scored.layout.validated(in: room.room)) != nil else { return false }
            // Under a profile, every yaw the search returns is one the profile allows where the item stands.
            if let problem = yawProblem(in: scored.layout) {
                let line = "A refined layout was dropped: \(problem.reason)"
                if !yawReasons.contains(line) { yawReasons.append(line) }
                return false
            }
            guard let relation = brokenRelation(in: scored.layout) else { return true }
            if !broken.contains(where: { $0.index == relation.index }) {
                broken.append(FailedRelationship(index: relation.index, reason: relation.reason))
            }
            return false
        }
        return (layouts, broken, yawReasons)
    }

    /// The first relation naming one of `itemIDs` (or any, when it is `nil`) whose sense `layout` breaks and `base`
    /// did not: a relation already broken in `base` and still broken is passed over, so a move that leaves a broken
    /// facing broken, or mends it, is not refused (as `ChairSpacing.crowds` passes a pair already crowded).
    func brokenRelation(
        in layout: Layout, heldIn base: Layout, naming itemIDs: Set<String>? = nil
    ) -> (index: Int, reason: String)? {
        for (index, relationship) in intent.relationships.enumerated() {
            if let itemIDs, !relatedIDs(of: relationship).contains(where: itemIDs.contains) { continue }
            let check = RelationGeometry.check(
                relationship, in: layout, room: room, directions: room.directions, constants: room.constants,
                angledFurniture: angledFurniture)
            guard check.status == .broken else { continue }
            let before = RelationGeometry.check(
                relationship, in: base, room: room, directions: room.directions, constants: room.constants,
                angledFurniture: angledFurniture)
            if before.status != .broken { return (index, check.reason ?? "its sense is not met") }
        }
        return nil
    }

    /// The items whose move can change whether `relationship` holds: those it names and, for `facesFocalPoint`, the
    /// placed item its subject's zone is arranged around, since moving that focal item turns the bearing the subject
    /// must face.
    func relatedIDs(of relationship: Relationship) -> [String] {
        var ids = relationship.itemIDs
        if case .facesFocalPoint(let subject, _) = relationship,
            let zoneID = intent.items.first(where: { $0.id == subject })?.zoneID,
            case .item(let focal)? = intent.zones.first(where: { $0.id == zoneID })?.focalPoint
        {
            ids.append(focal)
        }
        return ids
    }

    /// How repairs inside the search run: `RepairOptions.standard`; under a profile that `allowsRugsOffDirections`, rugs
    /// are not snapped back onto the room's directions, and under one that `allowsAngledFurniture`, furniture snaps onto
    /// the nearest of the profile's yaws and an item already on one stays.
    var repairOptions: RepairOptions {
        guard let profile else { return .standard }
        var options = RepairOptions.standard
        options.snapsRugs = !profile.allowsRugsOffDirections
        options.extraYaws = profile.allowsAngledFurniture
        return options
    }

    /// A complete layout that is valid, with its report and what the solver did to reach it.
    struct Candidate: Sendable {
        var layout: Layout
        var report: RuleReport
        var repairLog: [RepairEntry]
        var dropped: [String]
        var preferences: Int

    }

    /// What `finish` made of the complete layouts.
    struct Finished {
        var candidates: [Candidate]
        var failedRelationships: [FailedRelationship]
        /// Why complete layouts were discarded, one line each, first of each kind.
        var rejections: [String]
        /// Complete layouts the budget left no evaluation for, dropped unjudged.
        var unjudged: Int
    }

    /// Judges every complete layout in `.full`, then repairs those that fail a hard rule, with the kept items locked,
    /// best first, as many as the valid ones fall short of `wanted` (a repair that is rejected costs seconds, and the
    /// valid layouts already fill the refinement). Each repair skips a clearing move that breaks a relation's sense
    /// that held before it (`LayoutRepairer.repairCounting`'s `accepting`) and tries the next. A repaired layout that
    /// still breaks one, and one repair rejects, are discarded with the reason. A relation already broken in a complete
    /// layout does not discard it here: the climb may mend it, and the returned layouts are judged at the end. Returns
    /// the valid layouts, best first, without duplicates. The final reports of the layouts refined later, at most
    /// `wanted`, are kept back from the judging and the repairs, so the search stays within its budget once they are
    /// charged.
    func finish(_ all: [BeamState], wanted: Int, budget: inout EvaluationBudget) -> Finished {
        let states = Array(all.prefix(max(budget.remaining - wanted, 0)))
        budget.used += states.count
        let judged = ParallelWork.map(states.count, workers: workers) { index -> (Layout, RuleReport) in
            let layout = self.layout(states[index].items)
            return (layout, evaluate(layout, mode: .full))
        }
        var candidates: [Candidate] = []
        var invalid: [Int] = []
        // A complete layout that breaks a relation's sense is kept here (a seat placed before the focal item it faces
        // can be turned away from it once that item stands): the climb may mend it, and the layouts the solver returns
        // are judged on every relation at the end (`SolverRun.search`).
        for (index, (layout, report)) in judged.enumerated() {
            if report.isValid {
                candidates.append(
                    Candidate(
                        layout: layout, report: report, repairLog: [], dropped: states[index].dropped,
                        preferences: preferences(in: layout)))
            } else {
                invalid.append(index)
            }
        }
        let spare = max(budget.remaining - wanted, 0)
        let repairs = Array(invalid.prefix(min(max(wanted - candidates.count, 0), spare)))
        // The repairs run at once, each capped at an equal share of the budget left, so together they stay within it
        // and each one's result does not depend on the others'.
        // Under a profile that allows angled furniture, a repaired layout whose seat repair moved off the yaw facing its
        // focal point is judged once more, out of its repair's share.
        let rejudging = profile?.allowsAngledFurniture == true ? 1 : 0
        let repairCap = repairs.isEmpty ? 0 : max(spare / repairs.count - rejudging, 1)
        enum Outcome: Sendable {
            case valid(Candidate)
            case repairRejected(String)
            case brokeRelation(FailedRelationship)
        }
        let keptIDs = Set(kept.map(\.id))
        func outcome(of result: RepairResult, index: Int) -> (Outcome, rejudged: Int) {
            guard var repaired = result.layout else {
                let rejection = result.rejection
                return (
                    .repairRejected(
                        "Repair rejected a complete layout (\(rejection?.reason.rawValue ?? "unknown")"
                            + "\(rejection?.ruleID.map { ", \($0)" } ?? "")): \(rejection?.message ?? "")"), 0
                )
            }
            // Kept items come back exactly as given.
            for item in repaired.items.indices {
                if let original = kept.first(where: { $0.id == repaired.items[item].id }) {
                    repaired.items[item] = original
                }
            }
            if let broken = brokenRelation(in: repaired, heldIn: judged[index].0) {
                return (
                    .brokeRelation(
                        FailedRelationship(
                            index: broken.index, reason: "Repair moved an item so that \(broken.reason)")), 0
                )
            }
            // A seat repair moved off the yaw facing its focal point faces it again, and the layout is judged again.
            var report = result.report
            var reaimed: [String] = []
            reaim(&repaired, changed: &reaimed)
            if !reaimed.isEmpty {
                report = evaluate(repaired, mode: .full)
                guard report.isValid else {
                    return (
                        .repairRejected(
                            "Repair's layout failed a hard rule once \(reaimed.joined(separator: ", ")) faced its "
                                + "focal point again."), 1
                    )
                }
            }
            return (
                .valid(
                    Candidate(
                        layout: repaired, report: report, repairLog: result.log, dropped: states[index].dropped,
                        preferences: preferences(in: repaired))), reaimed.isEmpty ? 0 : 1
            )
        }
        let repaired = ParallelWork.map(repairs.count, workers: workers) { position -> (Outcome, Int) in
            let index = repairs[position]
            var locked = judged[index].0
            for item in locked.items.indices where keptIDs.contains(locked.items[item].id) {
                locked.items[item].locked = true
            }
            // A clearing move that breaks a relation that held before the repair is skipped for the next, judged on the
            // layout as the search would keep it (a seat re-aimed at its focal point under an angled profile), so a
            // repair slides a sofa along its wall point's normal, or moves something else, rather than off the point.
            let base = judged[index].0
            let search = self
            let (result, evaluations) = LayoutRepairer.repairCounting(
                locked, in: room, options: repairOptions, evaluationCap: repairCap, profile: profile,
                accepting: { candidate in
                    var aimed = candidate
                    var changed: [String] = []
                    search.reaim(&aimed, changed: &changed)
                    return search.brokenRelation(in: aimed, heldIn: base) == nil
                })
            let (verdict, rejudged) = outcome(of: result, index: index)
            return (verdict, evaluations + rejudged)
        }
        // A repair is charged the evaluations it made, at most its cap.
        budget.used += repaired.reduce(0) { $0 + $1.1 }
        let outcomes = repaired.map(\.0)
        var failed: [FailedRelationship] = []
        var rejections: [String] = []
        for outcome in outcomes {
            switch outcome {
            case .valid(let candidate):
                candidates.append(candidate)
            case .repairRejected(let line):
                if !rejections.contains(line) { rejections.append(line) }
            case .brokeRelation(let relation):
                if !failed.contains(where: { $0.index == relation.index }) { failed.append(relation) }
            }
        }
        var unique: [Candidate] = []
        for candidate in candidates where !unique.contains(where: { $0.layout.items == candidate.layout.items }) {
            unique.append(candidate)
        }
        let order = LayoutSolver.rank(
            unique.map {
                .init(
                    hardFailures: 0, softScore: objective($0.report, of: $0.layout), dropped: $0.dropped.count,
                    preferences: $0.preferences, constants: room.constants)
            }, limit: unique.count)
        let rejectionLines = rejections.prefix(3).map { $0 } + failed.prefix(3).map { $0.reason }
        return Finished(
            candidates: order.map { unique[$0] }, failedRelationships: failed,
            rejections: unique.isEmpty ? rejectionLines : [], unjudged: all.count - states.count)
    }

    /// Hill-climbs the first `limit` of `candidates` (best first), each from its own split of `generator`, sharing what
    /// is left of the budget after the final reports equally.
    func refine(
        _ candidates: [Candidate], budget: inout EvaluationBudget, generator: SeededGenerator, limit: Int
    ) -> [Candidate] {
        let items = candidates.map(\.layout.items)
        let chosen = reservingAxis(
            Diversity.spread(
                items, limit: limit, minimumDifference: options.minimumDifference, room: room, anchorIDs: anchorIDs),
            of: items, eligible: { _ in true }
        ).map { candidates[$0] }
        guard !chosen.isEmpty else { return [] }
        // Kept back: the final reports, and one wiggle of every solver-placed item of each layout (`steady`).
        let keptIDs = Set(kept.map(\.id))
        let wiggles = chosen.reduce(0) { total, candidate in
            total + HillClimb.wiggles.count * candidate.layout.items.filter { !keptIDs.contains($0.id) }.count
        }
        let spare = max(budget.remaining - 2 * chosen.count - wiggles, 0)
        let climber = HillClimb(search: self)
        // Each climb first gets an equal share. A climb its share cut short then goes on from where it stopped, with
        // an equal share of what the others left, for up to `climbRounds` rounds: each gets what it needs, as far as
        // the budget goes, and the shares depend only on the climbs' results, never on the order they ran in.
        var climbs = ParallelWork.map(chosen.count, workers: workers) { index -> HillClimb.Climb in
            var stream = generator.split(index)
            return climber.climb(
                chosen[index].layout, report: chosen[index].report, steps: options.hillClimbSteps,
                evaluationLimit: spare / chosen.count, generator: &stream)
        }
        for round in 1..<LayoutSolver.climbRounds where !Task.isCancelled {
            let cut = climbs.indices.filter { climbs[$0].exhausted }
            let left = spare - climbs.reduce(0) { $0 + $1.evaluations }
            guard !cut.isEmpty, left / cut.count > HillClimb.wiggles.count + 1 else { break }
            let share = left / cut.count
            let more = ParallelWork.map(cut.count, workers: workers) { position -> HillClimb.Climb in
                let index = cut[position]
                var stream = generator.split(index).split(round)
                return climber.climb(
                    climbs[index].layout, report: climbs[index].report, steps: options.hillClimbSteps,
                    evaluationLimit: share, generator: &stream)
            }
            for (position, index) in cut.enumerated() {
                let next = more[position]
                climbs[index] = HillClimb.Climb(
                    layout: next.layout, report: next.report, evaluations: climbs[index].evaluations + next.evaluations,
                    moved: climbs[index].moved + next.moved.filter { !climbs[index].moved.contains($0) },
                    exhausted: next.exhausted)
            }
        }
        budget.used += climbs.reduce(0) { $0 + $1.evaluations }
        return zip(chosen, climbs).map { candidate, climb in
            var refined = candidate
            refined.layout = climb.layout
            refined.report = climb.report
            return refined
        }
    }
}

/// Runs work for every index on up to `workers` threads and returns the results in index order, so the result never
/// depends on the number of workers or the order the work ran in.
enum ParallelWork {
    static func map<Value: Sendable>(_ count: Int, workers: Int, _ work: (Int) -> Value) -> [Value] {
        guard count > 0 else { return [] }
        let width = min(max(workers, 1), count)
        if width == 1 { return (0..<count).map(work) }
        let box = ResultBox<Value>(count: count)
        withoutActuallyEscaping(work) { work in
            let shared = UncheckedSendable(work)
            DispatchQueue.concurrentPerform(iterations: width) { _ in
                while let index = box.next() { box.set(index, shared.value(index)) }
            }
        }
        return box.values
    }
}

private struct UncheckedSendable<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

/// Results written from several threads, one slot each, and the next index to work on.
private final class ResultBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var slots: [Value?]
    private var cursor = 0

    init(count: Int) {
        slots = Array(repeating: nil, count: count)
    }

    func next() -> Int? {
        lock.withLock {
            guard cursor < slots.count else { return nil }
            defer { cursor += 1 }
            return cursor
        }
    }

    func set(_ index: Int, _ value: Value) {
        lock.withLock { slots[index] = value }
    }

    var values: [Value] {
        lock.withLock { slots.map { $0! } }
    }
}
