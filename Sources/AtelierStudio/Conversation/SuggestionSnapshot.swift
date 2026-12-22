import AtelierCore
import Foundation

/// What Suggest… reads, loaded once by the caller, so a swap can look through the suggestion index without reading
/// files off the main actor's watch: the index's products, its current judgments by product ID, the sizes read from
/// pages, the owner's dismissals and the room's budget.
public struct SuggestionSnapshot: Sendable {
    public var products: [SuggestionProduct]
    public var judgments: [String: SuggestionJudgmentLine]
    public var pageSizes: SuggestionPageSizes
    public var dismissed: Set<String>
    public var budget: Money?
    /// The budget set for an item in Suggest…, by the item's ID, which comes before `budget`.
    public var itemBudgets: [String: Money] = [:]

    public init(
        products: [SuggestionProduct], judgments: [String: SuggestionJudgmentLine], pageSizes: SuggestionPageSizes,
        dismissed: Set<String>, budget: Money?
    ) {
        self.products = products
        self.judgments = judgments
        self.pageSizes = pageSizes
        self.dismissed = dismissed
        self.budget = budget
    }
}
