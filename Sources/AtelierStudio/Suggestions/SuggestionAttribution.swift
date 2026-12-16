import AtelierCore
import Foundation

/// What Suggest… owes a source (decisions 951 and 952): the credit its terms require near its products, and the mark on
/// a product whose every listing has expired. Read from the registry's effective terms, never from a file's words.
public enum SuggestionAttribution {
    /// The credits to show for `product`: one per source entry the studio shows at `now` (an expired one only with
    /// `includeExpired`), in the product's order, with a repeated credit once. A source with no credit adds none.
    public static func credits(
        for product: SuggestionProduct, registry: SourceRegistry, now: Date, includeExpired: Bool
    ) -> [String] {
        var seen = Set<String>()
        var credits: [String] = []
        for entry in product.sources where includeExpired || !entry.isExpired(at: now) {
            guard let source = registry.source(id: entry.source), source.terms.showableInStudio,
                let credit = source.terms.attribution, seen.insert(credit).inserted
            else { continue }
            credits.append(credit)
        }
        return credits
    }

    /// The footer's credits for a list of products: each distinct credit once, in order of first appearance.
    public static func footerCredits(
        for products: [SuggestionProduct], registry: SourceRegistry, now: Date, includeExpired: Bool
    ) -> [String] {
        var seen = Set<String>()
        return products.flatMap { credits(for: $0, registry: registry, now: now, includeExpired: includeExpired) }
            .filter { seen.insert($0).inserted }
    }

    /// Whether every source entry of `product` has expired at `now`, so its price is not current. A product with no
    /// entry at all is not expired.
    public static func isExpired(_ product: SuggestionProduct, now: Date) -> Bool {
        !product.sources.isEmpty && product.sources.allSatisfy { $0.isExpired(at: now) }
    }

    /// "Expired Dec 8: the source's terms ended its listing; check the page." for an expired product, else `nil`.
    public static func expiredNote(_ product: SuggestionProduct, now: Date, timeZone: TimeZone = .current) -> String? {
        guard isExpired(product, now: now) else { return nil }
        let ended = product.sources.compactMap(\.expiresAt).max()
        let when = ended.map { " \(SuggestionText.dayWords($0, timeZone: timeZone))" } ?? ""
        return "Expired\(when): the source's terms ended this listing; check the page."
    }
}
