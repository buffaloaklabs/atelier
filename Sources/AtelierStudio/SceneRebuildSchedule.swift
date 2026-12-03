import Foundation

/// When the canvas rebuilds its plan scene during a drag (decision 256).
///
/// Building a `PlanScene` costs 11 to 13 ms in `living-dining-open` (decision 250), too much for every frame. So during
/// a drag the canvas moves the dragged item's existing drawing on every frame (`PlanCanvas`'s drag), and rebuilds the
/// scene, with the live check's overlays, when a check arrives: at once when the last rebuild is at least
/// `minimumInterval` old, else once at the end of that interval, however many checks arrive meanwhile. The end of a
/// drag always rebuilds, with the session's full check, and starts the schedule over. Times are seconds on any
/// monotonic clock.
///
/// The caller must call `rebuilt(at:)` synchronously after acting on `.now`, and when a rebuild scheduled by `.at`
/// runs, before any further `checkArrived(at:)`; otherwise the next check sees a stale last rebuild and rebuilds again
/// at once.
public struct SceneRebuildSchedule: Sendable, Equatable {
    /// At most one rebuild per this many seconds during a drag.
    public static let minimumInterval = 0.1

    public enum Decision: Sendable, Equatable {
        /// Rebuild now.
        case now
        /// Rebuild at this time; nothing is waiting yet.
        case at(Double)
        /// A rebuild is already waiting, and will show this check.
        case alreadyWaiting
    }

    private var lastRebuild: Double?
    private var waitingUntil: Double?

    public init() {}

    /// A live check arrived at `now`.
    public mutating func checkArrived(at now: Double) -> Decision {
        if waitingUntil != nil { return .alreadyWaiting }
        guard let lastRebuild, now - lastRebuild < SceneRebuildSchedule.minimumInterval else { return .now }
        let time = lastRebuild + SceneRebuildSchedule.minimumInterval
        waitingUntil = time
        return .at(time)
    }

    /// The scene was rebuilt at `now`, for a check or for a waiting rebuild.
    public mutating func rebuilt(at now: Double) {
        lastRebuild = now
        waitingUntil = nil
    }

    /// The drag ended: rebuild now, and forget the drag.
    public mutating func dragEnded() -> Decision {
        lastRebuild = nil
        waitingUntil = nil
        return .now
    }
}
