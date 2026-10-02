import Foundation

/// A partial layout the beam search keeps: the kept items and the intent items placed so far, the optional items it
/// dropped, and how it ranks.
struct BeamState: Sendable {
    var items: [PlacedItem]
    var dropped: [String]
    var hardFailures: Int
    var score: Double
    var preferences: Int
}

/// Places an intent's items one at a time, keeping the best `SolverOptions.beamWidth` partial layouts (`ARCHITECTURE.md`,
/// "The search").
///
/// For each state and the next item, the proposer is asked for `posesPerItem` poses at each of the item's sizes (a
/// rug's from what stands on it), and the poses are taken in turn across the sizes, up to `posesPerItem` in all: every
/// one passes `QuickChecks` and breaks no relation's sense, since the proposer offers no other. Each is scored with the
/// rule engine in `.scores` mode on the partial layout, where a rule with nothing to check yet is not applicable and
/// does not count. The states kept are the best `beamWidth` of all, by `LayoutSolver.rank`, without duplicates. A
/// required item with no pose ends its state, with the proposer's reason; an optional item with none is dropped from
/// it and the reason kept.
///
/// When the budget would not cover `posesPerItem` for every state, each state gets an equal share of what a step may
/// spend (the beam's budget shared equally among the items), at least one pose, in the proposer's order.
struct BeamSearch {
    let search: SolverSearch

    struct Outcome {
        /// The complete states, best first.
        var complete: [BeamState]
        /// The item that ended every state, and why, when none was complete.
        var ended: (itemID: String, reason: String)?
        /// Why each optional item was dropped, the first reason found.
        var dropReasons: [String: String]
    }

    func run(order: [ItemIntent], budget: inout Int, generator: SeededGenerator) -> Outcome {
        let options = search.options
        var states = [BeamState(items: search.kept, dropped: [], hardFailures: 0, score: 1, preferences: 0)]
        var dropReasons: [String: String] = [:]
        let stepBudget = budget / max(order.count, 1)
        for (step, item) in order.enumerated() {
            // A canceled solve stops between items; `SolverRun.run` reports it before reading the outcome.
            if Task.isCancelled { return Outcome(complete: [], ended: nil, dropReasons: dropReasons) }
            let perStep = min(stepBudget, budget)
            let perState = max(1, min(options.posesPerItem, perStep / max(states.count, 1)))
            let stepGenerator = generator.split(step)
            // The candidates of each state, from the proposer.
            let expansions = ParallelWork.map(states.count, workers: search.workers) { index in
                let expansion = expand(
                    states[index], item: item, limit: options.posesPerItem, generator: stepGenerator.split(index))
                return (
                    candidates: roomFirst(
                        expansion.candidates, for: item, in: states[index], wanted: perState,
                        generator: stepGenerator.split(index)), reason: expansion.reason
                )
            }
            // The first `perState` candidates of each state are scored on their partial layouts, as far as the budget
            // reaches.
            var jobs: [(state: Int, item: PlacedItem)] = []
            for (index, expansion) in expansions.enumerated() {
                for candidate in expansion.candidates.prefix(perState) where jobs.count < budget {
                    jobs.append((index, candidate))
                }
            }
            budget -= jobs.count
            var scored = score(jobs, states: states)
            // When every candidate scored adds a hard failure, the rest of the best states' candidates are scored too,
            // up to another step's share of the budget: the proposer's first poses may all block a walkway that a
            // later one leaves open.
            let fewestBefore = states.map(\.hardFailures).min() ?? 0
            if let fewest = scored.map(\.hardFailures).min(), fewest > fewestBefore {
                var more: [(state: Int, item: PlacedItem)] = []
                let extra = min(perStep, budget)
                for (index, expansion) in expansions.enumerated() {
                    for candidate in expansion.candidates.dropFirst(perState) where more.count < extra {
                        more.append((index, candidate))
                    }
                }
                budget -= more.count
                scored += score(more, states: states)
            }
            var children = scored
            var ended: (itemID: String, reason: String)?
            for (index, expansion) in expansions.enumerated() where expansion.candidates.isEmpty {
                let reason = expansion.reason ?? "No pose for \(item.id) was proposed."
                if item.required {
                    if ended == nil { ended = (item.id, reason) }
                } else {
                    var child = states[index]
                    child.dropped.append(item.id)
                    children.append(child)
                    if dropReasons[item.id] == nil { dropReasons[item.id] = reason }
                }
            }
            guard !children.isEmpty else {
                return Outcome(
                    complete: [],
                    ended: ended ?? (item.id, "The evaluation budget was spent before \(item.id) was placed."),
                    dropReasons: dropReasons)
            }
            let ranked = LayoutSolver.rank(
                children.map {
                    .init(
                        hardFailures: $0.hardFailures, softScore: $0.score, dropped: $0.dropped.count,
                        preferences: $0.preferences, constants: search.room.constants)
                },
                limit: children.count)
            states = select(children, ranked: ranked)
        }
        return Outcome(complete: states, ended: nil, dropReasons: dropReasons)
    }

    /// Each job's candidate standing with its state's items, scored in `.scores` mode, in job order.
    func score(_ jobs: [(state: Int, item: PlacedItem)], states: [BeamState]) -> [BeamState] {
        ParallelWork.map(jobs.count, workers: search.workers) { index -> BeamState in
            let (stateIndex, candidate) = jobs[index]
            let parent = states[stateIndex]
            let items = parent.items + [candidate]
            let layout = search.layout(items)
            let report = RuleCatalog.standard.evaluate(prepared: search.room, layout: layout, mode: .scores)
            return BeamState(
                items: items, dropped: parent.dropped, hardFailures: report.hardFailureCount,
                score: report.softScore, preferences: search.preferences(in: layout))
        }
    }

