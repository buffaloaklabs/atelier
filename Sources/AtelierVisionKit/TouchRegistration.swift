import Foundation
import simd

/// A held pinch read from thumb-tip and index-tip positions, the touch source of the placement guide (decision 1299).
///
/// The app hands each hand's two joint positions over as plain points in the room's frame, and the time of the reading;
/// this type keeps no clock of its own. A pinch begins when the tips come closer than `pinchGap` and continues while
/// they stay closer than `releaseGap`, so a gap between the two neither starts nor ends one (hysteresis). A pinch gives
/// its point once it has lasted `hold`: the mean of the tips' midpoints over the hold. It starts over when its midpoint
/// moves more than `drift` from where the hold began, or when two of the hand's samples are more than `sampleGap`
/// apart. A hand gives one point per pinch and must be seen released, its gap at or above `releaseGap`, before it
/// gives another, and after `arm()` before it gives any. A sample with a non-finite joint or time, or from before the
/// hand's last one, is dropped: it neither releases the hand, nor restarts the hold, nor enters the mean.
public struct TouchRegistration: Sendable, Equatable {
    /// Thumb tip to index tip under which a pinch begins: 1.5 cm (0.59″). The spec's.
    public static let pinchGap = 0.015
    /// Thumb tip to index tip at or above which a pinch ends and the hand counts as released: 2.5 cm (0.98″).
    /// Interpretation, so a gap hovering near `pinchGap` does not flicker.
    public static let releaseGap = 0.025
    /// How long a pinch is held before it gives a point: 0.3 s. The spec's.
    public static let hold: TimeInterval = 0.3
    /// How far a held pinch's midpoint may move from where the hold began before the hold starts over: 3 cm (1.18″).
    /// Interpretation.
    public static let drift = 0.03
    /// Two samples of a hand farther apart than this restart its hold: 0.2 s. Interpretation; hand tracking
    /// reports at about 90 Hz.
    public static let sampleGap: TimeInterval = 0.2

    public enum Hand: Sendable, Equatable { case left, right }

    private struct HeldPinch: Sendable, Equatable {
        var start: TimeInterval
        var origin: SIMD3<Double>
        var sum: SIMD3<Double>
        var count: Int
    }

    private struct HandState: Sendable, Equatable {
        /// Whether the hand has been seen released since `arm()`, and has not given a point since.
        var ready = false
        var held: HeldPinch?
        var lastSample: TimeInterval?
    }

    private var left = HandState()
    private var right = HandState()

    /// A registration waiting for each hand to be seen released.
    public init() {}

    /// Forgets both hands; each must be seen released once before a pinch of it counts.
    public mutating func arm() {
        left = HandState()
        right = HandState()
    }

    /// One sample of a hand. Returns the pinch's point once, when the pinch has lasted `hold`: the mean of the
    /// midpoints over the hold. The hand must release before it gives another.
    public mutating func sample(
        hand: Hand, thumbTip: SIMD3<Double>, indexTip: SIMD3<Double>, at time: TimeInterval
    ) -> SIMD3<Double>? {
        guard Self.isFinite(thumbTip), Self.isFinite(indexTip), time.isFinite else { return nil }
        switch hand {
        case .left: return Self.advance(&left, thumbTip: thumbTip, indexTip: indexTip, at: time)
        case .right: return Self.advance(&right, thumbTip: thumbTip, indexTip: indexTip, at: time)
        }
    }

    private static func isFinite(_ point: SIMD3<Double>) -> Bool {
        point.x.isFinite && point.y.isFinite && point.z.isFinite
    }

    private static func advance(
        _ state: inout HandState, thumbTip: SIMD3<Double>, indexTip: SIMD3<Double>, at time: TimeInterval
    ) -> SIMD3<Double>? {
        if let last = state.lastSample {
            guard time >= last else { return nil }
            if time - last > sampleGap { state.held = nil }
        }
        state.lastSample = time
        let gap = simd_distance(thumbTip, indexTip)
        let midpoint = (thumbTip + indexTip) / 2
        if gap >= releaseGap {
            state.ready = true
            state.held = nil
            return nil
        }
        guard state.ready else { return nil }
        if var held = state.held, simd_distance(midpoint, held.origin) <= drift {
            held.sum += midpoint
            held.count += 1
            state.held = held
        } else if gap < pinchGap {
            state.held = HeldPinch(start: time, origin: midpoint, sum: midpoint, count: 1)
        } else {
            // Between the thresholds with no pinch held, or drifted out of one: nothing is held.
            state.held = nil
        }
        guard let held = state.held, time - held.start >= hold else { return nil }
        state.ready = false
        state.held = nil
        return held.sum / Double(held.count)
    }
}
