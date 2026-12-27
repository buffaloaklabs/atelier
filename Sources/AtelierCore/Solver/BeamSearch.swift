import Foundation

/// A partial layout the beam search keeps: the kept items and the intent items placed so far, the optional items it
/// dropped, and how it ranks.
struct BeamState: Sendable {
    var items: [PlacedItem]
    var dropped: [String]
    var hardFailures: Int
    var score: Double
    var preferences: Int
    /// Whether the item this state placed last leaves one of its dependents no pose (`BeamSearch.roomFirst`): such a
    /// state ranks after those with as many hard failures that leave room.
    var cramped = false
}

/// Places an intent's items one at a time, keeping the best `SolverOptions.beamWidth` partial layouts (`ARCHITECTURE.md`,
/// "The search").
///
/// For each state and the next item, the proposer is asked for `posesPerItem` poses at each of the item's sizes (a
/// rug's from what stands on it), and the poses are taken in turn across the sizes, up to `posesPerItem` in all: every
/// one passes `QuickChecks` and breaks no relation's sense, since the proposer offers no other. Each is scored with the
/// rule engine in `.scores` mode on the partial layout, where a rule with nothing to check yet is not applicable and
/// does not count; under a profile the state's score is the objective with the fit read on the pose measures alone
/// (`SolverSearch.objective(_:of:complete:)`). The states kept are the best `beamWidth` of all, by
/// `LayoutSolver.rank`, without duplicates. A required item with no pose ends its state, with the proposer's reason;
/// an optional item with none is dropped from it and the reason kept.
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
        /// The evaluations the lookaheads made judging seated `around` members (`roomFirst`), outside the beam's
        /// budget, at most half of it; the search charges them.
        var lookaheadEvaluations = 0
    }

    /// Runs the beam over `order` within `budget`. The lookaheads' judging of seated `around` members comes on top of
    /// it, at most `lookaheadShare` of each step's share, and at most `lookaheadBudget` in all when it is given (the
    /// second pass's, which must fit in what the search has left after its own budget).
    func run(order: [ItemIntent], budget: inout Int, generator: SeededGenerator, lookaheadBudget: Int? = nil)
        -> Outcome
    {
        let options = search.options
        var states = [BeamState(items: search.kept, dropped: [], hardFailures: 0, score: 1, preferences: 0)]
        var dropReasons: [String: String] = [:]
        var lookaheadEvaluations = 0
        let stepBudget = budget / max(order.count, 1)
        for (step, item) in order.enumerated() {
            // A canceled solve stops between items; `SolverRun.run` reports it before reading the outcome.
            if Task.isCancelled {
                return Outcome(
                    complete: [], ended: nil, dropReasons: dropReasons, lookaheadEvaluations: lookaheadEvaluations)
            }
            let perStep = min(stepBudget, budget)
            let perState = max(1, min(options.posesPerItem, perStep / max(states.count, 1)))
            // What each state's lookahead may spend judging seated `around` members: `lookaheadShare` of a step's
            // share, so the lookahead spends at most that share of the beam's budget on top of it, and within what is
            // left of `lookaheadBudget`.
            var lookaheadLimit = Int(Double(min(perStep, budget)) * Self.lookaheadShare) / max(states.count, 1)
            if let lookaheadBudget {
                lookaheadLimit = min(
                    lookaheadLimit, max(lookaheadBudget - lookaheadEvaluations, 0) / max(states.count, 1))
            }
            let stepGenerator = generator.split(step)
            // The candidates of each state, from the proposer.
            let expansions = ParallelWork.map(states.count, workers: search.workers) { index in
                let expansion = expand(
                    states[index], item: item, limit: options.posesPerItem, generator: stepGenerator.split(index))
                let ordered = roomFirst(
                    expansion.candidates, for: item, in: states[index], wanted: perState,
                    generator: stepGenerator.split(index), evaluationLimit: lookaheadLimit,
                    more: {
                        expand(
                            states[index], item: item, limit: options.posesPerItem * Self.lookaheadPoseFactor,
                            generator: stepGenerator.split(index)
                        ).candidates
                    })
                return (
                    candidates: ordered.candidates, cramped: ordered.cramped, evaluations: ordered.evaluations,
                    reason: expansion.reason
                )
            }
            // The lookaheads' evaluations of seated `around` members are counted apart, for the search to charge, so
            // they take no scoring from this step or a later one.
            lookaheadEvaluations += expansions.reduce(0) { $0 + $1.evaluations }
            // The first `perState` candidates of each state are scored on their partial layouts, as far as the budget
            // reaches.
            var jobs: [(state: Int, item: PlacedItem, cramped: Bool)] = []
            for (index, expansion) in expansions.enumerated() {
                let roomy = expansion.candidates.count - expansion.cramped
                for (position, candidate) in expansion.candidates.prefix(perState).enumerated()
                where jobs.count < budget {
                    jobs.append((index, candidate, position >= roomy))
                }
            }
            budget -= jobs.count
            var scored = score(jobs, states: states)
            // When every candidate scored adds a hard failure, the rest of the best states' candidates are scored too,
            // up to another step's share of the budget: the proposer's first poses may all block a walkway that a
            // later one leaves open.
            let fewestBefore = states.map(\.hardFailures).min() ?? 0
            if let fewest = scored.map(\.hardFailures).min(), fewest > fewestBefore {
                var more: [(state: Int, item: PlacedItem, cramped: Bool)] = []
                let extra = min(perStep, budget)
                for (index, expansion) in expansions.enumerated() {
                    let roomy = expansion.candidates.count - expansion.cramped
                    for (position, candidate) in expansion.candidates.enumerated().dropFirst(perState)
                    where more.count < extra {
                        more.append((index, candidate, position >= roomy))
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
                    child.cramped = false
                    children.append(child)
                    if dropReasons[item.id] == nil { dropReasons[item.id] = reason }
                }
            }
            guard !children.isEmpty else {
                return Outcome(
                    complete: [],
                    ended: ended ?? (item.id, "The evaluation budget was spent before \(item.id) was placed."),
                    dropReasons: dropReasons, lookaheadEvaluations: lookaheadEvaluations)
            }
            let ranked = LayoutSolver.rank(
                children.map {
                    .init(
                        hardFailures: $0.hardFailures, softScore: $0.score, dropped: $0.dropped.count,
                        preferences: $0.preferences, constants: search.room.constants)
                },
                limit: children.count)
            states = select(children, ranked: Self.roomyFirst(ranked, children))
        }
        return Outcome(
            complete: states, ended: nil, dropReasons: dropReasons, lookaheadEvaluations: lookaheadEvaluations)
    }

    /// `ranked` (indices into `children`, best first) with, among the children of each number of hard failures, those
    /// that leave their dependents room before the cramped ones, each part in its order: a lookahead's verdict ranks a
    /// pose after validity and before score, so a cramped pose that scores well now does not displace one that leaves
    /// the next item a place, also when the budget scores every pose. Where nothing is cramped, `ranked` comes back.
    static func roomyFirst(_ ranked: [Int], _ children: [BeamState]) -> [Int] {
        guard ranked.contains(where: { children[$0].cramped }) else { return ranked }
        var result: [Int] = []
        var start = 0
        while start < ranked.count {
            let failures = children[ranked[start]].hardFailures
            var end = start
            while end < ranked.count && children[ranked[end]].hardFailures == failures { end += 1 }
            let group = ranked[start..<end]
            result += group.filter { !children[$0].cramped } + group.filter { children[$0].cramped }
            start = end
        }
        return result
    }

    /// Each job's candidate standing with its state's items, scored in `.scores` mode, in job order.
    func score(_ jobs: [(state: Int, item: PlacedItem, cramped: Bool)], states: [BeamState]) -> [BeamState] {
        ParallelWork.map(jobs.count, workers: search.workers) { index -> BeamState in
            let (stateIndex, candidate, cramped) = jobs[index]
            let parent = states[stateIndex]
            let items = parent.items + [candidate]
            let layout = search.layout(items)
            let report = search.evaluate(layout, mode: .scores)
            return BeamState(
                items: items, dropped: parent.dropped, hardFailures: report.hardFailureCount,
                score: search.objective(report, of: layout, complete: false),
                preferences: search.preferences(in: layout), cramped: cramped)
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
        let items = unique.map(\.items)
        let sound = { (index: Int) in unique[index].hardFailures == fewestFailures }
        let kept = Diversity.spread(
            items, limit: search.options.beamWidth, minimumDifference: search.options.minimumDifference,
            room: search.room, anchorIDs: search.anchorIDs, eligible: sound)
        return search.reservingAxis(kept, of: items, eligible: sound)
            .map { unique[$0] }
    }

    /// The candidates for `item` in `state`: up to `limit` placed items, taken in turn across its sizes, or the
    /// proposer's reason when there is none. The proposer is asked for `posesPerItem` poses at each size, or for `limit`
    /// when that is more, so a longer list holds more poses for an item of one size too.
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
                limit: max(limit, search.options.posesPerItem), profile: search.profile)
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
        let lowFirst = SizeChooser.prefersLow(search.profile)
        guard !chairs.isEmpty else { return SizeChooser.sizes(for: item, slots: slots, lowFirst: lowFirst) }
        return SizeChooser.tableSizes(
            for: item, chairs: chairs, slots: slots, gap: search.room.constants.diningChairGap,
            pitch: search.room.constants.diningChairPitch, lowFirst: lowFirst)
    }

    /// `candidates` with those that leave a pose for every dependent of `item` (`SolverPlacementOrder.dependents`)
    /// moved to the front, in order, until `wanted` of them are found; the rest follow in their order, and those that
    /// leave a dependent no pose go last, never dropped, so the beam can still place something; how many go last comes
    /// back with them, and the states they make rank after the others with as many hard failures (`roomyFirst`). A lamp
    /// that stays beside its chair, or nightstands that flank their bed, have nowhere else to go, so a chair in a
    /// corner with no room beside it ends the lamp; a seat placed before the item it faces can leave that item no place
    /// where the seat faces it; a chair can take the last seat another chair around the table needed; a stand can stand
    /// where no wall run above it holds the TV centered on it; and seats can stand where no rug in range reaches them
    /// all (checked at each seat, for the seats standing then).
    ///
    /// When a candidate leaves a dependent no pose and fewer than `wanted` leave every one a pose, `more` is asked for a
    /// longer list (`lookaheadPoseFactor` times the poses), and those of its candidates not among `candidates` that
    /// leave every dependent a pose join the roomy ones, until `wanted`: the proposer's first poses for a stand may all
    /// be under the window, and the end of the run that leaves the TV room comes later. Where every candidate leaves
    /// room, nothing more is asked and the candidates come back as they were.
    ///
    /// When `item` is the focal item of a seat placed before it, a pose at which that seat's `facesFocalPoint` breaks
    /// counts as one that leaves no room too, so the pose the seat's own check found is the one the beam takes.
    ///
    /// Each check asks the proposer for one pose of the dependent at its smallest size (a rug's smallest is the one
    /// `SizeChooser.rugSizes` gives first, the smallest that reaches every member as its legs say). A focal item is
    /// asked for `posesPerItem` poses, and one must leave the seat's `facesFocalPoint` holding. Members of an `around`
    /// (`item` being one of them or the table they go around) are placed one after another in the check, each at its
    /// first pose, so each leaves room for the next, and once all stand the layout is judged with the hard rules
    /// (`.hardOnly`, one evaluation, counted in what comes back and charged to the search, at most `evaluationLimit` in
    /// all; past it the seats are judged by the proposer's checks alone): the seats may add no hard
    /// failure to the state's, since the proposer's checks do not see a walkway the chairs close (entry 137's sixth
    /// chair).
    func roomFirst(
        _ candidates: [PlacedItem], for item: ItemIntent, in state: BeamState, wanted: Int,
        generator: SeededGenerator, evaluationLimit: Int = 0, more: (() -> [PlacedItem])? = nil
    ) -> (candidates: [PlacedItem], cramped: Int, evaluations: Int) {
        let dependents = SolverPlacementOrder.dependentChecks(
            of: item, in: search.intent, placed: Set(state.items.map(\.id)))
        // The other half of the circle case: `item` is the focal item of seats placed before it, which it must leave
        // facing it.
        let facing = Self.facingSeats(of: item, in: search.intent, placed: state.items)
        guard !dependents.isEmpty || !facing.isEmpty else { return (candidates, 0, 0) }
        var roomy: [PlacedItem] = []
        var cramped: [PlacedItem] = []
        var unchecked: [PlacedItem] = []
        var evaluations = 0
        // Whether `candidate` leaves every dependent a pose, its checks drawing on `generator.split(1000 + index)`.
        func leavesRoom(_ candidate: PlacedItem, index: Int) -> Bool {
            let placed = state.items + [candidate]
            if !facing.isEmpty {
                let layout = search.layout(placed)
                let broken = facing.contains { relationship in
                    RelationGeometry.check(
                        relationship, in: layout, room: search.room, directions: search.room.directions,
                        constants: search.room.constants, angledFurniture: search.angledFurniture
                    ).status == .broken
                }
                if broken { return false }
            }
            var chain = placed
            var chained = false
            let fits = dependents.allSatisfy { dependent, check in
                switch check {
                case .beside, .wallPiece, .rug:
                    return !proposal(of: dependent, among: placed, limit: 1, stream: generator.split(1000 + index))
                        .poses.isEmpty
                case .around:
                    guard
                        let first = poses(of: dependent, among: chain, limit: 1, stream: generator.split(1000 + index))
                            .first
                    else { return false }
                    chain.append(first)
                    chained = true
                    return true
                case .focal(let seatID):
                    let options = poses(
                        of: dependent, among: placed, limit: search.options.posesPerItem,
                        stream: generator.split(1000 + index))
                    return options.contains { focal in
                        let layout = search.layout(placed + [focal])
                        return search.intent.relationships.contains { relationship in
                            guard case .facesFocalPoint(let id, _) = relationship, id == seatID else { return false }
                            return RelationGeometry.check(
                                relationship, in: layout, room: search.room, directions: search.room.directions,
                                constants: search.room.constants, angledFurniture: search.angledFurniture
                            ).status == .holds
                        }
                    }
                }
            }
            // Seats the proposer finds can still close a walkway, which only the rule engine sees: the members, all
            // seated, may add no hard failure to the state's (one evaluation, charged to the search).
            guard fits, chained, evaluations < evaluationLimit else { return fits }
            evaluations += 1
            return search.evaluate(search.layout(chain), mode: .hardOnly).hardFailureCount <= state.hardFailures
        }
        for (index, candidate) in candidates.enumerated() {
            guard roomy.count < wanted else {
                unchecked.append(candidate)
                continue
            }
            if leavesRoom(candidate, index: index) { roomy.append(candidate) } else { cramped.append(candidate) }
        }
        if !cramped.isEmpty, roomy.count < wanted, let more {
            var seen = Set(candidates.map { Self.key([$0]) })
            for candidate in more() where roomy.count < wanted && seen.insert(Self.key([candidate])).inserted {
                if leavesRoom(candidate, index: candidates.count + seen.count) { roomy.append(candidate) }
            }
        }
        return (roomy + unchecked + cramped, cramped.count, evaluations)
    }

    /// The proposer's poses for `item` at its smallest size among `placed` (a rug's first size, the smallest that
    /// reaches what stands on it), at most `limit`, from `stream`, and that size.
    func proposal(of item: ItemIntent, among placed: [PlacedItem], limit: Int, stream: SeededGenerator)
        -> (poses: [Pose], size: ItemSize?)
    {
        let sizes = sizes(of: item, placed: placed)
        guard let size = item.kind == .rug ? sizes.first : sizes.last else { return ([], nil) }
        var stream = stream
        let room = search.room
        let poses = PoseProposer.propose(
            for: item, size: size, relationships: search.intent.relationships, zones: search.intent.zones,
            placed: placed, in: room, directions: room.directions, generator: &stream, limit: limit,
            profile: search.profile
        ).poses
        return (poses, size)
    }

    /// `proposal(of:among:limit:stream:)`'s poses as placed items.
    func poses(of item: ItemIntent, among placed: [PlacedItem], limit: Int, stream: SeededGenerator) -> [PlacedItem] {
        let (poses, size) = proposal(of: item, among: placed, limit: limit, stream: stream)
        guard let size else { return [] }
        return poses.compactMap { PoseProposer.placedItem(item, size: size, at: $0, placed: placed, in: search.room) }
    }

    /// The `facesFocalPoint` relations of seats in `placed` whose zone's focal point is `item`: a seat placed before
    /// the item it faces (`SolverPlacementOrder`'s circle case).
    static func facingSeats(of item: ItemIntent, in intent: DesignIntent, placed: [PlacedItem]) -> [Relationship] {
        intent.relationships.filter { relationship in
            guard case .facesFocalPoint(let seatID, _) = relationship,
                let seat = placed.first(where: { $0.id == seatID }),
                case .item(let focal)? = intent.zones.first(where: { $0.id == seat.zoneID })?.focalPoint
            else { return false }
            return focal == item.id
        }
    }

    /// The share of a step's evaluations each step's lookaheads may spend judging seated `around` members, on top of
    /// the step's own: 0.5, so a beam pass spends at most 1.5 times its budget. A search parameter, as
    /// `LayoutSolver.beamBudgetShare` is. Source: interpretation.
    static let lookaheadShare = 0.5

    /// How many times `posesPerItem` poses a lookahead may draw on for candidates that leave a dependent room: 3,
    /// enough to reach both ends and the middle of a wall run at each of three sizes. Source: interpretation.
    static let lookaheadPoseFactor = 3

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
