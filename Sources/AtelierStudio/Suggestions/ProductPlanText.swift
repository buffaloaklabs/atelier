import AtelierCore
import Foundation

/// A product plan in words (decision 1229): the summary a run's card shows, the total and what it leaves out, the room
/// budget, and why a row has no proposal. Every number is the plan's; no sentence a model wrote.
public enum ProductPlanText {
    /// "Products: 9 of 14 items, $6,240": the items with a piece or a proposal, of the items the plan's rows hold; an
    /// item of a kind no catalog sells (`ProductPlan.notCovered`) is in neither number.
    public static func summary(_ plan: ProductPlan) -> String {
        "Products: \(coverage(plan)), \(total(plan.total))"
    }

    /// "9 of 14 items", the summary's count, which the Products view shows beside its total.
    public static func coverage(_ plan: ProductPlan) -> String {
        "\(plan.coveredItemCount) of \(plan.itemCount) \(plan.itemCount == 1 ? "item" : "items")"
    }

    /// The total, in whole dollars when it is whole: "$6,240", "$1,899.50".
    public static func total(_ total: ProductPlanTotal) -> String { money(total.amount) }

    /// What the total leaves out: items the owner has already, items priced in another currency, unpriced items, items
    /// without a proposal; then how many of its prices may be out of date. Empty when nothing.
    public static func totalNotes(_ total: ProductPlanTotal) -> [String] {
        var notes: [String] = []
        if total.ownedItems > 0 {
            notes.append(
                total.ownedItems == 1
                    ? "1 item you own is left out of the total."
                    : "\(total.ownedItems) items you own are left out of the total.")
        }
        if total.otherCurrencyItems > 0 {
            notes.append(
                total.otherCurrencyItems == 1
                    ? "1 item is priced in another currency and is left out of the total."
                    : "\(total.otherCurrencyItems) items are priced in another currency and are left out of the total.")
        }
        if total.unpricedItems > 0 {
            notes.append(
                total.unpricedItems == 1
                    ? "1 item has no current price."
                    : "\(total.unpricedItems) items have no current price.")
        }
        if total.itemsWithoutProposal > 0 {
            notes.append(
                total.itemsWithoutProposal == 1
                    ? "1 item has no proposal." : "\(total.itemsWithoutProposal) items have no proposal.")
        }
        if total.outOfDateItems > 0 {
            notes.append(
                total.outOfDateItems == 1
                    ? "The total includes 1 price that may be out of date."
                    : "The total includes \(total.outOfDateItems) prices that may be out of date.")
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

    /// Why `row` has no proposal. `readsSizes` is the open view's, whether it reads unknown sizes on its own; when it
    /// does not the words say how to read one, and with `nil`, in a list or the CLI, where they are read (decision
    /// 1235).
    public static func gap(_ gap: ProductPlanGap, row: ProductPlanRow, readsSizes: Bool? = nil) -> String {
        switch gap {
        case .noneOfKind:
            let kind = SuggestionText.plural(ItemFactory.words(row.kind).lowercased())
            return "The installed catalogs hold no \(kind). Add one in \(catalogsHint)."
        case .itemLocked:
            return "\(row.id) is locked. Unlock it to see products that fit."
        case .noneFits(let checked):
            return switch checked {
            case 1: "The closest product does not fit this layout."
            case 2: "Neither of the two closest products fits this layout."
            default: "None of the \(checked) closest products fits this layout."
            }
        case .takenByOthers(let count):
            return count == 1
                ? "The product of this size is proposed for another item."
                : "The products of this size are proposed for other items."
        case .noneWithinTolerance(let nearest):
            let difference = SuggestionText.difference(nearest, item: row.itemSize)
            return "No product is close to this size. The nearest is \(nearest.product.name), \(difference)."
        case .sizesUnknown(let count) where readsSizes == false:
            return count == 1
                ? "1 product of this kind has no size yet. Read Size from Page reads it."
                : "\(count) products of this kind have no size yet. Read Size from Page reads one at a time."
        case .sizesUnknown(let count) where readsSizes == nil:
            return count == 1
                ? "1 product of this kind has no size yet. Open Products in the studio to read its size."
                : "\(count) products of this kind have no size yet. Open Products in the studio to read their sizes."
        case .sizesUnknown(let count):
            return count == 1
                ? "1 product of this kind has no size yet. Its size is read while this view is open."
                : "\(count) products of this kind have no size yet. Their sizes are read while this view is open."
        case .filteredOut(let hidden):
            return "Every product of this kind is hidden: \(SuggestionText.hidden(hidden))."
        }
    }

    /// Why a pin has no effect: "The pinned Harbor Sofa isn't used now: it is over the budget for sofa-1." (decision
    /// 1487). A product that may not be shown is not named.
    public static func inactivePin(_ pin: InactivePin) -> String {
        let reason =
            switch pin.reason {
            case .notShown: "its catalog does not show it"
            case .dismissed: "you marked it Not Interested"
            case .offStyle: "it is off the layout's style"
            case .overBudget: "it is over the budget for \(pin.itemID)"
            case .unpriced: "it has no price in US dollars, and \(pin.itemID) has a budget"
            case .sizeUnknown: "its size is not known yet"
            case .otherKind: "it is no longer listed as this kind of piece"
            case .pinnedElsewhere: "it is pinned for another item"
            case .notChecked: "the layout could not be checked with it"
            case .itemLocked: "\(pin.itemID) is locked"
            case .behind(let itemID): "the pin on \(itemID) comes first"
            }
        return "The pinned \(pin.name ?? "product") isn't used now: \(reason)."
    }

    /// "× 2" for a row of several items; nil for one.
    public static func count(_ row: ProductPlanRow) -> String? {
        row.count > 1 ? "× \(row.count)" : nil
    }

    public static let resizeButton = "Resize to Fit It"

    /// Why Resize to Fit It is not offered, before the check's own reason, which may read "Fits after moving
    /// side-table-1 · 0.84" and would seem an offer alone (decision 1228).
    public static func resizeRefused(_ reason: String) -> String { "Not offered: \(reason)" }

    /// What Resize to Fit It would do: "Resizes to 7′ 2½″ × 3′ 1½″ × 2′ 8½″; the score goes from 0.81 to 0.77.", or
    /// "the score stays 0.81" when it moves by no more than `ReportDelta.scoreTolerance`.
    public static func resizeOffer(size: ItemSize, delta: ReportDelta) -> String {
        func words(_ score: Double) -> String { String(format: "%.2f", score) }
        let change =
            abs(delta.scoreAfter - delta.scoreBefore) <= ReportDelta.scoreTolerance
            ? "stays \(words(delta.scoreAfter))"
            : "goes from \(words(delta.scoreBefore)) to \(words(delta.scoreAfter))"
        return "Resizes to \(SuggestionText.size(size)); the score \(change)."
    }

    /// Import All's question: "Start 9 imports?".
    public static func importAllQuestion(_ count: Int) -> String {
        "Start \(count) \(count == 1 ? "import" : "imports")?"
    }

    /// Under the question: what each import does, whether its page is put to the reading model (`asksModel`) and its
    /// saved piece to the style judge (`judgesStyle`), and that no model is generated without another question.
    public static func importAllMessage(_ count: Int, asksModel: Bool = false, judgesStyle: Bool = false) -> String {
        let isOne = count == 1
        var words =
            isOne
            ? "It reads its product's page"
            : "Each reads its product's page, at most \(ProductPlanText.pagesAtOnce) at a time"
        if asksModel { words += "\(isOne ? "" : ",") and asks the reading model about it once" }
        words += "."
        if judgesStyle {
            words +=
                isOne
                ? " The piece you save then has its style judged by the judge model once."
                : " Each piece you save then has its style judged by the judge model once."
        }
        return words + " A model to be generated is priced and asked for before any payment."
    }

    /// `GenerationLine`'s limit in words, which Import All's page reads keep.
    static let pagesAtOnce = "three"

    /// Why a pin was deleted: "Made-Up Sofa is no longer pinned to sofa-1: it does not fit there.", or, for a product
    /// the index no longer holds, named by its ID, that no catalog lists it (decision 1231).
    public static func pinRemoved(product: String, itemID: String, isListed: Bool) -> String {
        "\(product) is no longer pinned to \(itemID): "
            + (isListed ? "it does not fit there." : "no installed catalog lists it.")
    }

    /// The items of kinds no catalog sells; nil when there are none.
    public static func notCovered(_ plan: ProductPlan) -> String? {
        plan.notCovered.isEmpty ? nil : "Not covered by any catalog: \(plan.notCovered.joined(separator: ", "))."
    }

    /// Why a row's buttons are off while the plan is built again for a change.
    public static let awaitsPlan = "Wait for the products to be found again after the last change"
    /// In place of the rows of a layout with nothing a catalog sells.
    public static let empty = "This layout has no item a catalog sells."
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
