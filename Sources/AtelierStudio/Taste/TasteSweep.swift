import AtelierCore
import Foundation

/// Which designer or critique run saved each variant of one room.
public struct TasteRunIndex: Sendable {
    private var runs: [String: String] = [:]

    /// The index of `records`, all of one room, in any order. A name saved twice, which takes a deletion between the
    /// two, is the later run's.
    public init(records: [DesignRunRecord]) {
        for record in records.sorted(by: { ($0.startedAt, $0.id) < ($1.startedAt, $1.id) }) {
            for variant in Self.variants(savedBy: record) { runs[variant] = record.id }
        }
    }

    /// The run that saved `variant`, from each attempt's `variant` and the record's `savedVariant`; `nil` when no run
    /// did.
    public func run(savedAs variant: String) -> String? { runs[variant] }

    /// The variants `record` saved, its attempts' in order and then a critique's choice, each once.
    static func variants(savedBy record: DesignRunRecord) -> [String] {
        var variants: [String] = []
        for variant in record.attempts.map(\.variant) + [record.savedVariant] {
            if let variant, !variants.contains(variant) { variants.append(variant) }
        }
        return variants
    }
}

/// Finds the designer results that have stayed long enough to count as kept (decision 1245).
public enum TasteSweep {
    /// How long after its run ended a result still in the room counts as kept: 24 hours. The design says "a day"; to
    /// count it from the run's end is an interpretation.
    public static let keptAfter: TimeInterval = 86_400

    /// The (run, variant) pairs to record as kept now: saved by a run that ended at least `keptAfter` ago and after
    /// `since`, still in the room, and with no kept or discarded event for that run and variant yet.
    ///
    /// `since` is when the owner deleted their taste history (`LearnedTargets.historyDeletedAt`), `nil` if never. The
    /// events that said a result was recorded went with it, so without this every older result would be due again.
    /// `records` may hold other rooms' runs, which are passed over; `variants` are the names in the room now; `house`
    /// is a `TasteHouseKey` and `room` a slug. The pairs are in the order of `records`, and within a run in the order
    /// of its attempts, a critique's choice last.
    public static func due(
        records: [DesignRunRecord], variants: Set<String>, events: [TasteEvent], house: String, room: String,
        since: Date?, now: Date
    ) -> [(run: String, variant: String)] {
        let records = records.filter { $0.room == room }
        let index = TasteRunIndex(records: records)
        // The variants recorded already, by run.
        var recorded: [String: Set<String>] = [:]
        for event in events where event.house == house && event.room == room {
            switch event.kind {
            case .kept(_, let run), .discarded(_, let run):
                if let variant = event.variant { recorded[run, default: []].insert(variant) }
            case .handEdited, .rated, .suggestionUsed, .suggestionDismissed, .suggestionShownAgain, .pieceStyleChosen,
                .pieceThumb:
                break
            }
        }
        return records.flatMap { record -> [(run: String, variant: String)] in
            guard let endedAt = record.endedAt, now.timeIntervalSince(endedAt) >= keptAfter else { return [] }
            if let since, endedAt <= since { return [] }
            return TasteRunIndex.variants(savedBy: record)
                .filter { variant in
                    variants.contains(variant) && index.run(savedAs: variant) == record.id
                        && recorded[record.id]?.contains(variant) != true
                }
                .map { (run: record.id, variant: $0) }
        }
    }
}
