import Foundation

/// Refines a valid complete layout by small moves (`ARCHITECTURE.md`, "The search").
///
/// Each step picks, with the seeded generator, one of the intent's items (never a kept or locked one) among those a
/// soft finding scoring under 1 names, or that pinch one of those findings' walkways, when there are any, and one
/// move; once `widenAfter` evaluated moves in a row have gained nothing (or `steps` are drawn), every move of every
/// item is judged at once and the best that holds is kept, again, until none gains. The moves:
/// 0.05 m or 0.10 m either way along x or z; a turn to the neighboring allowed direction either way, for an item with
/// no relation that sets which way it faces and nothing resting on it; or a swap of its pose with another item of the
/// same kind and another size (each pair once), when neither carries or rests on anything. What rests on a moved item, directly or through another, moves
/// with it; a rider moved on its own must still rest on the same piece. A move is kept only when:
///
/// - the moved items pass `QuickChecks` and no relation they can change breaks that held before the move (both before
///   the rule engine runs; a relation already broken may stay broken, so the climb can mend it);
/// - the layout stays valid (`.scores` mode, one evaluation);
/// - the objective rises by more than `minimumGain` (`SolverSearch.objective`: the soft score, less the profile's term
///   under a profile);
/// - no soft finding that scored 0 before the move has its measurement moved further outside its acceptable range
///   (the controller's ruling of 2026-09-29): a finding at 0 cannot score lower, so without this a move that helps
///   one rule could push a saturated one, such as two seats already too far apart, further the wrong way;
/// - and the gain survives a wiggle: moving each moved item 1 mm along x or z, or turning it 0.1°, changes the
///   objective by at most `wiggleTolerance`, so the climb does not settle where a reading jumps (a table's side sweep
///   that just misses a sideboard's corner). At the end every item the climb moved is wiggled again, and the climb
///   steps back through its kept moves until that holds.
struct HillClimb {
    /// The least rise in the objective (`SolverSearch.objective`, the soft score with no profile) a move must bring to
    /// be kept: 0.0005. Source: the plan (Task 9).
    static let minimumGain = 0.0005

    /// The distances a move takes an item, in meters. Source: the plan (Task 9).
    static let steps = [0.05, 0.10]

    /// How many evaluated moves in a row may gain nothing before a climb widens from the items the imperfect findings
    /// name to judging every move of every item: 15. Source: interpretation (the controller's ruling of 2026-09-30
    /// on the Task 9 review's finding 3; a random draw among every item missed a single gain in 30 tries).
    static let widenAfter = 15

    let search: SolverSearch
    /// The items that may move: the intent's, never kept or locked ones.
    let movable: Set<String>
    /// Items whose yaw a relation sets, which are never turned.
    let faced: Set<String>

    init(search: SolverSearch) {
        self.search = search
        let keptIDs = Set(search.kept.map(\.id))
        movable = Set(search.intent.items.map(\.id)).subtracting(keptIDs)
        var faced = Set<String>()
        for relationship in search.intent.relationships {
            switch relationship {
            case .faces, .facesFocalPoint, .around, .seatedAt, .flanking, .againstWall, .inCorner:
                faced.formUnion(relationship.subjects)
            default: break
            }
        }
        self.faced = faced
    }

    /// The result of a climb: the layout reached, its `.scores` report (the starting report when nothing moved), the
    /// evaluations made, and the items the kept moves moved.
    struct Climb: Sendable {
        var layout: Layout
        var report: RuleReport
        var evaluations: Int
        var moved: [String]
        /// Whether the climb stopped because its evaluations ran out, rather than at a score of 1 or a local optimum.
        var exhausted: Bool
    }

    /// A move of one or two items: the items as they would stand.
    enum Move {
        case translate(String, Vec2)
        case turn(String, Double)
        case swap(String, String)
    }

