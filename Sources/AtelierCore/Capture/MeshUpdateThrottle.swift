import Foundation

/// Which of a capture's mesh-anchor updates the visionOS app logs in `VisionCaptureBundle.meshUpdates`.
///
/// ARKit updates a mesh anchor many times a second while it is in view, and each update carries the anchor's whole
/// geometry, so logging every one would fill memory. The throttle logs an anchor's first update at once, then at most
/// one more per `interval` seconds: an update inside the window is held, replaced by any later one, and logged when
/// the window has passed (`due(at:)`), before the anchor's removal, or when the capture stops (`flushAll(at:)`). So the
/// latest state of every anchor is always logged. Every removal is logged.
///
/// Times are seconds on any clock that only moves forward; the app passes `CACurrentMediaTime()`. It lives in Core,
/// not in the app, so a unit test can reach it: the apps have no test target.
public struct MeshUpdateThrottle<ID: Hashable & Sendable, Update: Sendable>: Sendable {
    public let interval: Double
    /// When each anchor's last update was logged.
    private var lastLogged: [ID: Double] = [:]
    /// Each anchor's latest update that has not been logged.
    private var pending: [ID: Update] = [:]

    public init(interval: Double = 2) {
        self.interval = interval
    }

    /// Whether any anchor has an update waiting to be logged.
    public var hasPending: Bool { !pending.isEmpty }

    /// An `added` or `updated` event for `id` at `now`: returns the update to log now, or nothing when it is held.
    public mutating func changed(_ update: Update, for id: ID, at now: Double) -> [Update] {
        if let last = lastLogged[id], now - last < interval {
            pending[id] = update
            return []
        }
        pending[id] = nil
        lastLogged[id] = now
        return [update]
    }

    /// A `removed` event for `id`: returns the anchor's held update, if any, then the removal. A later update with the
    /// same ID starts afresh.
    public mutating func removed(_ update: Update, for id: ID) -> [Update] {
        lastLogged[id] = nil
        return (pending.removeValue(forKey: id).map { [$0] } ?? []) + [update]
    }

    /// The held updates whose anchor's window has passed by `now`.
    public mutating func due(at now: Double) -> [Update] {
        var result: [Update] = []
        for (id, update) in pending where now - (lastLogged[id] ?? -.infinity) >= interval {
            result.append(update)
            pending[id] = nil
            lastLogged[id] = now
        }
        return result
    }

    /// Every held update at `now`, whatever its window: each anchor's latest state, when the capture stops or is
    /// exported.
    public mutating func flushAll(at now: Double) -> [Update] {
        for id in pending.keys {
            lastLogged[id] = now
        }
        defer { pending = [:] }
        return Array(pending.values)
    }
}
