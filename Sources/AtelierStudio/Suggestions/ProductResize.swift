import AtelierCore
import Foundation

/// Whether a product plan row may offer to resize its items to the nearest real product (decision 1228).
public enum ProductResizeCheck: Sendable {
    /// The edits (one `.resize` per item, to the product's size oriented per item through
    /// `SuggestionMatcher.transientPiece`) and Core's delta from the layout as it is.
    case offered(operations: [EditOperation], size: ItemSize, delta: ReportDelta)
    /// Not offered: the first member's verdict that was not `.fits`, EditApplier's refusal, or the first hard failure
    /// the resizes together add, in words.
    case refused(String)
}

/// Resize to Fit It: an item with no product within the size tolerances resized to the nearest one outside them, the
/// resize checked by the rules first and applied only when the owner clicks it (decision 1228). Nothing here applies
/// it.
public enum ProductResize {
    /// Each member is checked with `fitCheck` and must be `.fits` (placed as it is: a resize moves no other item, so
    /// `.fitsAfterMoving` refuses); then the resizes go through `EditApplier` together, and the delta is
    /// `ReportDelta(before: full report of the layout, after: full report of the resized layout)` under `profile`. A
    /// hard finding failing in the resized layout and not before refuses the offer, in `PieceFitText`'s words.
    public static func check(
        nearest: SuggestionCandidate, items: [PlacedItem], layout: Layout, variant: String, room: PreparedRoom,
        profile: DesignProfile?, fitCheck: ProductFitChecking
    ) -> ProductResizeCheck {
        guard let first = items.first else { return .refused("No item to resize") }
        var operations: [EditOperation] = []
        for item in items {
            let piece = SuggestionMatcher.transientPiece(for: nearest, item: item)
            let cell = fitCheck(piece, layout, variant, room, profile, item.id)
            guard case .fits = cell.verdict else { return .refused(PieceFitText.verdict(cell)) }
            operations.append(.resize(itemID: item.id, size: piece.size))
        }

        let result = EditApplier.apply(operations, to: layout, in: room, profile: profile)
        if let refusal = result.refused.first { return .refused(refusal.message) }
        guard let resized = result.layout else {
            return .refused(result.issues.first.map(\.problem) ?? "The resized layout does not validate")
        }
        let delta = ReportDelta(
            before: RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: profile),
            after: RuleCatalog.standard.evaluate(prepared: room, layout: resized, profile: profile))
        // Each member was checked with only itself resized; neighbors resized together may still collide or close a
        // walkway, so a hard failure the resized layout adds refuses the offer.
        if let added = delta.newHardFailure {
            return .refused("The resized items fail: \(PieceFitText.failure(added))")
        }
        let size = SuggestionMatcher.transientPiece(for: nearest, item: first).size
        return .offered(operations: operations, size: size, delta: delta)
    }
}

extension ReportDelta {
    /// The first hard finding failing after and not before, which refuses a change made to several items at once.
    var newHardFailure: RuleFinding? { findings.first { $0.change == .newHardFailure }?.after }
}
