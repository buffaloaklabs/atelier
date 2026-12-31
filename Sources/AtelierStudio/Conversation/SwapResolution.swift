import AtelierCore
import Foundation

/// A swap resolved into proposals (decision 1207): the house's pieces of the item's kind first, then the suggestion
/// index's products, each checked on the item by the rules, at most three, the planner's call, changeable.
enum SwapResolution {
    /// The most proposals one swap makes.
    static let maximumProposals = 3
    /// The least a house piece must differ from the item on an axis a size word names, in meters: 1 cm.
    static let minimumDifference = 0.01

    /// The swap of `itemID` in `base`, the layout the request's direct edits make.
    ///
    /// House pieces of the item's kind on no item of `base` are filtered by the size words (each a
    /// ceiling, or a floor for "larger", from `constrainedItem`, at least 1 cm past the item's own size) and by the price
    /// ceiling when the piece records a US dollar price; each is checked with `PieceFit.check`, and one that fits, as it
    /// is or after repair moved others, becomes a `setPiece` with the moves. Index products follow, matched for the
    /// constrained item with the ceiling (else the item's budget) as the budget, bounded by the size words as the house's
    /// pieces are, and checked one by one on the item with `SuggestionFitCheck.check`, at most
    /// `SuggestionConstants.shortlist` of them; one that fits becomes an import. An import is shown over the session's
    /// layout, so it is matched and checked there, with the locks the request changed.
    /// Within each group the request's other words rank whole-word matches in a name first; when there were such words
    /// and they tell the proposals apart nowhere, the first carries "Nothing else told these apart." (decision 1218).
    ///
    /// With none, the refusal names the house and the limits its pieces were held to, how many suggestions were checked
    /// when an index is loaded, and what a budget saved in Suggest… hid, which is also a note on the first proposal.
    static func proposals(itemID: String, constraint: SwapConstraint, base: Layout, in context: EditResolverContext)
        -> EditResolution
    {
        guard let item = base.item(itemID) else { return .refusal(ConversationText.notInLayout(itemID)) }
        if let locked = ConversationText.locked(itemID, in: base, room: context.room) { return .refusal(locked) }
        var ceiling: Money?
        if let text = constraint.priceCeiling?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            guard let amount = DollarWords.amount(in: text) else {
                return .question(ConversationText.unreadablePrice)
            }
            ceiling = Money(amount: amount, currency: "USD")
        }
        let constrained = constrainedItem(item, constraint.sizeWords)
        let over = EditResolver.context(context, over: base)
        let fitProfile = EditResolver.profile(for: base, in: context)
        let requested = EditOperation.swap(itemID: itemID, constraint: constraint.words)

        var made: [(proposal: EditProposal, matches: Int)] = []
        for (piece, cell) in houseCandidates(
            item: item, constrained: constrained, words: constraint, ceiling: ceiling, base: base, profile: fitProfile,
            in: context)
        {
            guard made.count < maximumProposals else { break }
            guard
                let proposal = houseProposal(
                    piece, cell: cell, item: item, base: base, profile: fitProfile, requested: requested, in: over)
            else { continue }
            made.append((proposal, nameMatches(piece.name, constraint.otherWords)))
        }

