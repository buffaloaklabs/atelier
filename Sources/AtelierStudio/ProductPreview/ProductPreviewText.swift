import AtelierCore
import Foundation

/// The words of See the Room with These (decision 1891).
public enum ProductPreviewText {
    public static let button = "See the Room with These…"
    public static let title = "See the Room with These"
    public static let buttonHelp =
        "Show this room in 3D with the proposed products in it. You are asked before anything is paid for."
    public static let explanation =
        "Drawing Room shows the room in 3D with these products in it. Your layout does not change unless you keep them. "
        + "Models made from a photo show size, color and overall look, not fine detail, and each is saved so you never "
        + "pay for it again."

    /// The question's line: "3 have models or pictures already. 7 need a model made, $2.10 for all 7."
    public static func summary(_ preview: ProductPreview) -> String {
        if preview.isFinding {
            let done = preview.items.count - preview.findingCount
            return "Looking for each product's model: \(done) of \(preview.items.count)."
        }
        var sentences: [String] = []
        if preview.readyCount > 0 {
            sentences.append(
                preview.readyCount == 1
                    ? "1 has a model or picture already."
                    : "\(preview.readyCount) have a model or picture already.")
        }
        let offers = preview.items.compactMap(\.offer)
        if let currency = offers.first?.price.currency {
            let all = Money(amount: offers.reduce(Decimal(0)) { $0 + $1.price.amount }, currency: currency).words
            sentences.append(
                offers.count == 1
                    ? "1 needs a model made, for \(all)."
                    : "\(offers.count) need a model made, \(all) for "
                        + (offers.count == 2 ? "both." : "all \(offers.count)."))
        }
        let boxes = preview.items.count {
            if case .box = $0.look { true } else { false }
        }
        let making = preview.items.count { $0.state == .madeElsewhere }
        if making > 0 {
            sentences.append(
                making == 1
                    ? "1 is being made already and costs nothing more."
                    : "\(making) are being made already and cost nothing more.")
        }
        if boxes > 0 {
            sentences.append(
                boxes == 1 ? "1 is shown as a plain box." : "\(boxes) are shown as plain boxes.")
        }
        return sentences.joined(separator: " ")
    }

    /// The button that answers the question: "Make 7 Models for $2.10 and See the Room", "See the Room".
    public static func showButton(_ preview: ProductPreview) -> String {
        guard let price = preview.price else { return "See the Room" }
        let count = preview.checked.count
        return "Make \(count) \(count == 1 ? "Model" : "Models") for \(price.words) and See the Room"
    }

    /// The month's spend, and that the checked models pass its cap; `nil` with no offer.
    public static func month(_ preview: ProductPreview) -> String? {
        guard let month = preview.month, preview.items.contains(where: { $0.offer != nil }) else { return nil }
        let line = "This month: \(month.spent.words) of \(month.cap.words) spent."
        guard preview.isOverCap else { return line }
        return line + " \(month.left.words) is left, so uncheck some, or raise the cap in Settings."
    }

    /// What a product's row says of it.
    public static func status(_ item: ProductPreview.Item) -> String {
        switch item.state {
        case .waiting: return "Waiting to look"
        case .reading: return "Reading its page…"
        case .offered(let offer):
            let words =
                !item.isChecked && offer.isSure
                ? "Shown as a plain box unless checked"
                : offer.isSure
                    ? "Model from this photo, \(offer.price.words)"
                    : "No photo shows it alone, so a model may come out wrong. \(offer.price.words)"
            return item.misfit.map { "\($0) \(words)" } ?? words
        case .madeElsewhere: return "Its model is being made already, nothing more to pay"
        case .inLine: return "Waiting to be made"
        case .generating(let progress):
            let percent = "\(Int((progress.fraction * 100).rounded()))%"
            return progress.status == "Downloading" ? "Downloading its model…" : "Making its model, \(percent)"
        case .ready(.box(let reason)): return reason ?? "Plain box"
        case .ready(.model(_, let source, _, _)):
            switch source {
            case .saved: return "Model saved earlier, free"
            case .samePage: return "Saved model of another version, free"
            case .page: return "The store's own model, free"
            case .generated: return "Model made from its photo"
            }
        case .ready(.picture): return "Picture from its page, free"
        }
    }

