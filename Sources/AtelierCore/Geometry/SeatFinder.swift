import Foundation

/// How high a seat or a mattress is, read from a model's triangles (decision 1878): the height most of the model's upper
/// surface shares in the middle of its front, clear of the back, the arms and a headboard. It answers `nil` rather than
/// guess when the surface there is missing, uneven or no height a seat has.
public enum SeatFinder {
    public typealias Triangle = (SIMD3<Double>, SIMD3<Double>, SIMD3<Double>)

    /// The part of the footprint looked at, as shares of its width and of its depth from the back (−z) to the front
    /// (+z). Source: interpretation (decision 1878).
    static let across = 0.25...0.75
    static let backToFront = 0.4...0.85
    /// Cells along each side of that part.
    static let cells = 32
    /// How far from the middle height a cell may lie and still be of the seat: 0.06 m, about a cushion's crown. Source:
    /// interpretation (decision 1878).
    static let evenness = 0.06
    /// The least share of the cells with a surface that must be. Source: interpretation (decision 1879).
    static let leastShare = 0.8
    /// The least share of the cells that must have a surface: an L-shaped sectional is open in front of its short part,
    /// and a bed's slats have gaps between them. Source: interpretation (decision 1879).
    static let leastCovered = 0.35
    /// How far in from a side an arm may reach, and the part of that it must begin in, as shares of the width. Source:
    /// interpretation (decision 1920).
    static let armReach = 0.4
    static let armStart = 0.25

    /// A seat or mattress found in a model, in meters of the item the model fills.
    public struct Seat: Sendable, Equatable {
        /// How high it is above the item's bottom.
        public var height: Double
        /// How deep the back or headboard behind it is, from the item's rear edge; 0 when nothing stands above the seat
        /// there (decision 1880).
        public var backDepth: Double
        /// How far in from the item's left edge (local −x) and its right one (+x) an arm reaches; 0 where nothing stands
        /// above the seat (decision 1920).
        public var leftArm: Double
        public var rightArm: Double

        public init(height: Double, backDepth: Double, leftArm: Double = 0, rightArm: Double = 0) {
            self.height = height
            self.backDepth = backDepth
            self.leftArm = leftArm
            self.rightArm = rightArm
        }
    }

    /// The heights a seat or mattress of `kind` may have, in meters; `nil` for a kind that is neither. Source:
    /// interpretation (decision 1878).
    static func heights(of kind: FurnitureKind) -> ClosedRange<Double>? {
        guard Stacking.seatKinds.contains(kind) else { return nil }
        return kind == .bed || kind == .crib ? 0.15...1.0 : 0.15...0.65
    }

    /// The height of `seat(in:kind:size:)`.
    public static func seatHeight(in triangles: [Triangle], kind: FurnitureKind, size: ItemSize) -> Double? {
        seat(in: triangles, kind: kind, size: size)?.height
    }

