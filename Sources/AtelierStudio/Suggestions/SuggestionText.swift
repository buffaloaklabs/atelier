import AtelierCore
import Foundation

/// A suggestion in words, formatted by code from stored verdicts, attributes and Core's numbers; no sentence a model
/// wrote (the suggestions design, "Anti-goals"; decision 871).
public enum SuggestionText {
    /// The style's words under `profile`: "Typical of Japandi", "Compatible with Japandi", "Off Japandi", "Judged
    /// before Japandi changed; shares oak", "Not judged yet"; nil with no profile.
    public static func style(_ style: SuggestionStyle, profile: DesignProfile?) -> String? {
        guard let profile else { return nil }
        let title = PieceStyleText.title(of: profile, starts: false)
        switch style {
        case .typical: return "Typical of \(title)"
        case .compatible: return "Compatible with \(title)"
        case .off: return "Off \(title)"
        case .fromMaterials(_, let shared):
            return shared.isEmpty
                ? "Not judged for \(title) yet"
                : "Not judged for \(title) yet; shares \(shared.joined(separator: ", "))"
        case .unjudged: return "Not judged yet"
        case .noProfile: return nil
        }
    }

    /// Why a candidate ranks where it does: its style, up to three of its materials, "low" under a low profile, and
    /// the chosen or owned pieces it shares a maker or page with. "Typical of Japandi · oak, linen · low". With none of
    /// these, "Matches by size", or "Matches by kind" for a product of no known size and for the nearest of a kind when
    /// none is close (`isNearest`; decision 1235).
    public static func why(
        _ candidate: SuggestionCandidate, profile: DesignProfile?, isNearest: Bool = false
    ) -> String {
        var parts: [String] = []
        if let words = style(candidate.style, profile: profile) { parts.append(words) }
        if let materials = candidate.judgment?.materials, !materials.isEmpty {
            parts.append(materials.prefix(3).joined(separator: ", "))
        }
        if profile?.selection.heightBias == .low,
            SuggestionConstants.lownessKinds.contains(candidate.product.kind ?? .other),
            let position = candidate.heightPosition, position <= 0.5
        {
            parts.append("low")
        }
        if !candidate.tasteMatches.isEmpty {
            parts.append("same maker as \(candidate.tasteMatches.joined(separator: ", "))")
        }
        guard parts.isEmpty else { return parts.joined(separator: " · ") }
        return candidate.product.size?.isMatchable(as: candidate.product.kind) == true && !isNearest
            ? "Matches by size" : "Matches by kind"
    }

    /// The size as the item would carry it, width × depth × height in feet and inches, "?" for an axis not known;
    /// "Size unknown" with none.
    public static func size(_ candidate: SuggestionCandidate) -> String {
        let size = candidate.orientedSize
        guard size.width != nil || size.depth != nil else {
            return size.height.map { "\(Length.feetAndInches($0)) tall" } ?? "Size unknown"
        }
        return [size.width, size.depth, size.height].map { $0.map(Length.feetAndInches) ?? "?" }
            .joined(separator: " × ")
    }

    /// The difference from the item, each axis at least half an inch off: "2″ wider, 1″ shallower"; "Same size" when
    /// none is; "Size unknown" without a size.
    public static func difference(_ candidate: SuggestionCandidate, item: ItemSize) -> String {
        let size = candidate.orientedSize
        guard size.width != nil || size.depth != nil || size.height != nil else { return "Size unknown" }
        let axes: [(Double?, Double, String, String)] = [
            (size.width, item.width, "wider", "narrower"), (size.depth, item.depth, "deeper", "shallower"),
            (size.height, item.height, "taller", "lower"),
        ]
        var parts: [String] = []
        for (value, itemValue, more, less) in axes {
            guard let value else { continue }
            let difference = value - itemValue
            guard let amount = inches(abs(difference)) else { continue }
            parts.append("\(amount) \(difference > 0 ? more : less)")
        }
        return parts.isEmpty ? "Same size" : parts.joined(separator: ", ")
    }

    /// A length of at least half an inch, in inches under a foot (`2″`, `1½″`) and feet and inches from a foot.
    static func inches(_ meters: Double) -> String? {
        let halfInches = Int((meters / Length.metersPerInch * 2).rounded())
        guard halfInches >= 1 else { return nil }
        if halfInches >= 24 { return Length.feetAndInches(meters) }
        let whole = halfInches / 2
        let half = halfInches % 2 == 1
        return half ? (whole == 0 ? "½″" : "\(whole)½″") : "\(whole)″"
    }

