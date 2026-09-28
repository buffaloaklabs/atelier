import Foundation

/// How much room a person has at each point of a floor: for each cell of a square grid over the room, the distance
/// from its center to the nearest wall or obstacle (spec section 6, "Measuring widths").
///
/// Distances come from the geometry itself, not from rasterized cells: a cell inside the outline gets the exact
/// distance from its center to the nearest outline edge or obstacle; a cell outside the outline or with its center
/// inside an obstacle gets 0. The parts of the outline covered by `openings` (doorways) are not walls.
///
/// ## Widths
///
/// A route's width is twice the smallest clearance along it. The widest route between two points is found by a
/// bottleneck search: a Dijkstra variant over the eight neighbors of each cell that maximizes the smallest clearance
/// along the route.
///
/// Each cell's clearance is refined to the best clearance anywhere in the cell before searching. Along each axis the
/// clearance near a ridge between two obstacles is a tent with slope 1, so the peak between a cell and its higher
/// neighbor is `(c + neighbor + cellSize) / 2`, capped at `c + cellSize / 2`; the refined value is the smaller of the
/// two axes' estimates. This is exact for walls parallel to an axis and at most 1.5 cm too wide for a corridor at 45°.
/// Measured widths are within ± `cellSize / 2` of the true width; see the doc comment of `RuleContext` for why the
/// spec's "plus half a cell" is not added.
///
/// An obstacle thinner than a cell is never crossed by a route wider than about two cells, far below any walking
/// requirement.
public struct ClearanceField: Sendable {
    /// The corner of cell (0, 0) with the smallest x and z.
    public let origin: Vec2
    public let cellSize: Double
    public let columns: Int
    public let rows: Int
    /// The exact clearance at each cell center.
    private let exact: [Double]
    /// The best clearance anywhere in each cell (see "Widths").
    private let refined: [Double]

    /// The field over `outline`'s bounding box. `cellSize` must be positive and finite.
    public init(outline: Polygon, obstacles: [ConvexShape], openings: [Segment] = [], cellSize: Double = 0.05) {
        precondition(cellSize > 0 && cellSize.isFinite, "ClearanceField cell size must be positive, not \(cellSize).")
        let bounds = outline.boundingBox
        let origin = bounds.min
        let columns = max(1, Int((bounds.width / cellSize - 1e-9).rounded(.up)))
        let rows = max(1, Int((bounds.depth / cellSize - 1e-9).rounded(.up)))
        self.origin = origin
        self.cellSize = cellSize
        self.columns = columns
        self.rows = rows

        let walls = wallSegments(of: outline, without: openings)
        let boxes = obstacles.map { (shape: $0, bounds: $0.boundingBox) }
        var exact = Array(repeating: 0.0, count: columns * rows)
        for row in 0..<rows {
            for column in 0..<columns {
                let point = Vec2(
                    x: origin.x + (Double(column) + 0.5) * cellSize, z: origin.z + (Double(row) + 0.5) * cellSize)
                guard outline.contains(point) else { continue }
                var nearest = walls.map { $0.distance(to: point) }.min() ?? .infinity
                for box in boxes where distance(from: point, to: box.bounds) < nearest {
                    if box.shape.contains(point) {
                        nearest = 0
                        break
                    }
                    nearest = min(nearest, box.shape.edges.map { $0.distance(to: point) }.min() ?? .infinity)
                }
                exact[row * columns + column] = nearest.isFinite ? nearest : 0
            }
        }
        self.exact = exact

        var refined = exact
        for row in 0..<rows {
            for column in 0..<columns {
                let index = row * columns + column
                let value = exact[index]
                guard value > 0 else { continue }
                func peak(_ first: Double, _ second: Double) -> Double {
                    min(value + cellSize / 2, (value + max(first, second) + cellSize) / 2)
                }
                let alongX = peak(
                    column > 0 ? exact[index - 1] : 0, column < columns - 1 ? exact[index + 1] : 0)
                let alongZ = peak(row > 0 ? exact[index - columns] : 0, row < rows - 1 ? exact[index + columns] : 0)
                refined[index] = max(value, min(alongX, alongZ))
            }
        }
        self.refined = refined
    }

    // MARK: - Reading the field

    /// The exact clearance at the center of the cell containing `point`; 0 outside the grid, the room or an obstacle.
    public func clearance(at point: Vec2) -> Double {
        index(of: point).map { exact[$0] } ?? 0
    }

    /// The widest route through the cell containing `point`: twice its refined clearance.
    public func width(at point: Vec2) -> Double {
        index(of: point).map { 2 * refined[$0] } ?? 0
    }

    /// The measured width of the widest route between two points, each snapped to the widest cell within
    /// `snapRadius` of it (or its own cell when none is that close); 0 when no route joins them.
    public func widestPath(from start: Vec2, to end: Vec2, snapRadius: Double) -> Double {
        guard let source = snap(start, within: snapRadius), let target = snap(end, within: snapRadius) else {
            return 0
        }
        return 2 * bottleneck(from: [(source, refined[source])])[target]
    }

