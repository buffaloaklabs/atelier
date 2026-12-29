import Foundation

/// Where on a seat or bed a thing stands: clear of the back and the arms, and of what is there already (decisions 1880
/// and 1920 to 1922).
public enum SeatPlacement {
    /// The seat of an item no model shows one of, as it is drawn: a back, and no arms (decisions 1877 and 1920).
    public static func drawnSeat(of item: PlacedItem) -> SeatFinder.Seat {
        SeatFinder.Seat(
            height: item.seatHeight ?? Stacking.defaultSeatHeight(of: item) ?? item.size.height,
            backDepth: Stacking.defaultBackDepth(of: item))
    }

    /// Whether `rider`, which rests on `support`, is on its seat and not on its top.
    public static func isOnSeat(_ rider: PlacedItem, of support: PlacedItem) -> Bool {
        Stacking.seatKinds.contains(support.kind) && support.seatHeight != nil && rider.placedBy == .user
    }

    /// Where `rider`, asked to stand on `seat` with its center at `center`, stands clear of the back and arms `found`
    /// describes: moved straight forward until its rear meets the front of the back, and straight in from an arm until
    /// its side meets it. Along the depth, and apart from that across the width, it stays as asked when it is clear
    /// already and when the seat has no room for it (decisions 1880 and 1920).
    public static func clear(
        _ rider: PlacedItem, at center: Vec2, on seat: PlacedItem, found: SeatFinder.Seat
    ) -> Vec2 {
        let space = SeatSpace(seat: seat, found: found, rider: rider)
        let asked = space.local(center)
        let spot = Vec2(x: space.across.clear(asked.x), z: space.along.clear(asked.z))
        // An unmoved item keeps its center to the last bit.
        return spot == asked ? center : space.inRoom(spot)
    }

    /// Where `rider`, on `seat` with its center at `start`, comes to when it is moved by `offset` and stops at the back
    /// and the arms. One that is into the back already is not pushed out of it, and goes no deeper; one the seat has no
    /// room for goes where it is told (decision 1921).
    public static func stopping(
        _ rider: PlacedItem, from start: Vec2, by offset: Vec2, on seat: PlacedItem, found: SeatFinder.Seat
    ) -> Vec2 {
        let space = SeatSpace(seat: seat, found: found, rider: rider)
        let from = space.local(start)
        let asked = space.local(start + offset)
        let spot = Vec2(
            x: space.across.stopping(from: from.x, at: asked.x), z: space.along.stopping(from: from.z, at: asked.z))
        if spot == asked { return start + offset }
        // One held where it is keeps its center to the last bit, so that nothing is written.
        return spot.distance(to: from) < 1e-9 ? start : space.inRoom(spot)
    }

    /// Where `rider`, which would stand on `seat` at `center`, stands clear of `others` too, the footprints of what is on
    /// the seat already: beside them in the same row while there is room, else in the row nearest. It stays at `center`
    /// when it overlaps none of them, and when the seat has no room left (decision 1922).
    public static func clear(
        _ rider: PlacedItem, at center: Vec2, of others: [OrientedBox], on seat: PlacedItem, found: SeatFinder.Seat
    ) -> Vec2 {
        let space = SeatSpace(seat: seat, found: found, rider: rider)
        let start = space.local(center)
        let half = space.half
        let taken = others.map { space.bounds(of: $0) }
        func isFree(_ spot: Vec2) -> Bool {
            !taken.contains {
                spot.x + half.x > $0.min.x + 1e-6 && spot.x - half.x < $0.max.x - 1e-6
                    && spot.z + half.z > $0.min.z + 1e-6 && spot.z - half.z < $0.max.z - 1e-6
            }
        }
        guard !isFree(start) else { return center }
        // The nearest free spot touches one of them along each line it does not share with `start`.
        let columns = [start.x] + taken.flatMap { [$0.max.x + half.x, $0.min.x - half.x] }
        let rows = [start.z] + taken.flatMap { [$0.max.z + half.z, $0.min.z - half.z] }
        let spots = rows.flatMap { z in columns.map { Vec2(x: $0, z: z) } }
            .filter { space.across.holds($0.x) && space.along.holds($0.z) && isFree($0) }
        func isNearer(_ a: Vec2, _ b: Vec2) -> Bool {
            let rowsAway = (abs(a.z - start.z), abs(b.z - start.z))
            if abs(rowsAway.0 - rowsAway.1) > 1e-6 { return rowsAway.0 < rowsAway.1 }
            let columnsAway = (abs(a.x - start.x), abs(b.x - start.x))
            if abs(columnsAway.0 - columnsAway.1) > 1e-6 { return columnsAway.0 < columnsAway.1 }
            return (a.x, a.z) > (b.x, b.z)
        }
        return spots.min(by: isNearer).map(space.inRoom) ?? center
    }
}