    // Why a product is a box.
    public static let pagesNotRead =
        "Plain box: this store's pages are read only when you send them from Safari."
    public static let noPage = "Plain box: it has no page to read."
    public static let noFlatPicture = "Plain box: none of its photos shows it flat."
    public static let noPhotos = "Plain box: its photos could not be downloaded."
    public static let paidEarlier = "Plain box: a model paid for earlier has not downloaded. Trying again is free."
    /// After why a model paid for earlier cannot be downloaded: only an import can give it up.
    public static let discardByImporting = "Import the product to discard it and make another."
    public static let importToDownload = "Import the product to download its model without paying again."
    /// A product looked up again once the room was shown, whose model someone has still to ask for.
    public static let notMade = "Plain box: no model of it was made."
    public static let priceChanged = "its price changed, so nothing was charged."
    public static let inLibrary = "Plain box: import it to use the model found for it."
    /// After `box(_:)`'s words: a model that would have to be stretched to be the product's size.
    public static let anotherShape = "its model is another shape than the product's size."
    /// The same of a model paid for.
    public static let paidAnotherShape = anotherShape + " The model is saved."

    /// Before the offer that a free model of another shape led to (decision 1903).
    public static func misfit(_ source: ProductPreview.Source) -> String {
        switch source {
        case .page: "The store's own model is another shape than this size."
        case .saved, .samePage, .generated: "The saved model is another shape than this size."
        }
    }
    public static func box(_ reason: String) -> String { "Plain box: \(reason)" }

    /// The button on a box that can be tried again, with what it costs (decision 1904): "Try Again for $0.30", "Try
    /// Again, Free".
    public static func retryButton(_ retry: ProductPreview.Retry) -> String {
        switch retry {
        case .make(let offer): "Try Again for \(offer.price.words)"
        case .download: "Try Again, Free"
        }
    }

    public static func retryHelp(_ retry: ProductPreview.Retry) -> String {
        switch retry {
        case .make(let offer): "Make its model from the same photo. \(offer.price.words) is charged once it is made."
        case .download: "Download the model already paid for. Nothing more is charged."
        }
    }

    // The panel over the room.
    public static let selectHelp = "Select what this product is on"
    public static let panelTitle = "Products in this room"
    public static let keepHelp = "Save these products as pieces and put them on the layout, as one step you can undo"
    public static let keepWaits = "Keep waits for the models being made"
    public static let turnHelp = "Turn the model a quarter turn, or halfway round when its shape allows no less"
    public static let sendWaits = "Keep the products first; only what is on the layout is sent"
    public static let layoutChanged =
        "The layout changed while its products were being kept, so none were. Look at the room and click Keep again."

    /// Under the panel's list: what is being made, what moved and what does not fit; empty when nothing.
    public static func notes(
        _ preview: ProductPreview, room: ProductPreviewRoom?, name: (String) -> String
    ) -> [String] {
        var notes: [String] = []
        if preview.makingCount > 0 {
            notes.append(
                preview.makingCount == 1
                    ? "1 model is being made, about a minute or two. It appears when it is ready."
                    : "\(preview.makingCount) models are being made, about a minute or two each. They appear as they are "
                        + "ready.")
        }
        guard let room else { return notes }
        if !room.movedItemIDs.isEmpty {
            notes.append("Moved to make room: \(room.movedItemIDs.map(name).joined(separator: ", ")).")
        }
        if !room.problems.isEmpty {
            notes.append("With these in it the room fails: \(room.problems.joined(separator: ", ")).")
        }
        let left = preview.items.filter { $0.isIncluded && !room.placedRows.contains($0.rowID) }
        if !left.isEmpty {
            notes.append("Not in the room, since its place changed: \(left.map(\.name).joined(separator: ", ")).")
        }
        return notes
    }

    /// The undoable step: "Keep 7 Products".
    public static func keepStep(_ count: Int) -> String { "Keep \(count) \(count == 1 ? "Product" : "Products")" }

    public static func kept(_ count: Int) -> String {
        count == 1
            ? "1 product is now a piece in this house and on the layout."
            : "\(count) products are now pieces in this house and on the layout."
    }

    /// A generation that ended without a model after the preview was closed.
    public static func failedLater(_ name: String, _ reason: String) -> String { "\(name): \(reason)" }
}
