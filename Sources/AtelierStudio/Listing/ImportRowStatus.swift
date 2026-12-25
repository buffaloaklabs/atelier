import Foundation

/// What one row of "Waiting to import" is doing (decision 610): its icon and its hint say it, and its VoiceOver label
/// says both in words, so color is never the only cue.
public enum ImportRowStatus: Sendable, Equatable {
    /// Sent from Safari and not started.
    case waiting
    /// Started by Import All, waiting for a place among the pages being read (decision 1231).
    case waitingToRead
    /// Reading the page, looking for a model, downloading or preparing: the step in a few words.
    case working(String)
    /// A paid generation the owner confirmed, waiting for a place in line (decision 611).
    case waitingToGenerate
    /// A paid photo edit the owner confirmed, waiting for another to end (decision 1341).
    case waitingToEdit
    /// Generating, or downloading a generation paid for earlier; `fraction` is `nil` before the service gives one.
    case generating(fraction: Double?)
    /// Tripo retexturing the placing step's model (decision 568), `nil` before the service gives a fraction.
    case retexturing(fraction: Double?)
    /// A decision for the owner.
    case needsYou(ImportDecision)
    /// The placing step or the piece sheet is open on the row.
    case placing
    /// Stopped: a few words, and the whole reason for the sheet and the tooltip.
    case failed(hint: String, reason: String)
}

/// The decision a row waits on, each opening the sheet at that step (decision 610).
public enum ImportDecision: Sendable, Equatable {
    /// Choose a photo and confirm a paid generation.
    case choosePhoto
    /// An entry from the same page, perhaps another variant: use it or look further.
    case samePageEntry
    /// A library's exact match to accept.
    case libraryMatch
    /// A generation paid for earlier that could not be finished: retry its download or discard it.
    case pendingGeneration
    /// No model was found: add the piece without one.
    case noModel
    /// A model was found or made: confirm the fields and place it.
    case readyToPlace
    /// Tripo's retexture is back: compare it with Drawing Room's finish and keep one.
    case compareRetexture
    /// Wall art's photos are downloaded: confirm the picture's crop and the piece's size (decision 1197).
    case confirmPicture
    /// Wall art with no photo to crop: drop the artwork's photo on the piece sheet (decision 1199).
    case dropPicture

    /// The decision a finished model search waits on.
    public init(_ result: ModelSearch.Result) {
        switch result {
        case .inCatalog, .generatedEarlier, .generated, .fromPage: self = .readyToPlace
        case .samePageEntry: self = .samePageEntry
        case .libraryMatch: self = .libraryMatch
        case .pendingGeneration: self = .pendingGeneration
        case .offerGeneration: self = .choosePhoto
        case .wallArt: self = .confirmPicture
        case .none: self = .noModel
        }
    }

    /// The decision a finished search waits on, for wall art too: wall art with no photo asks for one, since no model
    /// was looked for (decision 1199).
    public init(_ result: ModelSearch.Result, isWallArt: Bool) {
        if isWallArt, case .none = result {
            self = .dropPicture
        } else {
            self.init(result)
        }
    }
}

/// The words a row shows under its name, and what VoiceOver reads.
public enum ImportRowText {
    /// The hint under the row's name; `nil` for a waiting row, whose line says when it was sent and its site.
    public static func hint(_ status: ImportRowStatus) -> String? {
        switch status {
        case .waiting: nil
        case .waitingToRead: "Waiting to read the page"
        case .working(let step): step
        case .waitingToGenerate: "Waiting to generate"
        case .waitingToEdit: "Waiting to edit"
        case .generating(let fraction): fraction.map { "Generating · \(percent($0))" } ?? "Generating…"
        case .retexturing(let fraction): fraction.map { "Retexturing · \(percent($0))" } ?? "Retexturing…"
        case .needsYou(let decision): hint(decision)
        case .placing: "Placing…"
        case .failed(let hint, _): hint
        }
    }

    public static func hint(_ decision: ImportDecision) -> String {
        switch decision {
        case .choosePhoto: "Choose a photo to generate from"
        case .samePageEntry: "Check the model from the same page"
        case .libraryMatch: "Check the library's model"
        case .pendingGeneration: "Decide on the earlier generation"
        case .noModel: "No model found"
        case .readyToPlace: "Ready to place"
        case .compareRetexture: "Compare Tripo's texture"
        case .confirmPicture: "Picture found: confirm its crop and size."
        case .dropPicture: "No photo found: drop the artwork's photo."
        }
    }

    /// The state in a word or two, which VoiceOver reads before the hint.
    public static func stateName(_ status: ImportRowStatus) -> String {
        switch status {
        case .waiting: "Waiting"
        case .waitingToRead: "Waiting to read the page"
        case .working: "Working"
        case .waitingToGenerate: "Waiting to generate"
        case .waitingToEdit: "Waiting to edit"
        case .generating: "Generating"
        case .retexturing: "Retexturing"
        case .needsYou: "Needs you"
        case .placing: "Placing"
        case .failed: "Failed"
        }
    }

    /// One label for the whole row: the name, the state and the hint, or for a waiting row when it was sent.
    public static func accessibilityLabel(name: String, status: ImportRowStatus, detail: String?) -> String {
        var parts = [name, stateName(status)]
        if let hint = hint(status), hint != stateName(status) { parts.append(hint) }
        if let detail { parts.append(detail) }
        return parts.joined(separator: ", ")
    }

    /// The short words a failure shows on its row; the sheet and the tooltip give the whole reason.
    public static func failureHint(_ failure: ListingFailure) -> String {
        switch failure {
        case .pageUnreadable: "Couldn't read the page"
        // A site that turned the app away is not a page without a product (decision 1556).
        case .noProduct(let reason):
            reason.contains("refused to show the page") ? "The site refused the page" : "No product found on the page"
        case .capReached: "This month's cap is reached"
        case .generation: "Generation failed"
        case .photoEdit, .photoEditRepeated, .photoEditPending, .editedPhotoUnreadable: "The photo's edit failed"
        case .alreadyGenerating: "Already generating"
        case .canceledAfterCharge, .canceled: "Canceled"
        case .catalog: "Couldn't save to the catalog"
        case .modelUnusable: "The model couldn't be used"
        }
    }

    /// A fraction from 0 to 1 as a whole percent.
    public static func percent(_ fraction: Double) -> String {
        "\(Int((min(max(fraction, 0), 1) * 100).rounded()))%"
    }
}
