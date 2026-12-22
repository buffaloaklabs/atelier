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
    public static func build(_ input: ProductPlanInput, fitCheck: ProductFitChecking = standardFitCheck) -> ProductPlan
    {
        let products = input.products.filter { product in
            product.sources.contains {
                SuggestionSources.isShown($0, registry: input.registry, now: input.now, includeExpired: true)
            }
        }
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
        // Pins are claimed first, in plan order; a group whose pin does not hold is ranked with the rest.
        for index in works.indices {
            guard let pin = works[index].pin else { continue }
            if works[index].claimPin(pin.productID, taken: taken, input: input, fitCheck: fitCheck) {
                taken.insert(pin.productID)
                works[index].rank(taken: taken, input: input, fitCheck: fitCheck)
            } else {
                stalePins[pin.itemID] = pin.productID
            }
        }
        for index in works.indices where works[index].chosen == nil {
            works[index].rank(taken: taken, input: input, fitCheck: fitCheck)
            if let chosen = works[index].chosen { taken.insert(chosen.product.id) }
        }

        rows += works.map { $0.row(input: input, products: products, fitCheck: fitCheck) }
        let order = Dictionary(
            input.layout.items.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        rows.sort { (order[$0.id] ?? 0) < (order[$1.id] ?? 0) }
        return ProductPlan(
            variant: input.variant, rows: rows, notCovered: notCovered, stalePins: stalePins,
            total: total(of: rows, budget: input.roomBudget))
    }

    /// The sum of the current US dollar prices, and what it leaves out (decision 1226).
    static func total(of rows: [ProductPlanRow], budget: Money?) -> ProductPlanTotal {
        var proposed = Decimal(0)
        var pieces = Decimal(0)
        var unpriced = 0
        var withoutProposal = 0
        var expired = 0
        for row in rows {
            switch row.content {
            case .piece(_, let piece):
                if let price = piece?.price, price.currency == "USD" {
                    pieces += price.amount * Decimal(row.count)
                } else {
                    unpriced += row.count
                }
            case .proposal(let proposal):
                if proposal.isExpired {
                    expired += 1
                    unpriced += row.count
                } else if let price = proposal.chosen.product.usdPrice {
                    proposed += price.amount * Decimal(row.count)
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
            itemsWithoutProposal: withoutProposal, expiredProposals: expired, budget: budget, excess: excess)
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
    var alternates: [SuggestionCandidate] = []
    /// Fit checks made, the pin's included.
    var checked = 0
    /// Candidates passed over as expired.
    var expiredSkipped = 0
    /// Products checked that do not fit, so a failed pin is not checked again.
    var failed: Set<String> = []

    init(group: ProductPlanGroup, items: [PlacedItem], input: ProductPlanInput, products: [SuggestionProduct]) {
        self.group = group
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        members = group.itemIDs.compactMap { byID[$0] }
        let first = members[0]
        query = SuggestionQuery(
            item: first, profile: input.profile, budget: input.itemBudgets[first.id], dismissed: input.dismissed,
            tastePieces: input.pieces, piecesProfile: input.piecesProfile)
        list = SuggestionMatcher.candidates(
            query, products: products, judgments: input.judgments, pageSizes: input.pageSizes)
        locked = members.contains(where: \.locked)
        pin =
            locked
            ? nil
            : group.itemIDs.lazy.compactMap { id in input.pins[id].map { (itemID: id, productID: $0) } }.first
    }

    /// Whether the pinned product holds: listed among the group's candidates, not another group's, and fitting every
    /// item; it may be expired within its grace.
    mutating func claimPin(
        _ productID: String, taken: Set<String>, input: ProductPlanInput, fitCheck: ProductFitChecking
    ) -> Bool {
        guard !taken.contains(productID), let candidate = list.candidates.first(where: { $0.product.id == productID }),
            let fitted = check(candidate, input: input, fitCheck: fitCheck)
        else { return false }
        chosen = fitted
        isPinned = true
        return true
    }

    /// Walks the candidates in rank order, passing over other groups' chosen products, expired products and failed
    /// ones, until a chosen product and the alternates are found or `checkedPerGroup` checks are made. A locked group
    /// is never ranked: nothing may be put on its item.
    mutating func rank(taken: Set<String>, input: ProductPlanInput, fitCheck: ProductFitChecking) {
        guard !locked else { return }
        for candidate in list.candidates {
            if chosen != nil, alternates.count >= ProductPlanBuilder.alternatesCount { break }
            let id = candidate.product.id
            if id == chosen?.product.id || taken.contains(id) || failed.contains(id) { continue }
            if SuggestionAttribution.isExpired(candidate.product, now: input.now, registry: input.registry) {
                expiredSkipped += 1
                continue
            }
            if checked >= ProductPlanBuilder.checkedPerGroup { break }
            guard let fitted = check(candidate, input: input, fitCheck: fitCheck) else { continue }
            if chosen == nil {
                chosen = fitted
            } else {
                alternates.append(fitted)
            }
        }
    }

    /// The candidate with its first item's cell when it fits every item of the group, each checked against the layout
    /// as it is; checking stops at the first item it does not fit.
    private mutating func check(
        _ candidate: SuggestionCandidate, input: ProductPlanInput, fitCheck: ProductFitChecking
    ) -> SuggestionCandidate? {
        guard !Task.isCancelled else { return nil }
        checked += 1
        var firstCell: PieceFitCell?
        for member in members {
            guard !Task.isCancelled else { return nil }
            let cell = fitCheck(
                SuggestionMatcher.transientPiece(for: candidate, item: member), input.layout, input.variant,
                input.room, input.profile, member.id)
            guard SuggestionFitCheck.fits(cell) else {
                failed.insert(candidate.product.id)
                return nil
            }
            if firstCell == nil { firstCell = cell }
        }
        var fitted = candidate
        fitted.fit = firstCell
        return fitted
    }

    func row(input: ProductPlanInput, products: [SuggestionProduct], fitCheck: ProductFitChecking) -> ProductPlanRow {
        let first = members[0]
        let content: ProductPlanRow.Content
        var resize: ProductResizeCheck?
        if let chosen {
            var credits: [String: [String]] = [:]
            for candidate in [chosen] + alternates {
                credits[candidate.product.id] = SuggestionAttribution.credits(
                    for: candidate.product, registry: input.registry, now: input.now, includeExpired: true)
            }
            let expired = SuggestionAttribution.isExpired(chosen.product, now: input.now, registry: input.registry)
            content = .proposal(
                ProductProposal(
                    chosen: chosen, alternates: alternates, isPinned: isPinned, isExpired: expired, credits: credits))
        } else {
            let gap = gap(input: input, products: products)
            if case .noneWithinTolerance(let nearest) = gap, !Task.isCancelled {
                resize = ProductResize.check(
                    nearest: nearest, items: members, layout: input.layout, variant: input.variant, room: input.room,
                    profile: input.profile, fitCheck: fitCheck)
            }
            content = .gap(gap)
        }
        return ProductPlanRow(
            itemIDs: group.itemIDs, kind: group.kind, itemSize: first.size, content: content,
            sizeUnknown: list.sizeUnknown, resize: resize)
    }

    /// The first that holds: nothing of the kind, a locked item, nothing checked fits, the nearest outside the
    /// tolerances, sizes unknown, else what the filters hid.
    private func gap(input: ProductPlanInput, products: [SuggestionProduct]) -> ProductPlanGap {
        if list.hidden.ofKind == 0 { return .noneOfKind }
        if locked { return .itemLocked }
        if checked > 0 { return .noneFits(checked: checked) }
        if let nearest = SuggestionMatcher.nearestOutsideTolerance(
            query, products: products, judgments: input.judgments, pageSizes: input.pageSizes)
        {
            return .noneWithinTolerance(nearest: nearest)
        }
        if !list.sizeUnknown.isEmpty { return .sizesUnknown(count: list.sizeUnknown.count) }
        return .filteredOut(list.hidden, expired: expiredSkipped)
    }
}
