import AtelierCore
import Foundation

/// The images on a wallpaper's, tile's or floor's page that may be its swatch (decision 1189; the tiled-surfaces
/// spec's "Finding the tiling", step 2). The swatch is often not among a listing's photos, since `ListingParser`
/// leaves out images that look like swatches (decision 566), so the candidates are collected from the page itself.
public enum SwatchCandidates {
    /// The most candidates downloaded from one page. Changeable.
    public static let maximumCount = 12
    /// The smallest short side, in pixels, of a page image taken as a candidate, or of a lazy image's declared
    /// `srcset` width: a thumbnail or a picker's chip is too small to find a repeat in. Changeable.
    public static let minimumSide = 300

    /// The product's JSON-LD images, then Open Graph's, then the images `ListingParser` rejects as swatches, each at
    /// least `minimumSide` on its short side (or its declared srcset width), each once by address without query, page
    /// order.
    ///
    /// An image the product's record or Open Graph names is checked against the page's image of the same address
    /// when there is one, and kept when the page shows no such image, since its size is unknown; a page image whose
    /// size the page does not give at all is skipped. At most `maximumCount`.
    public static func collect(_ page: ProductPage) -> [URL] {
        let base = page.finalURL
        var imagesByKey: [String: ProductPage.PageImage] = [:]
        for image in page.images {
            if let key = ListingParser.imageKey(image.url, base: base), imagesByKey[key] == nil {
                imagesByKey[key] = image
            }
        }
        let listing = ListingParser.parse(page)
        let swatches = ListingParser.swatchLikeImages(
            page.images, base: base, selection: listing.selection, productName: listing.name)
        let named = ListingParser.productImageURLs(page) + page.openGraphImages
        let ordered =
            named.map { (raw: $0, image: imagesByKey[ListingParser.imageKey($0, base: base) ?? ""]) }
            + swatches.map { (raw: $0.url, image: Optional($0)) }

        var seen: Set<String> = []
        var found: [URL] = []
        for (raw, image) in ordered {
            guard let key = ListingParser.imageKey(raw, base: base),
                let absolute = ListingParser.absolute(raw, base: base),
                let url = URL(string: absolute)
            else { continue }
            if let image, !isLargeEnough(image) { continue }
            guard seen.insert(key).inserted else { continue }
            found.append(url)
            if found.count == maximumCount { break }
        }
        return found
    }

    /// Whether a page image is at least `minimumSide` on its short side, or, not yet loaded (0 by 0), declares a
    /// `srcset` width that is.
    static func isLargeEnough(_ image: ProductPage.PageImage) -> Bool {
        if image.width == 0 && image.height == 0 { return (image.declaredWidth ?? 0) >= minimumSide }
        return min(image.width, image.height) >= minimumSide
    }
}
