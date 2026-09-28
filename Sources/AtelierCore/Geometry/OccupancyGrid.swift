import Foundation

/// A square-cell grid over a room's floor, marking which cells a person could stand in.
///
/// A cell is judged by its center: it starts free when its center is inside the outline, and `block(_:)` blocks every
/// cell whose center is inside the shape. Everything outside the grid counts as blocked.
public struct OccupancyGrid: Sendable {
    /// The corner of cell (0, 0) with the smallest x and z.
    public let origin: Vec2
    public let cellSize: Double
    public let columns: Int
    public let rows: Int
    private var blocked: [Bool]

    public init(outline: Polygon, cellSize: Double = 0.05) {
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

    /// Blocks every cell whose center lies inside `shape` (boundary included).
    public mutating func block(_ shape: ConvexShape) {
        let bounds = shape.boundingBox
        let low = cell(containing: bounds.min, clamped: true)
        let high = cell(containing: bounds.max, clamped: true)
        guard let low, let high else { return }
        for row in low.row...high.row {
            for column in low.column...high.column where shape.contains(center(column: column, row: row)) {
                blocked[row * columns + column] = true
            }
        }
    }

    /// A grid where a cell stays free only when the nearest blocked cell's edge is at least `radius` away from the
    /// cell's center. Eroding by half a path's width leaves the cells the path's centerline can use.
    public func eroded(by radius: Double) -> OccupancyGrid {
        let clearance = clearances()
        return OccupancyGrid(copying: self, blocked: clearance.map { $0 < radius - 1e-9 })
    }

    public func isFree(_ point: Vec2) -> Bool {
        guard let cell = cell(containing: point, clamped: false) else { return false }
        return !blocked[cell.row * columns + cell.column]
    }

    /// Every free cell connected (through shared edges) to the free cell at `point`, or to a free cell within one
    /// cell of it when the point's own cell is blocked.
    public func reachable(from point: Vec2) -> ReachableSet {
        var visited = Array(repeating: false, count: blocked.count)
        var queue = neighborhood(of: point).filter { !blocked[$0] }
        for index in queue { visited[index] = true }
        var head = 0
        while head < queue.count {
            let index = queue[head]
            head += 1
            let row = index / columns
            let column = index % columns
            for (nextColumn, nextRow) in [(column - 1, row), (column + 1, row), (column, row - 1), (column, row + 1)]
            where nextColumn >= 0 && nextColumn < columns && nextRow >= 0 && nextRow < rows {
                let next = nextRow * columns + nextColumn
                if !blocked[next] && !visited[next] {
                    visited[next] = true
                    queue.append(next)
                }
            }
        }
        return ReachableSet(grid: self, cells: visited)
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

    // MARK: - Cells

    func center(column: Int, row: Int) -> Vec2 {
        Vec2(x: origin.x + (Double(column) + 0.5) * cellSize, z: origin.z + (Double(row) + 0.5) * cellSize)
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

    /// The indices of in-grid cells within one cell (the 3 × 3 block) of `point`, its own cell first.
    fileprivate func neighborhood(of point: Vec2) -> [Int] {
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

    /// Whether any cell within one cell of `point` was reached.
    public func contains(_ point: Vec2) -> Bool {
        grid.neighborhood(of: point).contains { cells[$0] }
    }

    public var isEmpty: Bool {
        !cells.contains(true)
    }
}
