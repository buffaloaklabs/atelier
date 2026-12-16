import AtelierCore
import Foundation

extension SuggestionOrigin {
    /// The origin a piece imported from `product`'s suggestion records (decision 953): the first source entry the studio
    /// shows at `now` (current, and from a source in `registry` it may show), else the first entry; its source, terms
    /// version and dates copied as the host stamped them. `nil` for a product with no source entry.
    public static func make(from product: SuggestionProduct, registry: SourceRegistry, now: Date) -> SuggestionOrigin? {
        let shown = product.sources.first { entry in
            !entry.isExpired(at: now) && registry.source(id: entry.source)?.terms.showableInStudio == true
        }
        guard let entry = shown ?? product.sources.first else { return nil }
        // A terms version past what a piece records is cut deliberately rather than dropping the whole origin, which
        // the validator would refuse (manifests keep to the limit; a hand-placed catalog file might not).
        let version = entry.termsVersion.map { String($0.prefix(SuggestionOrigin.maximumTermsVersionLength)) }
        return SuggestionOrigin(
            source: entry.source, termsVersion: version?.isEmpty == true ? nil : version, fetchedAt: entry.fetchedAt,
            expiresAt: entry.expiresAt)
    }

    /// What the piece sheet says of the origin: "From example-furniture, terms 2026-12-01, fetched Dec 15", then the
    /// source's credit when it is still installed, else that the source is no longer installed.
    public static func words(
        _ origin: SuggestionOrigin, registry: SourceRegistry, timeZone: TimeZone = .current
    ) -> String {
        var parts = ["From \(origin.source)"]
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