/// The open part of a seat in the seat's own frame, its center at zero and its front toward +z, for an item on it.
private struct SeatSpace {
    /// Where the item's center may be along one line; `low` is above `high` when the item does not fit.
    struct Span {
        var low: Double
        var high: Double
        /// Whether something stands above the seat at that end, rather than the seat's open edge.
        var stopsLow: Bool
        var stopsHigh: Bool

        var fits: Bool { low <= high + 1e-9 }

        func holds(_ value: Double) -> Bool { value >= low - 1e-9 && value <= high + 1e-9 }

        func clear(_ value: Double) -> Double {
            guard fits else { return value }
            if stopsLow, value < low - 1e-9 { return low }
            if stopsHigh, value > high + 1e-9 { return high }
            return value
        }

        func stopping(from start: Double, at end: Double) -> Double {
            guard fits else { return end }
            if stopsLow, end < start, end < low { return min(start, low) }
            if stopsHigh, end > start, end > high { return max(start, high) }
            return end
        }
    }

    let center: Vec2
    let right: Vec2
    let forward: Vec2
    /// How far the item reaches from its center, across the seat and along its depth.
    let half: Vec2
    let across: Span
    let along: Span

    init(seat: PlacedItem, found: SeatFinder.Seat, rider: PlacedItem) {
        center = seat.position
        let right = Vec2(x: 1, z: 0).rotated(byDegrees: seat.yawDegrees)
        let forward = Vec2(x: 0, z: 1).rotated(byDegrees: seat.yawDegrees)
        self.right = right
        self.forward = forward
        var footprint = rider.footprint
        footprint.center = .zero
        let half = Vec2(
            x: footprint.corners.map { $0.dot(right) }.max() ?? 0,
            z: footprint.corners.map { $0.dot(forward) }.max() ?? 0)
        self.half = half
        let (width, depth) = (seat.size.width / 2, seat.size.depth / 2)
        across = Span(
            low: found.leftArm - width + half.x, high: width - found.rightArm - half.x, stopsLow: found.leftArm > 0,
            stopsHigh: found.rightArm > 0)
        along = Span(
            low: found.backDepth - depth + half.z, high: depth - half.z, stopsLow: found.backDepth > 0,
            stopsHigh: false)
    }

    func local(_ point: Vec2) -> Vec2 {
        Vec2(x: (point - center).dot(right), z: (point - center).dot(forward))
    }

    func inRoom(_ spot: Vec2) -> Vec2 { center + right * spot.x + forward * spot.z }

    /// The box around `footprint`, square to the seat.
    func bounds(of footprint: OrientedBox) -> (min: Vec2, max: Vec2) {
        let corners = footprint.corners.map(local)
        let (x, z) = (corners.map(\.x), corners.map(\.z))
        return (Vec2(x: x.min() ?? 0, z: z.min() ?? 0), Vec2(x: x.max() ?? 0, z: z.max() ?? 0))
    }
}
