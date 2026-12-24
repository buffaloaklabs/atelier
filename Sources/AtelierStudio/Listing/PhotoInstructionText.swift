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
    /// Shown when a model read the instruction and named no part of the photo, so the largest is kept (decision 1492).
    public static let noPartNamedLine =
        "The model named no part to keep. The largest part was kept; click parts to change it."
    /// Shown when the instruction asks a cut-out to remove something in front of the product.
    public static let cannotCutOutLine = "Cutting out can't remove something that covers the product."
    /// Shown when Vision finds nothing in the photo.
    public static let nothingFoundLine = "Drawing Room found nothing to cut out in this photo."

    /// Sent after the owner's words with every paid edit (decision 1337), never shown or recorded as theirs.
    public static let editSuffix =
        "Show only the product on a plain white background. Keep its shape, proportions, colors and materials exactly "
        + "as they are."
    /// Shown under an edited photo.
    public static let editedLine = "Edited by Tripo. Check that the product itself is unchanged."
    /// Shown when one press of the edit's button would pay twice.
    public static let editRepeatedLine =
        "This edit was already started, so it was not sent or charged again. To pay for another, press the button "
        + "again."
    /// Shown when a paid edit's image arrived and could not be read.
    public static let editUnreadableLine =
        "The edit is counted as charged, but the image Tripo sent could not be read."

    /// The edit's button, which names its price (decision 1339): "Edit with Tripo for $0.05", or, when an edit of the
    /// same photo and words is kept, "Edit Again with Tripo for $0.05".
    public static func editButton(_ price: Money, isAgain: Bool = false) -> String {
        "Edit \(isAgain ? "Again " : "")with Tripo for \(price.words)"
    }
    /// Shown while an edit of the chosen photo from the words in its box runs.
    public static let editingLine = "Tripo is editing the photo…"
    /// Shown while an edit runs whose photo or words were changed since.
    public static let editingOtherLine =
        "Tripo is still editing the photo for the words you had before. The edit is charged all the same, and kept "
        + "when it is done."
    /// Shown while a confirmed edit waits for another import's to end (decision 1341), as a waiting generation's is.
    public static let editWaitingLine = "Confirmed. It starts when the edit under way ends; one runs at a time."
    /// Shown while an edit waits whose photo or words were changed since.
    public static let editWaitingOtherLine =
        "An edit for the words you had before is waiting its turn. It is charged once it starts, and kept when it is "
        + "done."
    /// Shown when Stop Importing took a waiting edit out of line.
    public static let editNotSentLine =
        "The photo's edit was still waiting its turn, so it was not sent. Nothing was charged for it."
    /// Shown when a waiting edit's turn came after its import had gone past the offer.
    public static let editMovedOnLine =
        "The photo's edit was still waiting its turn when its import moved on, so it was not sent. Nothing was charged "
        + "for it."
    /// Shown when the photo or the price moved between the press and the consent.
    public static let editNotStartedLine =
        "Nothing was charged: the photo or the price changed before the edit was sent. Press the button again."
    /// Shown when an edit finished for an import that had ended or gone on without it.
    public static let editUnusedLine =
        "The photo's edit finished after its import had moved on. It was paid for and not used."
    /// Shown when an edit finished while the piece sheet was over its import's offer, which the sheet may go back to.
    public static let editReturnLine =
        "The photo's edit is done and paid for. It is kept with its import while the import is open."
    /// The quit's question while a model is generated.
    public static let quitDuringGenerationLine =
        "A model is being generated. Tripo finishes it and charges for it; Drawing Room downloads it the next time you "
        + "add this product, within 7 days. Quit anyway?"
    /// The quit's question while a piece's model is retextured (decision 1494).
    public static let quitDuringRetextureLine =
        "A model is being retextured. Tripo finishes it and charges for it; Drawing Room downloads it the next time "
        + "you retexture this piece the same way, within 7 days. Quit anyway?"
    /// The quit's question while a photo is edited.
    public static let quitDuringEditLine =
        "Tripo is editing a photo and charges for it; Drawing Room does not download it later. Quit anyway?"
    /// The quit's question while a model is generated and a photo edited.
    public static let quitDuringBothLine =
        "A model is being generated and a photo edited. Tripo finishes both and charges for them; Drawing Room "
        + "downloads the model the next time you add this product, within 7 days, but not the edit. Quit anyway?"

    /// The quit's question for the paid work under way; `nil` with none (decision 1494).
    public static func quitLine(generating: Bool, retexturing: Bool, editing: Bool) -> String? {
        let later = "within 7 days"
        switch (generating, retexturing, editing) {
        case (false, false, false): return nil
        case (true, false, false): return quitDuringGenerationLine
        case (false, true, false): return quitDuringRetextureLine
        case (false, false, true): return quitDuringEditLine
        case (true, false, true): return quitDuringBothLine
        case (false, true, true):
            return "A model is being retextured and a photo edited. Tripo finishes both and charges for them; Drawing "
                + "Room downloads the model the next time you retexture this piece the same way, \(later), but not the "
                + "edit. Quit anyway?"
        case (true, true, _):
            return "A model is being generated and another retextured\(editing ? ", and a photo edited" : ""). Tripo "
                + "finishes the work and charges for it; Drawing Room downloads each model the next time you ask for "
                + "it, \(later)\(editing ? ", but not the edit" : ""). Quit anyway?"
        }
    }

    /// Shown whenever `count` edits paid for are not in view (decision 1339), beside Show the Edit: what the button
    /// brings back. `words` are the edit's, when the box does not hold them; `otherPhoto` says another photo is chosen.
    public static func editKeptLine(count: Int, words: String?, otherPhoto: Bool) -> String {
        let lead = count == 1 ? "An edit you paid for is not shown." : "\(count) edits you paid for are not shown."
        switch (otherPhoto, words) {
        case (true, let words?): return "\(lead) Show the Edit brings back its photo and these words: \(words)"
        case (true, nil): return "\(lead) Show the Edit brings back its photo."
        case (false, let words?): return "\(lead) Show the Edit puts these words back: \(words)"
        case (false, nil): return lead
        }
    }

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

    /// Why a paid edit gave no image, and whether it was charged (decision 1337); `submitted` says the service has, or
    /// may have, the task. An edit is never fetched later, so none of these says it is kept.
    public static func editFailure(_ error: GenerationError, submitted: Bool) -> String {
        guard submitted else {
            switch error {
            case .noKey, .unsuitablePhoto, .busy: return error.description
            case .rejected(let code, let message), .checkFailed(let code, let message):
                return "Nothing was charged: Tripo refused the edit (\(code)): \(message)"
            case .downloadFailed(let reason), .outcomeUnknown(let reason), .ended(let reason):
                return "Nothing was charged: the edit could not be sent (\(reason))."
            case .timedOut: return "Nothing was charged: the edit could not be sent (it took too long)."
            case .expired: return "Nothing was charged: the edit could not be sent (its files were deleted)."
            case .canceled: return "Nothing was charged: the edit was canceled before it was sent."
            }
        }
        let counted = "It is counted as charged."
        let unfinished = "The edit is counted as charged, but Drawing Room could not follow it to its end:"
        switch error {
        case .ended(let status):
            return "The edit ended without an image (status: \(status)). Nothing was charged for it."
        case .outcomeUnknown(let reason):
            return "Tripo may have accepted the edit, but its answer was lost (\(reason)). \(counted)"
        case .canceled: return "Tripo finishes this edit, but Drawing Room no longer waits for it. \(counted)"
        case .timedOut: return "The edit took too long, and Drawing Room no longer waits for it. \(counted)"
        case .expired: return "The edited image was deleted before it was downloaded. \(counted)"
        case .downloadFailed(let reason):
            return "The edit is counted as charged, but its image could not be downloaded: \(reason)"
        case .rejected(_, let message), .checkFailed(_, let message): return "\(unfinished) \(message)"
        // Only a request to create a task is answered so, before anything is submitted.
        case .busy: return "\(unfinished) Tripo is busy."
        case .noKey(let reason): return "\(unfinished) \(reason.description)"
        case .unsuitablePhoto: return "\(error.description) \(counted)"
        }
    }
}