    /// The seat's height above the bottom of an item of `kind` and `size`, whose model, with Y up and its front toward
    /// +z, is `triangles`, scaled to fill the item as the export scales it (`ModelFit`).
    public static func seat(in triangles: [Triangle], kind: FurnitureKind, size: ItemSize) -> Seat? {
        guard let heights = heights(of: kind) else { return nil }
        var low = SIMD3(repeating: Double.infinity)
        var high = SIMD3(repeating: -Double.infinity)
        for (a, b, c) in triangles {
            for point in [a, b, c] {
                guard point.x.isFinite, point.y.isFinite, point.z.isFinite else { return nil }
                low = pointwiseMin(low, point)
                high = pointwiseMax(high, point)
            }
        }
        guard let fit = ModelFit.fill(size: size, min: low, max: high) else { return nil }
        let extent = high - low
        /// The highest surface over each cell of a part of the width, the middle by default, `cells` rows over a part of
        /// the depth, the rear first; -infinity where there is none.
        func tops(over depth: ClosedRange<Double>, across width: ClosedRange<Double> = across) -> [Double] {
            let start = (x: low.x + width.lowerBound * extent.x, z: low.z + depth.lowerBound * extent.z)
            let step = (
                x: (width.upperBound - width.lowerBound) * extent.x / Double(cells),
                z: (depth.upperBound - depth.lowerBound) * extent.z / Double(cells)
            )
            var tops = [Double](repeating: -.infinity, count: cells * cells)
            // The cells whose centers, at `first + (index + 0.5) * step`, lie between two coordinates.
            func range(_ from: Double, _ to: Double, first: Double, step: Double) -> Range<Int> {
                let lower = min(max(((from - first) / step - 0.5).rounded(.up), 0), Double(cells))
                let upper = min(max(((to - first) / step - 0.5).rounded(.down) + 1, lower), Double(cells))
                return Int(lower)..<Int(upper)
            }
            for (a, b, c) in triangles {
                let area = (b.x - a.x) * (c.z - a.z) - (c.x - a.x) * (b.z - a.z)
                guard abs(area) > 1e-12 else { continue }
                let columns = range(min(a.x, b.x, c.x), max(a.x, b.x, c.x), first: start.x, step: step.x)
                let rows = range(min(a.z, b.z, c.z), max(a.z, b.z, c.z), first: start.z, step: step.z)
                for row in rows {
                    let z = start.z + (Double(row) + 0.5) * step.z
                    for column in columns {
                        let x = start.x + (Double(column) + 0.5) * step.x
                        let v = ((x - a.x) * (c.z - a.z) - (c.x - a.x) * (z - a.z)) / area
                        let w = ((b.x - a.x) * (z - a.z) - (x - a.x) * (b.z - a.z)) / area
                        guard v >= -1e-9, w >= -1e-9, v + w <= 1 + 1e-9 else { continue }
                        let y = (a.y + v * (b.y - a.y) + w * (c.y - a.y) - low.y) * fit.scale.y
                        tops[row * cells + column] = max(tops[row * cells + column], y)
                    }
                }
            }
            return tops
        }
        let front = tops(over: backToFront)
        let found = front.filter(\.isFinite).sorted()
        guard !found.isEmpty else { return nil }
        let middle = found[found.count / 2]
        let even = found.count { abs($0 - middle) <= evenness }
        guard heights.contains(middle), Double(found.count) >= leastCovered * Double(front.count),
            Double(even) >= leastShare * Double(found.count)
        else { return nil }
        // The back ends at the last row, counted from the rear, most of whose surface stands above the seat.
        let rear = tops(over: 0...backToFront.lowerBound)
        let backRows = (0..<cells).last { row in
            let row = rear[(row * cells)..<((row + 1) * cells)].filter(\.isFinite)
            return row.count { $0 > middle + evenness } * 2 > row.count
        }
        let back = backRows.map { Double($0 + 1) / Double(cells) * backToFront.lowerBound } ?? 0
        /// An arm is the first run of columns, from its side in, most of whose surface in front of the back stands above
        /// the seat.
        func arm(onRight: Bool) -> Double {
            let side = tops(
                over: back...backToFront.upperBound, across: onRight ? (1 - armReach)...1 : 0...armReach)
            let isArm = (0..<cells).map { index in
                let column = onRight ? cells - 1 - index : index
                let surface = (0..<cells).map { side[$0 * cells + column] }.filter(\.isFinite)
                return surface.count { $0 > middle + evenness } * 2 > surface.count
            }
            guard let first = isArm.firstIndex(of: true), Double(first) * armReach < armStart * Double(cells) else {
                return 0
            }
            let end = isArm[first...].firstIndex(of: false) ?? cells
            return Double(end) / Double(cells) * armReach * size.width
        }
        return Seat(
            height: min(middle, size.height), backDepth: back * size.depth, leftArm: arm(onRight: false),
            rightArm: arm(onRight: true))
    }
}