    /// Climbs from `start`, whose `.scores` or `.full` report is `startReport`, for at most `steps` moves and at most
    /// `evaluationLimit` evaluations, moves and wiggles together.
    func climb(
        _ start: Layout, report startReport: RuleReport, steps: Int, evaluationLimit: Int,
        generator: inout SeededGenerator
    ) -> Climb {
        var layout = start
        var report = startReport
        let startScore = search.objective(startReport, of: start)
        var score = startScore
        var evaluations = 0
        var moved: [String] = []
        var history: [(layout: Layout, report: RuleReport, score: Double, moved: [String])] = []
        let room = search.room
        var idle = 0
        var exhausted = false
        let pinching = Self.pinching(start.items, report: startReport, constants: room.constants)
        // Room is kept for the final wiggle of everything moved.
        func reserve(_ extra: Int = 0) -> Int { Self.wiggles.count * (moved.count + extra) }
        // Focused moves first, drawn among what the imperfect findings name and what pinches their walkways.
        var focusedSteps = 0
        // A canceled task stops between moves, so a caller that no longer wants the result (the studio's Improve) does
        // not wait for the rest of the climb; a climb that is not canceled is unchanged.
        while focusedSteps < max(steps, 0), idle < Self.widenAfter, !Task.isCancelled {
            focusedSteps += 1
            // A layout scoring 1 cannot rise.
            guard score < 1 else { break }
            guard evaluations + 1 + reserve(2) <= evaluationLimit else {
                exhausted = true
                break
            }
            let supports = Resting.supports(of: layout.items, tolerance: room.constants.restingTolerance)
            let free = layout.items.filter { movable.contains($0.id) && !$0.locked }
            let candidates = Self.focus(free, report: report, pinching: pinching)
            guard !candidates.isEmpty else { break }
            let item = candidates[Int(generator.next() % UInt64(candidates.count))]
            let moves = self.moves(for: item, in: layout, supports: supports)
            guard !moves.isEmpty else {
                idle += 1
                continue
            }
            let move = moves[Int(generator.next() % UInt64(moves.count))]
            guard let (trial, changed, reaimed) = applyCounting(move, to: layout, supports: supports),
                screens(trial, changed: changed, supports: supports, from: layout)
            else { continue }
            // Seats the move re-aimed are wiggled with it, so room is kept for them too.
            if reaimed > 0 && evaluations + 1 + reserve(2 + reaimed) > evaluationLimit {
                exhausted = true
                break
            }
            evaluations += 1
            idle += 1
            let next = search.evaluate(trial, mode: .scores)
            let nextScore = search.objective(next, of: trial)
            guard qualifies(next, score: nextScore, over: report, score: score) else { continue }
            // The gain must survive a wiggle of what moved, or it is a reading that jumps, not a better layout.
            let (fragile, used) = self.fragile(trial, score: nextScore, items: changed)
            evaluations += used
            guard !fragile else { continue }
            idle = 0
            history.append((layout, report, score, moved))
            layout = trial
            report = next
            score = nextScore
            for id in changed where !moved.contains(id) { moved.append(id) }
        }
        // Then, since what narrows a walkway is often named by no finding, every move of every item is judged at once
        // and the best that holds is kept, again and again, until none gains: the layout is at a local optimum.
        while score < 1, !Task.isCancelled {
            let supports = Resting.supports(of: layout.items, tolerance: room.constants.restingTolerance)
            let free = layout.items.filter { movable.contains($0.id) && !$0.locked }
            let base = layout
            let trials = free.flatMap { self.moves(for: $0, in: base, supports: supports) }.compactMap {
                move -> (layout: Layout, changed: [String], reaimed: Int)? in
                guard let (trial, changed, reaimed) = applyCounting(move, to: base, supports: supports),
                    screens(trial, changed: changed, supports: supports, from: base)
                else { return nil }
                return (trial, changed, reaimed)
            }
            let affordable = min(trials.count, max(evaluationLimit - evaluations - reserve(2), 0))
            let partial = affordable < trials.count
            guard affordable > 0 else {
                exhausted = !trials.isEmpty
                break
            }
            let current = report
            let currentScore = score
            let judged = ParallelWork.map(affordable, workers: search.workers) { index -> (RuleReport, Double) in
                let next = search.evaluate(trials[index].layout, mode: .scores)
                return (next, search.objective(next, of: trials[index].layout))
            }
            let reports = judged.map(\.0)
            let scores = judged.map(\.1)
            evaluations += affordable
            let gains = (0..<affordable).filter {
                qualifies(reports[$0], score: scores[$0], over: current, score: currentScore)
            }.sorted {
                scores[$0] > scores[$1] || (scores[$0] == scores[$1] && $0 < $1)
            }
            var taken = false
            for index in gains where evaluations + reserve(2 + trials[index].reaimed) <= evaluationLimit {
                let (fragile, used) = self.fragile(
                    trials[index].layout, score: scores[index], items: trials[index].changed)
                evaluations += used
                guard !fragile else { continue }
                history.append((layout, report, score, moved))
                layout = trials[index].layout
                report = reports[index]
                score = scores[index]
                for id in trials[index].changed where !moved.contains(id) { moved.append(id) }
                taken = true
                break
            }
            if !taken {
                exhausted = partial
                break
            }
        }
        // A later move can leave an earlier one's gain fragile: the whole climb is wiggled once more, and stepped back
        // until it holds, as far as the evaluations allow.
        while !moved.isEmpty {
            guard evaluations + reserve() <= evaluationLimit else {
                (layout, report, score, moved) = (start, startReport, startScore, [])
                exhausted = true
                break
            }
            let (fragile, used) = self.fragile(layout, score: score, items: moved)
            evaluations += used
            guard fragile else { break }
            (layout, report, score, moved) = history.popLast() ?? (start, startReport, startScore, [])
        }
        return Climb(layout: layout, report: report, evaluations: evaluations, moved: moved, exhausted: exhausted)
    }

