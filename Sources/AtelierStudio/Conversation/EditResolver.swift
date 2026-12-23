import AtelierCore
import Foundation

/// Turns a request's edits into proposals (decision 1206). It applies nothing: each proposal's operations go through
/// `EditApplier` and the validator to make its layout, which is evaluated in full under its profile, and the owner keeps
/// one or none.
///
/// An item standing in one of the room's closets takes the direct edits where it stands, held to the closet's own walls
/// and size, and a swap in place, whose repair may move what stands in the same closet. No search takes an item into a
/// closet or out of one, and no move crosses a closet's wall (`crossesAClosetsWall`). So `EditApplier` is always given
/// `placesInClosets`, as `EditSession` gives it for a step with a request (decision 1219).
///
/// A cabinet, a fireplace and any other built-in is a fixed feature of the room, not an item: an edit of one is refused
/// in words that name it, or asked about when an item may be meant, and a move stops at a cabinet standing on the floor
/// (decision 1368).
public enum EditResolver {
    /// Off the main actor. The direct edits (move, rotate, resize, remove, lock, unlock) become one proposal, applied in
    /// order. A request may hold at most one edit resolved by search, and each of its proposals carries the direct
    /// edits first. A second search edit is dropped with the note "One request at a time: ask for <it> after keeping
    /// this."
    ///
    /// A direct edit that makes no operation, or that `EditApplier` refuses, is left out with its refusal in words as a
    /// note; when nothing is left, the request is refused with those words. A search's question is the result; its
    /// refusal is a note on the direct edits' proposal, or the result when there is none. `shouldStop` is read before
    /// a search and, by an add and an arrangement, during it, and a search stopped proposes nothing.
    public static func resolve(
        _ edits: [RequestedEdit], in context: EditResolverContext, shouldStop: @Sendable () -> Bool = { false }
    ) async -> EditResolution {
        await resolve(edits, in: context, shouldStop: shouldStop, solve: { await LayoutSolver.solve($0) })
    }

    /// `resolve(_:in:shouldStop:)` with `solve` placing an arrangement's items, so a test can stand in for the solver.
    static func resolve(
        _ edits: [RequestedEdit], in context: EditResolverContext, shouldStop: @Sendable () -> Bool,
        solve: @escaping AlternativeResolution.Solve
    ) async -> EditResolution {
        guard !edits.isEmpty else { return .question("What should change in this layout?") }
        var builtIns: [FixedFeature] = []
        for edit in edits {
            let named = Self.builtIns(changedBy: edit, in: context)
            if let name = changedItem(edit), !named.isEmpty {
                let items = context.layout.items(alsoNamed: name, in: context.room.room)
                guard items.isEmpty else { return .question(ConversationText.whichOrBuiltIn(items, named)) }
            }
            builtIns += named.filter { feature in !builtIns.contains { $0.id == feature.id } }
        }
        let edits = edits.filter { Self.builtIns(changedBy: $0, in: context).isEmpty }
        guard !edits.isEmpty else { return .refusal(ConversationText.builtIn(builtIns)) }
        let searches = edits.filter(\.isResolvedBySearch)
        let dropped = searches.dropFirst().map(ConversationText.oneRequestAtATime)
        var direct = directPart(edits.filter { !$0.isResolvedBySearch }, in: context)
        if !builtIns.isEmpty { direct.notes.insert(ConversationText.builtIn(builtIns), at: 0) }

        guard let search = searches.first else {
            return directResolution(direct, extraNotes: dropped, in: context)
        }
        if shouldStop() { return .proposals([]) }
        let resolution = await searchResolution(
            search, base: direct.layout, holding: direct.placedItemIDs, in: context, shouldStop: shouldStop,
            solve: solve)
        return finish(resolution, of: search, direct: direct, dropped: dropped, in: context)
    }

    /// What is built into the room that `edit` asks to change, which it names by ID or in words; none when it changes an
    /// item of the layout or anything else (decision 1368).
    static func builtIns(changedBy edit: RequestedEdit, in context: EditResolverContext) -> [FixedFeature] {
        guard let name = changedItem(edit), context.layout.item(name) == nil else { return [] }
        return context.room.room.builtIns(named: name)
    }

