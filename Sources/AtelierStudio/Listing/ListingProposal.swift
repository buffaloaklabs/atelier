import AtelierCore
import Foundation

/// The piece form's proposal from a product page: Core's structured values first, the one extraction call's for the
/// rest (decision 435).
public enum ListingProposal {
    /// What the extraction call reads: the product record as lines (`Name: …`, `Brand: …`, `Price: …`, `Width: <quote>`
    /// …), then `Page text:` and the page's visible text, cut to `PieceForm.maximumDescriptionLength` characters.
    public static func description(for listing: ProductListing) -> String {
        var lines: [String] = []
        if let name = listing.name { lines.append("Name: \(name)") }
        if let maker = listing.maker { lines.append("Brand: \(maker)") }
        if let price = listing.price { lines.append("Price: \(price.quote)") }
        if let width = listing.dimensions.width { lines.append("Width: \(width.quote)") }
        if let depth = listing.dimensions.depth { lines.append("Depth: \(depth.quote)") }
        if let height = listing.dimensions.height { lines.append("Height: \(height.quote)") }
        lines.append("Product page: \(listing.productURL)")
        lines.append("")
        lines.append("Page text:")
        let head = lines.joined(separator: "\n") + "\n"
        let room = max(0, PieceForm.maximumDescriptionLength - head.count)
        return head + String(listing.visibleText.prefix(room))
    }

    /// The proposal the piece sheet shows: the page's name, maker, dimensions and price as Core read them, the
    /// extraction's where the page's record lacks them, the kind and notes from the extraction, and the listing's
    /// product page. Every extracted value set aside for the page's is a sentence in `dropped`.
    public static func merged(listing: ProductListing, extracted: PieceFormProposal?) -> PieceFormProposal {
        var proposal = PieceFormProposal(
            name: listing.name ?? extracted?.name, maker: listing.maker ?? extracted?.maker, kind: extracted?.kind,
            productURL: Piece.isWebAddress(listing.productURL) ? listing.productURL : extracted?.productURL,
            notes: extracted?.notes, dropped: extracted?.dropped ?? [])
        if let name = listing.name, let other = extracted?.name, other != name {
            proposal.dropped.append("The name it gave, \(other), differs from the page's record; the page's is kept.")
        }
        let pairs:
            [(
                String, ReadValue<Double>?, PieceFormProposal.Dimension?,
                WritableKeyPath<PieceFormProposal, PieceFormProposal.Dimension?>
            )] = [
                ("width", listing.dimensions.width, extracted?.width, \.width),
                ("depth", listing.dimensions.depth, extracted?.depth, \.depth),
                ("height", listing.dimensions.height, extracted?.height, \.height),
            ]
        for (word, structured, other, path) in pairs {
            if let structured {
                proposal[keyPath: path] = PieceFormProposal.Dimension(meters: structured.value, quote: structured.quote)
                if let other, abs(other.meters - structured.value) > structured.value * 0.005 {
                    proposal.dropped.append(
                        "The \(word) it gave, \(other.quote), differs from the page's \(structured.quote); the page's "
                            + "is kept.")
                }
            } else {
                proposal[keyPath: path] = other
            }
        }
        if let price = listing.price {
            proposal.price = PieceFormProposal.Price(money: price.value, quote: price.quote)
            if let other = extracted?.price, other.money != price.value {
                proposal.dropped.append(
                    "The price it gave, \(other.quote), differs from the page's \(price.value.words); the page's is "
                        + "kept.")
            }
        } else {
            proposal.price = extracted?.price
        }
        return proposal
    }
}
