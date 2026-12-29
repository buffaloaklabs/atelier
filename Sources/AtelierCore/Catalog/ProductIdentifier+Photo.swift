import Foundation

/// What a piece made from the owner's own photo is known by, since no page names a product (decision 2102): the photo
/// itself, by its SHA-256, and when a prepared image of it was sent, that image's too. The same photo sent the same way
/// is one product, so its model is found again and never paid for twice unasked; one photo cut out or edited two ways
/// gives two.
extension ProductIdentifier {
    /// The `retailer` of a photo's identifier, which reads as a retailer's own ID in every build since decision 430.
    static let photoRetailer = "photo"

    /// The identifier of a model made from the photo whose bytes hash to `sha256`, or from the image `prepared` hashes
    /// to, made from that photo.
    public static func photo(sha256: String, prepared: String? = nil) -> ProductIdentifier {
        .retailerID(retailer: photoRetailer, id: [sha256, prepared].compactMap(\.self).joined(separator: "-"))
    }

    /// The SHA-256 of the owner's photo this identifier names; `nil` for a product's.
    public var photoSHA256: String? {
        guard case .retailerID(ProductIdentifier.photoRetailer, let id) = self else { return nil }
        return id.split(separator: "-", maxSplits: 1).first.map(String.init)
    }
}
