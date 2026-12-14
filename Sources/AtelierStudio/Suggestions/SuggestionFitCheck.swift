import AtelierCore
import Foundation

/// The rules' check of a shortlist (the suggestions design, 5.5, step 6; decision 870): each of the best candidates
/// put on the item as a transient piece through `PieceFit.check`, never saved; those that fit come first.
public enum SuggestionFitCheck {
    /// Whether a cell's verdict lets the piece stand: it fits as it is or after repair moved others.
    public static func fits(_ cell: PieceFitCell) -> Bool {
        switch cell.verdict {
        case .fits, .fitsAfterMoving: true
        default: false
        }
    }

    /// One candidate checked on `item` in `layout`.
    public static func check(
        _ candidate: SuggestionCandidate, item: PlacedItem, layout: Layout, variant: String, room: PreparedRoom,
        profile: DesignProfile?, options: PieceFitOptions = .standard
    ) -> PieceFitCell {
        PieceFit.check(
            SuggestionMatcher.transientPiece(for: candidate, item: item), in: layout, variant: variant, room: room,
            profile: profile, preferring: item.id, options: options)
    }

    /// The first `count` candidates checked; those that fit first, then those that do not, then the rest unchecked,
    /// each part in its earlier order.
    public static func check(
        _ candidates: [SuggestionCandidate], item: PlacedItem, layout: Layout, variant: String, room: PreparedRoom,
        profile: DesignProfile?, options: PieceFitOptions = .standard, count: Int = SuggestionConstants.shortlist
    ) -> [SuggestionCandidate] {
        var checked = candidates.prefix(count).map { candidate -> SuggestionCandidate in
            var candidate = candidate
            candidate.fit = check(
                candidate, item: item, layout: layout, variant: variant, room: room, profile: profile,
                options: options)
            return candidate
        }
        checked = fitOrder(checked)
        return checked + candidates.dropFirst(count)
    }

    /// Checked candidates that fit before those that do not, stably; unchecked ones last.
    public static func fitOrder(_ candidates: [SuggestionCandidate]) -> [SuggestionCandidate] {
        let fitting = candidates.filter { $0.fit.map(fits) == true }
        let failing = candidates.filter { $0.fit.map(fits) == false }
        let unchecked = candidates.filter { $0.fit == nil }
        return fitting + failing + unchecked
    }
}
