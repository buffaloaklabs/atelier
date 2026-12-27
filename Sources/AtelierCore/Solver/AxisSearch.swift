import Foundation

extension DesignProfile {
    /// Whether the profile asks for a main group centered or mirrored on its focal axis: a `focalAxisOffset` target with
    /// a maximum, or a `symmetry` target with a minimum. Read from the targets, so a profile cannot claim it without
    /// asking for it.
    public var seeksAxis: Bool {
        target(.focalAxisOffset)?.maximum != nil || target(.symmetry)?.minimum != nil
    }
}

/// The search under a profile that `seeksAxis` (`ARCHITECTURE.md`, "The search under a profile"; decision 1881).
///
/// One search under such a profile misses good layouts others find: the profile's term steers the beam away from
/// layouts that score higher on the profile's own objective, and a centered group scores too low while it is half placed
/// to stay in the beam. So three searches run from the same seed: the profile's own, one with no profile, and the
/// profile's with half of its beam kept for the layouts nearest the axis. Their layouts are judged under the profile and
/// chosen from together. The first returned is the one nearest the axis among those within
/// `LayoutSolver.axisPreferenceMargin` of the best objective; the rest follow by objective.
enum AxisSearch {
    /// `input` solved: by one search, unless its profile seeks an axis and that search returned a layout with a main
    /// group to center.
    static func solve(_ input: SolverInput) -> SolverOutput {
        guard let profile = input.profile, profile.seeksAxis else { return SolverRun(input: input).run() }
        let constants = input.room.constants
        var choice: [String] = []
        var own = SolverRun(input: input).run(choice: &choice)
        guard own.layouts.contains(where: { $0.fit?.axisMiss(constants: constants) != nil }) else { return own }
        var plainInput = input
        plainInput.profile = nil
        let plain = SolverRun(input: plainInput).run()
        let centered = SolverRun(input: input, keepsAxis: true).run()
        if Task.isCancelled {
            return SolverOutput(
                layouts: [], unplaced: [], failedRelationships: [], roomProblem: nil, intentProblems: [],
                evaluations: own.evaluations + plain.evaluations + centered.evaluations, seed: input.seed,
                notes: [LayoutSolver.canceledNote])
        }
        // The pool describes its own choice.
        own.notes.removeAll(where: choice.contains)
        return pool(own: own, plain: plain, centered: centered, input: input, profile: profile)
    }

    private static func pool(
        own: SolverOutput, plain: SolverOutput, centered: SolverOutput, input: SolverInput, profile: DesignProfile
    ) -> SolverOutput {
        let room = input.room
        let judged = plain.layouts.map { judging($0, under: profile, in: room) }
        var pooled: [ScoredLayout] = []
        for scored in own.layouts + judged + centered.layouts
        where !pooled.contains(where: { $0.layout.items == scored.layout.items }) {
            pooled.append(scored)
        }
        let ranked = rank(pooled, constants: room.constants)
        var output = own
        output.layouts = Diversity.choose(
            ranked, count: max(input.options.count, 0), minimumDifference: input.options.minimumDifference, room: room,
            anchorIDs: Set(input.intent.items.filter(\.isAnchor).map(\.id)))
        for index in output.layouts.indices {
            output.layouts[index].layout.id = "solution-\(index + 1)"
            output.layouts[index].layout.name = "Solution \(index + 1)"
        }
        output.evaluations += plain.evaluations + judged.count + centered.evaluations
        output.notes += SolverRun.choiceNotes(output.layouts, ranked: ranked.count, options: input.options)
        let reasons = own.unplaced + plain.unplaced + centered.unplaced
        output.unplaced = (output.layouts.first?.droppedItemIDs ?? []).map { id in
            reasons.first { $0.itemID == id }
                ?? UnplacedItem(itemID: id, reason: "Dropped so the required items would fit.")
        }
        return output
    }

    /// `scored`, found with no profile, as a layout of `profile`: its report, fit and objective under it.
    private static func judging(_ scored: ScoredLayout, under profile: DesignProfile, in room: PreparedRoom)
        -> ScoredLayout
    {
        var scored = scored
        scored.layout.provenance.profileID = profile.id
        scored.report = RuleCatalog.standard.evaluate(
            prepared: room, layout: scored.layout, mode: .full, profile: profile)
        let fit = ProfileFit.measure(scored.layout, in: room, profile: profile)
        scored.fit = fit
        scored.objective =
            scored.report.softScore - room.constants.profileTermWeight * fit.searchMiss(constants: room.constants)
        return scored
    }

    /// `layouts` as `LayoutSolver` ranks them, the steady ones first, then with the one nearest the axis among those
    /// within `LayoutSolver.axisPreferenceMargin` of the first moved to the front: it must be steady when the first is,
    /// and drop no more items.
    static func rank(_ layouts: [ScoredLayout], constants: RuleConstants) -> [ScoredLayout] {
        func objective(_ scored: ScoredLayout) -> Double { scored.objective ?? scored.report.softScore }
        let order = LayoutSolver.rank(
            layouts.map {
                .init(
                    hardFailures: $0.report.hardFailureCount, softScore: objective($0),
                    dropped: $0.droppedItemIDs.count, preferences: $0.preferencesMet, constants: constants)
            }, limit: layouts.count
        ).map { layouts[$0] }
        var ranked = order.filter { $0.unsteadyItemIDs.isEmpty } + order.filter { !$0.unsteadyItemIDs.isEmpty }
        guard let first = ranked.first, var least = first.fit?.axisMiss(constants: constants) else { return ranked }
        var nearest = 0
        for (index, scored) in ranked.enumerated().dropFirst() {
            guard let miss = scored.fit?.axisMiss(constants: constants), miss < least - 1e-9,
                objective(scored) >= objective(first) - LayoutSolver.axisPreferenceMargin,
                scored.report.hardFailureCount <= first.report.hardFailureCount,
                scored.droppedItemIDs.count <= first.droppedItemIDs.count,
                scored.unsteadyItemIDs.isEmpty || !first.unsteadyItemIDs.isEmpty
            else { continue }
            (nearest, least) = (index, miss)
        }
        if nearest > 0 { ranked.insert(ranked.remove(at: nearest), at: 0) }
        return ranked
    }
}
