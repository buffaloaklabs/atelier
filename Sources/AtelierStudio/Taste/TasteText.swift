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

    /// The same agreement in plain words, for the Taste tab, which scores nothing again: "How well the score agrees with
    /// your stars: 0.56 on a scale of -1 to 1 (95% range 0.05 to 0.86), from 13 layouts."
    public static func plainAgreementLine(_ agreement: TasteAgreement) -> String {
        let subject = "How well the score agrees with your stars:"
        guard agreement.count >= RankCorrelation.minimumPairs else {
            return "\(subject) not known yet. It takes \(RankCorrelation.minimumPairs) rated layouts, and you have "
                + "\(agreement.count)."
        }
        guard let rho = agreement.rho else {
            return
                "\(subject) not known yet, since your \(layouts(agreement.count, "rated ")) all have the same stars or "
                + "the same score."
        }
        let interval =
            agreement.interval.map { " (95% range \(correlation($0.lower)) to \(correlation($0.upper)))" } ?? ""
        return "\(subject) \(correlation(rho)) on a scale of -1 to 1\(interval), from \(layouts(agreement.count))."
    }

    /// A correlation to two decimals, never "-0.00".
    public static func correlation(_ rho: Double) -> String {
        let text = String(format: "%.2f", rho)
        return text == "-0.00" ? "0.00" : text
    }

    // MARK: Targets

    /// "69% to 81%", "at least 2", "at most 30%" or "exactly 1", a distance in feet and inches.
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

    /// "Your profile says 50% to any. It stays.": a target written by hand wins over an accepted one (decision 1240).
    public static func yourProfileSays(_ target: Tendency) -> String {
        let bounds = [target.minimum, target.maximum].map { $0.map { bound($0, of: target.measure) } ?? "any" }
        return "Your profile says \(bounds[0]) to \(bounds[1]). It stays."
    }

    /// A bound as the style fit section writes it: a share as a percentage, a count to at most two decimals without
    /// trailing zeros, feet and inches for a distance, and lamps per 100 sq ft.
    private static func bound(_ value: Double, of measure: TendencyMeasure) -> String {
        StyleFitText.bound(value, of: measure)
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

    // MARK: Settings' Taste tab (decision 1250)

    /// Under the tab's Proposed heading, whether or not there is a proposal.
    public static let proposedCaption =
        "Targets for your personal profile, fitted from layouts you liked. Nothing changes until you accept one; then "
        + "the designer's prompts change from its next run. You can remove it below."
    public static let noStore = "This launch keeps no taste history."

    /// A measure's reading at an end of a proposal's line.
    public static func reading(_ value: Double, of measure: TendencyMeasure) -> String { bound(value, of: measure) }

    /// The line of marks in words: "10 liked layouts from 60% to 90% and 6 disliked layouts from 0% to 70%, on a
    /// line from 0% to 90%, with 69% to 81% proposed."
    public static func marksLine(_ proposal: TasteProposal) -> String {
        func spread(_ values: [Double], _ kind: String) -> String? {
            guard let least = values.min(), let greatest = values.max() else { return nil }
            let (low, high) = (bound(least, of: proposal.measure), bound(greatest, of: proposal.measure))
            return "\(layouts(values.count, kind)) \(low == high ? "at \(low)" : "from \(low) to \(high)")"
        }
        let marks = [spread(proposal.liked, "liked "), spread(proposal.disliked, "disliked ")].compactMap(\.self)
        let ends = [proposal.span.lowerBound, proposal.span.upperBound].map { bound($0, of: proposal.measure) }
        return "\(marks.joined(separator: " and ")), on a line from \(ends[0]) to \(ends[1]), with "
            + "\(range(proposal.proposed)) proposed."
    }

    /// "You accepted at least 50% before. Accepting replaces it.", for a proposal in place of an accepted target.
    public static func replacesLine(_ current: Tendency) -> String {
        "You accepted \(range(current)) before. Accepting replaces it."
    }

    /// The layouts an accepted target was fitted from: "From 10 liked and 6 disliked layouts."
    public static func fittedFrom(_ target: LearnedTargets.Target) -> String {
        "From \(target.liked) liked and \(layouts(target.disliked, "disliked "))."
    }

    /// Every measure with no proposal and why, in `TendencyMeasure.allCases` order. A measure in `accepted`, one with an
    /// accepted target, is left out: "no preference" beside its target would seem to take the target back.
    public static func notProposed(
        _ result: TasteFitResult, accepted: Set<TendencyMeasure>
    ) -> [(measure: TendencyMeasure, reason: String)] {
        TendencyMeasure.allCases.compactMap { measure in
            guard !accepted.contains(measure) else { return nil }
            if let dropped = result.dropped.first(where: { $0.measure == measure }) {
                return (
                    measure, "Your layouts point to \(range(dropped.proposed)). \(dropped.conflict.reason)"
                )
            }
            return result.silent[measure].map { (measure, silenceLine($0)) }
        }
    }

    /// An accepted target the loader leaves out of the personal profile (decision 1242), and the ways out.
    public static func skippedTarget(reason: String, path: String) -> String {
        "Not used: \(sentence(reason)) Remove it here, or change it by hand in \(path)."
    }

    /// The learned targets' file cannot be used, and the ways out. `problem` names the file.
    public static func learnedIgnored(_ problem: String) -> String {
        "\(sentence(problem)) None of its targets is used, and none can be accepted, declined or removed here. Fix the "
            + "file by hand, or delete the taste history with the accepted targets."
    }

    public static let proposalChanged =
        "Your ratings or targets changed after this proposal was shown, so nothing was accepted or declined. Look at it "
        + "again."
    public static let noPlaybook =
        "No design playbook was found, so a target cannot be checked against yours and none can be accepted."

    /// The playbook or the owner's profile cannot be read. `problem` names the file and what is wrong with it.
    public static func playbookUnreadable(_ problem: String) -> String {
        "\(sentence(problem)) Until it can be read, a target cannot be checked against yours and none can be accepted."
    }

    /// What a deletion that failed did and did not delete. The log goes first and then the ratings.
    public static func deletionFailed(_ error: String, choicesGone: Bool, ratingsGone: Bool) -> String {
        switch (choicesGone, ratingsGone) {
        case (true, true): "Your choices and ratings were deleted, but the rest was not finished: \(sentence(error))"
        case (true, false): "Your choices were deleted, but your ratings were not: \(sentence(error))"
        case (false, _): "The taste history was not deleted: \(sentence(error))"
        }
    }

    private static func sentence(_ text: String) -> String { text.hasSuffix(".") ? text : "\(text)." }

    /// "1 layout", "3 layouts" or, with `kind` "liked ", "3 liked layouts".
    private static func layouts(_ count: Int, _ kind: String = "") -> String {
        "\(count) \(kind)\(count == 1 ? "layout" : "layouts")"
    }
}
