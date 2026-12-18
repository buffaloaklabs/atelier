import AtelierCore
import Foundation

/// Read Size from Page for one product of Suggest…'s size-unknown section (decisions 981 and 982): the product, the item
/// it was asked for, and how the read goes, in the words an import row uses.
public struct SuggestionSizeRead: Sendable, Equatable {
    public var productID: String
    public var name: String
    /// The item the read was asked for, as Import remembers it.
    public var target: SuggestionTarget
    /// `.working` while the page is read, `.failed` when it could not be or gave no size.
    public var status: ImportRowStatus

    public init(productID: String, name: String, target: SuggestionTarget, status: ImportRowStatus = .working(reading))
    {
        self.productID = productID
        self.name = name
        self.target = target
        self.status = status
    }

    /// The step's words while the page is read.
    public static let reading = "Reading the size from the page…"

    public var isReading: Bool {
        if case .working = status { return true }
        return false
    }

    public var isFailed: Bool {
        if case .failed = status { return true }
        return false
    }

    /// A read that stopped with `failure`: the import row's short hint and the reason, without the import's advice to
    /// paste a description, which a size read does not offer.
    public static func failed(_ failure: ListingFailure) -> ImportRowStatus {
        switch failure {
        case .noProduct(let reason): .failed(hint: ImportRowText.failureHint(failure), reason: reason)
        default: .failed(hint: ImportRowText.failureHint(failure), reason: failure.description)
        }
    }

    /// A product whose page is not `https`, which a size read never loads (decision 989).
    public static func notSecure(_ address: String) -> ImportRowStatus {
        .failed(
            hint: "Not a secure page",
            reason: "Drawing Room reads a size only from an https page, and this product's page is \(address).")
    }

    /// A read that ended after its product's source entry left the index, so its size was not kept (decision 987).
    public static let notListed = ImportRowStatus.failed(
        hint: "No longer listed",
        reason: "The product is no longer in the suggestion index, so the size read from its page was not kept.")

    /// A page that was read and gave no width and depth.
    public static let noSize = ImportRowStatus.failed(hint: "No size on the page", reason: SuggestionText.noSizeOnPage)

    /// A page that was read and gave no width and depth Drawing Room could use: several sizes listed with none chosen
    /// (decision 1091), else none at all.
    public static func noSize(_ listing: ProductListing) -> ImportRowStatus {
        let listed = listing.footprints?.count ?? 0
        guard listed > 1, listing.footprint == nil else { return noSize }
        return .failed(hint: "Several sizes on the page", reason: SuggestionText.severalSizesOnPage(listed))
    }
}
