import Foundation

/// A layout's rating as the studio shows it (decision 1247).
public enum TasteRatingState: Equatable, Sendable {
    case none
    case current(stars: Int, note: String)
    /// The layout has been edited since it was rated, or another layout has taken its name.
    case stale(stars: Int, note: String)

    public var stars: Int? {
        switch self {
        case .none: nil
        case .current(let stars, _), .stale(let stars, _): stars
        }
    }

    public var note: String {
        switch self {
        case .none: ""
        case .current(_, let note), .stale(_, let note): note
        }
    }

    public var isStale: Bool {
        if case .stale = self { true } else { false }
    }
}

/// A rating in words and stars.
public enum TasteText {
    /// "★★★☆☆" for 3.
    public static func stars(_ count: Int) -> String {
        let most = TasteRatings.Entry.starRange.upperBound
        let filled = min(max(count, 0), most)
        return String(repeating: "★", count: filled) + String(repeating: "☆", count: most - filled)
    }

    /// "1 Star" or "3 Stars", a menu item's title.
    public static func menuTitle(_ count: Int) -> String {
        count == 1 ? "1 Star" : "\(count) Stars"
    }

    public static let ratedBeforeEdits = "rated before your edits"

    /// "Not rated", "Rated 3 of 5 stars" or "Rated 3 of 5 stars, before your edits".
    public static func accessibilityLabel(_ state: TasteRatingState) -> String {
        guard let stars = state.stars else { return "Not rated" }
        let rated = "Rated \(stars) of \(TasteRatings.Entry.starRange.upperBound) stars"
        return state.isStale ? "\(rated), before your edits" : rated
    }
}