    /// The wiggles a kept move must survive: 1 mm either way along x and along z, and a turn of 0.1° either way.
    static let wiggles: [(offset: Vec2, turn: Double)] = [
        (Vec2(x: 0.001, z: 0), 0), (Vec2(x: -0.001, z: 0), 0), (Vec2(x: 0, z: 0.001), 0), (Vec2(x: 0, z: -0.001), 0),
        (Vec2(x: 0, z: 0), 0.1), (Vec2(x: 0, z: 0), -0.1),
    ]

    /// The most a wiggle may change the objective: 0.02. Source: the plan (Task 9, `hillClimbGainsSurviveAWiggle`).
    /// Under a profile the wiggle reads the objective with the profile's term, since the solver must not return a
    /// layout on a jump in what it maximizes (the controller's ruling on the Task 3 review's Minor 1).
    static let wiggleTolerance = 0.02

    /// Whether `wiggle` of the item `id` in `layout`, whose `.scores` report is `report` and objective `score`, moves
    /// the objective by more than `wiggleTolerance` (one evaluation).
    func moves(
        _ layout: Layout, _ id: String, by wiggle: (offset: Vec2, turn: Double), from report: RuleReport,
        score: Double
    ) -> Bool {
        guard let index = layout.items.firstIndex(where: { $0.id == id }) else { return false }
        var wiggled = layout
        wiggled.items[index].position = wiggled.items[index].position + wiggle.offset
        wiggled.items[index].yawDegrees = Angle.normalized(wiggled.items[index].yawDegrees + wiggle.turn)
        let next = search.evaluate(wiggled, mode: .scores)
        return abs(search.objective(next, of: wiggled) - score) > Self.wiggleTolerance
    }

    /// Whether wiggling any of `items` in `layout` (`wiggles`, one at a time) changes its objective, `score`, by more
    /// than `wiggleTolerance`, and how many evaluations that took (it stops at the first that does).
    func fragile(_ layout: Layout, score: Double, items: [String]) -> (Bool, Int) {
        var evaluations = 0
        for id in items {
            guard let index = layout.items.firstIndex(where: { $0.id == id }) else { continue }
            for (offset, turn) in Self.wiggles {
                var wiggled = layout
                wiggled.items[index].position = wiggled.items[index].position + offset
                wiggled.items[index].yawDegrees = Angle.normalized(wiggled.items[index].yawDegrees + turn)
                evaluations += 1
                let report = search.evaluate(wiggled, mode: .scores)
                if abs(search.objective(report, of: wiggled) - score) > Self.wiggleTolerance {
                    return (true, evaluations)
                }
            }
        }
        return (false, evaluations)
    }

