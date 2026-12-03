import Foundation

/// A bench at a bed's foot, which belongs with the bed: its back to the foot, its ends within the bed's width and close
/// to it. `bedSideAccess` measures the foot's clear floor past such a bench, and it has no access point of its own:
/// it is reached beside its ends, from the floor along the bed's sides that the bed's own access points keep reachable.
///
/// How far a bench is a foot bench is a share from 0 to 1, the lowest of three scores: the gap from the foot's line to
/// the bench's nearest corner (ideally at most 0.15 m, 0 at 0.46 m), how far its ends reach past the bed's sides
/// (ideally not at all, 0 at 0.15 m) and how far it is turned from facing the way the bed faces (ideally at most 5°, 0
/// at 15°). A bench whose center is not ahead of the foot's line has a share of 0. So the share falls to 0 as a bench
/// moves away, off center or turns, with no step, and `bedSideAccess` blends its two readings of the foot by it.
enum FootBench {
    struct Reading: Sendable, Equatable {
        var bench: PlacedItem
        /// From the foot's line to the bench's nearest corner, at least 0.
        var gap: Double
        /// How far the bench reaches along the bed's facing from the foot's line, its far side.
        var reach: Double
        var share: Double
    }

    /// The reading of `bench` at the foot of `bed`; `nil` unless both stand on the floor and `bench` is a bench.
    static func reading(of bench: PlacedItem, at bed: PlacedItem, constants c: RuleConstants) -> Reading? {
        guard bench.kind == .bench, bench.mount == .floor, bed.kind == .bed, bed.mount == .floor else { return nil }
        let box = bed.footprint
        let foot = box.frontEdge.midpoint
        let corners = bench.footprint.corners
        let ahead = corners.map { ($0 - foot).dot(box.forward) }
        let gap = max(0, ahead.min() ?? 0)
        let reach = max(0, ahead.max() ?? 0)
        guard (bench.position - foot).dot(box.forward) > 0 else {
            return Reading(bench: bench, gap: gap, reach: reach, share: 0)
        }
        let lateral = corners.map { ($0 - bed.position).dot(box.right) }
        let half = bed.size.width / 2
        let overhang = max(0, (lateral.max() ?? 0) - half, -half - (lateral.min() ?? 0))
        let angle = acos(min(max(bench.footprint.forward.dot(box.forward), -1), 1)) * 180 / .pi
        let share = min(
            SoftScore.score(gap, ideal: c.footBenchGapIdeal, acceptable: c.footBenchGapAcceptable),
            SoftScore.score(overhang, ideal: c.footBenchOverhangIdeal, acceptable: c.footBenchOverhangAcceptable),
            SoftScore.score(angle, ideal: c.footBenchAngleIdeal, acceptable: c.footBenchAngleAcceptable))
        return Reading(bench: bench, gap: gap, reach: reach, share: (share * 1e9).rounded() / 1e9)
    }

    /// The bench of `items` most at the foot of `bed`, when one is at all (a share above 0); the lower ID on a tie.
    static func best(at bed: PlacedItem, among items: [PlacedItem], constants: RuleConstants) -> Reading? {
        items.filter { $0.kind == .bench }.sorted { $0.id < $1.id }
            .compactMap { reading(of: $0, at: bed, constants: constants) }
            .filter { $0.share > 0 }
            .reduce(nil) { best, reading in
                guard let best, best.share >= reading.share else { return reading }
                return best
            }
    }

    /// Whether `bench` stands at the foot of any bed in `items`.
    static func isAtFoot(_ bench: PlacedItem, among items: [PlacedItem], constants: RuleConstants) -> Bool {
        items.contains { bed in (reading(of: bench, at: bed, constants: constants)?.share ?? 0) > 0 }
    }

    /// The constants the share reads.
    static let constantsRead = [
        "footBenchGapIdeal", "footBenchGapAcceptable", "footBenchOverhangIdeal", "footBenchOverhangAcceptable",
        "footBenchAngleIdeal", "footBenchAngleAcceptable",
    ]
}
