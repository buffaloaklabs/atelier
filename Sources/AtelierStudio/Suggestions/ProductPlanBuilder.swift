import AtelierCore
import Foundation

/// Builds a layout's product plan from the suggestion index, with no model call (decisions 1225 and 1226): a row per
/// item that names a piece, and a row per group of matching items (`ProductPlanGroups`) of a kind the index can hold,
/// each proposed the best-ranked product that fits every item of the group, with up to two alternates, or a gap that
/// says why not; a row whose nearest product is outside the size tolerances carries Resize to Fit It (decision 1228).
public enum ProductPlanBuilder {
    /// The kinds the index can hold: those the kind table names.
    public static let catalogKinds: Set<FurnitureKind> = Set(SuggestionKindTable.kinds.values)
    /// The alternates a proposal carries after its chosen product.
    public static let alternatesCount = 2
    /// The most fit checks one group makes, its pin's included.
    public static let checkedPerGroup = SuggestionConstants.shortlist
    /// `PieceFit.check` with the standard options, as Suggest… checks a shortlist.
    public static let standardFitCheck: ProductFitChecking = { piece, layout, variant, room, profile, itemID in
        PieceFit.check(
            piece, in: layout, variant: variant, room: room, profile: profile, preferring: itemID, options: .standard)
    }

    /// The plan of `input`. In a canceled task no further fit check is made and the plan is cut short, so a caller that
    /// cancels its build drops what it returns.
    public static func build(
        _ input: ProductPlanInput, fitCheck: @escaping ProductFitChecking = standardFitCheck
    ) -> ProductPlan {
        let products = SuggestionSources.showable(
            input.products, registry: input.registry, now: input.now)
        var rows: [ProductPlanRow] = []
        var notCovered: [String] = []
        var grouped: [PlacedItem] = []
        for item in input.layout.items {
            if let pieceID = item.pieceID {
                rows.append(
                    ProductPlanRow(
                        itemIDs: [item.id], kind: item.kind, itemSize: item.size,
                        content: .piece(pieceID: pieceID, piece: input.pieces.first { $0.id == pieceID })))
            } else if catalogKinds.contains(item.kind) {
                grouped.append(item)
            } else {
                notCovered.append(item.id)
            }
        }

        var works = ProductPlanGroups.groups(of: grouped).map { group in
            GroupWork(group: group, items: grouped, input: input, products: products)
        }
        var taken: Set<String> = []
        var stalePins: [String: String] = [:]
        var dormantPins: [String: String] = [:]
        let checks = PlanChecks(input: input, fitCheck: fitCheck, hasGroup: works.contains { $0.isCheckedTogether })
        // Pins are claimed first, in plan order; a group whose pin does not hold is ranked with the rest.
        for index in works.indices {
            guard let pin = works[index].pin else { continue }
            switch works[index].claimPin(pin.productID, taken: taken, products: products, checks: checks) {
            case .held:
                taken.insert(pin.productID)
                works[index].rank(taken: taken, checks: checks)
            case .stale:
                stalePins[pin.itemID] = pin.productID
                works[index].pinIsStale = true
            case .dormant(let reason):
                dormantPins[pin.itemID] = pin.productID
                works[index].dormant = reason
            }
        }
        for index in works.indices where works[index].chosen == nil {
            works[index].rank(taken: taken, checks: checks)
            if let chosen = works[index].chosen { taken.insert(chosen.product.id) }
        }

        var listed: Set<String> = []
        let dismissed = works.flatMap { $0.dismissed(input: input, products: products) }
            .filter { listed.insert($0.product.id).inserted }
        rows += works.map { $0.row(input: input, products: products, fitCheck: fitCheck) }
        let order = Dictionary(
            input.layout.items.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        rows.sort { (order[$0.id] ?? 0) < (order[$1.id] ?? 0) }
        return ProductPlan(
            variant: input.variant, rows: rows, notCovered: notCovered, stalePins: stalePins,
            dormantPins: dormantPins, dismissed: dismissed, total: total(of: rows, budget: input.roomBudget))
    }

    /// The sum of the current US dollar prices, and what it leaves out, the pieces the owner has already among it
    /// (decisions 1226 and 1420).
    static func total(of rows: [ProductPlanRow], budget: Money?) -> ProductPlanTotal {
        var proposed = Decimal(0)
        var pieces = Decimal(0)
        var unpriced = 0
        var otherCurrency = 0
        var withoutProposal = 0
        var outOfDate = 0
        var owned = 0
        for row in rows {
            switch row.content {
            case .piece(_, let piece):
                if piece?.status == .owned {
                    owned += row.count
                } else if let price = piece?.price {
                    if price.currency == "USD" {
                        pieces += price.amount * Decimal(row.count)
                    } else {
                        otherCurrency += row.count
                    }
                } else {
                    unpriced += row.count
                }
            case .proposal(let proposal):
                if let price = proposal.chosen.product.usdPrice {
                    proposed += price.amount * Decimal(row.count)
                    if proposal.isOutOfDate { outOfDate += row.count }
                } else if proposal.chosen.product.latestPrice != nil {
                    otherCurrency += row.count
                } else {
                    unpriced += row.count
                }
            case .gap:
                withoutProposal += row.count
            }
        }
        let amount = proposed + pieces
        var excess: Money?
        if let budget, budget.currency == "USD", amount > budget.amount {
            excess = Money(amount: amount - budget.amount, currency: "USD")
        }
        return ProductPlanTotal(
            amount: Money(amount: amount, currency: "USD"), proposed: Money(amount: proposed, currency: "USD"),
            pieces: Money(amount: pieces, currency: "USD"), unpricedItems: unpriced,
            otherCurrencyItems: otherCurrency, itemsWithoutProposal: withoutProposal, outOfDateItems: outOfDate,
            ownedItems: owned, budget: budget,
            excess: excess)
    }
}

/// What every group's checks read.
private struct PlanChecks {
    let input: ProductPlanInput
    let fitCheck: ProductFitChecking
    /// The layout's report as it is, which a group's items are checked together against; `nil` with no such group.
    let before: RuleReport?

