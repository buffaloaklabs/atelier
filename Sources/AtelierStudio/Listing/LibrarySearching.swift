import AtelierCore
import Foundation

/// A model library's exact match for a product, for the owner to confirm (decision 446). No library is built yet: the
/// Sketchfab step was dropped (decision 449), so `ListingServices.library` is `nil` everywhere; the seam stays.
public struct LibraryOffer: Sendable, Equatable {
    public var library: String
    public var itemID: String
    public var name: String
    public var license: String
    public var url: String

    public init(library: String, itemID: String, name: String, license: String, url: String) {
        self.library = library
        self.itemID = itemID
        self.name = name
        self.license = license
        self.url = url
    }
}

/// Searches a model library for an exact match by the product's identifiers and name.
public protocol LibrarySearching: Sendable {
    func search(identifiers: [ProductIdentifier], name: String, maker: String?) async -> LibraryOffer?
    /// Downloads the offer's model, a GLB or USDZ, into `folder`.
    func download(_ offer: LibraryOffer, into folder: URL) async throws(TransportError) -> URL
}
