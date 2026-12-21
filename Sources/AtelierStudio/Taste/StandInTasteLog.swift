import AtelierCore
import Foundation
import Synchronization

/// A `TasteRecording` in memory, for tests and scripted launches: it reads and writes no file.
public final class StandInTasteLog: TasteRecording {
    private struct State {
        var events: [TasteEvent] = []
        var ratings = TasteRatings()
        var learned = LearnedTargets()
    }

    private let state = Mutex(State())

    public init() {}

    /// The events appended since the start or the last `deleteHistory(includingLearned:)`, oldest first.
    public var appended: [TasteEvent] { state.withLock { $0.events } }

    public func append(_ event: TasteEvent) throws(TasteStoreError) {
        state.withLock { $0.events.append(event) }
    }

    public func events() throws(TasteStoreError) -> TasteEventsRead {
        TasteEventsRead(events: appended, skipped: 0)
    }

    public func ratings() throws(TasteStoreError) -> TasteRatings {
        state.withLock { $0.ratings }
    }

    public func setRating(_ entry: TasteRatings.Entry?, forKey key: String) throws(TasteStoreError) {
        state.withLock { $0.ratings.ratings[key] = entry }
    }

    public func learned() throws(TasteStoreError) -> LearnedTargets {
        state.withLock { $0.learned }
    }

    public func writeLearned(_ targets: LearnedTargets) throws(TasteStoreError) {
        state.withLock { $0.learned = targets }
    }

    public func deleteHistory(includingLearned: Bool) throws(TasteStoreError) {
        state.withLock {
            $0.events = []
            $0.ratings = TasteRatings()
            $0.learned = includingLearned ? LearnedTargets() : $0.learned.withoutDeclined()
        }
    }
}