    init(input: ProductPlanInput, fitCheck: @escaping ProductFitChecking, hasGroup: Bool) {
        self.input = input
        self.fitCheck = fitCheck
        before =
            hasGroup && !Task.isCancelled
            ? RuleCatalog.standard.evaluate(prepared: input.room, layout: input.layout, profile: input.fitProfile) : nil
    }

    /// Whether `pieces`, each set on its item in one step as Use for… sets them, leave the layout without a hard
    /// failure it did not have: each fits alone, but chairs side by side may still collide (decision 1225).
    func fitTogether(_ pieces: [(itemID: String, piece: Piece)]) -> Bool {
        guard let before else { return true }
        let result = EditApplier.apply(
            pieces.map { .setPiece(itemID: $0.itemID, piece: PieceAssignment($0.piece)) }, to: input.layout,
            in: input.room, profile: input.fitProfile)
        guard result.refused.isEmpty, let placed = result.layout else { return false }
        let after = RuleCatalog.standard.evaluate(prepared: input.room, layout: placed, profile: input.fitProfile)
        return ReportDelta(before: before, after: after).newHardFailure == nil
    }
}

/// One group's matching, checks and assignment while a plan is built.
private struct GroupWork {
    let group: ProductPlanGroup
    let members: [PlacedItem]
    let query: SuggestionQuery
    let list: SuggestionList
    let locked: Bool
    /// The first of the group's items that has a pin, and its product; never for a locked group, which keeps its pin
    /// unread until it is unlocked.
    let pin: (itemID: String, productID: String)?

    var chosen: SuggestionCandidate?
    var isPinned = false
    /// Why the group's pin has no effect, once it was found dormant.
    var dormant: InactivePin.Reason?
    /// Whether the group's pin is to be deleted, after which a later item's pin is read.
    var pinIsStale = false
    var alternates: [SuggestionCandidate] = []
    /// Fit checks made, the pin's included.
    var checked = 0
    /// Candidates passed over as chosen for another group.
    var takenByOthers = 0
    /// Products checked that do not fit, so a failed pin is not checked again.
    var failed: Set<String> = []

    init(group: ProductPlanGroup, items: [PlacedItem], input: ProductPlanInput, products: [SuggestionProduct]) {
        self.group = group
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        members = group.itemIDs.compactMap { byID[$0] }
        let first = members[0]
        query = SuggestionQuery(
            item: first, profile: input.profile, budget: input.itemBudgets[first.id], dismissed: input.dismissed,
            tastePieces: input.tastePieces ?? input.pieces, piecesProfile: input.piecesProfile)
        list = SuggestionMatcher.candidates(
            query, products: products, judgments: input.judgments, pageSizes: input.pageSizes)
        locked = members.contains(where: \.locked)
        pin =
            locked
            ? nil
            : group.itemIDs.lazy.compactMap { id in input.pins[id].map { (itemID: id, productID: $0) } }.first
    }