    /// The item `edit` names as the one to change.
    private static func changedItem(_ edit: RequestedEdit) -> String? {
        switch edit {
        case .move(let itemID, _, _), .rotate(let itemID, _), .resize(let itemID, _), .remove(let itemID),
            .lock(let itemID), .unlock(let itemID), .swap(let itemID, _), .tryAlternative(.item(let itemID)):
            itemID
        case .add, .restyle, .changeZoneIntent, .tryAlternative: nil
        }
    }

    /// A search's result with the request's direct edits: its question as it is; its refusal as a note on the direct
    /// edits' proposal, or the result when there is none; its proposals each with the direct edits first. A search that
    /// proposes nothing leaves the direct edits' proposal with the note "I found nothing for <it>.", or nothing when
    /// there is none; one whose proposals cannot follow the direct edits leaves it with a note that says so. Arrangements, which share one title, are numbered here,
    /// after any is left out: ", 1 of 3".
    static func finish(
        _ resolution: EditResolution, of search: RequestedEdit, direct: DirectPart, dropped: [String],
        in context: EditResolverContext
    ) -> EditResolution {
        switch resolution {
        case .question(let question):
            return .question(question)
        case .refusal(let refusal):
            return directResolution(direct, extraNotes: [refusal] + dropped, in: context)
        case .proposals(let proposals):
            if proposals.isEmpty {
                // Nothing else to say: nothing to propose. Direct edits all refused: their words are the refusal.
                guard !direct.operations.isEmpty || !direct.notes.isEmpty || !dropped.isEmpty else {
                    return .proposals([])
                }
                return directResolution(
                    direct, extraNotes: [ConversationText.foundNothing(search)] + dropped, in: context)
            }
            var made: [EditProposal] = []
            var failures: [String] = []
            for proposal in proposals {
                switch combine(direct, with: proposal, extraNotes: dropped, in: context) {
                case .success(let combined): made.append(combined)
                case .failure(let words): failures.append(words.text)
                }
            }
            if made.isEmpty, let first = failures.first {
                guard direct.operations.isEmpty else {
                    return directResolution(
                        direct, extraNotes: [ConversationText.doesNotCombine(search)] + dropped, in: context)
                }
                return .refusal((direct.notes + [first] + dropped).joined(separator: " "))
            }
            switch search {
            case .tryAlternative, .changeZoneIntent: return .proposals(numbered(made))
            default: return .proposals(made)
            }
        }
    }

    /// `proposals` with ", 1 of 3" and so on after their titles when there are several.
    private static func numbered(_ proposals: [EditProposal]) -> [EditProposal] {
        guard proposals.count > 1 else { return proposals }
        return proposals.enumerated().map { index, proposal in
            var proposal = proposal
            proposal.title += ", \(index + 1) of \(proposals.count)"
            return proposal
        }
    }

    /// One search edit's proposals over `base`, the layout the request's direct edits make. Each search kind resolves
    /// here: a swap over the house's pieces and the suggestion index (decision 1207), a restyle over the house's pieces
    /// (decision 1208), an add through Add to Room's placer (decision 1209), another arrangement (decision 1210) and a
    /// zone's new purpose (decision 1211) with the solver, which keep the items `held` where the direct edits put them.
    static func searchResolution(
        _ edit: RequestedEdit, base: Layout, holding held: Set<String>, in context: EditResolverContext,
        shouldStop: @Sendable () -> Bool, solve: @escaping AlternativeResolution.Solve
    ) async -> EditResolution {
        switch edit {
        case .swap(let itemID, let constraint):
            SwapResolution.proposals(itemID: itemID, constraint: constraint, base: base, in: context)
        case .restyle(let profileID, let instruction):
            RestyleResolution.proposals(profileID: profileID, instruction: instruction, base: base, in: context)
        case .add(let request):
            AddResolution.proposals(request, base: base, in: context, shouldStop: shouldStop)
        case .changeZoneIntent(let zoneID, let purpose):
            await AlternativeResolution.changeZone(
                zoneID: zoneID, purpose: purpose, base: base, holding: held, in: context, shouldStop: shouldStop,
                solve: solve)
        case .tryAlternative(let scope):
            await AlternativeResolution.proposals(
                scope: scope, base: base, holding: held, in: context, shouldStop: shouldStop, solve: solve)
        case .move, .rotate, .resize, .remove, .lock, .unlock:
            .refusal(ConversationText.notSupported(edit))
        }
    }

