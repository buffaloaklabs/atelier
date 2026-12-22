import AtelierCore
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

/// A rating in words and stars, and what the taste log shows, for the studio and `atelier taste`.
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

// MARK: - What the log shows (decisions 1241 and 1249)

extension TasteText {
    /// "14 rated, 9 kept, 5 discarded".
    public static func countsLine(_ counts: TasteCounts) -> String {
        "\(counts.rated) rated, \(counts.kept) kept, \(counts.discarded) discarded"
    }

    /// What was left out of everything read from the log; `nil` when nothing was.
    public static func skippedLine(_ count: Int) -> String? {
        switch count {
        case 0: nil
        case 1: "1 line of the taste log could not be read and is left out."
        default: "\(count) lines of the taste log could not be read and are left out."
        }
    }

    /// "Soft score against stars: ρ 0.42 (95% 0.17 to 0.62), 51 layouts, 12 rescored by this build.", or why there is no
    /// correlation.
    public static func agreementLine(_ agreement: TasteAgreement) -> String {
        guard agreement.count >= RankCorrelation.minimumPairs else {
            return "Soft score against stars: \(layouts(agreement.count, "rated ")); "
                + "a correlation needs \(RankCorrelation.minimumPairs)."
        }
        let counts = "\(layouts(agreement.count)), \(agreement.recomputed) rescored by this build."
        guard let rho = agreement.rho else {
            return "Soft score against stars: no correlation, since the layouts all have the same stars or the same "
                + "score, \(counts)"
        }
        let interval = agreement.interval.map { " (95% \(correlation($0.lower)) to \(correlation($0.upper)))" } ?? ""
        return "Soft score against stars: ρ \(correlation(rho))\(interval), \(counts)"
    }

    /// A correlation to two decimals, never "-0.00".
    public static func correlation(_ rho: Double) -> String {
        let text = String(format: "%.2f", rho)
        return text == "-0.00" ? "0.00" : text
    }

    // MARK: Targets

    /// "0.69 to 0.81", "at least 2", "at most 0.3" or "exactly 1", a distance in feet and inches.
    public static func range(_ target: Tendency) -> String {
        switch (target.minimum, target.maximum) {
        case (let minimum?, let maximum?):
            let (low, high) = (bound(minimum, of: target.measure), bound(maximum, of: target.measure))
            // A fit widens a range by the tolerance, so one value's range has two bounds.
            if maximum - minimum <= 4 * Tendency.tolerance { return "exactly \(low)" }
            return low == high ? "about \(low)" : "\(low) to \(high)"
        case (let minimum?, nil): return "at least \(bound(minimum, of: target.measure))"
        case (nil, let maximum?): return "at most \(bound(maximum, of: target.measure))"
        case (nil, nil): return "any"
        }
    }

    /// "Your profile says 0.5 to any. It stays.": a target written by hand wins over an accepted one (decision 1240).
    public static func yourProfileSays(_ target: Tendency) -> String {
        let bounds = [target.minimum, target.maximum].map { $0.map { bound($0, of: target.measure) } ?? "any" }
        return "Your profile says \(bounds[0]) to \(bounds[1]). It stays."
    }

    /// At most two decimals, without trailing zeros, or feet and inches for a distance.
    private static func bound(_ value: Double, of measure: TendencyMeasure) -> String {
        if measure.unit == .meters { return Length.feetAndInches(value) }
        var text = String(format: "%.2f", value)
        while text.last == "0" { text.removeLast() }
        if text.last == "." { text.removeLast() }
        return text
    }

    /// What the disliked layouts say of a proposal.
    public static func strengthLine(_ strength: TasteProposal.Strength, disliked: Int) -> String {
        switch strength {
        case .supported: "Supported: at least half of the \(layouts(disliked, "disliked ")) miss it."
        case .weak: "Weak: more than half of the \(layouts(disliked, "disliked ")) meet it too."
        case .likedOnly: "From liked layouts alone: \(layouts(disliked, "disliked ")), too few to test it."
        }
    }

    /// "Only from bedrooms", or "From bedrooms and living rooms".
    public static func roomTypesLine(_ types: [RoomType]) -> String {
        let names = types.map(rooms)
        return "\(types.count == 1 ? "Only from" : "From") \(list(names))"
    }

    /// "a", "a and b" or "a, b and c".
    private static func list(_ names: [String]) -> String {
        guard names.count > 1, let last = names.last else { return names.first ?? "" }
        return "\(names.dropLast().joined(separator: ", ")) and \(last)"
    }

    private static func rooms(_ type: RoomType) -> String {
        switch type {
        case .livingRoom: "living rooms"
        case .bedroom: "bedrooms"
        case .homeOffice: "home offices"
        case .diningRoom: "dining rooms"
        case .other: "other rooms"
        case .unspecified: "rooms with no type"
        }
    }

    /// "After 6 of 9 designer runs you raised seats floated off the walls.", with what the fewer edits did after it when
    /// the owner's edits went both ways.
    public static func handEditLine(_ evidence: HandEditEvidence, measure: TendencyMeasure) -> String {
        let raisedMore = evidence.raised >= evidence.lowered
        let (most, fewest) =
            raisedMore ? (evidence.raised, evidence.lowered) : (evidence.lowered, evidence.raised)
        let runs = evidence.total == 1 ? "designer run" : "designer runs"
        let name = measure.displayName.prefix(1).lowercased() + measure.displayName.dropFirst()
        let line = "After \(most) of \(evidence.total) \(runs) you \(raisedMore ? "raised" : "lowered") \(name)"
        return fewest == 0 ? "\(line)." : "\(line), and after \(fewest) you \(raisedMore ? "lowered" : "raised") it."
    }

    /// Why a measure has no proposal.
    public static func silenceLine(_ silence: TasteSilence, constants: TasteConstants = .standard) -> String {
        switch silence {
        case .tooFewLiked(let count):
            "\(layouts(count, "liked ")) to read it from; a proposal needs \(constants.minimumLiked)."
        case .indifferent: "Your liked layouts show no preference."
        case .sameAsAccepted: "You accepted this target already."
        case .declined(let revisitAt):
            "You declined it. It may return at \(revisitAt) liked and disliked layouts."
        }
    }

    /// "1 layout", "3 layouts" or, with `kind` "liked ", "3 liked layouts".
    private static func layouts(_ count: Int, _ kind: String = "") -> String {
        "\(count) \(kind)\(count == 1 ? "layout" : "layouts")"
    }
}
