import AtelierCore
import Foundation

/// A product page's selection in words for the listing's review (decision 542): what was chosen, and each part the
/// piece's kind has that the page did not name, so nothing missing is guessed.
public enum SelectionText {
    /// Kinds whose cover and legs a page offers a choice of.
    static let upholstered: Set<FurnitureKind> = [
        .sofa, .loveseat, .sectional, .armchair, .ottoman, .bench, .diningChair, .deskChair, .bed,
    ]
    /// Kinds that come in a left or right hand.
    static let handed: Set<FurnitureKind> = [.sofa, .loveseat, .sectional]

    /// "Selected: <summary>", then "The page did not say which <fabric|legs|configuration>." for each part the kind
    /// has that the selection does not name; nothing when the page named no selection at all.
    public static func lines(_ selection: ProductSelection?, kind: FurnitureKind?) -> [String] {
        guard let selection, !selection.options.isEmpty else { return [] }
        var lines = ["Selected: \(selection.summary)"]
        guard let kind else { return lines }
        if upholstered.contains(kind) {
            if selection.fabric == nil { lines.append("The page did not say which fabric.") }
            if selection.legs == nil { lines.append("The page did not say which legs.") }
        }
        if handed.contains(kind), selection.handedness == nil {
            lines.append("The page did not say which configuration.")
        }
        return lines
    }
}