    /// The states kept from `children` (ranked best first by `ranked`), at most `beamWidth`, without duplicates: first,
    /// in rank order among those with as few hard failures as the best, each that differs from every one kept by at
    /// least `minimumDifference` (`Diversity`'s measure, anchors' walls included), so the beam holds layouts that differ
    /// where it can without trading validity for it; then the best of the rest. They come back in rank order.
    func select(_ children: [BeamState], ranked: [Int]) -> [BeamState] {
        var seen = Set<String>()
        let unique = ranked.filter { seen.insert(Self.key(children[$0].items)).inserted }.map { children[$0] }
        let fewestFailures = unique.first?.hardFailures ?? 0
        return Diversity.spread(
            unique.map(\.items), limit: search.options.beamWidth,
            minimumDifference: search.options.minimumDifference, room: search.room, anchorIDs: search.anchorIDs,
            eligible: { unique[$0].hardFailures == fewestFailures }
        ).map { unique[$0] }
    }

    /// The candidates for `item` in `state`: up to `limit` placed items, taken in turn across its sizes, or the
    /// proposer's reason when there is none.
    func expand(_ state: BeamState, item: ItemIntent, limit: Int, generator: SeededGenerator)
        -> (candidates: [PlacedItem], reason: String?)
    {
        let room = search.room
        let sizes = sizes(of: item, placed: state.items)
        var lists: [[PlacedItem]] = []
        var reason: String?
        for (index, size) in sizes.enumerated() {
            var stream = generator.split(index)
            let proposal = PoseProposer.propose(
                for: item, size: size, relationships: search.intent.relationships, zones: search.intent.zones,
                placed: state.items, in: room, directions: room.directions, generator: &stream,
                limit: search.options.posesPerItem)
            if proposal.poses.isEmpty, let text = proposal.reason { reason = text }
            lists.append(
                proposal.poses.compactMap {
                    PoseProposer.placedItem(item, size: size, at: $0, placed: state.items, in: room)
                })
        }
        var result: [PlacedItem] = []
        var position = 0
        while result.count < limit && lists.contains(where: { position < $0.count }) {
            for list in lists where position < list.count && result.count < limit {
                result.append(list[position])
            }
            position += 1
        }
        return (result, result.isEmpty ? reason : nil)
    }

    /// The sizes the search tries for `item` among `placed`: a rug's from what stands on it, else `SizeChooser`'s for
    /// the free wall runs left.
    func sizes(of item: ItemIntent, placed: [PlacedItem]) -> [ItemSize] {
        if item.kind == .rug {
            let sizes = SizeChooser.rugSizes(
                for: item,
                serving: SizeChooser.rugMembers(of: item.id, in: search.intent.relationships, placed: placed),
                constants: search.room.constants)
            if !sizes.isEmpty { return sizes }
        }
        let slots = WallSlots.find(
            in: search.room, occupied: placed.filter(\.occupiesFloor).map(\.footprint), depth: item.depthRange.max,
            height: item.heightRange.max)
        // A table chairs go around is sized for them.
        let chairIDs = search.intent.relationships.flatMap { relationship -> [String] in
            guard case .around(let members, .item(let target)) = relationship, target == item.id else { return [] }
            return members
        }
        let chairs = search.intent.items.filter { chairIDs.contains($0.id) }
        guard !chairs.isEmpty else { return SizeChooser.sizes(for: item, slots: slots) }
        return SizeChooser.tableSizes(
            for: item, chairs: chairs, slots: slots, gap: search.room.constants.diningChairGap)
    }

    /// `candidates` with those that leave a pose for every unplaced item placed only beside or flanking `item` moved to
    /// the front, in order, until `wanted` of them are found: a lamp that stays beside its chair, or nightstands that
    /// flank their bed, have nowhere else to go, so a chair in a corner with no room beside it ends the lamp. The
    /// rest follow in their order. Each check asks the proposer for one pose of the dependent at its smallest size.
    func roomFirst(
        _ candidates: [PlacedItem], for item: ItemIntent, in state: BeamState, wanted: Int,
        generator: SeededGenerator
    ) -> [PlacedItem] {
        let dependents = search.intent.items.filter { dependent in
            !state.items.contains { $0.id == dependent.id } && dependent.id != item.id
                && PlacementOrder.isPlacedOnlyBeside(dependent, of: item.id, in: search.intent)
        }
        guard !dependents.isEmpty else { return candidates }
        let room = search.room
        var roomy: [PlacedItem] = []
        var cramped: [PlacedItem] = []
        var unchecked: [PlacedItem] = []
        for (index, candidate) in candidates.enumerated() {
            guard roomy.count < wanted else {
                unchecked.append(candidate)
                continue
            }
            let placed = state.items + [candidate]
            let fits = dependents.allSatisfy { dependent in
                guard let size = sizes(of: dependent, placed: placed).last else { return false }
                var stream = generator.split(1000 + index)
                return !PoseProposer.propose(
                    for: dependent, size: size, relationships: search.intent.relationships,
                    zones: search.intent.zones, placed: placed, in: room, directions: room.directions,
                    generator: &stream, limit: 1
                ).poses.isEmpty
            }
            if fits { roomy.append(candidate) } else { cramped.append(candidate) }
        }
        return roomy + unchecked + cramped
    }

    /// A key that two states with the same items at the same poses and sizes share.
    static func key(_ items: [PlacedItem]) -> String {
        items.sorted { $0.id < $1.id }.map { item in
            let values = [
                item.position.x * 1000, item.position.z * 1000, item.yawDegrees * 100, item.size.width * 1000,
                item.size.depth * 1000, item.elevation * 1000,
            ].map { String(Int(($0).rounded())) }
            return item.id + ":" + values.joined(separator: ",")
        }.joined(separator: ";")
    }
}