    /// Whether a product must also fit the group's items together: more than one, none locked.
    var isCheckedTogether: Bool { members.count > 1 && !locked }

    enum PinClaim {
        case held
        /// To be deleted: the product is no longer in the index, or is listed, sized and does not fit the items.
        case stale
        /// Kept for when the product qualifies again.
        case dormant(InactivePin.Reason)
    }

    /// Whether the pinned product holds: listed among the group's candidates, not another group's, and fitting every
    /// item; it may be out of date. `products` are those the plan may show.
    mutating func claimPin(
        _ productID: String, taken: Set<String>, products: [SuggestionProduct], checks: PlanChecks
    ) -> PinClaim {
        let input = checks.input
        guard !taken.contains(productID) else { return .dormant(.pinnedElsewhere) }
        guard let candidate = list.candidates.first(where: { $0.product.id == productID }) else {
            guard let product = products.first(where: { $0.id == productID }) else {
                let isIndexed =
                    input.indexedIDs?.contains(productID) ?? input.products.contains { $0.id == productID }
                return isIndexed ? .dormant(.notShown) : .stale
            }
            // Outside the item's tolerances with a size known is a misfit; hidden for any other reason may pass.
            let outside = SuggestionMatcher.nearestOutsideTolerance(
                query, products: [product], judgments: input.judgments, pageSizes: input.pageSizes)
            return outside == nil ? .dormant(hiddenReason(product, input: input)) : .stale
        }
        switch check(candidate, checks: checks) {
        case .fits(let fitted):
            chosen = fitted
            isPinned = true
            return .held
        case .misfit: return .stale
        case .undecided: return .dormant(.notChecked)
        }
    }

    /// Which of the matcher's filters keeps `product` out of the group's candidates: its count for that product alone.
    private func hiddenReason(_ product: SuggestionProduct, input: ProductPlanInput) -> InactivePin.Reason {
        if product.kind != query.item.kind { return .otherKind }
        if query.dismissed.contains(product.id) { return .dismissed }
        let hidden = SuggestionMatcher.candidates(
            query, products: [product], judgments: input.judgments, pageSizes: input.pageSizes
        ).hidden
        if hidden.offStyle > 0 { return .offStyle }
        if hidden.overBudget > 0 { return .overBudget }
        if hidden.unpriced > 0 { return .unpriced }
        return .sizeUnknown
    }

    /// The pins of the group's items that have no effect, for the row to say so: a locked item's, the group's own when
    /// it is dormant, and those of its later items. A stale pin is left out, since it is deleted.
    private func inactivePins(input: ProductPlanInput, products: [SuggestionProduct]) -> [InactivePin] {
        group.itemIDs.compactMap { itemID in
            guard let productID = input.pins[itemID] else { return nil }
            let reason: InactivePin.Reason
            if locked {
                reason = .itemLocked
            } else if pinIsStale {
                return nil
            } else if let pin, pin.itemID != itemID {
                reason = .behind(itemID: pin.itemID)
            } else if let dormant {
                reason = dormant
            } else {
                return nil
            }
            return InactivePin(
                itemID: itemID, productID: productID, name: products.first { $0.id == productID }?.name, reason: reason)
        }
    }

    /// Walks the candidates in rank order, passing over other groups' chosen products and failed ones,
    /// until a chosen product and the alternates are found or `checkedPerGroup` checks are made. A locked group
    /// is never ranked: nothing may be put on its item.
    mutating func rank(taken: Set<String>, checks: PlanChecks) {
        guard !locked else { return }
        for candidate in list.candidates {
            if chosen != nil, alternates.count >= ProductPlanBuilder.alternatesCount { break }
            let id = candidate.product.id
            if id == chosen?.product.id || failed.contains(id) { continue }
            if taken.contains(id) {
                takenByOthers += 1
                continue
            }
            if checked >= ProductPlanBuilder.checkedPerGroup { break }
            guard case .fits(let fitted) = check(candidate, checks: checks) else { continue }
            if chosen == nil {
                chosen = fitted
            } else {
                alternates.append(fitted)
            }
        }
    }

    private enum Check {
        case fits(SuggestionCandidate)
        case misfit
        /// Canceled, or a verdict that says nothing about the product, as over a layout that fails already.
        case undecided
    }