    /// The latest price and when it was seen, "$1,899.00, seen Dec 13"; "No price" without one.
    public static func price(_ product: SuggestionProduct, timeZone: TimeZone = .current) -> String {
        guard let sighting = product.latestPrice else { return "No price" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "MMM d"
        return "\(sighting.price.words), seen \(formatter.string(from: sighting.seenAt))"
    }

    /// The price as the sheet shows it at `now`: as `price(_:timeZone:)` while some source entry of the product is
    /// current, else "$1,899.00, last seen Dec 13", so an old price never reads as current (decisions 952 and 1868).
    public static func price(
        _ product: SuggestionProduct, now: Date, registry: SourceRegistry? = nil, timeZone: TimeZone = .current
    ) -> String {
        price(
            product, outOfDate: SuggestionAttribution.isOutOfDate(product, now: now, registry: registry),
            timeZone: timeZone)
    }

    /// The price with its age already decided: "last seen …" when `outOfDate`.
    public static func price(_ product: SuggestionProduct, outOfDate: Bool, timeZone: TimeZone = .current) -> String {
        guard outOfDate, let sighting = product.latestPrice else { return price(product, timeZone: timeZone) }
        return "\(sighting.price.words), last seen \(dayWords(sighting.seenAt, timeZone: timeZone))"
    }

    static func dayWords(_ date: Date, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "MMM d"
        return formatter.string(from: date)
    }

    /// An item's size, width × depth × height in feet and inches; a height that rounds to nothing, a thin rug's, is
    /// left out rather than read as "0′ 0″".
    public static func size(_ size: ItemSize) -> String {
        let height = Length.feetAndInches(size.height)
        let isFlat = height == Length.feetAndInches(0)
        return ([size.width, size.depth].map(Length.feetAndInches) + (isFlat ? [] : [height]))
            .joined(separator: " × ")
    }

    /// What the filters hid, "2 in another size, 1 off the style"; empty when nothing was. Without
    /// `includingSizeUnknown`, the products whose size is unknown are left out, for a list that shows them apart, and
    /// without `includingDismissed` those marked Not Interested, for one that says so on a line of its own.
    public static func hidden(
        _ hidden: SuggestionHiddenCounts, includingSizeUnknown: Bool = true, includingDismissed: Bool = true
    ) -> String {
        var reasons: [String] = []
        if hidden.sizeMismatch > 0 { reasons.append("\(hidden.sizeMismatch) in another size") }
        if includingSizeUnknown, hidden.sizeUnknown > 0 { reasons.append("\(hidden.sizeUnknown) size unknown") }
        if hidden.offStyle > 0 { reasons.append("\(hidden.offStyle) off the style") }
        if hidden.overBudget > 0 { reasons.append("\(hidden.overBudget) over budget") }
        if hidden.unpriced > 0 { reasons.append("\(hidden.unpriced) unpriced") }
        if includingDismissed, hidden.dismissed > 0 { reasons.append("\(hidden.dismissed) marked Not Interested") }
        return reasons.joined(separator: ", ")
    }

    // MARK: Products marked Not Interested (decision 2100)

    /// The quiet line under a list: "3 products hidden as Not Interested"; `nil` with none.
    public static func notInterested(_ count: Int) -> String? {
        switch count {
        case ..<1: nil
        case 1: "1 product hidden as Not Interested"
        default: "\(count) products hidden as Not Interested"
        }
    }

    /// What Show Again does, over the hidden products: the style they are hidden under, since each style has its own.
    public static func notInterestedNote(profile: DesignProfile?) -> String {
        let layouts = profile.map { "under \(PieceStyleText.title(of: $0, starts: false))" } ?? "with no style"
        return "Hidden in every layout \(layouts). Show Again puts a product back."
    }

    /// Why a list is empty, from what was hidden: "Your catalogs have no sofas. Add a catalog in …", or the filters that hid them. Without
    /// `includingSizeUnknown`, for a list that shows those apart, they are left out: "No sofa of a known size: of 12
    /// in your catalogs, 2 in another size." or, with nothing else hidden, "No sofa of a known size."
    public static func empty(
        _ hidden: SuggestionHiddenCounts, kind: FurnitureKind, includingSizeUnknown: Bool = true
    ) -> String {
        let words = ItemFactory.words(kind).lowercased()
        guard hidden.ofKind > 0 else {
            return "Your catalogs have no \(plural(words)). Add a catalog in \(ProductPlanText.catalogsHint)."
        }
        let reasons = self.hidden(hidden, includingSizeUnknown: includingSizeUnknown)
        if !includingSizeUnknown, hidden.sizeUnknown > 0 {
            return reasons.isEmpty
                ? "No \(words) of a known size."
                : "No \(words) of a known size: of \(hidden.ofKind) in your catalogs, \(reasons)."
        }
        return "No \(words) suggestions: of \(hidden.ofKind) in your catalogs, \(reasons)."
    }

    // MARK: Sizes read from pages (decisions 980 to 984)

    /// Where a candidate's size came from when it was read from its page: "Size read from its page Dec 14"; for one
    /// held out, "Read from its page Dec 14, far outside its kind's usual size"; `nil` otherwise.
    public static func pageSize(_ candidate: SuggestionCandidate, timeZone: TimeZone = .current) -> String? {
        guard let record = candidate.pageSize else { return nil }
        let day = dayWords(record.readAt, timeZone: timeZone)
        if candidate.product.size?.heldOut == true {
            return "Read from its page \(day), far outside its kind's usual size"
        }
        return "Size read from its page \(day)"
    }

    // MARK: Products sold in several sizes (decision 1141)

    /// A size as a merchant writes a plan size, width × depth in feet and inches, or a round rug's diameter:
    /// "9′ 3″ × 13′ 0″", "7′ 10″ round"; nil without a width and depth.
    public static func planSize(_ size: ProductSize?) -> String? {
        guard let size, let width = size.width, let depth = size.depth else { return nil }
        if size.isRound == true { return "\(Length.feetAndInches(max(width, depth))) round" }
        return "\(Length.feetAndInches(min(width, depth))) × \(Length.feetAndInches(max(width, depth)))"
    }

    /// The measurements of a size that lacks a width or a depth: a picture's "2′ 0″ × 3′ 0″" (decision 2146).
    private static func flatSize(_ size: ProductSize?) -> String? {
        let known = [size?.width, size?.depth, size?.height].compactMap { $0 }
        return known.isEmpty ? nil : known.map(Length.feetAndInches).joined(separator: " × ")
    }

    /// Which size of a product sold in several was chosen, and how many it is sold in: "9′ 3″ × 13′ 0″ · 1 of 8
    /// sizes"; nil for a product of one size, or whose sizes all read the same.
    public static func sizeChoice(_ candidate: SuggestionCandidate) -> String? {
        guard let choice = candidate.sizeChoice, choice.sizeCount > 1,
            let size = planSize(choice.variant.size) ?? flatSize(choice.variant.size)
        else { return nil }
        return "\(size) · 1 of \(choice.sizeCount) sizes"
    }

    /// The size-unknown section's heading: "Size unknown (3)".
    public static func sizeUnknownHeading(_ count: Int) -> String { "Size unknown (\(count))" }

    /// The line under the list while the size-unknown section is collapsed or empty: "3 sofas hidden because their
    /// size is unknown." or "No sofa is hidden for an unknown size."
    public static func sizeUnknownHidden(_ count: Int, kind: FurnitureKind) -> String {
        let words = ItemFactory.words(kind).lowercased()
        if count == 0 { return "No \(words) is hidden for an unknown size." }
        return count == 1
            ? "1 \(words) hidden because its size is unknown."
            : "\(count) \(plural(words)) hidden because their size is unknown."
    }

    /// The section's explanation, under its heading.
    public static let sizeUnknownNote =
        "The source gives no size for these, or one far outside the kind's usual size. Read Size from Page reads a "
        + "product's page and checks the size it gives."

    /// What a read found, for the sheet or a notice: "Read 7′ 2″ × 3′ 2″ × 2′ 7″ from the page of Marrow & Co Daybed
    /// Sofa; it is listed with sofa-1's suggestions." or "…; it is another size than sofa-1, so it is hidden."
    /// `isPartial` when no size read has the measurements the product's kind is matched by (decision 2146).
    public static func pageSizeRead(
        _ record: PageSizeRecord, name: String, itemID: String, listed: Bool, heldOut: Bool, isPartial: Bool = false
    ) -> String {
        let partial = "; its height is not given, so its size stays unknown."
        if let options = record.options, options.count > 1 {
            // Several sizes on the page (decision 1143): matching lists the one closest to the item.
            let read = "Read \(options.count) sizes from the page of \(name)"
            if heldOut { return read + "; each is far outside the kind's usual size, so its size stays unknown." }
            if isPartial { return read + partial }
            return listed
                ? read + "; the one closest to \(itemID) is listed with its suggestions."
                : read + "; none is near \(itemID)'s size, so it is hidden."
        }
        let size =
            [record.width, record.depth].map(Length.feetAndInches)
            + [record.height.map(Length.feetAndInches) ?? "?"]
        let read = "Read \(size.joined(separator: " × ")) from the page of \(name)"
        if heldOut { return read + "; it is far outside the kind's usual size, so its size stays unknown." }
        if isPartial { return read + partial }
        return listed
            ? read + "; it is listed with \(itemID)'s suggestions."
            : read + "; it is another size than \(itemID), so it is hidden."
    }

    /// The one line said when the sizes read from pages could not be read and are ignored (decision 989).
    public static func pageSizesIgnored(_ error: SuggestionStoreError) -> String {
        "Sizes read from pages are ignored: \(error.description)"
    }

    /// Why a plan is built without its pins.
    public static func pinsIgnored(_ error: SuggestionStoreError) -> String {
        "Pinned products are ignored: \(error.description)"
    }

    /// Why a page gave no size: the words a failed read shows.
    public static let noSizeOnPage = "The page gives no width and depth Drawing Room can read."

    /// A page listing several sizes, none of them chosen on it (decision 1091).
    public static func severalSizesOnPage(_ count: Int) -> String {
        "The page lists \(count) sizes and none is chosen on it, so Drawing Room cannot tell which one this product is."
    }

    static func plural(_ words: String) -> String {
        if words.hasSuffix("s") || words.hasSuffix("sh") || words.hasSuffix("ch") { return words + "es" }
        return words + "s"
    }
}
