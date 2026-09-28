import Foundation

/// A square-cell grid over a room's floor, marking which cells a person could stand in.
///
/// A cell starts free when its center is inside the outline. `block(_:)` is conservative: it blocks every cell whose
/// square overlaps the shape's interior, so any obstacle, however thin, blocks at least the cells it overlaps.
/// Everything outside the grid counts as blocked.
///
/// Accuracy: every measurement is good to about ± one cell (5 cm by default). An obstacle can claim up to one cell
/// more than it covers on each side, the outline can lose or gain half a cell at each wall, and clearances are measured
/// between cell centers and cell edges. A gap between two obstacles therefore reads between its true width and one
/// cell less, never more, so a rule that asks for a clear width errs toward failing. Thresholds that sit within a cell
/// of a measured width are not reliable at this resolution.
public struct OccupancyGrid: Sendable {
    /// The corner of cell (0, 0) with the smallest x and z.
    public let origin: Vec2
    public let cellSize: Double
    public let columns: Int
    public let rows: Int
    private var blocked: [Bool]

    /// A grid over `outline`'s bounding box. `cellSize` must be positive and finite.
    public init(outline: Polygon, cellSize: Double = 0.05) {
        precondition(cellSize > 0 && cellSize.isFinite, "OccupancyGrid cell size must be positive, not \(cellSize).")
        let bounds = outline.boundingBox
        self.origin = bounds.min
        self.cellSize = cellSize
        self.columns = max(1, Int((bounds.width / cellSize - 1e-9).rounded(.up)))
        self.rows = max(1, Int((bounds.depth / cellSize - 1e-9).rounded(.up)))
        self.blocked = Array(repeating: true, count: columns * rows)
        for row in 0..<rows {
            for column in 0..<columns where outline.contains(center(column: column, row: row)) {
                blocked[row * columns + column] = false
            }
        }
    }

    private init(copying grid: OccupancyGrid, blocked: [Bool]) {
        self.origin = grid.origin
        self.cellSize = grid.cellSize
        self.columns = grid.columns
        self.rows = grid.rows
        self.blocked = blocked
    }

    /// Blocks every cell whose square overlaps the interior of `shape`. A shape that only touches a cell's edge does
    /// not block it.
    public mutating func block(_ shape: ConvexShape) {
        let bounds = shape.boundingBox
        let low = cell(containing: bounds.min, clamped: true)
        let high = cell(containing: bounds.max, clamped: true)
        guard let low, let high else { return }
        for row in low.row...high.row {
            for column in low.column...high.column {
                let index = row * columns + column
                // A cell whose center is inside overlaps the shape; only the cells along its edges need the full test.
                if blocked[index] || shape.contains(center(column: column, row: row))
                    || shape.overlaps(square(column: column, row: row))
                {
                    blocked[index] = true
                }
            }
        }
    }

    /// A grid where a cell stays free only when the nearest blocked cell's edge is at least `radius` away from the
    /// cell's center. Eroding by half a path's width leaves the cells the path's centerline can use.
    public func eroded(by radius: Double) -> OccupancyGrid {
        eroded(byEach: [radius])[0]
    }

    /// `eroded(by:)` for each radius, measuring the clearances once.
    public func eroded(byEach radii: [Double]) -> [OccupancyGrid] {
        let clearance = clearances()
        return radii.map { radius in OccupancyGrid(copying: self, blocked: clearance.map { $0 < radius - 1e-9 }) }
    }

    public func isFree(_ point: Vec2) -> Bool {
        guard let cell = cell(containing: point, clamped: false) else { return false }
        return !blocked[cell.row * columns + cell.column]
    }

    /// Every free cell connected (through shared edges) to the cell at `point`. When that cell is blocked, the fill
    /// starts from each free cell among its eight neighbors instead.
    public func reachable(from point: Vec2) -> ReachableSet {
        ReachableSet(grid: self, cells: flood(from: seeds(at: point), within: nil).visited)
    }

