import AtelierCore
import Foundation

extension SuggestionOrigin {
    /// The origin a piece imported from `product`'s suggestion records (decision 953): the first source entry the studio
    /// shows (from a source in `registry` it may show), a current one before one out of date at `now`, else the first
    /// entry; its source, terms
    /// version and dates copied as the host stamped them. `nil` for a product with no source entry.
    /// With `entry`, the entry of the size chosen (decision 1142), that entry when the product lists it. The origin
    /// records the entry's item ID and the size `product` shows, the chosen size of a product sold in several.
    public static func make(
        from product: SuggestionProduct, registry: SourceRegistry, now: Date, entry chosen: ProductSourceRef? = nil
    ) -> SuggestionOrigin? {
        let showable = product.sources.filter { SuggestionSources.isShown($0, registry: registry) }
        let shown = showable.first { !$0.isExpired(at: now) } ?? showable.first
        let picked = chosen.flatMap { chosen in product.sources.first { $0 == chosen } }
        guard let entry = picked ?? shown ?? product.sources.first else { return nil }
        // A terms version past what a piece records is cut deliberately rather than dropping the whole origin, which
        // the validator would refuse (manifests keep to the limit; a hand-placed catalog file might not).
        let version = entry.termsVersion.map { String($0.prefix(SuggestionOrigin.maximumTermsVersionLength)) }
        let itemID = entry.itemID.isEmpty ? nil : String(entry.itemID.prefix(SuggestionOrigin.maximumItemIDLength))
        let size = product.size.flatMap {
            ($0.width != nil && $0.depth != nil) || $0.isMatchable(as: product.kind) ? $0 : nil
        }
        return SuggestionOrigin(
            source: entry.source, termsVersion: version?.isEmpty == true ? nil : version, fetchedAt: entry.fetchedAt,
            expiresAt: entry.expiresAt, itemID: itemID, width: size?.width, depth: size?.depth, height: size?.height)
    }

    /// The origin a piece imported from `candidate` records: its chosen size's entry and size (decision 1142).
    public static func make(
        from candidate: SuggestionCandidate, registry: SourceRegistry, now: Date
    ) -> SuggestionOrigin? {
        make(from: candidate.product, registry: registry, now: now, entry: candidate.sizeChoice?.variant.entry)
    }

    /// The size this origin records, proposed for each of `form`'s width, depth and height the page left empty
    /// (decision 1142): the size the suggestion was chosen at, marked proposed for the owner to confirm as any proposed
    /// field is. `nil` when it records no size or the form already has each.
    public func sizeProposal(missingFrom form: PieceForm) -> PieceFormProposal? {
        let quote = "The suggestion's size"
        func missing(_ field: PieceForm.Field, _ meters: Double?) -> PieceFormProposal.Dimension? {
            guard let meters, form.text(field).trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return PieceFormProposal.Dimension(meters: meters, quote: quote)
        }
        var proposal = PieceFormProposal()
        proposal.width = missing(.width, width)
        proposal.depth = missing(.depth, depth)
        proposal.height = missing(.height, height)
        return proposal.width == nil && proposal.depth == nil && proposal.height == nil ? nil : proposal
    }

    /// What the piece sheet says of the origin: "From Example Furniture, terms 2026-12-01, fetched Dec 15", then the
    /// source's credit when it is still installed, else its ID and that it is no longer installed.
    public static func words(
        _ origin: SuggestionOrigin, registry: SourceRegistry, timeZone: TimeZone = .current
    ) -> String {
        var parts = ["From \(registry.name(of: origin.source))"]
        if let version = origin.termsVersion { parts.append("terms \(version)") }
        if let fetched = origin.fetchedAt {
            parts.append("fetched \(SuggestionText.dayWords(fetched, timeZone: timeZone))")
        }
        var line = parts.joined(separator: ", ")
        if origin.source == MadeUpFeedReader.source { return line }
        if let source = registry.source(id: origin.source) {
            if let credit = source.terms.attribution { line += ". \(credit)" }
        } else {
            line += ". This source is no longer installed."
        }
        return line
    }
}