    /// The direct edits' operations, titles and notes, each computed from the layout the earlier ones make, and that
    /// layout.
    struct DirectPart: Sendable {
        var operations: [EditOperation] = []
        var titles: [String] = []
        var notes: [String] = []
        /// Each move's distance as asked, or the default step.
        var moveDistances: [Double] = []
        /// Each resize as asked.
        var resizes: [ResizeRequest] = []
        var layout: Layout

        /// The one change of size the resizes asked; `nil` with none or several.
        var resize: ResizeRequest? {
            guard let first = resizes.first, resizes.allSatisfy({ $0 == first }) else { return nil }
            return first
        }

        /// The one distance the moves asked; `nil` with none or several.
        var moveDistance: Double? {
            guard let first = moveDistances.first, moveDistances.allSatisfy({ abs($0 - first) < 1e-9 }) else {
                return nil
            }
            return first
        }

        /// The items the operations move, turn, resize or place, which an arrangement leaves as they are.
        var placedItemIDs: Set<String> {
            Set(
                operations.compactMap { operation in
                    switch operation {
                    case .move(let itemID, _), .rotate(let itemID, _), .resize(let itemID, _): itemID
                    case .place(let item): item.id
                    default: nil
                    }
                })
        }
    }

    /// Words a proposal could not be made with.
    struct Refusal: Error, Sendable {
        var text: String
    }

    /// Resolves each direct edit in order against the layout the edits kept so far make; an edit `EditApplier` would
    /// refuse with the earlier ones, or whose layout does not validate, is left out with a note.
    static func directPart(_ edits: [RequestedEdit], in context: EditResolverContext) -> DirectPart {
        var part = DirectPart(layout: context.layout)
        for edit in edits {
            switch DirectEdits.resolve(edit, in: part.layout, room: context.room) {
            case .refused(let words):
                part.notes.append(words)
            case .resolved(let resolved):
                let operations = part.operations + [resolved.operation]
                let result = EditApplier.apply(
                    operations, to: context.layout, in: context.room, profile: context.profile, placesInClosets: true)
                if let refused = result.refused.first {
                    part.notes.append(
                        ConversationText.refusal(
                            refused, of: operations[refused.index], in: part.layout, room: context.room))
                    continue
                }
                guard let layout = result.layout else {
                    part.notes.append(ConversationText.invalid(result.issues))
                    continue
                }
                if let crossed = crossesAClosetsWall(from: part.layout, to: layout, in: context.room) {
                    part.notes.append(ConversationText.crossesAClosetsWall(crossed))
                    continue
                }
                part.layout = layout
                part.operations = operations
                part.titles.append(resolved.title)
                part.notes += resolved.notes
                if let asked = resolved.moveDistance { part.moveDistances.append(asked) }
                if case .resize(_, let asked) = edit { part.resizes.append(asked) }
            }
        }
        return part
    }

    /// The direct edits as one proposal, `extraNotes` after their own; a refusal in their words when none is left.
    static func directResolution(_ direct: DirectPart, extraNotes: [String], in context: EditResolverContext)
        -> EditResolution
    {
        let notes = direct.notes + extraNotes
        guard let requested = direct.operations.first else {
            return .refusal(notes.isEmpty ? "What should change in this layout?" : notes.joined(separator: " "))
        }
        switch proposal(
            direct.operations, title: direct.titles.joined(separator: "; "), stepName: stepName(direct.operations),
            notes: notes, requested: requested, moveDistance: direct.moveDistance, resize: direct.resize, in: context)
        {
        case .success(let proposal): return .proposals([proposal])
        case .failure(let refusal): return .refusal(refusal.text)
        }
    }

    /// A search's proposal with the direct edits first: its operations after theirs, applied again from the session's
    /// layout, its title after theirs. An import applies nothing, so it carries none of them (the lane coordinator's
    /// ruling for decision 1207): its layouts are the session's, and a note asks for the direct edits again after the
    /// import.
    private static func combine(
        _ direct: DirectPart, with proposal: EditProposal, extraNotes: [String], in context: EditResolverContext
    ) -> Result<EditProposal, Refusal> {
        let notes = direct.notes + proposal.notes + extraNotes
        guard case .apply(let operations) = proposal.action else {
            var imported = proposal
            imported.baseLayout = context.layout
            imported.layout = context.layout
            imported.report = context.report
            imported.delta = ReportDelta(before: context.report, after: context.report)
            let again = direct.titles.isEmpty ? [] : [ConversationText.askAgainAfterImport(direct.titles)]
            imported.notes = direct.notes + proposal.notes + again + extraNotes
            return .success(imported)
        }
        return self.proposal(
            direct.operations + operations, title: (direct.titles + [proposal.title]).joined(separator: "; "),
            stepName: proposal.stepName, notes: notes, requested: proposal.requested, moveDistance: direct.moveDistance,
            resize: direct.resize,
            in: context)
    }

