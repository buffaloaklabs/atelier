import AtelierCore
import Foundation

/// Another arrangement of an item, a zone or the room (decision 1210), and a zone given a new purpose and rearranged
/// (decision 1211); the planner's calls, changeable. The scoped items are read back into a design intent
/// (`LayoutIntent.derive`), the solver places them with everything else kept, and each layout it returns becomes moves
/// and turns of the scoped items alone, so a proposal never takes anything else from the solver's layout: not the zone
/// a derived intent adds for an item with none, and not a copy of an item without its piece.
enum AlternativeResolution {
    /// What places the derived intent: `LayoutSolver.solve`, or a test's stand-in.
    typealias Solve = @Sendable (SolverInput) async -> SolverOutput

    /// How often a running search asks `shouldStop`.
    static let stopCheckInterval = Duration.milliseconds(50)

    /// Solves the derived intent with `context.solverOptions` and `context.alternativeSeed`, under the layout's profile.
    /// Offers up to `maximumAlternatives` layouts, in the solver's order, that are valid, score at least
    /// `alternativeScoreShare` of `base`'s plain score (`PieceFit.plainScore`), and stand at least
    /// `alternativeMinimumDifference` from `base` and from each other (`difference(_:_:of:room:)`), with at least one
    /// scoped item moved `alternativeMinimumMove` or turned `alternativeMinimumTurn` (`isRearranged`), each judged as
    /// `EditApplier` makes it from `base`. The solver is given `base`'s ignored findings, so a kept item's ignored
    /// failure rules out no layout it finds (decision 1409), and a layout that makes an ignored finding worse is not
    /// offered, by the measure repair and improve use (decision 1762). Each is `PoseOperations` for the scoped items,
    /// kept only when `PoseOperations.matches` holds and every other item stands exactly as it did.
    ///
    /// `held` are items the request's direct edits placed: they are kept as they are, in scope or not.
    ///
    /// `shouldStop`, read every `stopCheckInterval`, or a canceled task cancels the solve, and nothing is proposed.
    static func proposals(
        scope: AlternativeScope, base: Layout, holding held: Set<String> = [], in context: EditResolverContext,
        shouldStop: @Sendable () -> Bool, solve: @escaping Solve = { await LayoutSolver.solve($0) }
    ) async -> EditResolution {
        let requested = EditOperation.tryAlternative(scope: scope)
        let search = await arrangements(
            of: scope, in: base, holding: held, context: context, shouldStop: shouldStop, solve: solve)
        switch search {
        case .stopped: return .proposals([])
        case .nothingToArrange(let words): return .refusal(words)
        case .found(let arrangements, let worsened):
            let over = EditResolver.context(context, over: base)
            let made = proposals(
                arrangements, after: [], title: ConversationText.anotherArrangement(scope),
                stepName: EditSession.stepName(requested), requested: requested, in: over)
            return made.isEmpty
                ? .refusal(
                    ConversationText.noAlternative(
                        scope, isValid: over.report.isValid, sessionIsValid: context.report.isValid,
                        worsening: worsened))
                : .proposals(made)
        }
    }

    /// `setZonePurpose`, then the zone's alternatives computed with the new purpose, each proposal's operations being
    /// `setZonePurpose` followed by its moves. The alternatives are judged against the layout with the new purpose,
    /// which some rules read. With no alternative, one proposal of the purpose alone, whose note says why.
    static func changeZone(
        zoneID: String, purpose: ZonePurpose, base: Layout, holding held: Set<String> = [],
        in context: EditResolverContext,
        shouldStop: @Sendable () -> Bool, solve: @escaping Solve = { await LayoutSolver.solve($0) }
    ) async -> EditResolution {
        guard let zone = base.zone(zoneID) else { return .refusal(ConversationText.notAZone(zoneID)) }
        guard zone.purpose != purpose else {
            return .refusal(ConversationText.alreadyHasPurpose(zoneID, purpose: purpose))
        }
        let requested = EditOperation.changeZoneIntent(zoneID: zoneID, purpose: purpose)
        let setPurpose = EditOperation.setZonePurpose(zoneID: zoneID, purpose: purpose)
        let over = EditResolver.context(context, over: base)
        let result = EditApplier.apply(
            [setPurpose], to: base, in: context.room, profile: over.profile, placesInClosets: true)
        guard let changed = result.layout, result.refused.isEmpty else {
            return .refusal(ConversationText.invalid(result.issues))
        }

        let title = ConversationText.zonePurposeTitle(zoneID, purpose: purpose)
        let stepName = EditSession.stepName(setPurpose)
        let note: String
        switch await arrangements(
            of: .zone(id: zoneID), in: changed, holding: held, context: context, shouldStop: shouldStop, solve: solve)
        {
        case .stopped: return .proposals([])
        case .found(let arrangements, let worsened):
            let made = proposals(
                arrangements, after: [setPurpose], title: "\(title) and rearrange it", stepName: stepName,
                requested: requested, in: over)
            if !made.isEmpty { return .proposals(made) }
            note = ConversationText.noArrangement(
                .zone(id: zoneID), isValid: over.report.isValid, sessionIsValid: context.report.isValid,
                worsening: worsened)
        case .nothingToArrange(let words): note = words
        }
        switch EditResolver.proposal(
            [setPurpose], title: title, stepName: stepName, notes: [note], requested: requested, in: over)
        {
        case .success(let alone): return .proposals([alone])
        case .failure(let refusal): return .refusal(refusal.text)
        }
    }

