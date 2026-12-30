import AtelierCore
import Foundation

/// The log's events, oldest first, and how many lines were skipped because they could not be read.
public struct TasteEventsRead: Sendable, Equatable {
    public var events: [TasteEvent]
    public var skipped: Int

    public init(events: [TasteEvent], skipped: Int) {
        self.events = events
        self.skipped = skipped
    }
}

/// Why a file under `taste/` could not be read or written.
public enum TasteStoreError: Error, Equatable, CustomStringConvertible {
    case unreadable(path: String, reason: String)
    case unwritable(path: String, reason: String)
    /// A file written by a newer build, which is neither read nor written over.
    case newer(path: String)

    public var description: String {
        switch self {
        case .unreadable(let path, let reason): "\(path) could not be read: \(reason)"
        case .unwritable(let path, let reason): "\(path) could not be written: \(reason)"
        case .newer(let path): "\(path) was written by a newer Drawing Room; update this one to read it."
        }
    }
}

/// Where the owner's choices, ratings and accepted targets are kept: `TasteLog` in the app and the CLI, and
/// `StandInTasteLog` in tests and scripted launches (decision 1243).
public protocol TasteRecording: Sendable {
    /// Refuses a rating whose stars are not 1 to 5, as `setRating(_:forKey:)` does.
    func append(_ event: TasteEvent) throws(TasteStoreError)
    func events() throws(TasteStoreError) -> TasteEventsRead
    func ratings() throws(TasteStoreError) -> TasteRatings
    /// Sets the rating under `key`, or removes it with `nil`.
    func setRating(_ entry: TasteRatings.Entry?, forKey key: String) throws(TasteStoreError)
    func thumbs() throws(TasteStoreError) -> TasteThumbs
    /// Sets the thumb under `key`, or removes it with `nil` (decision 2121).
    func setThumb(_ entry: TasteThumbs.Entry?, forKey key: String) throws(TasteStoreError)
    /// Moves the thumbs of the house's own pieces, the ratings and the log's events of `rooms`, by slug, from the house key `old` to `new`, for a renamed
    /// house (decision 1481). Only the house's own rooms move, since two houses of one name share a key. Where `new`
    /// has a rating already, the later of the two stays.
    func renameHouse(from old: String, to new: String, rooms: Set<String>) throws(TasteStoreError)
    func learned() throws(TasteStoreError) -> LearnedTargets
    func writeLearned(_ targets: LearnedTargets) throws(TasteStoreError)
    /// Removes the log, the ratings and the thumbs, and the learned targets too when `includingLearned`. Otherwise the accepted
    /// targets and their history stay, and the declined proposals are forgotten: each waits for a number of samples
    /// counted in the log that is gone. Either way `date` is kept as `LearnedTargets.historyDeletedAt`, so that
    /// `TasteSweep` does not record the results of earlier runs again.
    func deleteHistory(includingLearned: Bool, at date: Date) throws(TasteStoreError)
}

extension LearnedTargets {
    /// These targets once the log is deleted at `date`: the declined proposals gone, and the rest kept.
    func afterDeletingHistory(at date: Date) -> LearnedTargets {
        var result = self
        result.declined = []
        result.historyDeletedAt = date
        return result
    }
}

extension TasteEvent {
    /// Why this event is not written; `nil` for one that may be.
    var refusal: String? {
        guard case .rated(let rating) = kind, let stars = rating.stars else { return nil }
        return TasteRatings.Entry.refusal(ofStars: stars)
    }
}
