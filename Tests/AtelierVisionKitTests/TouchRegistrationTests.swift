import Foundation
import Testing
import simd

@testable import AtelierVisionKit

/// A held pinch read from thumb-tip and index-tip positions (decision 1299).
struct TouchRegistrationTests {
    private static let rate = 90.0
    private static let pinched = 0.01
    private static let open = 0.05
    private let point = SIMD3<Double>(1, 0.5, 2)

    /// Feeds `hand` at 90 Hz for `duration` seconds from `start`, the tips `gap` apart around a midpoint that starts at
    /// `center` and moves at `velocity`, and returns every point given.
    @discardableResult
    private func feed(
        _ registration: inout TouchRegistration, hand: TouchRegistration.Hand = .right, gap: Double,
        at center: SIMD3<Double>, from start: TimeInterval, for duration: TimeInterval,
        velocity: SIMD3<Double> = .zero
    ) -> [SIMD3<Double>] {
        var points: [SIMD3<Double>] = []
        let count = Int((duration * Self.rate).rounded())
        for index in 0..<count {
            let elapsed = Double(index) / Self.rate
            let midpoint = center + velocity * elapsed
            let half = SIMD3<Double>(gap / 2, 0, 0)
            if let point = registration.sample(
                hand: hand, thumbTip: midpoint - half, indexTip: midpoint + half, at: start + elapsed)
            {
                points.append(point)
            }
        }
        return points
    }

    private func isNear(_ a: SIMD3<Double>, _ b: SIMD3<Double>, within tolerance: Double = 1e-9) -> Bool {
        simd_distance(a, b) <= tolerance
    }

    @Test func aHeldPinchGivesItsMidpointOnce() {
        var registration = TouchRegistration()
        #expect(feed(&registration, gap: Self.open, at: point, from: 0, for: 0.2).isEmpty)
        let points = feed(&registration, gap: Self.pinched, at: point, from: 0.2, for: 0.5)
        #expect(points.count == 1)
        #expect(points.first.map { isNear($0, point) } == true)
        #expect(feed(&registration, gap: Self.pinched, at: point, from: 0.7, for: 1).isEmpty)
    }

    @Test func aShortPinchGivesNothing() {
        var registration = TouchRegistration()
        feed(&registration, gap: Self.open, at: point, from: 0, for: 0.2)
        #expect(feed(&registration, gap: Self.pinched, at: point, from: 0.2, for: 0.2).isEmpty)
        #expect(feed(&registration, gap: Self.open, at: point, from: 0.4, for: 0.2).isEmpty)
    }

    @Test func aPinchHeldWhenArmedIsNotAPoint() {
        var registration = TouchRegistration()
        feed(&registration, gap: Self.open, at: point, from: 0, for: 0.2)
        feed(&registration, gap: Self.pinched, at: point, from: 0.2, for: 0.1)
        registration.arm()
        #expect(feed(&registration, gap: Self.pinched, at: point, from: 0.3, for: 1).isEmpty)
        #expect(feed(&registration, gap: Self.open, at: point, from: 1.3, for: 0.1).isEmpty)
        #expect(feed(&registration, gap: Self.pinched, at: point, from: 1.4, for: 0.5).count == 1)
    }

    @Test func aNewRegistrationNeedsARelease() {
        var registration = TouchRegistration()
        #expect(feed(&registration, gap: Self.pinched, at: point, from: 0, for: 1).isEmpty)
    }

    @Test func aMovingPinchIsNotAPoint() {
        var registration = TouchRegistration()
        feed(&registration, gap: Self.open, at: point, from: 0, for: 0.2)
        let points = feed(
            &registration, gap: Self.pinched, at: point, from: 0.2, for: 2, velocity: SIMD3(0.2, 0, 0))
        #expect(points.isEmpty)
    }

