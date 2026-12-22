import AtelierCore
import Foundation

/// The notes a listing shows under its model line (decision 614): the page's reading and the search's, each once, and
/// none that says the page has no model once the search found one, by any route.
public enum ListingNotes {
    /// What the parser, the search and the preparer say of a page that lists no model.
    public static let noPageModel = "The page has no 3D model."
    /// What the parser says when it clicked a page's viewer control, such as "View in 3D", and no model arrived.
    public static func viewerGaveNoModel(_ control: String) -> String {
        "Drawing Room clicked the page's \"\(control)\" button and no model arrived."
    }

    /// Whether `note` says the page gave no model: true, but misleading beside a model found by another route, such
    /// as the catalog (decisions 614 and 835).
    public static func saysPageHasNoModel(_ note: String) -> Bool {
        note == noPageModel
            || (note.hasPrefix("Drawing Room clicked the page's \"")
                && note.hasSuffix("\" button and no model arrived."))
    }

    /// What the model line says of a model IKEA's 3D viewer gave (decision 597).
    public static let fromIKEAViewer = "From IKEA's 3D viewer"

    /// The longest reason a skipped reading's note quotes: 160 characters.
    public static let maximumReasonLength = 160

    /// The one line a listing shows when its extraction call gave no proposal (decision 802): short, whatever the model
    /// wrote, since its reply goes to the log and not the sheet. A reason longer than one line or 160 characters is cut
    /// to its first line and the limit.
    public static func readingSkipped(_ error: PieceExtractionError) -> String {
        let prefix = "The model's reading was skipped: "
        switch error {
        case .unexpectedAnswer: return prefix + "it didn't return the expected fields."
        case .failed(let reason):
            let line = reason.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let cut =
                trimmed.count > maximumReasonLength || line.count < reason.count
                ? String(trimmed.prefix(maximumReasonLength)).trimmingCharacters(in: .whitespaces) + "…" : trimmed
            return prefix + (cut.isEmpty ? "the call failed." : cut)
        default: return prefix + error.description
        }
    }

    /// `review`'s notes and `search`'s, each once, since both may say the same thing; with a model found, a note that
    /// the page has none, or that its viewer gave none, is left out, since it reads as a failure beside the model
    /// (decisions 614 and 835); wall art looks for no model, so neither is said of it (decision 1199).
    public static func shown(review: ListingReview?, search: ModelSearch?) -> [String] {
        var seen: Set<String> = []
        let found = search?.entry != nil || review?.isWallArt == true
        return ((review?.notes ?? []) + (search?.notes ?? [])).filter { note in
            if found && saysPageHasNoModel(note) { return false }
            return seen.insert(note).inserted
        }
    }

    /// Whether `entry`'s model came from IKEA's 3D viewer: a page model downloaded from the viewer service's host, the
    /// only host a viewer's model is taken from (decision 597).
    public static func isFromIKEAViewer(_ entry: CatalogEntry) -> Bool {
        guard case .pageModel(let url) = entry.provenance, let host = URL(string: url)?.host()?.lowercased() else {
            return false
        }
        return host == IKEAViewerModel.serviceHost
    }
}
