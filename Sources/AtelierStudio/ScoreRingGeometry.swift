import Foundation

/// The score ring's segments for some counts (decision 412): passing, soft and hard, clockwise from 12 o'clock, each
/// nonzero kind at least `minimumShare` of the ring (more on a small ring, so no segment drawn is under 1 point), the
/// added share taken off the largest kind not raised, and equal gaps between segments.
public struct ScoreRingGeometry: Sendable, Equatable {
    public enum Kind: Sendable, Hashable, CaseIterable {
        case pass, soft, hard
    }

    /// A segment's ends as fractions of the circumference, clockwise from 12 o'clock, its gap already taken out.
    public struct Segment: Sendable, Equatable {
        public var kind: Kind
        public var start: Double
        public var end: Double
    }

    public static let minimumShare = 0.07
    /// Each drawn segment is at least this long, in points, once its gap is taken out.
    public static let minimumSegmentLength = 1.0

    /// `(diameter − lineWidth) / 2`: the stroke's center line.
    public let radius: Double
    /// `2π × radius`.
    public let circumference: Double
    /// Points between segments: 0 with one segment, else half the stroke and at least 1.5.
    public let gap: Double
    /// Each nonzero kind's share, summing to 1; empty with no findings.
    public let shares: [Kind: Double]
    public let segments: [Segment]

    public init(counts: FindingCounts, diameter: Double, lineWidth: Double) {
        radius = (diameter - lineWidth) / 2
        circumference = 2 * Double.pi * radius
        let kinds: [(Kind, Int)] = [(.pass, counts.passing), (.soft, counts.soft), (.hard, counts.hard)]
        let present = kinds.filter { $0.1 > 0 }
        gap = present.count > 1 ? max(1.5, lineWidth / 2) : 0
        guard counts.total > 0, circumference > 0 else {
            shares = [:]
            segments = []
            return
        }
        let total = Double(counts.total)
        var shares: [Kind: Double] = [:]
        for (kind, count) in present { shares[kind] = Double(count) / total }
        if present.count > 1 {
            let floor = max(
                ScoreRingGeometry.minimumShare, (gap + ScoreRingGeometry.minimumSegmentLength) / circumference)
            var added = 0.0
            var raised: Set<Kind> = []
            for (kind, _) in present where shares[kind, default: 0] < floor {
                added += floor - shares[kind, default: 0]
                shares[kind] = floor
                raised.insert(kind)
            }
            if added > 0 {
                // The largest share not raised, the first in pass, soft, hard order on a tie.
                var largest: Kind?
                for (kind, _) in present where !raised.contains(kind) {
                    if largest.map({ shares[kind, default: 0] > shares[$0, default: 0] }) ?? true { largest = kind }
                }
                if let largest { shares[largest, default: 0] -= added }
            }
        }
        self.shares = shares
        let half = gap / 2 / circumference
        var segments: [Segment] = []
        var sum = 0.0
        for (kind, _) in present {
            let share = shares[kind, default: 0]
            if present.count == 1 {
                segments.append(Segment(kind: kind, start: 0, end: 1))
            } else {
                segments.append(Segment(kind: kind, start: sum + half, end: sum + share - half))
            }
            sum += share
        }
        self.segments = segments
    }
}