    @Test func aSlowDriftWithinTheLimitStillGivesTheMean() {
        var registration = TouchRegistration()
        feed(&registration, gap: Self.open, at: point, from: 0, for: 0.2)
        // 0.05 m/s moves 1.5 cm over the 0.3 s hold, inside `drift`.
        let points = feed(
            &registration, gap: Self.pinched, at: point, from: 0.2, for: 0.5, velocity: SIMD3(0.05, 0, 0))
        #expect(points.count == 1)
        // The mean of the midpoints sampled over the hold: from the first sample through the one `hold` after it.
        let last = (0...).first { (0.2 + Double($0) / Self.rate) - 0.2 >= TouchRegistration.hold }!
        let samples = (0...last).map { point + SIMD3(0.05, 0, 0) * (Double($0) / Self.rate) }
        let mean = samples.reduce(.zero, +) / Double(samples.count)
        #expect(points.first.map { isNear($0, mean) } == true)
    }

    @Test func aGapInSamplesRestartsTheHold() {
        var registration = TouchRegistration()
        feed(&registration, gap: Self.open, at: point, from: 0, for: 0.2)
        #expect(feed(&registration, gap: Self.pinched, at: point, from: 0.2, for: 0.2).isEmpty)
        #expect(feed(&registration, gap: Self.pinched, at: point, from: 0.7, for: 0.2).isEmpty)
        #expect(feed(&registration, gap: Self.pinched, at: point, from: 0.9, for: 0.2).count == 1)
    }

    @Test func aGapBetweenTheThresholdsNeitherStartsNorEndsAPinch() {
        var registration = TouchRegistration()
        let between = (TouchRegistration.pinchGap + TouchRegistration.releaseGap) / 2
        feed(&registration, gap: Self.open, at: point, from: 0, for: 0.2)
        #expect(feed(&registration, gap: between, at: point, from: 0.2, for: 1).isEmpty)
        // A pinch held through a wider moment between the thresholds is still one pinch, given once.
        #expect(feed(&registration, gap: Self.pinched, at: point, from: 1.2, for: 0.5).count == 1)
        #expect(feed(&registration, gap: between, at: point, from: 1.7, for: 0.1).isEmpty)
        #expect(feed(&registration, gap: Self.pinched, at: point, from: 1.8, for: 0.5).isEmpty)
    }

    @Test func eachHandIsItsOwn() {
        var registration = TouchRegistration()
        let other = SIMD3<Double>(-1, 0.8, 0.5)
        feed(&registration, hand: .left, gap: Self.open, at: other, from: 0, for: 0.2)
        // The right hand was never seen released, so the left hand's release does not arm it.
        #expect(feed(&registration, hand: .right, gap: Self.pinched, at: point, from: 0.2, for: 0.5).isEmpty)
        let left = feed(&registration, hand: .left, gap: Self.pinched, at: other, from: 0.2, for: 0.5)
        #expect(left.count == 1)
        #expect(left.first.map { isNear($0, other) } == true)
        feed(&registration, hand: .right, gap: Self.open, at: point, from: 0.7, for: 0.1)
        let right = feed(&registration, hand: .right, gap: Self.pinched, at: point, from: 0.8, for: 0.5)
        #expect(right.count == 1)
        #expect(right.first.map { isNear($0, point) } == true)
    }

    @Test func aSecondPinchNeedsARelease() {
        var registration = TouchRegistration()
        feed(&registration, gap: Self.open, at: point, from: 0, for: 0.2)
        #expect(feed(&registration, gap: Self.pinched, at: point, from: 0.2, for: 0.5).count == 1)
        #expect(feed(&registration, gap: Self.pinched, at: point, from: 0.7, for: 1).isEmpty)
        feed(&registration, gap: Self.open, at: point, from: 1.7, for: 0.1)
        let second = SIMD3<Double>(2, 0.4, 3)
        let points = feed(&registration, gap: Self.pinched, at: second, from: 1.8, for: 0.5)
        #expect(points.count == 1)
        #expect(points.first.map { isNear($0, second) } == true)
    }