    /// A shortest route whose width stays at least `minimumWidth`, from `start` to `end` (each snapped as in
    /// `widestPath`), pulled straight into runs whose every point keeps that width. `nil` when there is none.
    public func route(from start: Vec2, to end: Vec2, minimumWidth: Double, snapRadius: Double) -> [Vec2]? {
        guard let source = snap(start, within: snapRadius), let target = snap(end, within: snapRadius) else {
            return nil
        }
        return route(from: source, to: target, minimumWidth: minimumWidth)
    }

    /// The largest disc clear of every wall and obstacle, and of `additionalObstacles`, centered on a cell center:
    /// the maximum of the field with those obstacles added.
    public func largestEmptyDisc(additionalObstacles: [ConvexShape] = []) -> (center: Vec2, radius: Double) {
        let boxes = additionalObstacles.map { (shape: $0, bounds: $0.boundingBox) }
        var bestIndex: Int?
        var bestRadius = 0.0
        for index in exact.indices where exact[index] > bestRadius {
            let point = center(of: index)
            var radius = exact[index]
            for box in boxes where distance(from: point, to: box.bounds) < radius {
                if box.shape.contains(point) {
                    radius = 0
                    break
                }
                radius = min(radius, box.shape.edges.map { $0.distance(to: point) }.min() ?? radius)
            }
            if radius > bestRadius {
                bestRadius = radius
                bestIndex = index
            }
        }
        guard let bestIndex else { return (origin, 0) }
        return (center(of: bestIndex), bestRadius)
    }

    // MARK: - Cells (for RuleContext)

    func center(of index: Int) -> Vec2 {
        Vec2(
            x: origin.x + (Double(index % columns) + 0.5) * cellSize,
            z: origin.z + (Double(index / columns) + 0.5) * cellSize)
    }

    func index(of point: Vec2) -> Int? {
        guard point.isFinite else { return nil }
        let column = Int(((point.x - origin.x) / cellSize).rounded(.down))
        let row = Int(((point.z - origin.z) / cellSize).rounded(.down))
        guard column >= 0, column < columns, row >= 0, row < rows else { return nil }
        return row * columns + column
    }

    /// Twice the refined clearance of a cell.
    func width(ofCell index: Int) -> Double {
        2 * refined[index]
    }

    /// The indices of the cells whose centers satisfy `isInside`, scanning only `bounds`.
    func cells(in bounds: BoundingBox, where isInside: (Vec2) -> Bool) -> [Int] {
        guard let low = clampedCell(bounds.min), let high = clampedCell(bounds.max) else { return [] }
        var result: [Int] = []
        for row in low.row...high.row {
            for column in low.column...high.column {
                let index = row * columns + column
                if isInside(center(of: index)) { result.append(index) }
            }
        }
        return result
    }

    /// The cell with the greatest refined clearance among those whose centers lie within `radius` of `point` (and pass
    /// `allowed`), or the cell containing the point when no center is that close. `nil` outside the grid.
    func snap(_ point: Vec2, within radius: Double, allowed: ((Int) -> Bool)? = nil) -> Int? {
        let reach = BoundingBox(min: point - Vec2(x: radius, z: radius), max: point + Vec2(x: radius, z: radius))
        let near = cells(in: reach) { $0.distance(to: point) <= radius + 1e-9 }.filter { allowed?($0) ?? true }
        if let best = near.max(by: { refined[$0] < refined[$1] || (refined[$0] == refined[$1] && $0 > $1) }) {
            return best
        }
        guard let own = index(of: point), allowed?(own) ?? true else { return nil }
        return own
    }

    /// For every cell, the largest smallest refined clearance over routes from any seed (starting at the seed's given
    /// value), moving between the eight neighbors of each cell and only through cells that pass `allowed`.
    func bottleneck(from seeds: [(index: Int, value: Double)], allowed: ((Int) -> Bool)? = nil) -> [Double] {
        var best = Array(repeating: 0.0, count: exact.count)
        var heap = MaxHeap()
        for seed in seeds where seed.value > best[seed.index] && (allowed?(seed.index) ?? true) {
            best[seed.index] = seed.value
            heap.push(seed.value, seed.index)
        }
        while let (value, index) = heap.pop() {
            guard value >= best[index] else { continue }
            let row = index / columns
            let column = index % columns
            for deltaRow in -1...1 {
                for deltaColumn in -1...1 where deltaRow != 0 || deltaColumn != 0 {
                    let nextRow = row + deltaRow
                    let nextColumn = column + deltaColumn
                    guard nextRow >= 0, nextRow < rows, nextColumn >= 0, nextColumn < columns else { continue }
                    let next = nextRow * columns + nextColumn
                    let candidate = min(value, refined[next])
                    guard candidate > best[next], allowed?(next) ?? true else { continue }
                    best[next] = candidate
                    heap.push(candidate, next)
                }
            }
        }
        return best
    }

