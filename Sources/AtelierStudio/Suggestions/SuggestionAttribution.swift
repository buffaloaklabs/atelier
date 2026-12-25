import AtelierCore
import Foundation

/// What Suggest… owes a source (decisions 951 and 952): the credit its terms require near its products, and the mark on
/// a product whose every listing has expired. Read from the registry's effective terms, never from a file's words.
public enum SuggestionAttribution {
    /// The credits to show with `product`: those of the sources whose data the row shows, each once: the source of the
    /// size, price and page (`shownEntry`, the chosen size's own), then that of the name and photo, the product's first
    /// source entry; each only when the source may be shown and has a credit (decision 1586).
    public static func credits(
        for product: SuggestionProduct, registry: SourceRegistry, now: Date, includeExpired: Bool
    ) -> [String] {
        var credits: [String] = []
        for entry in shownEntries(of: product) {
            guard let terms = registry.source(id: entry.source)?.terms, terms.showableInStudio,
                let credit = terms.attribution, !credits.contains(credit)
            else { continue }
            credits.append(credit)
        }
        return credits
    }

    /// The entries whose data a row of `product` shows: the size, price and page's, then the name and photo's when it is
    /// another.
    public static func shownEntries(of product: SuggestionProduct) -> [ProductSourceRef] {
        guard let shown = product.shownEntry, let first = product.sources.first else { return [] }
        return shown == first ? [shown] : [shown, first]
    }

    /// `credits` as one line of text, `nil` when there are none.
    static func creditLine(
        for product: SuggestionProduct, registry: SourceRegistry, now: Date, includeExpired: Bool
    ) -> String? {
        let credits = credits(for: product, registry: registry, now: now, includeExpired: includeExpired)
        return credits.isEmpty ? nil : credits.joined(separator: " · ")
    }

    /// The footer's credits for a list of products: each distinct credit once, in order of first appearance.
    public static func footerCredits(
        for products: [SuggestionProduct], registry: SourceRegistry, now: Date, includeExpired: Bool
    ) -> [String] {
        var seen = Set<String>()
        return products.flatMap { credits(for: $0, registry: registry, now: now, includeExpired: includeExpired) }
            .filter { seen.insert($0).inserted }
    }

    /// The names of the sources whose data the rows of `products` show, in order of first appearance, for the footer's
    /// line about products that carry no credit (`SourceRegistry.name(of:)`).
    public static func uncreditedSources(
        in products: [SuggestionProduct], registry: SourceRegistry
    ) -> [String] {
        var seen = Set<String>()
        var uncredited: [String] = []
        for product in products {
            guard let id = product.shownEntry?.source, seen.insert(id).inserted else { continue }
            if registry.source(id: id)?.terms.attribution == nil { uncredited.append(registry.name(of: id)) }
        }
        return uncredited
    }

    /// The names of every source that lists one of `products`, each once, in the order of their IDs, for the footer's
    /// line when no product carries a credit.
    public static func sourceNames(of products: [SuggestionProduct], registry: SourceRegistry) -> [String] {
        Set(products.flatMap { $0.sources.map(\.source) }).sorted().map(registry.name(of:))
    }

    /// Whether `product` shows as expired: every source entry the studio would show (a source it may show, within its
    /// grace) has expired. With no `registry`, every entry counts. A product with no such entry is not expired.
    public static func isExpired(_ product: SuggestionProduct, now: Date, registry: SourceRegistry? = nil) -> Bool {
        let entries = product.sources.filter { entry in
            guard let registry else { return true }
            return registry.source(id: entry.source)?.terms.showableInStudio == true
                && !entry.isPastGrace(at: now, graceDays: registry.graceDays(of: entry.source))
        }
        return !entries.isEmpty && entries.allSatisfy { $0.isExpired(at: now) }
    }

    /// "Expired Dec 8: the source's terms ended this listing; check the page." for an expired product, else `nil`.
    public static func expiredNote(
        _ product: SuggestionProduct, now: Date, registry: SourceRegistry? = nil, timeZone: TimeZone = .current
    ) -> String? {
        guard isExpired(product, now: now, registry: registry) else { return nil }
        let ended = product.sources.compactMap(\.expiresAt).max()
        let when = ended.map { " \(SuggestionText.dayWords($0, timeZone: timeZone))" } ?? ""
        return "Expired\(when): the source's terms ended this listing; check the page."
    }
}