    /// Every free cell connected to any of `points` (each seeded as in `reachable(from:)`) without leaving `shape`: the
    /// fill starts only from seed cells whose centers lie in `shape` and moves only through such cells.
    public func reachable(from points: [Vec2], within shape: ConvexShape) -> ReachableSet {
        let seeds = points.flatMap { seeds(at: $0) }
        return ReachableSet(grid: self, cells: flood(from: seeds, within: shape).visited)
    }

    /// A shortest route through free cells (sharing edges) from the cell at `start` to the cell at `end`, straightened
    /// into the fewest runs whose straight lines stay on free cells, as the cell centers where it turns, from start to
    /// end. `nil` when no route exists. Both ends are seeded as in `reachable(from:)`.
    public func path(from start: Vec2, to end: Vec2) -> [Vec2]? {
        let targets = Set(seeds(at: end))
        guard !targets.isEmpty else { return nil }
        let fill = flood(from: seeds(at: start), within: nil, stoppingAt: targets)
        guard var index = fill.found else { return nil }
        var cells = [index]
        while fill.parents[index] != index {
            let parent = fill.parents[index]
            cells.append(parent)
            index = parent
        }
        let centers = cells.reversed().map { center(column: $0 % columns, row: $0 / columns) }
        // Pull the route straight: from each corner, jump to the farthest later cell in plain sight.
        var corners = [centers[0]]
        var current = 0
        while current < centers.count - 1 {
            var next = current + 1
            for candidate in stride(from: centers.count - 1, to: current + 1, by: -1)
            where isClear(from: centers[current], to: centers[candidate]) {
                next = candidate
                break
            }
            corners.append(centers[next])
            current = next
        }
        return corners
    }

    /// Whether every cell the straight line between two points passes through is free, sampled every half cell.
    private func isClear(from start: Vec2, to end: Vec2) -> Bool {
        let steps = max(1, Int((start.distance(to: end) / (cellSize / 2)).rounded(.up)))
        return (0...steps).allSatisfy { isFree(start + (end - start) * (Double($0) / Double(steps))) }
    }

    /// A breadth-first fill through free cells sharing edges, optionally kept inside `shape` and stopped at the first
    /// cell in `targets`. `parents` holds, for each visited cell, the cell it was reached from (a seed holds itself).
    private func flood(
        from seeds: [Int],
        within shape: ConvexShape?,
        stoppingAt targets: Set<Int> = []
    ) -> (visited: [Bool], parents: [Int], found: Int?) {
        func allowed(_ index: Int) -> Bool {
            guard let shape else { return true }
            return shape.contains(center(column: index % columns, row: index / columns))
        }
        var visited = Array(repeating: false, count: blocked.count)
        var parents = Array(repeating: -1, count: blocked.count)
        var queue: [Int] = []
        for index in seeds where !blocked[index] && !visited[index] && allowed(index) {
            visited[index] = true
            parents[index] = index
            queue.append(index)
        }
        var head = 0
        while head < queue.count {
            let index = queue[head]
            head += 1
            if !targets.isEmpty && targets.contains(index) { return (visited, parents, index) }
            let row = index / columns
            let column = index % columns
            func visit(_ next: Int) {
                if !blocked[next] && !visited[next] && allowed(next) {
                    visited[next] = true
                    parents[next] = index
                    queue.append(next)
                }
            }
            if column > 0 { visit(index - 1) }
            if column < columns - 1 { visit(index + 1) }
            if row > 0 { visit(index - columns) }
            if row < rows - 1 { visit(index + columns) }
        }
        return (visited, parents, nil)
    }

    /// The largest candidate width for which a path of that width connects the two points, or `nil` when none does.
    public func widestPath(from start: Vec2, to end: Vec2, candidates: [Double]) -> Double? {
        let clearance = clearances()
        for width in candidates.sorted(by: >) {
            let eroded = OccupancyGrid(copying: self, blocked: clearance.map { $0 < width / 2 - 1e-9 })
            if eroded.reachable(from: start).contains(end) {
                return width
            }
        }
        return nil
    }

    /// The largest disc centered on a free cell that stays clear of every blocked cell, or a zero disc at `origin`
    /// when no cell is free.
    public func largestEmptyDisc() -> (center: Vec2, radius: Double) {
        let clearance = clearances()
        var bestIndex: Int?
        for index in clearance.indices where !blocked[index] {
            if bestIndex.map({ clearance[index] > clearance[$0] }) ?? true {
                bestIndex = index
            }
        }
        guard let bestIndex else { return (origin, 0) }
        return (center(column: bestIndex % columns, row: bestIndex / columns), clearance[bestIndex])
    }

