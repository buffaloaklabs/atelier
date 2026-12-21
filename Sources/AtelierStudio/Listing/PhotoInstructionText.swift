import AtelierCore
import Foundation

/// Every sentence the owner reads about a photo's instruction, and the checks behind them: whether a photo needs an
/// instruction, the template that fills the box at once, and how typed text is kept.
public enum PhotoInstructionText {
    /// A cut-out under this many pixels on its short side is refused: 256.
    public static let minimumShortSide = 256
    /// A cut-out under this many pixels on its short side is shown with a warning: 512.
    public static let warningShortSide = 512

    /// The box's label.
    public static let label = "Instructions for this photo (optional)"
    /// The box's placeholder.
    public static let placeholder = "Isolate the chair, or remove the books on the table"

    /// Shown when no model read the instruction, so the largest part was kept.
    public static let noModelLine =
        "No model read the instruction. The largest part was kept; click parts to change it."
    /// Shown when the instruction asks a cut-out to remove something in front of the product.
    public static let cannotCutOutLine = "Cutting out can't remove something that covers the product."
    /// Shown when Vision finds nothing in the photo.
    public static let nothingFoundLine = "Drawing Room found nothing to cut out in this photo."

    /// Whether the photo needs an instruction: Vision finds two or more objects, decision 544's check calls it busy,
    /// or it is not clean by decision 445's measure. What is unknown counts against none of them.
    public static func needsInstruction(stats: PhotoStats?, content: PhotoContent?, subjects: PhotoSubjects?) -> Bool {
        if let subjects, subjects.subjects.count >= 2 { return true }
        if content?.isBusy == true { return true }
        if let stats, !ProductPhotoRanking.isClean(stats) { return true }
        return false
    }

    /// The instruction written at once, with no model: "Isolate the armchair.", else "Isolate the product."
    public static func template(kind: FurnitureKind?) -> String {
        guard let kind, kind != .other else { return "Isolate the product." }
        return "Isolate the \(RetexturePrompt.noun(kind))."
    }

    /// Typed text as one line, trimmed, at most `GenerationInput.maximumInstructionLength` characters.
    public static func cleaned(_ text: String) -> String {
        GenerationInput.cleanedInstruction(text)
    }

    /// "Kept 2 of 4 parts. Click a part to keep or drop it."
    public static func keptLine(kept: Int, of total: Int) -> String {
        "Kept \(kept) of \(total) \(total == 1 ? "part" : "parts"). Click a part to keep or drop it."
    }

    /// "The part kept is only 180 pixels across, too small to generate from."
    public static func tooSmallLine(_ pixels: Int) -> String {
        "The part kept is only \(pixels) pixels across, too small to generate from."
    }

    /// "The part kept is only 400 pixels across, so the model may lose detail.": a cut-out at least
    /// `minimumShortSide` but under `warningShortSide` on its short side (decision 1334).
    public static func smallWarningLine(_ pixels: Int) -> String {
        "The part kept is only \(pixels) pixels across, so the model may lose detail."
    }
}