    /// How far apart two arrangements of `derived`'s items are, by `Diversity.difference` over those items alone: the
    /// kept ones stand still, and counting them would shrink a zone's or an item's difference with the size of the
    /// room's furnishing.
    static func difference(_ first: Layout, _ second: Layout, of derived: DerivedIntent, room: PreparedRoom) -> Double {
        let scoped = Set(derived.scopedItemIDs)
        func only(_ layout: Layout) -> Layout {
            var layout = layout
            layout.items.removeAll { !scoped.contains($0.id) }
            return layout
        }
        return Diversity.difference(
            only(first), only(second), room: room,
            anchorIDs: Set(derived.intent.items.filter(\.isAnchor).map(\.id)))
    }

    /// Whether some item of `itemIDs` stands at least `alternativeMinimumMove` from where the other layout has it, or
    /// is turned at least `alternativeMinimumTurn` from it.
    static func isRearranged(_ first: Layout, _ second: Layout, itemIDs: [String]) -> Bool {
        itemIDs.contains { id in
            guard let a = first.item(id), let b = second.item(id) else { return false }
            return a.position.distance(to: b.position) >= ConversationConstants.alternativeMinimumMove - 1e-9
                || DirectEdits.turn(from: a.yawDegrees, to: b.yawDegrees)
                    >= ConversationConstants.alternativeMinimumTurn - 1e-9
        }
    }

    /// One arrangement that may be offered: the operations that make it, and the items they move or turn.
    private struct Arrangement {
        var operations: [EditOperation]
        var movedItemIDs: [String]
    }

    private enum Search {
        /// The arrangements that may be offered, none when the solver found no other, and the rule of the first ignored
        /// finding one that differed enough was turned down for making worse.
        case found([Arrangement], worsening: RuleID?)
        /// Why the scope holds nothing the solver may place.
        case nothingToArrange(String)
        case stopped
    }

    /// The arrangements of `scope` in `layout` that may be offered, at most `maximumAlternatives`.
    private static func arrangements(
        of scope: AlternativeScope, in layout: Layout, holding held: Set<String>, context: EditResolverContext,
        shouldStop: @Sendable () -> Bool, solve: @escaping Solve
    ) async -> Search {
        let room = context.room
        if case .item(let id) = scope, let closet = EditResolver.closet(of: layout.item(id), in: room) {
            return .nothingToArrange(ConversationText.arrangesOnlyTheRoom(id, closet: closet))
        }
        if case .item(let id) = scope,
            let builtIn = Resting.builtIns(
                under: layout.items, in: room.room, tolerance: room.constants.restingTolerance)[id]
        {
            return .nothingToArrange(ConversationText.standsOnBuiltIn(id, builtInID: builtIn))
        }
        if case .item(let id) = scope,
            let seat = Resting.seats(under: layout.items, tolerance: room.constants.restingTolerance)[id]?.min()
        {
            return .nothingToArrange(ConversationText.standsOnSeat(id, seatID: seat))
        }
        let over = EditResolver.context(context, over: layout)
        // Locked in this copy alone, so no proposal locks an item the owner only moved.
        var holding = layout
        for index in holding.items.indices where held.contains(holding.items[index].id) {
            holding.items[index].locked = true
        }
        guard let derived = LayoutIntent.derive(from: holding, scope: scope, in: room, profile: over.profile) else {
            let isHeld = LayoutIntent.derive(from: layout, scope: scope, in: room, profile: over.profile) != nil
            return .nothingToArrange(
                isHeld
                    ? ConversationText.nothingLeftToArrange(
                        scope, riders: riders(on: scope, in: layout, held: held, room: room))
                    : ConversationText.nothingToArrange(scope, in: layout, room: room))
        }
        // The solver measures how its layouts differ over the items not locked, and it never moves a kept one: locked,
        // they leave the measure to the scoped items, as `difference` takes it.
        let kept = derived.keptItems.map { item in
            var item = item
            item.locked = true
            return item
        }
        let input = SolverInput(
            room: room, intent: derived.intent, keptItems: kept, seed: context.alternativeSeed,
            createdAt: context.now, options: context.solverOptions, profile: over.profile,
            ignoredFindings: layout.ignoredFindings)
        guard let output = await run(input, shouldStop: shouldStop, solve: solve) else { return .stopped }

        let scoped = Set(derived.scopedItemIDs)
        // What stands on a seat goes with it (decision 1874).
        let still = { (item: PlacedItem) in !scoped.contains(item.id) && !derived.carriedItemIDs.contains(item.id) }
        // Seats last: under a profile that allows angled furniture, one may face its focal point from where it stands,
        // a yaw it may take only once the focal item is in place.
        let seats = derived.scopedItemIDs.filter { layout.item($0)?.kind.isSeating == true }
        let order = derived.scopedItemIDs.filter { !seats.contains($0) } + seats
        let leastScore = ConversationConstants.alternativeScoreShare * PieceFit.plainScore(over.report)
        var found: [Arrangement] = []
        var worsening: RuleID?
        var offered = [layout]
        for candidate in output.layouts where found.count < ConversationConstants.maximumAlternatives {
            if shouldStop() { return .stopped }
            guard let target = arranging(layout, as: candidate.layout, itemIDs: scoped) else { continue }
            let operations = PoseOperations.operations(
                from: layout, to: target, itemIDs: order, room: room, profile: over.profile)
            let result = EditApplier.apply(
                operations, to: layout, in: room, profile: over.profile, placesInClosets: true, placesAgain: true)
            guard let applied = result.layout, result.refused.isEmpty,
                PoseOperations.matches(applied, target, itemIDs: derived.scopedItemIDs),
                applied.items.filter(still) == layout.items.filter(still),
                offered.allSatisfy({
                    difference(applied, $0, of: derived, room: room)
                        >= ConversationConstants.alternativeMinimumDifference
                        && isRearranged(applied, $0, itemIDs: derived.scopedItemIDs)
                })
            else { continue }
            let report = RuleCatalog.standard.evaluate(
                prepared: room, layout: applied, mode: .scores, profile: over.profile)
            // Read before the validity: an ignored hard failure that got worse is what makes the layout fail.
            if let worse = IgnoredFindings.worsened(before: over.report.ignores, after: report.ignores) {
                worsening = worsening ?? worse.identity.ruleID
                continue
            }
            guard report.isValid, PieceFit.plainScore(report) >= leastScore - 1e-9 else { continue }
            offered.append(applied)
            let moved = derived.scopedItemIDs.filter { !PoseOperations.matches(applied, layout, itemIDs: [$0]) }
            found.append(Arrangement(operations: operations, movedItemIDs: moved))
        }
        return .found(found, worsening: worsening)
    }