        // What the suggestions were searched for, in words: what was checked, and what a saved budget hid.
        var checkedSuggestions: String?
        var savedBudget: String?
        if made.count < maximumProposals, let snapshot = context.suggestions {
            var shown = context.layout
            for index in shown.items.indices {
                if let now = base.item(shown.items[index].id) { shown.items[index].locked = now.locked }
            }
            let shownItem = shown.item(itemID) ?? item
            let shownConstrained = constrainedItem(shownItem, constraint.sizeWords)
            let profile = constraint.profileID.flatMap { id in context.profiles.first { $0.id == id } } ?? fitProfile
            let budget = ceiling ?? snapshot.itemBudgets[itemID] ?? snapshot.budget
            // The products within `budget` and the size words, and how many the matcher or the words cannot size.
            func matching(within budget: Money?) -> (sized: [SuggestionCandidate], sizeUnknown: Int) {
                let list = SuggestionMatcher.candidates(
                    SuggestionQuery(
                        item: shownConstrained, profile: profile, budget: budget, dismissed: snapshot.dismissed,
                        tastePieces: context.tastePieces ?? context.pieces),
                    products: snapshot.products, judgments: snapshot.judgments, pageSizes: snapshot.pageSizes)
                // A product that does not give the measurement a word asks about meets no such word.
                func lacksWhatIsAsked(_ size: (width: Double?, depth: Double?, height: Double?)) -> Bool {
                    constraint.sizeWords.contains { word in
                        switch word {
                        case .narrower: size.width == nil
                        case .shallower: size.depth == nil
                        case .lower: size.height == nil
                        case .smaller, .larger: size.width == nil || size.depth == nil
                        }
                    }
                }
                let sized = list.candidates.filter { candidate in
                    let size = candidate.orientedSize
                    return withinSize(
                        ItemSize(width: size.width ?? .nan, depth: size.depth ?? .nan, height: size.height ?? .nan),
                        item: shownItem.size, constrained: shownConstrained.size, words: constraint.sizeWords)
                }
                let unmeasured = list.candidates.count { lacksWhatIsAsked($0.orientedSize) }
                return (sized, list.sizeUnknown.count + unmeasured)
            }
            let (sized, sizeUnknown) = matching(within: budget)
            let ranked = rankedByName(sized, words: constraint.otherWords) { $0.product.name }
            let target = SuggestionTarget(roomSlug: context.roomSlug, variant: context.variant, itemID: itemID)
            if ceiling == nil, let budget {
                let admitted = Set(sized.map(\.product.id))
                let hid = matching(within: nil).sized.filter { !admitted.contains($0.product.id) }
                savedBudget = ConversationText.savedBudget(
                    budget, itemID: snapshot.itemBudgets[itemID] == nil ? nil : itemID,
                    over: hid.count { $0.product.usdPrice != nil },
                    unpriced: hid.count { $0.product.usdPrice == nil })
            }
            let shortlist = ranked.prefix(SuggestionConstants.shortlist)
            checkedSuggestions = ConversationText.noSuggestion(
                checked: shortlist.count, matched: ranked.count, sizeUnknown: sizeUnknown)
            for candidate in shortlist {
                guard made.count < maximumProposals else { break }
                let cell = SuggestionFitCheck.check(
                    candidate, item: shownItem, layout: shown, variant: context.variant, room: context.room,
                    profile: context.profile)
                guard SuggestionFitCheck.fits(cell) else { continue }
                made.append(
                    (
                        importProposal(candidate, target: target, requested: requested, in: context),
                        nameMatches(candidate.product.name, constraint.otherWords)
                    ))
            }
        }