    /// The center of the free cell nearest to `point` whose center is within `radius` of it, or `nil` when there is
    /// none. A free cell containing `point` is returned first.
    public func nearestFreeCell(to point: Vec2, within radius: Double) -> Vec2? {
        guard point.isFinite, radius >= 0 else { return nil }
        if isFree(point), let own = cell(containing: point, clamped: false) {
            return center(column: own.column, row: own.row)
        }
        let reach = Int((radius / cellSize).rounded(.up)) + 1
        let column = Int(((point.x - origin.x) / cellSize).rounded(.down))
        let row = Int(((point.z - origin.z) / cellSize).rounded(.down))
        var best: (center: Vec2, distance: Double)?
        for nextRow in stride(from: max(0, row - reach), through: min(rows - 1, row + reach), by: 1) {
            for nextColumn in stride(from: max(0, column - reach), through: min(columns - 1, column + reach), by: 1)
            where !blocked[nextRow * columns + nextColumn] {
                let candidate = center(column: nextColumn, row: nextRow)
                let distance = candidate.distance(to: point)
                if distance <= radius + 1e-9 && distance < (best?.distance ?? .infinity) {
                    best = (candidate, distance)
                }
            }
        }
        return best?.center
    }

    // MARK: - Cells

    func center(column: Int, row: Int) -> Vec2 {
        Vec2(x: origin.x + (Double(column) + 0.5) * cellSize, z: origin.z + (Double(row) + 0.5) * cellSize)
    }

    private func square(column: Int, row: Int) -> ConvexShape {
        let low = Vec2(x: origin.x + Double(column) * cellSize, z: origin.z + Double(row) * cellSize)
        return ConvexShape(vertices: [
            low, Vec2(x: low.x, z: low.z + cellSize), Vec2(x: low.x + cellSize, z: low.z + cellSize),
            Vec2(x: low.x + cellSize, z: low.z),
        ])
    }

    private func cell(containing point: Vec2, clamped: Bool) -> (column: Int, row: Int)? {
        guard point.isFinite else { return nil }
        var column = Int(((point.x - origin.x) / cellSize).rounded(.down))
        var row = Int(((point.z - origin.z) / cellSize).rounded(.down))
        if clamped {
            column = min(max(column, 0), columns - 1)
            row = min(max(row, 0), rows - 1)
        } else if column < 0 || column >= columns || row < 0 || row >= rows {
            return nil
        }
        return (column, row)
    }

    /// The index and center of every cell whose center lies inside `shape`, row by row.
    fileprivate func cellCenters(inside shape: ConvexShape) -> [(index: Int, center: Vec2)] {
        let bounds = shape.boundingBox
        guard let low = cell(containing: bounds.min, clamped: true),
            let high = cell(containing: bounds.max, clamped: true)
        else { return [] }
        var result: [(index: Int, center: Vec2)] = []
        for row in low.row...high.row {
            for column in low.column...high.column {
                let point = center(column: column, row: row)
                if shape.contains(point) { result.append((row * columns + column, point)) }
            }
        }
        return result
    }

    /// Where a flood fill from `point` starts: the point's own cell when it is free, otherwise its free neighbors.
    fileprivate func seeds(at point: Vec2) -> [Int] {
        let block = neighborhood(of: point)
        if let own = cell(containing: point, clamped: false) {
            let index = own.row * columns + own.column
            if !blocked[index] { return [index] }
        }
        return block.filter { !blocked[$0] }
    }

