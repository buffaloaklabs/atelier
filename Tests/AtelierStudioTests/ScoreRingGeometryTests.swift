import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The score ring's shares and segments (decision 412).
struct ScoreRingGeometryTests {
    private func ring(_ passing: Int, _ soft: Int, _ hard: Int, _ diameter: Double = 56, _ lineWidth: Double = 6)
        -> ScoreRingGeometry
    {
        ScoreRingGeometry(
            counts: FindingCounts(passing: passing, soft: soft, hard: hard), diameter: diameter, lineWidth: lineWidth)
    }

    @Test func theBoardsMixedRingIsReproduced() {
        let ring = ring(64, 1, 1)
        #expect(abs(ring.shares[.pass]! - 0.86) < 1e-9)
        #expect(abs(ring.shares[.soft]! - 0.07) < 1e-9)
        #expect(abs(ring.shares[.hard]! - 0.07) < 1e-9)
        #expect(ring.segments.map(\.kind) == [.pass, .soft, .hard])
    }

    @Test func allPassingIsAClosedRingWithNoGap() {
        let ring = ring(66, 0, 0)
        #expect(ring.gap == 0)
        #expect(ring.segments == [ScoreRingGeometry.Segment(kind: .pass, start: 0, end: 1)])
    }

    @Test func warningsOnlyHasTwoSegments() {
        let ring = ring(64, 2, 0)
        #expect(ring.segments.map(\.kind) == [.pass, .soft])
    }

    @Test func noFindingsDrawsOnlyTheTrack() {
        let ring = ring(0, 0, 0)
        #expect(ring.segments.isEmpty)
        #expect(ring.shares.isEmpty)
    }

    @Test func aNearlyAllHardRingStaysValid() {
        let ring = ring(1, 1, 40, 14, 3)
        let floor = 2.5 / ring.circumference
        #expect(abs(ring.shares[.pass]! - floor) < 1e-9)
        #expect(abs(ring.shares[.soft]! - floor) < 1e-9)
        #expect(abs(ring.shares[.hard]! - (1 - 2 * floor)) < 1e-9)
        #expect(abs(ring.shares[.pass]! - 0.0723) < 1e-4)
        #expect(abs(ring.shares[.hard]! - 0.8553) < 1e-4)
        #expect(abs(ring.shares.values.reduce(0, +) - 1) < 1e-9)
    }

    @Test func theFloorRisesOnTheSmallRing() {
        let small = ring(1, 0, 100, 14, 3)
        #expect(abs(small.shares[.pass]! - 2.5 / small.circumference) < 1e-9)
        #expect(abs(small.shares[.pass]! - 0.0723) < 1e-4)
        let large = ring(1, 0, 100)
        #expect(abs(large.shares[.pass]! - 0.07) < 1e-9)
    }

    @Test(arguments: [(56.0, 6.0), (14.0, 3.0)])
    func segmentsNeverOverlapAndLeaveEqualGaps(diameter: Double, lineWidth: Double) {
        var cases: [(Int, Int, Int)] = []
        for p in 0...5 { for s in 0...5 { for h in 0...5 { cases.append((p, s, h)) } } }
        cases += [(1, 1, 40), (1, 40, 1), (40, 1, 1), (1, 0, 40), (0, 1, 40)]
        for (p, s, h) in cases {
            let ring = ring(p, s, h, diameter, lineWidth)
            let label = "\((p, s, h)) at \(diameter)/\(lineWidth)"
            guard p + s + h > 0 else {
                #expect(ring.segments.isEmpty, "\(label)")
                continue
            }
            #expect(abs(ring.shares.values.reduce(0, +) - 1) < 1e-9, "\(label)")
            var gaps: [Double] = []
            for (index, segment) in ring.segments.enumerated() {
                #expect(segment.start < segment.end, "\(label)")
                #expect(segment.start >= 0 && segment.end <= 1, "\(label)")
                #expect((segment.end - segment.start) * ring.circumference >= 1 - 1e-9, "\(label)")
                if index > 0 { gaps.append(segment.start - ring.segments[index - 1].end) }
            }
            if ring.segments.count > 1, let first = ring.segments.first, let last = ring.segments.last {
                gaps.append(first.start + 1 - last.end)
                for gap in gaps {
                    #expect(gap > 0, "\(label)")
                    #expect(abs(gap - ring.gap / ring.circumference) < 1e-9, "\(label)")
                }
            }
        }
    }

    @Test func theGapIsHalfTheStrokeButAtLeastOneAndAHalf() {
        #expect(ring(1, 1, 1).gap == 3)
        #expect(ring(1, 1, 1, 14, 3).gap == 1.5)
    }

    @Test func theRadiusLeavesRoomForTheStroke() {
        #expect(ring(1, 1, 1).radius == 25)
        #expect(ring(1, 1, 1, 14, 3).radius == 5.5)
    }
}
