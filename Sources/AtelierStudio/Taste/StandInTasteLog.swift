import AtelierCore
import Foundation
import Synchronization

/// A `TasteRecording` in memory, for tests and scripted launches: it reads and writes no file.
public final class StandInTasteLog: TasteRecording {
    private struct State {
        var events: [TasteEvent] = []
        var ratings = TasteRatings()
        var thumbs = TasteThumbs()
        var learned = LearnedTargets()
    }

    private let state = Mutex(State())
    /// What a refusal names in place of a file.
    private static let path = "the stand-in taste log"

    public init() {}

    /// The events appended since the start or the last `deleteHistory(includingLearned:at:)`, oldest first.
    public var appended: [TasteEvent] { state.withLock { $0.events } }

    public func append(_ event: TasteEvent) throws(TasteStoreError) {
        if let refusal = event.refusal { throw .unwritable(path: Self.path, reason: refusal) }
        state.withLock { $0.events.append(event) }
    }

    public func events() throws(TasteStoreError) -> TasteEventsRead {
        TasteEventsRead(events: appended, skipped: 0)
    }

    public func ratings() throws(TasteStoreError) -> TasteRatings {
        state.withLock { $0.ratings }
    }

    public func setRating(_ entry: TasteRatings.Entry?, forKey key: String) throws(TasteStoreError) {
        if let refusal = entry.flatMap({ TasteRatings.Entry.refusal(ofStars: $0.stars) }) {
            throw .unwritable(path: Self.path, reason: refusal)
        }
        state.withLock { $0.ratings.ratings[key] = entry }
    }

    public func thumbs() throws(TasteStoreError) -> TasteThumbs {
        state.withLock { $0.thumbs }
    }

    public func setThumb(_ entry: TasteThumbs.Entry?, forKey key: String) throws(TasteStoreError) {
        state.withLock { $0.thumbs.thumbs[key] = entry }
    }

    public func renameHouse(from old: String, to new: String, rooms: Set<String>) throws(TasteStoreError) {
        state.withLock { state in
            state.ratings.renameHouse(from: old, to: new, rooms: rooms)
            state.thumbs.renameHouse(from: old, to: new)
            for index in state.events.indices
            where state.events[index].house == old && rooms.contains(state.events[index].room) {
                state.events[index].house = new
            }
        }
    }

    public func learned() throws(TasteStoreError) -> LearnedTargets {
        state.withLock { $0.learned }
    }

    public func writeLearned(_ targets: LearnedTargets) throws(TasteStoreError) {
        state.withLock { $0.learned = targets }
    }

    public func deleteHistory(includingLearned: Bool, at date: Date) throws(TasteStoreError) {
        state.withLock {
            $0.events = []
            $0.ratings = TasteRatings()
            $0.thumbs = TasteThumbs()
            $0.learned = (includingLearned ? LearnedTargets() : $0.learned).afterDeletingHistory(at: date)
        }
    }
}