    /// What `steady` made of a layout: the layout, its `.scores` report, the items it stepped, the items it could not
    /// make steady, and the evaluations it used.
    struct Steady: Sendable {
        var layout: Layout
        var report: RuleReport
        var stepped: [String]
        var unsteady: [String]
        var evaluations: Int
    }

    /// The farthest `steady` steps an item: 0.05 m. Source: the controller's ruling of 2026-09-30 on the Task 9
    /// review's finding 2.
    static let steadyReach = 0.05

    /// Makes every item of `items` in `layout` survive the wiggle (`fragile`), within `evaluationLimit` evaluations:
    /// an item whose wiggle moves the score by more than `wiggleTolerance` is stepped, with what rests on it, to the
    /// best-scoring pose within `steadyReach` (1 cm steps along the axes and the diagonals, the nearer on a tie) that
    /// passes the hill-climb's screens, keeps the layout valid, pushes no saturated finding further out
    /// (`worsensSaturated`), makes no ignored finding worse and itself survives the wiggle; it stays where it is
    /// when none does. When any was stepped and none is left unsteady, every item of `recheck` is wiggled once more.
    /// What cannot be made steady, or was left unchecked when the evaluations ran out, is listed in `unsteady`.
    func steady(
        _ start: Layout, report startReport: RuleReport, items: [String], recheck: [String], evaluationLimit: Int
    ) -> Steady {
        var layout = start
        var report = startReport
        var evaluations = 0
        var stepped: [String] = []
        var unsteady: [String] = []
        let room = search.room
        let offsets: [Vec2] = (1...5).flatMap { step -> [Vec2] in
            let d = Double(step) * 0.01
            let e = d / 2.squareRoot()
            return [
                Vec2(x: d, z: 0), Vec2(x: -d, z: 0), Vec2(x: 0, z: d), Vec2(x: 0, z: -d), Vec2(x: e, z: e),
                Vec2(x: -e, z: e), Vec2(x: e, z: -e), Vec2(x: -e, z: -e),
            ]
        }
        func budgetLeft() -> Int { evaluationLimit - evaluations }
        for (position, id) in items.enumerated() {
            guard budgetLeft() >= Self.wiggles.count else {
                unsteady += items[position...]
                break
            }
            let (shaky, used) = fragile(layout, score: search.objective(report, of: layout), items: [id])
            evaluations += used
            guard shaky else { continue }
            let supports = Resting.supports(of: layout.items, tolerance: room.constants.restingTolerance)
            // Every offset within reach is judged at once, as far as the evaluations allow, nearest first; of those
            // that keep the layout valid, pass the climb's screens, push no saturated finding further out, make no
            // ignored finding worse and survive the wiggle, the best-scoring is taken, the nearer on a tie.
            let affordable = min(offsets.count, max(budgetLeft(), 0) / (1 + Self.wiggles.count))
            let base = layout
            let baseReport = report
            let outcomes = ParallelWork.map(affordable, workers: search.workers) {
                index -> (layout: Layout, report: RuleReport, score: Double, holds: Bool, evaluations: Int)? in
                guard let (trial, changed) = apply(.translate(id, offsets[index]), to: base, supports: supports),
                    screens(trial, changed: changed, supports: supports, from: base)
                else { return nil }
                let next = search.evaluate(trial, mode: .scores)
                let nextScore = search.objective(next, of: trial)
                guard next.isValid, !Self.worsensSaturated(before: baseReport, after: next),
                    IgnoredFindings.worsened(before: baseReport.ignores, after: next.ignores) == nil
                else {
                    return (trial, next, nextScore, false, 1)
                }
                let (still, more) = fragile(trial, score: nextScore, items: [id])
                return (trial, next, nextScore, !still, 1 + more)
            }
            evaluations += outcomes.reduce(0) { $0 + ($1?.evaluations ?? 0) }
            let holding = outcomes.compactMap { $0 }.filter(\.holds)
            let found = holding.indices.max { a, b in
                // `max` keeps the later of two equal elements, so a tie is lost by the farther one.
                holding[a].score < holding[b].score || (holding[a].score == holding[b].score && a > b)
            }.map { holding[$0] }
            if let found {
                layout = found.layout
                report = found.report
                stepped.append(id)
            }
            if found == nil { unsteady.append(id) }
        }
        // A step can leave another item on an edge: everything in `recheck` is wiggled once more.
        if !stepped.isEmpty && unsteady.isEmpty {
            let jobs = recheck.count * Self.wiggles.count
            if budgetLeft() >= jobs {
                let final = layout
                let finalReport = report
                let finalScore = search.objective(report, of: layout)
                let shaken = ParallelWork.map(jobs, workers: search.workers) { job in
                    moves(
                        final, recheck[job / Self.wiggles.count], by: Self.wiggles[job % Self.wiggles.count],
                        from: finalReport, score: finalScore)
                }
                evaluations += jobs
                for (index, id) in recheck.enumerated()
                where shaken[index * Self.wiggles.count..<(index + 1) * Self.wiggles.count].contains(true) {
                    unsteady.append(id)
                }
            } else {
                unsteady = recheck
            }
        }
        return Steady(layout: layout, report: report, stepped: stepped, unsteady: unsteady, evaluations: evaluations)
    }

