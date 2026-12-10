import AtelierCore
import Foundation

/// What a listing's model needs to match the page's selection, and the sentences that say so (decision 545).
public enum FinishPlan {
    /// Whether to mirror a model showing `modelHand` to the selection's `selectionHand`, and a sentence when either is
    /// not known for a kind that comes in a left or right hand: mirror only when both are known and differ.
    public static func mirror(selectionHand: Handedness?, modelHand: Handedness?, kind: FurnitureKind?) -> (
        mirror: Bool, sentence: String?
    ) {
        switch (selectionHand, modelHand) {
        case (let chosen?, let shown?): return (chosen != shown, nil)
        case (nil, nil):
            guard let kind, SelectionText.handed.contains(kind) else { return (false, nil) }
            return (false, "The page did not say which hand.")
        case (nil, _?): return (false, "The page did not say which hand.")
        case (_?, nil):
            return (false, "Drawing Room does not know which hand the model shows; use Mirror if it is wrong.")
        }
    }
}

extension ListingJob {
    /// `entry`'s models finished for the page's selection into `workFolder`: mirrored when `mirror` says, or, when it
    /// is `nil`, when the selection's hand and the model's differ (decision 545). `nil` with no finisher, or when the
    /// entry has no model, so the caller uses the catalog's models as they are; a failure keeps them too, with its
    /// sentence.
    public static func finish(
        _ entry: CatalogEntry, selection: ProductSelection?, kind: FurnitureKind?, mirror: Bool?,
        services: ListingServices, workFolder: URL
    ) async -> (finished: FinishedModel?, notes: [String]) {
        let plan = FinishPlan.mirror(selectionHand: selection?.handedness, modelHand: entry.modelHand, kind: kind)
        var notes = mirror == nil ? plan.sentence.map { [$0] } ?? [] : []
        guard let finisher = services.finisher, let working = services.catalog.modelURL(for: entry) else {
            return (nil, notes)
        }
        let request = FinishRequest(mirror: mirror ?? plan.mirror, frontTurnDegrees: entry.frontTurnDegrees)
        do {
            let finished = try await finisher.finish(
                working: working, full: services.catalog.fullModelURL(for: entry), request: request,
                workFolder: workFolder)
            notes += finished.notes
            return (finished, notes)
        } catch {
            notes.append("The model was not finished: \(error.description)")
            return (nil, notes)
        }
    }
}
