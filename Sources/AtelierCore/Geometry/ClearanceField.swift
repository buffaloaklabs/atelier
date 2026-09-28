import Foundation

/// How much room a person has at each point of a floor: for each cell of a square grid over the room, the distance
/// from its center to the nearest wall or obstacle (spec section 6, "Measuring widths").
///
/// Distances come from the geometry itself, not from rasterized cells: a cell inside the outline gets the exact
/// distance from its center to the nearest outline edge or obstacle; a cell outside the outline or with its center
/// inside an obstacle gets 0. The parts of the outline covered by `openings` (doorways) are not walls, and a point on
/// the outline counts as inside it, so a grid point on a doorway line is open floor on every side of the room.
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
/// two axes' estimates. A route is also charged where it crosses from cell to cell, because a narrow point can sit
/// on a cell boundary: a diagonal move by the exact clearance at the grid corner the two cells share (any path
/// between them passes it), an orthogonal move by an upper bound on the best point of the shared edge (the smaller of
/// `(corner + corner + cellSize) / 2` and `midpoint + cellSize / 2`, both valid because clearance changes by at most
/// the distance moved). Corner and edge clearances are computed on first use and cached.
///
/// Accuracy, demonstrated by sweeps over 100 to 144 grid phases per case (two independent sweeps): measured widths
/// are within ± `cellSize / 2` (2.5 cm) of the true width in every case tried. The worst found were 1.7 cm wide, for a
/// gap between two obstacle corners at 45°, and 1.8 cm narrow, for a straight corridor at 30°; a corridor whose walls
/// are parallel to an axis measures exactly. An obstacle thinner than a cell is never crossed by a route wider than
/// about two cells, far below any walking requirement.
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
    /// Whether each cell's square stays clear of every doorway. Clearance changes by at most the distance moved between
    /// two points joined by a straight line that crosses no doorway: inside the room it is a distance to walls and
    /// obstacles, and a line that leaves the room through a wall passes a point of clearance 0 on the way. Across a
    /// doorway it does not hold: the floor ends at the doorway line and the clearance drops from the doorway's to 0.
    private let clearOfDoorways: [Bool]
    private let outline: Polygon
    private let walls: [Segment]
    private let boxes: ObstacleIndex
    /// The clearances at grid corners and across shared cell edges, computed on first use.
    private let caps: CapCache
    /// Whether a search may skip a crossing that cannot lower a route (see `search`). Tests turn it off to compare.
    var skipsCrossings = true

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
        let boxes = ObstacleIndex(obstacles.map { Obstacle(shape: $0, bounds: $0.boundingBox, edges: $0.edges) })
        self.outline = outline
        self.walls = walls
        self.boxes = boxes
        self.caps = CapCache(columns: columns, rows: rows)
        var exact = Array(repeating: 0.0, count: columns * rows)
        var clearOfDoorways = Array(repeating: true, count: columns * rows)
        let halfDiagonal = cellSize / 2 * 2.squareRoot()
        for row in 0..<rows {
            for column in 0..<columns {
                let point = Vec2(
                    x: origin.x + (Double(column) + 0.5) * cellSize, z: origin.z + (Double(row) + 0.5) * cellSize)
                let index = row * columns + column
                exact[index] = geometricClearance(at: point, outline: outline, walls: walls, boxes: boxes)
                clearOfDoorways[index] = openings.allSatisfy { $0.distance(to: point) > halfDiagonal + 1e-9 }
            }
        }
        self.exact = exact
        self.clearOfDoorways = clearOfDoorways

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

    /// The exact clearance at `point` itself, from the geometry.
    public func exactClearance(at point: Vec2) -> Double {
        geometricClearance(at: point, outline: outline, walls: walls, boxes: boxes)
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
        // Only a disc larger by more than rounding noise replaces the first one found, so the choice is the same wherever
        // the room sits in the frame.
        for index in exact.indices where exact[index] > bestRadius + 1e-9 {
            let point = center(of: index)
            var radius = exact[index]
            for box in boxes where distance(from: point, to: box.bounds) < radius {
                if box.shape.contains(point) {
                    radius = 0
                    break
                }
                radius = min(radius, box.shape.edges.map { $0.distance(to: point) }.min() ?? radius)
            }
            if radius > bestRadius + 1e-9 {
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
        let column = cellCoordinate((point.x - origin.x) / cellSize)
        let row = cellCoordinate((point.z - origin.z) / cellSize)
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
        // Values within 1e-9 of each other tie, and the lower index wins, so rounding noise cannot pick the cell.
        if let best = near.max(by: {
            refined[$0] < refined[$1] - 1e-9 || (abs(refined[$0] - refined[$1]) <= 1e-9 && $0 > $1)
        }) {
            return best
        }
        guard let own = index(of: point), allowed?(own) ?? true else { return nil }
        return own
    }

    /// For every cell, the largest smallest clearance over routes from any seed (starting at the seed's given value),
    /// moving between the eight neighbors of each cell and only through cells that pass `allowed`. A route is charged
    /// the refined clearance of each cell it enters and the clearance where it crosses into it: the exact clearance at
    /// the shared corner for a diagonal move, and an upper bound on the best point of the shared edge for an
    /// orthogonal one.
    func bottleneck(from seeds: [(index: Int, value: Double)], allowed: ((Int) -> Bool)? = nil) -> [Double] {
        var best = Array(repeating: 0.0, count: exact.count)
        search(from: seeds, allowed: allowed, read: { best[$0] }, write: { best[$0] = $1 })
        return best
    }

    /// The largest smallest clearance over routes from any seed to `target`, moving only through `cells`; the search
    /// stops once `target` is settled. `cellLimit`, when given, lowers the clearance a cell is charged below its
    /// refined value.
    func bottleneck(
        from seeds: [(index: Int, value: Double)], to target: Int, within cells: [Int],
        cellLimit: ((Int) -> Double)? = nil
    ) -> Double {
        guard let first = cells.first else { return 0 }
        var low = (column: first % columns, row: first / columns)
        var high = low
        for cell in cells {
            low = (min(low.column, cell % columns), min(low.row, cell / columns))
            high = (max(high.column, cell % columns), max(high.row, cell / columns))
        }
        let width = high.column - low.column + 1
        func local(_ index: Int) -> Int { (index / columns - low.row) * width + index % columns - low.column }
        var member = Array(repeating: false, count: width * (high.row - low.row + 1))
        for cell in cells { member[local(cell)] = true }
        let inside = { (index: Int) -> Bool in
            let column = index % self.columns
            let row = index / self.columns
            return column >= low.column && column <= high.column && row >= low.row && row <= high.row
                && member[local(index)]
        }
        guard inside(target) else { return 0 }
        var best = Array(repeating: 0.0, count: member.count)
        search(
            from: seeds, allowed: inside, cellLimit: cellLimit, stopAt: target, read: { best[local($0)] },
            write: { best[local($0)] = $1 })
        return best[local(target)]
    }

    private func search(
        from seeds: [(index: Int, value: Double)],
        allowed: ((Int) -> Bool)?,
        cellLimit: ((Int) -> Double)? = nil,
        stopAt target: Int? = nil,
        read: (Int) -> Double,
        write: (Int, Double) -> Void
    ) {
        var heap = MaxHeap()
        for seed in seeds where (allowed?(seed.index) ?? true) && seed.value > read(seed.index) {
            write(seed.index, seed.value)
            heap.push(seed.value, seed.index)
        }
        // Read the cached crossings as they were when this search began (a copy-on-write reference, not a copy), keep
        // what this search computes to the side, and merge it at the end, so other searches are not held up.
        var cache = CapLookup(shared: caps.snapshot())
        do {
            while let (value, index) = heap.pop() {
                guard value >= read(index) else { continue }
                // Popped with the largest value still waiting, the target's value is final.
                if index == target { break }
                let row = index / columns
                let column = index % columns
                for deltaRow in -1...1 {
                    for deltaColumn in -1...1 where deltaRow != 0 || deltaColumn != 0 {
                        let nextRow = row + deltaRow
                        let nextColumn = column + deltaColumn
                        guard nextRow >= 0, nextRow < rows, nextColumn >= 0, nextColumn < columns else { continue }
                        let next = nextRow * columns + nextColumn
                        guard allowed?(next) ?? true else { continue }
                        var candidate = min(value, refined[next])
                        if let cellLimit, candidate > read(next) { candidate = min(candidate, cellLimit(next)) }
                        guard candidate > read(next) else { continue }
                        // Away from doorways clearance changes by at most the distance moved (see
                        // `clearOfDoorways`), so the crossing is at least the larger center clearance less the
                        // distance to it (half a diagonal to a corner, which bounds an edge's estimate too). Below
                        // that the crossing cannot lower the candidate; skip it.
                        let diagonal = nextColumn != column && nextRow != row
                        let floor = max(exact[index], exact[next]) - cellSize * (diagonal ? 0.7072 : 0.21)
                        let skippable = skipsCrossings && clearOfDoorways[index] && clearOfDoorways[next]
                        if !skippable || candidate > floor {
                            candidate = min(
                                candidate, crossing(column, row, nextColumn, nextRow, cache: &cache))
                        }
                        guard candidate > read(next) else { continue }
                        write(next, candidate)
                        heap.push(candidate, next)
                    }
                }
            }
        }
        caps.merge(cache.added)
    }

    /// The clearance a route has where it passes from one cell to a neighbor.
    private func crossing(_ column: Int, _ row: Int, _ nextColumn: Int, _ nextRow: Int, cache: inout CapLookup)
        -> Double
    {
        let cornerColumn = max(column, nextColumn)
        let cornerRow = max(row, nextRow)
        if column != nextColumn && row != nextRow {
            return corner(cornerColumn, cornerRow, cache: &cache)
        }
        if column != nextColumn {
            // A vertical edge at x = cornerColumn, from row to row + 1.
            let key = row * (columns + 1) + cornerColumn
            if let cached = cache.value(.vertical, key) { return cached }
            let a = corner(cornerColumn, row, cache: &cache)
            let b = corner(cornerColumn, row + 1, cache: &cache)
            let middle = exactClearance(at: point(column: Double(cornerColumn), row: Double(row) + 0.5))
            let value = min((a + b + cellSize) / 2, middle + cellSize / 2)
            cache.set(.vertical, key, value)
            return value
        }
        // A horizontal edge at z = cornerRow, from column to column + 1.
        let key = cornerRow * columns + column
        if let cached = cache.value(.horizontal, key) { return cached }
        let a = corner(column, cornerRow, cache: &cache)
        let b = corner(column + 1, cornerRow, cache: &cache)
        let middle = exactClearance(at: point(column: Double(column) + 0.5, row: Double(cornerRow)))
        let value = min((a + b + cellSize) / 2, middle + cellSize / 2)
        cache.set(.horizontal, key, value)
        return value
    }

    private func corner(_ column: Int, _ row: Int, cache: inout CapLookup) -> Double {
        let key = row * (columns + 1) + column
        if let cached = cache.value(.corner, key) { return cached }
        let value = exactClearance(at: point(column: Double(column), row: Double(row)))
        cache.set(.corner, key, value)
        return value
    }

    private func point(column: Double, row: Double) -> Vec2 {
        Vec2(x: origin.x + column * cellSize, z: origin.z + row * cellSize)
    }

    /// A shortest eight-neighbor route through cells at least `minimumWidth` wide, pulled straight.
    func route(from source: Int, to target: Int, minimumWidth: Double) -> [Vec2]? {
        routeCells(from: [source], to: target) { 2 * self.refined[$0] >= minimumWidth - 1e-9 }
            .map { straightened($0) { _ in minimumWidth } }
    }

    /// The cells of a shortest eight-neighbor route from any of `sources` to `target` through cells that pass
    /// `passable`, first to last; `nil` when there is none. Neighbors are tried in a fixed order, so the route depends
    /// only on the grid.
    func routeCells(from sources: [Int], to target: Int, passable: (Int) -> Bool) -> [Int]? {
        guard passable(target) else { return nil }
        var parents = Array(repeating: -1, count: exact.count)
        var queue: [Int] = []
        for source in sources where passable(source) && parents[source] < 0 {
            parents[source] = source
            queue.append(source)
        }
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
        while parents[cells[cells.count - 1]] != cells[cells.count - 1] {
            cells.append(parents[cells[cells.count - 1]])
        }
        return cells.reversed()
    }

    /// The centers of `cells` pulled straight: each run of the route is replaced by a straight line wherever every
    /// point of that line lies in a cell at least `minimumWidth(cell)` wide, judged at the run's start.
    func straightened(_ cells: [Int], minimumWidth: (Int) -> Double) -> [Vec2] {
        let centers = cells.map(center(of:))
        guard !centers.isEmpty else { return [] }
        var corners = [centers[0]]
        var current = 0
        while current < centers.count - 1 {
            var next = current + 1
            let width = minimumWidth(cells[current])
            for candidate in stride(from: centers.count - 1, to: current + 1, by: -1)
            where isWide(from: centers[current], to: centers[candidate], minimumWidth: width) {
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
        let column = min(max(cellCoordinate((point.x - origin.x) / cellSize), 0), columns - 1)
        let row = min(max(cellCoordinate((point.z - origin.z) / cellSize), 0), rows - 1)
        return (column, row)
    }
}

private struct Obstacle: Sendable {
    var shape: ConvexShape
    var bounds: BoundingBox
    var edges: [Segment]
}

/// The exact distance from `point` to the nearest wall or obstacle; 0 outside the outline or inside an obstacle.
///
/// A point on the outline counts as inside, on every side of the room alike. On a wall that makes no difference (the
/// point is 0 from the wall), but in a doorway, where the wall is left out, the point is open floor with the clearance
/// the doorway gives it. Parity alone would put points on some sides inside and on others outside.
private func geometricClearance(at point: Vec2, outline: Polygon, walls: [Segment], boxes: ObstacleIndex) -> Double {
    guard isInsideOrOn(point, outline) else { return 0 }
    var nearest = Double.infinity
    for wall in walls {
        nearest = min(nearest, wall.distance(to: point))
    }
    return boxes.nearest(to: point, within: nearest)
}

/// Whether `point` lies inside `outline` or on its boundary (within 1e-9).
private func isInsideOrOn(_ point: Vec2, _ outline: Polygon) -> Bool {
    var inside = false
    let vertices = outline.vertices
    var previous = vertices[vertices.count - 1]
    for vertex in vertices {
        if (vertex.z > point.z) != (previous.z > point.z)
            && point.x < vertex.x + (point.z - vertex.z) / (previous.z - vertex.z) * (previous.x - vertex.x)
        {
            inside.toggle()
        }
        previous = vertex
    }
    if inside { return true }
    previous = vertices[vertices.count - 1]
    for vertex in vertices {
        if Segment(a: previous, b: vertex).distance(to: point) <= 1e-9 { return true }
        previous = vertex
    }
    return false
}

/// Obstacles bucketed on a 0.5 m grid, so a clearance query looks only at obstacles near the point.
private struct ObstacleIndex: Sendable {
    private let obstacles: [Obstacle]
    private let origin: Vec2
    private let bucketSize = 0.5
    private let columns: Int
    private let rows: Int
    private let buckets: [[Int]]

    init(_ obstacles: [Obstacle]) {
        self.obstacles = obstacles
        let bounds = BoundingBox(enclosing: obstacles.flatMap { [$0.bounds.min, $0.bounds.max] })
        origin = bounds.min
        columns = max(1, Int((bounds.width / bucketSize).rounded(.up)) + 1)
        rows = max(1, Int((bounds.depth / bucketSize).rounded(.up)) + 1)
        var buckets = Array(repeating: [Int](), count: columns * rows)
        for (index, obstacle) in obstacles.enumerated() {
            let low = (
                Int((obstacle.bounds.min.x - origin.x) / bucketSize),
                Int((obstacle.bounds.min.z - origin.z) / bucketSize)
            )
            let high = (
                Int((obstacle.bounds.max.x - origin.x) / bucketSize),
                Int((obstacle.bounds.max.z - origin.z) / bucketSize)
            )
            for row in max(0, low.1)...min(rows - 1, high.1) {
                for column in max(0, low.0)...min(columns - 1, high.0) {
                    buckets[row * columns + column].append(index)
                }
            }
        }
        self.buckets = buckets
    }

    /// The distance from `point` to the nearest obstacle, or `limit` when none is nearer; 0 inside one.
    func nearest(to point: Vec2, within limit: Double) -> Double {
        guard !obstacles.isEmpty else { return limit.isFinite ? limit : 0 }
        var nearest = limit
        let column = Int(((point.x - origin.x) / bucketSize).rounded(.down))
        let row = Int(((point.z - origin.z) / bucketSize).rounded(.down))
        func visit(_ nextColumn: Int, _ nextRow: Int) -> Bool {
            guard nextRow >= 0, nextRow < rows, nextColumn >= 0, nextColumn < columns else { return false }
            // An obstacle in several buckets is checked again, but its bounds reject it cheaply.
            for index in buckets[nextRow * columns + nextColumn] {
                let obstacle = obstacles[index]
                guard distance(from: point, to: obstacle.bounds) < nearest else { continue }
                if obstacle.shape.contains(point) { return true }
                for edge in obstacle.edges {
                    nearest = min(nearest, edge.distance(to: point))
                }
            }
            return false
        }
        // The ring that reaches the bucket farthest from the point's own bucket, which may lie outside the grid when
        // the point is outside the obstacles' bounding box; past it every bucket has been visited.
        let lastRing = max(column, columns - 1 - column, row, rows - 1 - row)
        var ring = 0
        while ring <= lastRing {
            // Every bucket in this ring is at least (ring - 1) buckets from the point.
            if Double(ring - 1) * bucketSize >= nearest { break }
            if ring == 0 {
                if visit(column, row) { return 0 }
            } else {
                for offset in -ring...ring {
                    if visit(column + offset, row - ring) || visit(column + offset, row + ring) { return 0 }
                }
                for offset in (-ring + 1)...(ring - 1) {
                    if visit(column - ring, row + offset) || visit(column + ring, row + offset) { return 0 }
                }
            }
            ring += 1
        }
        return nearest.isFinite ? nearest : 0
    }
}

/// Corner and edge clearances, filled in as searches need them.
private struct CapStorage {
    var corners: [Double?]
    var vertical: [Double?]
    var horizontal: [Double?]
}

/// The cache behind `ClearanceField`'s crossings. A search works on a snapshot and merges it back, taking the lock only
/// for those two moments.
private final class CapCache: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: CapStorage

    init(columns: Int, rows: Int) {
        storage = CapStorage(
            corners: Array(repeating: nil, count: (columns + 1) * (rows + 1)),
            vertical: Array(repeating: nil, count: (columns + 1) * rows),
            horizontal: Array(repeating: nil, count: columns * (rows + 1)))
    }

    func snapshot() -> CapStorage {
        lock.withLock { storage }
    }

    /// Adds the crossings a search computed.
    func merge(_ added: [CapLookup.Key: Double]) {
        guard !added.isEmpty else { return }
        lock.withLock {
            for (key, value) in added {
                switch key.kind {
                case .corner: storage.corners[key.index] = value
                case .vertical: storage.vertical[key.index] = value
                case .horizontal: storage.horizontal[key.index] = value
                }
            }
        }
    }
}

/// One search's view of the crossings: the shared values as of its start, and what it has computed since.
private struct CapLookup {
    enum Kind: Hashable {
        case corner
        case vertical
        case horizontal
    }

    struct Key: Hashable {
        var kind: Kind
        var index: Int
    }

    let shared: CapStorage
    var added: [Key: Double] = [:]

    func value(_ kind: Kind, _ index: Int) -> Double? {
        let stored: Double?
        switch kind {
        case .corner: stored = shared.corners[index]
        case .vertical: stored = shared.vertical[index]
        case .horizontal: stored = shared.horizontal[index]
        }
        return stored ?? added[Key(kind: kind, index: index)]
    }

    mutating func set(_ kind: Kind, _ index: Int, _ value: Double) {
        added[Key(kind: kind, index: index)] = value
    }
}

/// A position along one grid axis, in cells from the origin, rounded down to the cell holding it. A position within
/// 1e-9 of a cell boundary belongs to the cell above it, so a point on a boundary lands in the same cell wherever the
/// room sits in the frame: rounding noise in coordinates up to 1000 m is about 1e-12 of a cell.
private func cellCoordinate(_ cells: Double) -> Int {
    Int((cells + 1e-9).rounded(.down))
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