    /// The items a step chooses from: those of `items` that a soft finding scoring under 1 names, where a move can
    /// raise the score, and those `pinching` names; all of `items` when neither names one of them. An ignored finding
    /// names none, since it is out of the score (decision 1409).
    static func focus(_ items: [PlacedItem], report: RuleReport, pinching: Set<String> = []) -> [PlacedItem] {
        var named = pinching
        for finding in report.findings where finding.severity != .hard && finding.status != .ignored {
            if let score = finding.score, score < 1 { named.formUnion(finding.itemIDs) }
        }
        let focused = items.filter { named.contains($0.id) }
        return focused.isEmpty ? items : focused
    }

    /// The items of `items` whose footprint comes within half a walkway (`minimumPassageWidth` / 2) of a walkway
    /// drawn by a soft finding scoring under 1 in `report`, which pinch that walkway although the finding may not name
    /// them. A report made in `.scores` mode draws no walkways, so this reads the report a climb starts from, which is
    /// made in `.full`. An ignored finding's walkway is not read, as in `focus`.
    static func pinching(_ items: [PlacedItem], report: RuleReport, constants: RuleConstants) -> Set<String> {
        var paths: [[Vec2]] = []
        for finding in report.findings where finding.severity != .hard && finding.status != .ignored {
            guard let score = finding.score, score < 1 else { continue }
            for overlay in finding.overlays where overlay.kind == .walkway {
                switch overlay.geometry {
                case .path(let points): paths.append(points)
                case .segment(let segment): paths.append([segment.a, segment.b])
                case .shape(let shape): paths.append(shape.vertices + shape.vertices.prefix(1))
                }
            }
        }
        guard !paths.isEmpty else { return [] }
        let reach = constants.minimumPassageWidth / 2
        var result = Set<String>()
        for item in items {
            let shape = item.footprint.shape
            let near = paths.contains { points in
                zip(points, points.dropFirst()).contains { a, b in
                    distance(from: shape, to: Segment(a: a, b: b)) <= reach
                }
            }
            if near { result.insert(item.id) }
        }
        return result
    }

    /// Whether `next`, whose objective is `nextScore`, is a move worth keeping over `current`, whose objective is
    /// `currentScore`, before the wiggle: valid, an objective more than `minimumGain` higher, pushing no saturated
    /// finding further out and making no ignored finding worse (`IgnoredFindings.worsened`).
    func qualifies(_ next: RuleReport, score nextScore: Double, over current: RuleReport, score currentScore: Double)
        -> Bool
    {
        next.isValid && nextScore > currentScore + Self.minimumGain
            && !Self.worsensSaturated(before: current, after: next)
            && IgnoredFindings.worsened(before: current.ignores, after: next.ignores) == nil
    }