    /// The indices of in-grid cells within one cell (the 3 × 3 block) of `point`, its own cell first.
    private func neighborhood(of point: Vec2) -> [Int] {
        guard point.isFinite else { return [] }
        let column = Int(((point.x - origin.x) / cellSize).rounded(.down))
        let row = Int(((point.z - origin.z) / cellSize).rounded(.down))
        var result: [Int] = []
        for (deltaColumn, deltaRow) in [(0, 0), (-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (1, -1), (-1, 1), (1, 1)] {
            let nextColumn = column + deltaColumn
            let nextRow = row + deltaRow
            if nextColumn >= 0 && nextColumn < columns && nextRow >= 0 && nextRow < rows {
                result.append(nextRow * columns + nextColumn)
            }
        }
        return result
    }

    /// For each cell, the distance in meters from its center to the nearest edge of a blocked cell (cells outside the
    /// grid included). Blocked cells get a negative value.
    private func clearances() -> [Double] {
        // Exact squared Euclidean distance transform (Felzenszwalb and Huttenlocher) over the grid padded by a ring of
        // blocked cells, measured between cell centers.
        let paddedColumns = columns + 2
        let paddedRows = rows + 2
        let infinity = Double(paddedColumns * paddedColumns + paddedRows * paddedRows)
        var field = Array(repeating: 0.0, count: paddedColumns * paddedRows)
        for row in 0..<rows {
            for column in 0..<columns where !blocked[row * columns + column] {
                field[(row + 1) * paddedColumns + column + 1] = infinity
            }
        }
        for row in 0..<paddedRows {
            let start = row * paddedColumns
            let transformed = distanceTransform(Array(field[start..<start + paddedColumns]))
            field.replaceSubrange(start..<start + paddedColumns, with: transformed)
        }
        for column in 0..<paddedColumns {
            let line = (0..<paddedRows).map { field[$0 * paddedColumns + column] }
            for (row, value) in distanceTransform(line).enumerated() {
                field[row * paddedColumns + column] = value
            }
        }
        var clearance = Array(repeating: 0.0, count: blocked.count)
        for row in 0..<rows {
            for column in 0..<columns {
                let index = row * columns + column
                clearance[index] =
                    blocked[index]
                    ? -cellSize / 2
                    : field[(row + 1) * paddedColumns + column + 1].squareRoot() * cellSize - cellSize / 2
            }
        }
        return clearance
    }
}

/// The one-dimensional squared distance transform of a sampled function: the lower envelope of the parabolas
/// rooted at each sample (Felzenszwalb and Huttenlocher, 2012).
private func distanceTransform(_ values: [Double]) -> [Double] {
    let count = values.count
    guard count > 1 else { return values }
    func intersection(_ position: Int, _ vertex: Int) -> Double {
        ((values[position] + Double(position * position)) - (values[vertex] + Double(vertex * vertex)))
            / Double(2 * position - 2 * vertex)
    }
    var vertices = Array(repeating: 0, count: count)
    var boundaries = Array(repeating: 0.0, count: count + 1)
    var hull = 0
    boundaries[0] = -.infinity
    boundaries[1] = .infinity
    for position in 1..<count {
        var crossing = intersection(position, vertices[hull])
        while crossing <= boundaries[hull] {
            hull -= 1
            crossing = intersection(position, vertices[hull])
        }
        hull += 1
        vertices[hull] = position
        boundaries[hull] = crossing
        boundaries[hull + 1] = .infinity
    }
    var result = Array(repeating: 0.0, count: count)
    hull = 0
    for position in 0..<count {
        while boundaries[hull + 1] < Double(position) {
            hull += 1
        }
        let vertex = vertices[hull]
        result[position] = Double((position - vertex) * (position - vertex)) + values[vertex]
    }
    return result
}

/// The cells a flood fill reached.
public struct ReachableSet: Sendable {
    private let grid: OccupancyGrid
    private let cells: [Bool]

    fileprivate init(grid: OccupancyGrid, cells: [Bool]) {
        self.grid = grid
        self.cells = cells
    }

    /// Whether the cell at `point` was reached, or, when that cell is blocked, any of its free neighbors.
    public func contains(_ point: Vec2) -> Bool {
        grid.seeds(at: point).contains { cells[$0] }
    }

    public var isEmpty: Bool {
        !cells.contains(true)
    }

    /// The centers of the reached cells whose centers lie inside `shape`, row by row.
    public func points(inside shape: ConvexShape) -> [Vec2] {
        grid.cellCenters(inside: shape).filter { cells[$0.index] }.map(\.center)
    }
}
