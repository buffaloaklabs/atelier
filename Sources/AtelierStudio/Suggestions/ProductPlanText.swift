import AtelierCore
import Foundation

/// A product plan in words (decision 1229): the summary a run's card shows, the total and what it leaves out, the room
/// budget, and why a row has no proposal. Every number is the plan's; no sentence a model wrote.
public enum ProductPlanText {
    /// "Products: 9 of 14 items, $6,240": the items with a piece or a proposal, of the items the plan's rows hold; an
    /// item of a kind no catalog sells (`ProductPlan.notCovered`) is in neither number.
    public static func summary(_ plan: ProductPlan) -> String {
        "Products: \(plan.coveredItemCount) of \(plan.itemCount) items, \(total(plan.total))"
    }

    /// The total, in whole dollars when it is whole: "$6,240", "$1,899.50".
    public static func total(_ total: ProductPlanTotal) -> String { money(total.amount) }

    /// What the total leaves out: unpriced items, items without a proposal, expired proposals; empty when nothing.
    public static func totalNotes(_ total: ProductPlanTotal) -> [String] {
        var notes: [String] = []
        if total.unpricedItems > 0 {
            notes.append(
                total.unpricedItems == 1 ? "1 item has no price." : "\(total.unpricedItems) items have no price.")
        }
        if total.itemsWithoutProposal > 0 {
            notes.append(
                total.itemsWithoutProposal == 1
                    ? "1 item has no proposal." : "\(total.itemsWithoutProposal) items have no proposal.")
        }
        if total.expiredProposals > 0 {
            notes.append(
                total.expiredProposals == 1
                    ? "1 proposal has expired and is left out of the total."
                    : "\(total.expiredProposals) proposals have expired and are left out of the total.")
        }
        return notes
    }

    /// The total against the room's budget: "$740 over the room's budget of $5,500", "$260 under …", "At the room's
    /// budget of $5,500"; nil without a budget or with one in another currency than the total's.
    public static func budget(_ total: ProductPlanTotal) -> String? {
        guard let budget = total.budget, budget.currency == total.amount.currency else { return nil }
        let difference = total.amount.amount - budget.amount
        let of = "the room's budget of \(money(budget))"
        if difference > 0 { return "\(money(Money(amount: difference, currency: budget.currency))) over \(of)" }
        if difference < 0 { return "\(money(Money(amount: -difference, currency: budget.currency))) under \(of)" }
        return "At \(of)"
    }

    /// Why `row` has no proposal.
    public static func gap(_ gap: ProductPlanGap, row: ProductPlanRow) -> String {
        switch gap {
        case .noneOfKind:
            let kind = SuggestionText.plural(ItemFactory.words(row.kind).lowercased())
            return "The installed catalogs hold no \(kind). Add one in \(catalogsHint)."
        case .itemLocked:
            return "\(row.id) is locked. Unlock it to see products that fit."
        case .noneFits(let checked):
            return "None of the \(checked) closest products fits this layout."
        case .noneWithinTolerance(let nearest):
            let difference = SuggestionText.difference(nearest, item: row.itemSize)
            return "No product is close to this size. The nearest is \(nearest.product.name), \(difference)."
        case .sizesUnknown(let count):
            return count == 1
                ? "1 product of this kind has no size yet. Its size is read while this view is open."
                : "\(count) products of this kind have no size yet. Their sizes are read while this view is open."
        case .filteredOut(let hidden, let expired):
            var reasons = [SuggestionText.hidden(hidden)].filter { !$0.isEmpty }
            if expired > 0 { reasons.append("\(expired) expired") }
            return "Every product of this kind is hidden: \(reasons.joined(separator: ", "))."
        }
    }

    /// "× 2" for a row of several items; nil for one.
    public static func count(_ row: ProductPlanRow) -> String? {
        row.count > 1 ? "× \(row.count)" : nil
    }

    public static let resizeButton = "Resize to Fit It"
    public static let catalogsHint = "Settings › Catalogs"

    /// An amount as `Money.words` writes it, without its cents when they are zero: "$6,240", "$899.99".
    public static func money(_ money: Money) -> String {
        let words = money.words
        var rounded = Decimal()
        var amount = money.amount
        NSDecimalRound(&rounded, &amount, 2, .plain)
        var whole = Decimal()
        NSDecimalRound(&whole, &rounded, 0, .down)
        guard rounded == whole else { return words }
        switch money.currency {
        case "USD", "CAD", "GBP": return words.hasSuffix(".00") ? String(words.dropLast(3)) : words
        case "EUR": return words.hasSuffix(",00") ? String(words.dropLast(3)) : words
        default: return words.replacingOccurrences(of: ".00 ", with: " ")
        }
    }
}