    /// Whether `item`, which `supports` has on no other item, stands on a built-in (`Resting.builtIns`).
    private func isOnBuiltIn(_ item: PlacedItem, supports: [String: String]) -> Bool {
        supports[item.id] == nil
            && Resting.builtIn(
                under: item, in: search.room.room, tolerance: search.room.constants.restingTolerance) != nil
    }

    /// Every move open to `item`.
    func moves(for item: PlacedItem, in layout: Layout, supports: [String: String]) -> [Move] {
        var moves: [Move] = []
        for step in Self.steps {
            for direction in [Vec2(x: 1, z: 0), Vec2(x: -1, z: 0), Vec2(x: 0, z: 1), Vec2(x: 0, z: -1)] {
                moves.append(.translate(item.id, direction * step))
            }
        }
        let carries = supports.values.contains(item.id)
        let rides = supports[item.id] != nil || isOnBuiltIn(item, supports: supports)
        if !faced.contains(item.id) && !carries && !rides {
            // Under a profile that allows angled furniture, a piece turns among its profile's yaws where it stands.
            let yaws =
                search.profile?.allowsAngledFurniture == true
                ? ProfileYaws.yaws(
                    for: item, zone: item.zoneID.flatMap { layout.zone($0) }, in: search.room, layout: layout,
                    angled: true)
                : search.room.directions.yaws
            if yaws.count > 1, let index = yaws.firstIndex(where: { abs($0 - item.yawDegrees) < 1e-6 }) {
                moves.append(.turn(item.id, yaws[(index + 1) % yaws.count]))
                moves.append(.turn(item.id, yaws[(index + yaws.count - 1) % yaws.count]))
            }
        }
        if !carries && !rides {
            // Each pair once (from the item with the lower ID), and never two of one kind and size: exchanging those
            // only exchanges their IDs, and the boxes stand where they stood.
            for other in layout.items
            where other.id > item.id && other.kind == item.kind && other.size != item.size
                && movable.contains(other.id) && !other.locked && !supports.values.contains(other.id)
                && supports[other.id] == nil && !isOnBuiltIn(other, supports: supports)
            {
                moves.append(.swap(item.id, other.id))
            }
        }
        return moves
    }

    /// `layout` with `move` made, and the IDs of the items it moved; `nil` when it moves nothing.
    func apply(_ move: Move, to layout: Layout, supports: [String: String]) -> (Layout, [String])? {
        applyCounting(move, to: layout, supports: supports).map { ($0.0, $0.1) }
    }

    /// `apply(_:to:supports:)`, and how many items it re-aimed, seats and what rests on them, beyond what the move
    /// itself moved: under a profile that allows angled furniture, a seat the move left off the yaw facing its focal
    /// point faces it again, judged with the move (`SolverSearch.reaim`).
    func applyCounting(_ move: Move, to layout: Layout, supports: [String: String]) -> (Layout, [String], Int)? {
        guard var (result, changed) = applyMove(move, to: layout, supports: supports) else { return nil }
        let before = changed.count
        search.reaim(&result, changed: &changed)
        return (result, changed, changed.count - before)
    }

    /// `apply(_:to:supports:)` before re-aiming.
    private func applyMove(_ move: Move, to layout: Layout, supports: [String: String]) -> (Layout, [String])? {
        var result = layout
        func index(_ id: String) -> Int? { result.items.firstIndex { $0.id == id } }
        switch move {
        case .translate(let id, let offset):
            let group = [id] + riders(of: id, supports: supports)
            for member in group {
                guard let position = index(member) else { return nil }
                result.items[position].position = rounded(result.items[position].position + offset)
            }
            return (result, group)
        case .turn(let id, let yaw):
            guard let position = index(id) else { return nil }
            result.items[position].yawDegrees = yaw
            return (result, [id])
        case .swap(let first, let second):
            guard let a = index(first), let b = index(second) else { return nil }
            let (pa, ya) = (result.items[a].position, result.items[a].yawDegrees)
            result.items[a].position = result.items[b].position
            result.items[a].yawDegrees = result.items[b].yawDegrees
            result.items[b].position = pa
            result.items[b].yawDegrees = ya
            return (result, [first, second])
        }
    }

