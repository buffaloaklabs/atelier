import AtelierCore
import Foundation

/// The Suggest… sheet's own words (decision 872).
public enum SuggestionSheetText {
    /// The line saying the list leans on the pieces' style when the layout names none (decision 1067), the personal
    /// profile as "your taste" (decision 1399); `nil` without one.
    public static func piecesStyleLine(_ profile: DesignProfile?) -> String? {
        profile.map {
            "Ranked partly by \(PieceStyleText.title(of: $0, starts: false)), the style closest to your pieces."
        }
    }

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

    /// The last row of the ranked list while sizes are read from pages (decision 1144): "Finding sizes for 7 more
    /// products…", "Finding sizes for 1 more product…"; nil when none remain.
    public static func findingSizes(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        return count == 1 ? "Finding sizes for 1 more product…" : "Finding sizes for \(count) more products…"
    }

    /// The help of Suggest….
    public static let openHelp = "Products from your catalogs that fit this item"
    /// Its help while Products is open, when it is off.
    public static let closeProductsFirst = "Close Products first"
    public static let loading = "Reading your catalogs…"

    // MARK: A piece imported from a suggestion (decision 2064)

    /// The help of Import, for "sofa-1" or several items.
    public static func importHelp(for items: String) -> String {
        "Import its page as a piece. You then choose whether to use it for \(items)."
    }

    /// Under the saved piece's name: "Saved in Pieces, not on sofa-1 yet (Living Room / good)".
    public static func saved(for itemID: String, room: String, layout: String) -> String {
        "Saved in Pieces, not on \(itemID) yet (\(room) / \(layout))"
    }

    public static let dontUse = "Don't Use"
    public static func dontUseHelp(_ itemID: String) -> String {
        "Keep the piece in Pieces and leave \(itemID) as it is"
    }

    /// The sheet's title: "Suggestions for sofa-1".
    public static func title(itemID: String) -> String { "Suggestions for \(itemID)" }

    /// Under the title: the item's kind and size, and the style ranked under. "Sofa · 7′ 6½″ × 3′ 3½″ × 2′ 5½″ ·
    /// ranked for Japandi"; "… · no style" without one.
    public static func subtitle(item: PlacedItem, profile: DesignProfile?) -> String {
        let style = profile.map { "ranked for \(PieceStyleText.title(of: $0, starts: false))" } ?? "no style"
        return "\(ItemFactory.words(item.kind)) · \(SuggestionText.size(item.size)) · \(style)"
    }

    /// The fit's words for a candidate: the verdict once checked, "Checking…" while the shortlist is checked, or
    /// "Not checked" past it.
    public static func fit(_ candidate: SuggestionCandidate, checking: Bool) -> String {
        if let fit = candidate.fit { return PieceFitText.verdict(fit) }
        return checking ? "Checking…" : "Not checked"
    }

    /// The line under the list: "Products from a made-up feed. Prices as last seen; check the page." Names the
    /// `sources`, as a person knows them; a source whose terms require a credit is credited in its own words (`credits`, decision 951). When some
    /// rows come from a source with no credit, the line says so rather than letting a credit read as covering them
    /// (`uncredited` names those sources). `nil` with no source and no credit, when no product is shown (decision 2070).
    public static func footer(sources: [String], credits: [String] = [], uncredited: [String] = []) -> String? {
        guard !sources.isEmpty || !credits.isEmpty else { return nil }
        var line: String
        if !credits.isEmpty {
            line = credits.map { $0.hasSuffix(".") ? String($0.dropLast()) : $0 }.joined(separator: ". ")
            if !uncredited.isEmpty { line += ". Other products are from \(uncredited.joined(separator: ", "))" }
        } else {
            line = "Products from " + sources.joined(separator: ", ")
        }
        return "\(line). Prices as last seen; check the page."
    }

    /// The warning over a list that shows products of a catalog not fetched lately (decision 1868): "Hem was last fetched
    /// Dec 21, so its prices may be out of date. Run it again in Settings > Catalogs."; `nil` with none. Each catalog is
    /// named with its date.
    public static func outOfDate(
        _ sources: [SuggestionAttribution.OutOfDateSource], timeZone: TimeZone = .current
    ) -> String? {
        guard let first = sources.first else { return nil }
        func fetched(_ source: SuggestionAttribution.OutOfDateSource) -> String? {
            source.fetchedAt.map { SuggestionText.dayWords($0, timeZone: timeZone) }
        }
        guard sources.count > 1 else {
            let when = fetched(first).map { " was last fetched \($0), so its" } ?? " was not fetched lately, so its"
            return "\(first.name)\(when) prices may be out of date. Run it again in \(ProductPlanText.catalogsHint)."
        }
        let names = sources.map { source in source.name + (fetched(source).map { " (\($0))" } ?? "") }
        return "These catalogs were not fetched lately, so their prices may be out of date: "
            + "\(names.joined(separator: ", ")). Run them again in \(ProductPlanText.catalogsHint)."
    }
}