    /// The proposal `operations` make from the session's layout: through `EditApplier` and `Layout.validated(in:)`,
    /// then evaluated in full under the profile the result names, against the session's report.
    static func proposal(
        _ operations: [EditOperation], title: String, stepName: String, notes: [String], requested: EditOperation,
        moveDistance: Double? = nil, resize: ResizeRequest? = nil, in context: EditResolverContext
    ) -> Result<EditProposal, Refusal> {
        let result = EditApplier.apply(
            operations, to: context.layout, in: context.room, profile: context.profile, placesInClosets: true,
            placesAgain: true)
        if let refused = result.refused.first {
            return .failure(
                Refusal(
                    text: ConversationText.refusal(
                        refused, of: operations[refused.index], in: context.layout, room: context.room)))
        }
        guard let applied = result.layout else {
            return .failure(Refusal(text: ConversationText.invalid(result.issues)))
        }
        let layout: Layout
        do {
            layout = try applied.validated(in: context.room.room)
        } catch {
            return .failure(Refusal(text: ConversationText.invalid(error.issues)))
        }
        let report = RuleCatalog.standard.evaluate(
            prepared: context.room, layout: layout, profile: profile(for: layout, in: context))
        return .success(
            EditProposal(
                title: title, stepName: stepName, notes: notes, baseLayout: context.layout, layout: layout,
                report: report, delta: ReportDelta(before: context.report, after: report), action: .apply(operations),
                requested: requested, moveDistance: moveDistance, resize: resize))
    }

    /// `context` with `base` as its layout, and `base`'s report under its profile: what a search builds its proposals
    /// over before `finish` puts the direct edits first.
    static func context(_ context: EditResolverContext, over base: Layout) -> EditResolverContext {
        guard base != context.layout else { return context }
        var over = context
        over.layout = base
        over.report = RuleCatalog.standard.evaluate(
            prepared: context.room, layout: base, profile: profile(for: base, in: context))
        over.profile = profile(for: base, in: context)
        return over
    }

    /// The profile `layout` names: the session's when it names the session layout's, else the loaded one of its ID.
    static func profile(for layout: Layout, in context: EditResolverContext) -> DesignProfile? {
        let id = layout.provenance.profileID
        if id == context.layout.provenance.profileID { return context.profile }
        return context.profiles.first { $0.id == id }
    }

    /// The first item of `after` that a request's edit took into a closet, out of one or into the wall between, riders
    /// included; `nil` for none. A sweep stops an item at a wall it stands clear of, but a drag may have left one partly
    /// through it (decision 1325). An item in the wall may come back into the room.
    static func crossesAClosetsWall(from before: Layout, to after: Layout, in room: PreparedRoom) -> String? {
        guard room.room.closets?.isEmpty == false else { return nil }
        let outline = room.room.outlinePolygon
        func isInRoom(_ item: PlacedItem) -> Bool {
            let center = item.footprint.center
            return outline.contains(center)
                || outline.distanceToBoundary(from: center) <= room.constants.containmentTolerance + 1e-9
        }
        return after.items.first { item in
            guard let old = before.item(item.id), old.position != item.position else { return false }
            let from = ClosetRegions.closetID(of: old, in: room.room)
            let to = ClosetRegions.closetID(of: item, in: room.room)
            return from != to || (to == nil && isInRoom(old) && !isInRoom(item))
        }?.id
    }

    /// The closet `item` stands in (`ClosetRegions.closetID(of:in:)`); `nil` in the room, or for no item.
    static func closet(of item: PlacedItem?, in room: PreparedRoom) -> Closet? {
        item.flatMap { ClosetRegions.closetID(of: $0, in: room.room) }.flatMap { room.room.closet($0) }
    }

    /// The Edit menu's name for a step of `operations`: one operation's name, else each distinct name in order.
    static func stepName(_ operations: [EditOperation]) -> String {
        var names: [String] = []
        for name in operations.map(EditSession.stepName) where !names.contains(name) { names.append(name) }
        return names.joined(separator: ", ")
    }
}
