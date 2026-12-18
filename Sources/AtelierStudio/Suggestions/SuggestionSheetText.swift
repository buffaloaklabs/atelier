import AtelierCore
import Foundation

/// The Suggest… sheet's own words (decision 872).
public enum SuggestionSheetText {
    /// A budget as typed back into its field: "2,000", "1,250.50".
    public static func budget(_ money: Money) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = true
        formatter.groupingSeparator = ","
        formatter.groupingSize = 3
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 2
        return formatter.string(from: money.amount as NSDecimalNumber) ?? "\(money.amount)"
    }

    /// Dollars typed by a person: "2000", "$2,000", "1,250.50", "2000 USD"; nil for anything else, or not above 0.
    public static func dollars(_ text: String) -> Decimal? {
        var trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.uppercased().hasSuffix("USD") { trimmed = String(trimmed.dropLast(3)) }
        trimmed = trimmed.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("$") { trimmed.removeFirst() }
        guard trimmed.range(of: #"^(\d{1,3}(,\d{3})+|\d+)(\.\d{1,2})?$"#, options: .regularExpression) != nil else {
            return nil
        }
        guard
            let amount = Decimal(
                string: trimmed.replacingOccurrences(of: ",", with: ""), locale: Locale(identifier: "en_US_POSIX")),
            amount > 0
        else { return nil }
        return amount
    }

    /// The sheet's title: "Suggestions for sofa-1".
    public static func title(itemID: String) -> String { "Suggestions for \(itemID)" }

    /// Under the title: the item's kind and size, and the style ranked under. "Sofa · 7′ 6½″ × 3′ 3½″ × 2′ 5½″ ·
    /// ranked for Japandi"; "… · no style" without one.
    public static func subtitle(item: PlacedItem, profile: DesignProfile?) -> String {
        let style = profile.map { "ranked for \($0.title)" } ?? "no style"
        return "\(ItemFactory.words(item.kind)) · \(SuggestionText.size(item.size)) · \(style)"
    }

    /// The fit's words for a candidate: the verdict once checked, "Checking…" while the shortlist is checked, or
    /// "Not checked" past it.
    public static func fit(_ candidate: SuggestionCandidate, checking: Bool) -> String {
        if let fit = candidate.fit { return PieceFitText.verdict(fit) }
        return checking ? "Checking…" : "Not checked"
    }

    /// The line under the list: "Products from a made-up feed. Prices as last seen; check the page." Names the
    /// sources; a source whose terms require a credit is credited in its own words (`credits`, decision 951). When some
    /// rows come from a source with no credit, the line says so rather than letting a credit read as covering them
    /// (`uncredited` names those sources).
    /// The address Open Page opens: the product's affiliate link when its source gave one that is https and readable,
    /// so a purchase through it can earn a commission, and its page otherwise (decision 1025). Import and Read Size from
    /// Page always use `pageURL`, never this.
    public static func openPageURL(for product: SuggestionProduct) -> URL? {
        if let text = product.affiliateURL, let url = URL(string: text), url.scheme?.lowercased() == "https",
            url.host?.isEmpty == false
        {
            return url
        }
        return URL(string: product.pageURL)
    }

    /// The disclosure the footer adds when any row's Open Page uses an affiliate link (decision 1025).
    public static let affiliateDisclosure = "Some links earn Drawing Room a commission."

    public static func footer(
        sources: [String], credits: [String] = [], uncredited: [String] = [], hasAffiliateLinks: Bool = false
    ) -> String {
        let names = Set(sources).sorted()
        func words(_ ids: [String]) -> String {
            ids.map { $0 == "made-up" ? "a made-up feed" : $0 }.joined(separator: ", ")
        }
        var line: String
        if !credits.isEmpty {
            line = credits.map { $0.hasSuffix(".") ? String($0.dropLast()) : $0 }.joined(separator: ". ")
            if !uncredited.isEmpty { line += ". Other products are from \(words(uncredited))" }
        } else {
            line = "Products from " + words(names)
        }
        let disclosure = hasAffiliateLinks ? " " + affiliateDisclosure : ""
        return "\(line). Prices as last seen; check the page.\(disclosure)"
    }
}