    /// A shortest eight-neighbor route through cells at least `minimumWidth` wide, pulled straight.
    func route(from source: Int, to target: Int, minimumWidth: Double) -> [Vec2]? {
        let passable = { (index: Int) in 2 * self.refined[index] >= minimumWidth - 1e-9 }
        guard passable(source), passable(target) else { return nil }
        var parents = Array(repeating: -1, count: exact.count)
        parents[source] = source
        var queue = [source]
        var head = 0
        while head < queue.count, parents[target] < 0 {
            let index = queue[head]
            head += 1
            let row = index / columns
            let column = index % columns
            for deltaRow in -1...1 {
                for deltaColumn in -1...1 where deltaRow != 0 || deltaColumn != 0 {
                    let nextRow = row + deltaRow
                    let nextColumn = column + deltaColumn
                    guard nextRow >= 0, nextRow < rows, nextColumn >= 0, nextColumn < columns else { continue }
                    let next = nextRow * columns + nextColumn
                    guard parents[next] < 0, passable(next) else { continue }
                    parents[next] = index
                    queue.append(next)
                }
            }
        }
        guard parents[target] >= 0 else { return nil }
        var cells = [target]
        while cells[cells.count - 1] != source {
            cells.append(parents[cells[cells.count - 1]])
        }
        let centers = cells.reversed().map(center(of:))
        var corners = [centers[0]]
        var current = 0
        while current < centers.count - 1 {
            var next = current + 1
            for candidate in stride(from: centers.count - 1, to: current + 1, by: -1)
            where isWide(from: centers[current], to: centers[candidate], minimumWidth: minimumWidth) {
                next = candidate
                break
            }
            corners.append(centers[next])
            current = next
        }
        return corners
    }

    /// Whether every point of the straight line, sampled every half cell, lies in a cell at least `minimumWidth` wide.
    private func isWide(from start: Vec2, to end: Vec2, minimumWidth: Double) -> Bool {
        let steps = max(1, Int((start.distance(to: end) / (cellSize / 2)).rounded(.up)))
        return (0...steps).allSatisfy {
            width(at: start + (end - start) * (Double($0) / Double(steps))) >= minimumWidth - 1e-9
        }
    }

    private func clampedCell(_ point: Vec2) -> (column: Int, row: Int)? {
        guard point.isFinite else { return nil }
        let column = min(max(Int(((point.x - origin.x) / cellSize).rounded(.down)), 0), columns - 1)
        let row = min(max(Int(((point.z - origin.z) / cellSize).rounded(.down)), 0), rows - 1)
        return (column, row)
    }
}

/// The outline's edges with every opening's span removed.
private func wallSegments(of outline: Polygon, without openings: [Segment]) -> [Segment] {
    outline.edges.flatMap { edge -> [Segment] in
        let length = edge.length
        guard length > 1e-12 else { return [] }
        let direction = edge.direction
        // The parts of the edge each opening covers, as distances along it.
        let gaps = openings.compactMap { opening -> ClosedRange<Double>? in
            guard edge.distance(to: opening.a) < 1e-3, edge.distance(to: opening.b) < 1e-3 else { return nil }
            let a = (opening.a - edge.a).dot(direction)
            let b = (opening.b - edge.a).dot(direction)
            return max(0, min(a, b))...min(length, max(a, b))
        }.sorted { $0.lowerBound < $1.lowerBound }
        var pieces: [Segment] = []
        var start = 0.0
        for gap in gaps {
            if gap.lowerBound > start + 1e-9 {
                pieces.append(Segment(a: edge.point(at: start), b: edge.point(at: gap.lowerBound)))
            }
            start = max(start, gap.upperBound)
        }
        if length > start + 1e-9 { pieces.append(Segment(a: edge.point(at: start), b: edge.b)) }
        return pieces
    }
}

/// The distance from a point to an axis-aligned box, 0 inside it.
private func distance(from point: Vec2, to box: BoundingBox) -> Double {
    let dx = max(box.min.x - point.x, 0, point.x - box.max.x)
    let dz = max(box.min.z - point.z, 0, point.z - box.max.z)
    return (dx * dx + dz * dz).squareRoot()
}

/// A binary max-heap of (value, cell) pairs.
private struct MaxHeap {
    private var items: [(value: Double, index: Int)] = []

    mutating func push(_ value: Double, _ index: Int) {
        items.append((value, index))
        var child = items.count - 1
        while child > 0 {
            let parent = (child - 1) / 2
            guard items[child].value > items[parent].value else { break }
            items.swapAt(child, parent)
            child = parent
        }
    }

    mutating func pop() -> (Double, Int)? {
        guard let top = items.first else { return nil }
        let last = items.removeLast()
        if !items.isEmpty {
            items[0] = last
            var parent = 0
            while true {
                let left = 2 * parent + 1
                let right = left + 1
                var largest = parent
                if left < items.count && items[left].value > items[largest].value { largest = left }
                if right < items.count && items[right].value > items[largest].value { largest = right }
                guard largest != parent else { break }
                items.swapAt(parent, largest)
                parent = largest
            }
        }
        return (top.value, top.index)
    }
}