    /// Everything resting on `id`, directly or through another, in layout order of discovery.
    func riders(of id: String, supports: [String: String]) -> [String] {
        var result: [String] = []
        var frontier = [id]
        while let current = frontier.popLast() {
            for (rider, support) in supports.sorted(by: { $0.key < $1.key }) where support == current {
                guard !result.contains(rider) else { continue }
                result.append(rider)
                frontier.append(rider)
            }
        }
        return result
    }

    /// The checks made before the rule engine: the moved items pass `QuickChecks`, every rider still rests on what it
    /// rested on, no relation a moved item can change (`SolverSearch.relatedIDs`) is broken that held in `base` (one
    /// already broken may stay broken or be mended), and no moved chair comes closer than `diningChairGap` to a
    /// neighbor around its table than it was in `base`.
    func screens(_ trial: Layout, changed: [String], supports: [String: String], from base: Layout) -> Bool {
        let room = search.room
        for id in changed {
            guard let item = trial.item(id) else { return false }
            if QuickChecks.rejects(item, among: trial.items.filter { $0.id != id }, in: room) != nil { return false }
            // What stands on a built-in stays on one (decision 1844).
            if let before = base.item(id), isOnBuiltIn(before, supports: supports),
                Resting.builtIn(under: item, in: room.room, tolerance: room.constants.restingTolerance) == nil
            {
                return false
            }
        }
        if !supports.isEmpty
            && Resting.supports(of: trial.items, tolerance: room.constants.restingTolerance) != supports
        {
            return false
        }
        if ChairSpacing.crowds(
            changed, from: base, to: trial, relationships: search.intent.relationships, room: room.room,
            gap: room.constants.diningChairGap)
        {
            return false
        }
        return search.brokenRelation(in: trial, heldIn: base, naming: Set(changed)) == nil
    }

    /// Whether a soft finding that scored 0 in `before` has, in `after`, any measurement further outside its acceptable
    /// range than it was. Findings are matched by rule and the items, openings and features they name, measurements
    /// within a finding by key and name; each measurement is compared with itself, so an angle in degrees and an offset
    /// in meters are never weighed against each other, and a worsening offset is not hidden by a larger angle. A finding
    /// ignored in either report is left out of that one: how far it may go is the ignore's to judge (decision 1409).
    static func worsensSaturated(before: RuleReport, after: RuleReport) -> Bool {
        func key(_ finding: RuleFinding) -> String {
            ([finding.ruleID.rawValue] + finding.itemIDs + ["|"] + finding.openingIDs + ["|"] + finding.featureIDs)
                .joined(separator: ",")
        }
        func excess(_ measurement: RuleMeasurement) -> Double? {
            guard let range = measurement.acceptable, measurement.isMeasured else { return nil }
            return max(range.lowerBound - measurement.value, measurement.value - range.upperBound, 0)
        }
        var saturated: [String: Double] = [:]
        for finding in before.findings
        where finding.severity != .hard && finding.status != .ignored && finding.score == 0 {
            for measurement in finding.measurements {
                guard let value = excess(measurement) else { continue }
                let name = key(finding) + "#" + measurement.key + "#" + measurement.name
                saturated[name] = max(saturated[name] ?? 0, value)
            }
        }
        guard !saturated.isEmpty else { return false }
        for finding in after.findings where finding.severity != .hard && finding.status != .ignored {
            for measurement in finding.measurements {
                let name = key(finding) + "#" + measurement.key + "#" + measurement.name
                if let limit = saturated[name], let value = excess(measurement), value > limit + 1e-9 { return true }
            }
        }
        return false
    }
}

/// `point` rounded to the micrometer, so a moved item's position is a clean number.
private func rounded(_ point: Vec2) -> Vec2 {
    Vec2(x: (point.x * 1e6).rounded() / 1e6, z: (point.z * 1e6).rounded() / 1e6)
}