        // With the house's pieces enough, the index would not have been looked through.
        let missedIndex = context.suggestionsUnreadable && made.count < maximumProposals
        guard !made.isEmpty else {
            let none = ConversationText.noHousePiece(
                for: item, constrained: constrained.size, words: constraint.sizeWords, ceiling: ceiling)
            let rest = [
                checkedSuggestions, savedBudget, missedIndex ? ConversationText.suggestionsUnreadable : nil,
            ]
            return .refusal(([none] + rest.compactMap { $0 }).joined(separator: " "))
        }
        var proposals = made.map(\.proposal)
        if let savedBudget { proposals[0].notes.append(savedBudget) }
        if missedIndex { proposals[0].notes.append(ConversationText.suggestionsUnreadable) }
        if proposals.count > 1, !constraint.otherWords.isEmpty, Set(made.map(\.matches)).count == 1 {
            proposals[0].notes.append(ConversationText.nothingElseToldApart)
        }
        return .proposals(proposals)
    }

    /// Each size word moves width (narrower), depth (shallower), height (lower), or width and depth (smaller, larger)
    /// by one `resizeStepFraction` step, in the words' order, the last to name an axis deciding it. The result is the
    /// query's item for `SuggestionMatcher`, and a ceiling: a narrower piece must be at least 1 cm narrower.
    static func constrainedItem(_ item: PlacedItem, _ words: [SwapConstraint.SizeWord]) -> PlacedItem {
        let typical = item.kind.typicalSize
        var size = item.size
        for word in words {
            switch word {
            case .narrower: size.width = DirectEdits.stepped(item.size.width, within: typical.width, smaller: true)
            case .shallower: size.depth = DirectEdits.stepped(item.size.depth, within: typical.depth, smaller: true)
            case .lower: size.height = DirectEdits.stepped(item.size.height, within: typical.height, smaller: true)
            case .smaller, .larger:
                let smaller = word == .smaller
                size.width = DirectEdits.stepped(item.size.width, within: typical.width, smaller: smaller)
                size.depth = DirectEdits.stepped(item.size.depth, within: typical.depth, smaller: smaller)
            }
        }
        var constrained = item
        constrained.size = size
        return constrained
    }

    /// The house pieces that may replace `item`, with their checks, those that fit: ranked by whole-word matches of the
    /// other words in their names, then by the plain score after, then by name and ID.
    private static func houseCandidates(
        item: PlacedItem, constrained: PlacedItem, words: SwapConstraint, ceiling: Money?, base: Layout,
        profile: DesignProfile?, in context: EditResolverContext
    ) -> [(Piece, PieceFitCell)] {
        // A piece is one object: one on any item of the layout, this one's included, is not offered.
        let used = Set(base.items.compactMap(\.pieceID))
        let pieces = context.pieces.filter { piece in
            piece.kind == item.kind && !used.contains(piece.id)
                && withinSize(piece.size, item: item.size, constrained: constrained.size, words: words.sizeWords)
                && withinPrice(piece.price, ceiling: ceiling)
        }
        let checked: [(piece: Piece, cell: PieceFitCell, matches: Int, score: Double)] = pieces.compactMap { piece in
            let cell = PieceFit.check(
                piece, in: base, variant: context.variant, room: context.room, profile: profile, preferring: item.id)
            let score: Double
            switch cell.verdict {
            case .fits(let plain), .fitsAfterMoving(_, let plain): score = plain
            default: return nil
            }
            return (piece, cell, nameMatches(piece.name, words.otherWords), score)
        }
        return
            checked.sorted { a, b in
                if a.matches != b.matches { return a.matches > b.matches }
                if abs(a.score - b.score) > 1e-12 { return a.score > b.score }
                if a.piece.name != b.piece.name { return a.piece.name < b.piece.name }
                return a.piece.id < b.piece.id
            }
            .map { ($0.piece, $0.cell) }
    }

    /// Whether `piece` is past `constrained` on every axis the words name, and at least `minimumDifference` past
    /// `item`: at most for narrower, shallower, lower and smaller, at least for larger.
    static func withinSize(
        _ piece: ItemSize, item: ItemSize, constrained: ItemSize, words: [SwapConstraint.SizeWord]
    ) -> Bool {
        func atMost(_ value: Double, _ step: Double, _ own: Double) -> Bool {
            value <= min(step, own - minimumDifference) + 1e-9
        }
        func atLeast(_ value: Double, _ step: Double, _ own: Double) -> Bool {
            value >= max(step, own + minimumDifference) - 1e-9
        }
        return words.allSatisfy { word in
            switch word {
            case .narrower: atMost(piece.width, constrained.width, item.width)
            case .shallower: atMost(piece.depth, constrained.depth, item.depth)
            case .lower: atMost(piece.height, constrained.height, item.height)
            case .smaller:
                atMost(piece.width, constrained.width, item.width)
                    && atMost(piece.depth, constrained.depth, item.depth)
            case .larger:
                atLeast(piece.width, constrained.width, item.width)
                    && atLeast(piece.depth, constrained.depth, item.depth)
            }
        }
    }

    /// Whether a piece's recorded price is within the ceiling: always with no ceiling, no price, or a price in another
    /// currency than the ceiling's, which cannot be compared.
    static func withinPrice(_ price: Money?, ceiling: Money?) -> Bool {
        guard let ceiling, let price, price.currency == ceiling.currency else { return true }
        return price.amount <= ceiling.amount
    }

    /// A house piece's proposal: `SuggestionUse.operations`, then, when repair moved others, the moves and turns that
    /// take them where it left them, kept only when the applied result matches the check's layout; otherwise the moves
    /// are dropped and the proposal keeps its hard failure.
    private static func houseProposal(
        _ piece: Piece, cell: PieceFitCell, item: PlacedItem, base: Layout, profile: DesignProfile?,
        requested: EditOperation, in context: EditResolverContext
    ) -> EditProposal? {
        var operations = SuggestionUse.operations(item: item, piece: piece)
        var notes: [String] = []
        if case .fitsAfterMoving(let moved, _) = cell.verdict, !moved.isEmpty {
            let placed = EditApplier.apply(
                operations, to: base, in: context.room, profile: profile, placesInClosets: true)
            var carried = false
            if let placedLayout = placed.layout, placed.refused.isEmpty {
                let moves = PoseOperations.operations(
                    from: placedLayout, to: cell.layout, itemIDs: moved, room: context.room, profile: profile)
                let applied = EditApplier.apply(
                    operations + moves, to: base, in: context.room, profile: profile, placesInClosets: true)
                if let layout = applied.layout, applied.refused.isEmpty,
                    PoseOperations.matches(layout, cell.layout, itemIDs: moved)
                {
                    operations += moves
                    carried = true
                }
            }
            notes.append(carried ? ConversationText.movesToMakeRoom(moved) : ConversationText.movesDidNotCarryOver)
        }
        guard
            case .success(let proposal) = EditResolver.proposal(
                operations, title: ConversationText.swapTitle(item.id, pieceName: piece.name),
                stepName: EditSession.stepName(requested), notes: notes, requested: requested, in: context)
        else { return nil }
        return proposal
    }

    /// An index product's proposal: an import with the item remembered, which applies nothing, so its layouts are the
    /// session's (the lane coordinator's ruling).
    private static func importProposal(
        _ candidate: SuggestionCandidate, target: SuggestionTarget, requested: EditOperation,
        in context: EditResolverContext
    ) -> EditProposal {
        EditProposal(
            title: ConversationText.importTitle(candidate.product.name, itemID: target.itemID),
            stepName: EditSession.stepName(requested), notes: [], baseLayout: context.layout, layout: context.layout,
            report: context.report, delta: ReportDelta(before: context.report, after: context.report),
            action: .importSuggestion(productID: candidate.product.id, target: target), requested: requested,
            suggestion: candidate)
    }

    /// How many of `words` are in `name`, case ignored: an entry of several words, such as "mid-century", counts once
    /// when every one of them is a whole word of the name (decision 1997).
    static func nameMatches(_ name: String, _ words: [String]) -> Int {
        guard !words.isEmpty else { return 0 }
        func wholeWords(_ text: String) -> Set<String> {
            Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        }
        let nameWords = wholeWords(name)
        return Set(words.map(wholeWords)).filter { !$0.isEmpty && $0.isSubset(of: nameWords) }.count
    }

    /// `items` with more name matches first, stably.
    private static func rankedByName<T>(_ items: [T], words: [String], name: (T) -> String) -> [T] {
        guard !words.isEmpty else { return items }
        return items.enumerated()
            .map { (offset: $0.offset, item: $0.element, matches: nameMatches(name($0.element), words)) }
            .sorted { $0.matches != $1.matches ? $0.matches > $1.matches : $0.offset < $1.offset }
            .map(\.item)
    }
}