    /// The items of `held` that rest on `scope`'s item, itself not held, in layout order: what keeps it in place.
    private static func riders(
        on scope: AlternativeScope, in layout: Layout, held: Set<String>, room: PreparedRoom
    ) -> [String] {
        guard case .item(let id) = scope, !held.contains(id) else { return [] }
        let supports = Resting.supports(of: layout.items, tolerance: room.constants.restingTolerance)
        return layout.items.map(\.id).filter { rider in
            guard held.contains(rider) else { return false }
            var seen: Set<String> = [rider]
            var support = supports[rider]
            while let next = support, seen.insert(next).inserted {
                if next == id { return true }
                support = supports[next]
            }
            return false
        }
    }

    /// Each arrangement as a proposal, its operations after `first`.
    private static func proposals(
        _ arrangements: [Arrangement], after first: [EditOperation], title: String, stepName: String,
        requested: EditOperation, in context: EditResolverContext
    ) -> [EditProposal] {
        arrangements.compactMap { arrangement in
            let proposal = EditResolver.proposal(
                first + arrangement.operations, title: title, stepName: stepName,
                notes: [ConversationText.moves(arrangement.movedItemIDs)], requested: requested, in: context)
            // Never a failure: `arrangements` kept only operations `EditApplier` applied to this same layout, and
            // `first`, a zone's purpose, neither moves an item nor changes the yaws it may take.
            return try? proposal.get()
        }
    }

    /// `layout` with each of `itemIDs` standing as `solved` has it and unchanged otherwise, so it keeps its piece, name
    /// and zone; `nil` when `solved` lacks one.
    private static func arranging(_ layout: Layout, as solved: Layout, itemIDs: Set<String>) -> Layout? {
        var target = layout
        for index in target.items.indices where itemIDs.contains(target.items[index].id) {
            guard let pose = solved.item(target.items[index].id) else { return nil }
            target.items[index].position = pose.position
            target.items[index].yawDegrees = pose.yawDegrees
            target.items[index].elevation = pose.elevation
            target.items[index].mount = pose.mount
        }
        return target
    }

    /// `solve(input)`, canceled once `shouldStop` says so or the calling task is canceled; `nil` then.
    private static func run(_ input: SolverInput, shouldStop: @Sendable () -> Bool, solve: @escaping Solve) async
        -> SolverOutput?
    {
        if shouldStop() || Task.isCancelled { return nil }
        // The solve holds its thread, so a second child wakes this one to read `shouldStop`.
        return await withTaskGroup(of: SolverOutput?.self) { group in
            let tick: @Sendable () async -> SolverOutput? = {
                try? await Task.sleep(for: stopCheckInterval)
                return nil
            }
            group.addTask { await solve(input) }
            group.addTask(operation: tick)
            while let result = await group.next() {
                if shouldStop() || Task.isCancelled {
                    group.cancelAll()
                    return nil
                }
                if let output = result {
                    group.cancelAll()
                    return output
                }
                group.addTask(operation: tick)
            }
            return nil
        }
    }
}
