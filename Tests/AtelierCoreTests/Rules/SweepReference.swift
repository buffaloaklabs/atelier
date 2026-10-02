import Foundation

@testable import AtelierCore

/// The reference a sweep's reading is checked against (ruling of 2026-09-28 on the M0 re-review's F1), computed apart
/// from `RuleContext`'s own sweep.
///
/// The moving edge is shortened at each end by its end inset (`endInset(forLength:)`: a tenth of its length, at least
/// `tolerance` and at most 10 cm; ruling of 2026-09-29) and started `tolerance` behind its own line (back along the
/// sweep's direction). The strip it sweeps grows with the distance moved, so the first distance at which that strip
/// overlaps a barrier is found by bisection. The reading is that distance less the `tolerance` it started behind,
/// clamped at 0. A barrier therefore stops the sweep only where it reaches more than the end inset into the side of the
/// strip the whole edge sweeps, or more than `tolerance` past its start.
///
/// Barriers are convex pieces: the footprints of items and features, and for the room's walls a thin slab outside
/// each outline edge. Overlap is measured as depth, the way `ConvexShape.overlaps` measures it, so a strip that only
/// touches a barrier is clear of it. That is the one place the reference and `RuleContext`'s sweep differ: a barrier
/// that reaches exactly the inset into the strip stops the sweep (the tie reads short), and is clear of the
/// reference's strip. `ContactRegressionTests.aBarrierExactlyTheInsetIntoTheStripStopsIt` pins the sweep's side of it.
enum SweepReference {
    /// How thick each wall's slab is. Thinner than any wall-to-wall distance in the rooms tested (the thinnest is a
    /// 10 cm tongue), so no slab reaches back into the room.
    static let slabThickness = 0.005

    /// The barriers `RuleContext.clearDistance(from:direction:ignoring:)` sweeps against: the walls, the fixed features
    /// that block the floor, and the floor-occupying items not in `ignoring`.
    static func barriers(room: Room, layout: Layout, ignoring: Set<String>) -> [ConvexShape] {
        wallSlabs(of: room.outlinePolygon)
            + room.fixedFeatures.filter(\.blocksFloor).map(\.footprint.shape)
            + layout.items.filter { $0.occupiesFloor && !ignoring.contains($0.id) }.map(\.footprint.shape)
    }

    /// A slab `slabThickness` deep outside each edge of `outline`.
    static func wallSlabs(of outline: Polygon) -> [ConvexShape] {
        outline.edges.compactMap { edge in
            guard edge.length > 1e-9 else { return nil }
            var outward = Vec2(x: -edge.direction.z, z: edge.direction.x)
            if outline.contains(edge.midpoint + outward * 1e-4) { outward = -outward }
            let offset = outward * slabThickness
            return ConvexShape(vertices: [edge.a, edge.b, edge.b + offset, edge.a + offset])
        }
    }

    /// The end inset of an edge `length` long: a tenth of it, at least `tolerance` and at most 10 cm.
    static func endInset(forLength length: Double, tolerance: Double = 0.01) -> Double {
        max(tolerance, min(0.10, 0.1 * length))
    }

    /// The reference reading for `edge` swept along the unit `direction`, or `.infinity` when nothing within `limit`
    /// stops it. The edge must be longer than twice its end inset.
    static func reading(
        from edge: Segment, direction: Vec2, barriers: [ConvexShape], tolerance: Double = 0.01, limit: Double = 50
    ) -> Double {
        let along = edge.direction
        let inset = endInset(forLength: edge.length, tolerance: tolerance)
        precondition(edge.length > 2 * inset, "an edge of \(edge.length) m has nothing left once shortened")
        let back = direction * tolerance
        let start = Segment(a: edge.a + along * inset - back, b: edge.b - along * inset - back)
        func blocked(_ distance: Double) -> Bool {
            let moved = direction * distance
            let strip = ConvexShape(vertices: [start.a, start.b, start.b + moved, start.a + moved])
            return barriers.contains { strip.overlaps($0) }
        }
        guard blocked(limit) else { return .infinity }
        var clear = 0.0
        var stopped = limit
        while stopped - clear > 1e-7 {
            let middle = (clear + stopped) / 2
            if blocked(middle) { stopped = middle } else { clear = middle }
        }
        return max(0, stopped - tolerance)
    }

    /// The reference in closed form for the re-review's J1 setup, in the 5 × 4 m room `ContactContinuityTests` uses: an
    /// edge 0.6 m long whose near end stands `gap` from the left wall (x = 0) at z = 1, swept down the page and turned
    /// `degrees` toward that wall. The inset edge's near end (6 cm along, a tenth of the edge) meets the left wall, or
    /// its far end the bottom wall (z = 4), whichever comes first.
    static func straightWall(gap: Double, degrees: Double, tolerance: Double = 0.01) -> Double {
        let angle = degrees * .pi / 180
        let inset = endInset(forLength: 0.6, tolerance: tolerance)
        let direction = Vec2(x: -sin(angle), z: cos(angle))
        let along = Vec2(x: cos(angle), z: sin(angle))
        let near = Vec2(x: gap, z: 1) + along * inset - direction * tolerance
        let far = Vec2(x: gap, z: 1) + along * (0.6 - inset) - direction * tolerance
        let toLeftWall = sin(angle) > 0 ? max(0, near.x) / sin(angle) : (near.x < 0 ? 0 : .infinity)
        let toBottomWall = (4 - far.z) / cos(angle)
        return max(0, min(toLeftWall, toBottomWall) - tolerance)
    }
}