    /// A sample with a non-finite joint or time is dropped: it neither releases, nor restarts the hold, nor enters the
    /// mean.
    @Test func nonFiniteJointsAreIgnored() {
        var registration = TouchRegistration()
        let lost = SIMD3<Double>(.nan, 0, .infinity)
        feed(&registration, gap: Self.open, at: point, from: 0, for: 0.2)
        var points: [SIMD3<Double>] = []
        for index in 0..<45 {
            let time = 0.2 + Double(index) / Self.rate
            let half = SIMD3<Double>(Self.pinched / 2, 0, 0)
            if index % 3 == 1 {
                #expect(registration.sample(hand: .right, thumbTip: lost, indexTip: point, at: time) == nil)
                #expect(registration.sample(hand: .right, thumbTip: point, indexTip: lost, at: time) == nil)
                // Within `drift` of the hold, so it would enter the mean if it were kept.
                let near = point + SIMD3(0, 0.02, 0)
                #expect(registration.sample(hand: .right, thumbTip: near, indexTip: near, at: .nan) == nil)
            } else if let given = registration.sample(
                hand: .right, thumbTip: point - half, indexTip: point + half, at: time)
            {
                points.append(given)
            }
        }
        #expect(points.count == 1)
        #expect(points.first.map { isNear($0, point) } == true)
        // Non-finite samples after the pinch are not a release.
        for index in 0..<9 {
            _ = registration.sample(hand: .right, thumbTip: lost, indexTip: lost, at: 0.7 + Double(index) / Self.rate)
        }
        #expect(feed(&registration, gap: Self.pinched, at: point, from: 0.8, for: 0.5).isEmpty)
        // Nor does a non-finite sample count as having seen the hand released after `arm()`.
        registration.arm()
        _ = registration.sample(hand: .right, thumbTip: lost, indexTip: point, at: 1.3)
        #expect(feed(&registration, gap: Self.pinched, at: point, from: 1.31, for: 0.5).isEmpty)
    }

    /// A sample from before the hand's last one is dropped: it neither restarts a hold, nor enters its mean, nor counts
    /// as a release.
    @Test func aSampleFromBeforeTheLastIsIgnored() {
        var registration = TouchRegistration()
        let near = point + SIMD3(0, 0.02, 0)
        let far = point + SIMD3(1, 0, 0)
        let half = SIMD3<Double>(Self.open / 2, 0, 0)
        feed(&registration, gap: Self.open, at: point, from: 0, for: 0.2)
        #expect(feed(&registration, gap: Self.pinched, at: point, from: 0.2, for: 0.2).isEmpty)
        // Late, in turn: a pinch near the hold, one far from it and an open hand, the last from 0.3 s back.
        #expect(registration.sample(hand: .right, thumbTip: near, indexTip: near, at: 0.35) == nil)
        #expect(registration.sample(hand: .right, thumbTip: far, indexTip: far, at: 0.3) == nil)
        #expect(registration.sample(hand: .right, thumbTip: point - half, indexTip: point + half, at: 0.1) == nil)
        // The hold that began at 0.2 s completes by 0.55 s, which one restarted at 0.4 s could not.
        let points = feed(&registration, gap: Self.pinched, at: point, from: 0.4, for: 0.15)
        #expect(points.count == 1)
        #expect(points.first.map { isNear($0, point) } == true)
        // Nor does a late open hand let the same pinch give another point.
        #expect(registration.sample(hand: .right, thumbTip: point - half, indexTip: point + half, at: 0.5) == nil)
        #expect(feed(&registration, gap: Self.pinched, at: point, from: 0.55, for: 0.5).isEmpty)
        // The other hand keeps its own time.
        feed(&registration, hand: .left, gap: Self.open, at: far, from: 0, for: 0.2)
        #expect(feed(&registration, hand: .left, gap: Self.pinched, at: far, from: 0.2, for: 0.5).count == 1)
    }
}
