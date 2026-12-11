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

    /// The placing step's line on the model's hand (decision 545), from the hand the page chose, the hand the
    /// catalog's model shows and whether it is mirrored: "Right-hand chaise.", "Right-hand chaise, mirrored from the
    /// left-hand model.", "Shows a left-hand chaise; the page chose right-hand.", "Right-hand chosen; the model's hand
    /// is not known.", or "Hand not known." for a kind that comes in a hand when the page did not say; `nil` when there
    /// is nothing to say.
    public static func handLine(
        selection: ProductSelection?, modelHand: Handedness?, mirrored: Bool, kind: FurnitureKind?
    ) -> String? {
        let shown = modelHand.map { mirrored ? $0.opposite : $0 }
        guard let selection, let chosen = selection.handedness else {
            if let shown { return "Shows a \(shown.words.lowercased()) model\(mirrored ? ", mirrored" : "")." }
            if let kind, handed.contains(kind) { return mirrored ? "Hand not known; mirrored." : "Hand not known." }
            return mirrored ? "Mirrored." : nil
        }
        let noun = SelectionPhotoMatch.configurationNoun(selection)
        func named(_ hand: Handedness) -> String { [hand.words, noun].compactMap { $0 }.joined(separator: " ") }
        guard let shown, let modelHand else {
            return "\(chosen.words) chosen; the model's hand is not known\(mirrored ? ", and it is mirrored" : "")."
        }
        guard shown == chosen else {
            return "Shows a \(named(shown).lowercased()); the page chose \(chosen.words.lowercased())."
        }
        guard mirrored else { return "\(named(chosen))." }
        return "\(named(chosen)), mirrored from the \(modelHand.words.lowercased()) model."
    }
}