    /// The candidate with its first item's cell when it fits every item of the group, each checked against the layout
    /// as it is, and then, for more than one item, all of them together (decision 1225); checking stops at the first
    /// item it does not fit.
    private mutating func check(_ candidate: SuggestionCandidate, checks: PlanChecks) -> Check {
        guard !Task.isCancelled else { return .undecided }
        let input = checks.input
        checked += 1
        var firstCell: PieceFitCell?
        var pieces: [(itemID: String, piece: Piece)] = []
        for member in members {
            guard !Task.isCancelled else { return .undecided }
            let piece = SuggestionMatcher.transientPiece(for: candidate, item: member)
            let cell = checks.fitCheck(piece, input.layout, input.variant, input.room, input.fitProfile, member.id)
            guard SuggestionFitCheck.fits(cell) else {
                failed.insert(candidate.product.id)
                switch cell.verdict {
                case .layoutAlreadyFails, .notCheckedFully, .noItem, .itemLocked: return .undecided
                case .fits, .fitsAfterMoving, .doesNotFit, .tooTall, .cannotPlace: return .misfit
                }
            }
            if firstCell == nil { firstCell = cell }
            pieces.append((member.id, piece))
        }
        if isCheckedTogether {
            guard !Task.isCancelled else { return .undecided }
            guard checks.fitTogether(pieces) else {
                failed.insert(candidate.product.id)
                return .misfit
            }
        }
        var fitted = candidate
        fitted.fit = firstCell
        return .fits(fitted)
    }

    func row(input: ProductPlanInput, products: [SuggestionProduct], fitCheck: ProductFitChecking) -> ProductPlanRow {
        let first = members[0]
        let content: ProductPlanRow.Content
        var resize: ProductResizeCheck?
        if let chosen {
            var credits: [String: [String]] = [:]
            for candidate in [chosen] + alternates {
                credits[candidate.product.id] = SuggestionAttribution.credits(
                    for: candidate.product, registry: input.registry)
            }
            let outOfDate = SuggestionAttribution.isOutOfDate(chosen.product, now: input.now, registry: input.registry)
            content = .proposal(
                ProductProposal(
                    chosen: chosen, alternates: alternates, isPinned: isPinned, isOutOfDate: outOfDate, credits: credits
                ))
        } else {
            let gap = gap(input: input, products: products)
            if case .noneWithinTolerance(let nearest) = gap, !Task.isCancelled {
                resize = ProductResize.check(
                    nearest: nearest, items: members, layout: input.layout, variant: input.variant, room: input.room,
                    profile: input.fitProfile, fitCheck: fitCheck)
            }
            content = .gap(gap)
        }
        return ProductPlanRow(
            itemIDs: group.itemIDs, kind: group.kind, itemSize: first.size, content: content,
            sizeUnknown: list.sizeUnknown, resize: resize, inactivePins: inactivePins(input: input, products: products))
    }

    /// The dismissed products the row would otherwise show: those only the dismissal hides, and, with nothing else to
    /// propose, those that would be the nearest. A locked row proposes nothing, so of its products only those with no
    /// known size are among them.
    func dismissed(input: ProductPlanInput, products: [SuggestionProduct]) -> [SuggestionCandidate] {
        guard !query.dismissed.isEmpty else { return [] }
        if locked { return list.dismissed.filter { $0.product.size?.isMatchable(as: $0.product.kind) != true } }
        guard chosen == nil, checked == 0, takenByOthers == 0 else { return list.dismissed }
        return list.dismissed
            + SuggestionMatcher.dismissedNearest(
                query, products: products, judgments: input.judgments, pageSizes: input.pageSizes)
    }

    /// The first that holds: nothing of the kind, a locked item, nothing checked fits, every product of the size
    /// proposed for other items, the nearest outside the tolerances, sizes unknown, else what the filters hid.
    private func gap(input: ProductPlanInput, products: [SuggestionProduct]) -> ProductPlanGap {
        if list.hidden.ofKind == 0 { return .noneOfKind }
        if locked { return .itemLocked }
        if checked > 0 { return .noneFits(checked: checked) }
        if takenByOthers > 0 { return .takenByOthers(count: takenByOthers) }
        if let nearest = SuggestionMatcher.nearestOutsideTolerance(
            query, products: products, judgments: input.judgments, pageSizes: input.pageSizes)
        {
            return .noneWithinTolerance(nearest: nearest)
        }
        if !list.sizeUnknown.isEmpty { return .sizesUnknown(count: list.sizeUnknown.count) }
        return .filteredOut(list.hidden)
    }
}
