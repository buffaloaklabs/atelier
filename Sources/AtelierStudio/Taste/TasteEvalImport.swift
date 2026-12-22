import AtelierCore
import Foundation

/// One layout of an eval run with the owner's rating of it, as `atelier taste import-eval-ratings` reads them.
public struct EvalRatedLayout: Sendable {
    /// The key of the layout's outcome, which is unique in its run.
    public var key: String
    /// 1 to 5, or 0 for a layout with notes alone.
    public var stars: Int
    public var note: String
    public var ratedAt: Date
    /// The case's fixture room, whose ID is its slug.
    public var room: Room
    public var layout: Layout

    public init(key: String, stars: Int, note: String, ratedAt: Date, room: Room, layout: Layout) {
        self.key = key
        self.stars = stars
        self.note = note
        self.ratedAt = ratedAt
        self.room = room
        self.layout = layout
    }
}

/// An eval run's ratings as events of the taste log (decision 1248).
public enum TasteEvalImport {
    /// Whether `name` names one folder and nothing else, so that a run named in the log is looked for in `evals/` alone.
    public static func isRunName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\0")
    }

    /// One `rated` event for each layout with 1 to 5 stars, in the order they were rated: the house is
    /// `TasteHouseKey.evalRuns`, the room the case's fixture, the variant the outcome's key, `evalRun` the run's
    /// directory name `run`, the date the rating's own, and the snapshot this build's. A rating `existing` holds is
    /// skipped (`isImported`), and so is a layout that does not validate in its room.
    public static func events(_ rated: [EvalRatedLayout], run: String, existing: [TasteEvent]) -> [TasteEvent] {
        rated.filter { TasteRatings.Entry.starRange.contains($0.stars) }
            .filter { !isImported($0, run: run, existing: existing) }
            .sorted { ($0.ratedAt, $0.key) < ($1.ratedAt, $1.key) }
            .compactMap { layout in
                guard let snapshot = try? TasteSnapshot.make(room: layout.room, layout: layout.layout) else {
                    return nil
                }
                return TasteEvent(
                    date: layout.ratedAt, house: TasteHouseKey.evalRuns, room: layout.room.id,
                    roomType: layout.room.roomType, variant: layout.key,
                    kind: .rated(
                        TasteEvent.Rating(
                            stars: layout.stars, note: TasteRatings.Entry.note(from: layout.note), snapshot: snapshot,
                            evalRun: run)))
            }
    }

    /// Whether the latest rating of this layout that `existing` has from `run` is this one: rated no earlier, or with the
    /// same stars and note. One changed in the run since the last import is not, and becomes another event.
    public static func isImported(_ rated: EvalRatedLayout, run: String, existing: [TasteEvent]) -> Bool {
        var latest: (date: Date, rating: TasteEvent.Rating)?
        for event in existing where event.house == TasteHouseKey.evalRuns && event.variant == rated.key {
            guard case .rated(let rating) = event.kind, rating.evalRun == run else { continue }
            if let latest, latest.date > event.date { continue }
            latest = (event.date, rating)
        }
        guard let latest else { return false }
        return latest.date >= rated.ratedAt
            || (latest.rating.stars == rated.stars && latest.rating.note == TasteRatings.Entry.note(from: rated.note))
    }
}
