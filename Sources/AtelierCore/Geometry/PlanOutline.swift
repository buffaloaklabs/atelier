import Foundation

/// A piece's silhouette seen from above, traced from its model's triangles projected onto the floor (decision 422).
///
/// The triangles are drawn on a grid laid exactly over their bounds, at most `gridCells` cells on the longer side: a
/// cell is filled when its center lies in a projected triangle, and a triangle narrower than a cell has its edges drawn
/// too, so a face seen edge-on (a thin leg, a vertical panel) still marks its line. Near parts are joined by a closing of `closingCells` cells (grown,
/// then shrunk), the largest part is kept, its holes are filled, and two cells that touch only at a corner are joined,
/// so the boundary is one simple ring. The ring runs along cell edges, so it never leaves the bounds; it is simplified
/// by Douglas–Peucker, the tolerance growing until it has at most `maximumVertices` vertices and stays simple, and it
/// is returned counterclockwise as seen from above (a negative shoelace sum, `Polygon`). A convex hull would hide an
/// L-shaped sofa's inside corner; a union of the projected triangles themselves would cost far more than a grid for a
/// photogrammetry mesh of tens of thousands of triangles, for a shape drawn a few hundred points across.
public enum PlanOutline {
    /// The grid's cells along the longer side of the bounds: 160, about 6 mm for a 1 m chair.
    public static let gridCells = 160
    /// The closing's radius in cells, which joins parts closer than about twice this: 2 cells.
    public static let closingCells = 2

    /// The outline of `triangles` (each three points in meters, x and z), at most `maximumVertices` vertices; `nil`
    /// when there is nothing to outline (no triangles, or bounds with no width or depth).
    public static func trace(
        triangles: [(Vec2, Vec2, Vec2)], maximumVertices: Int = Piece.maximumOutlineVertices
    ) -> [Vec2]? {
        let points = triangles.flatMap { [$0.0, $0.1, $0.2] }.filter(\.isFinite)
        guard !points.isEmpty else { return nil }
        let low = Vec2(x: points.map(\.x).min()!, z: points.map(\.z).min()!)
        let high = Vec2(x: points.map(\.x).max()!, z: points.map(\.z).max()!)
        let extent = high - low
        guard extent.x > 1e-6, extent.z > 1e-6 else { return nil }
        let longer = max(extent.x, extent.z)
        let columns = max(4, Int((Double(gridCells) * extent.x / longer).rounded()))
        let rows = max(4, Int((Double(gridCells) * extent.z / longer).rounded()))
        var grid = Grid(columns: columns, rows: rows)
        let cellWidth = extent.x / Double(columns)
        let cellDepth = extent.z / Double(rows)
        func cell(_ point: Vec2) -> (Double, Double) {
            ((point.x - low.x) / cellWidth, (point.z - low.z) / cellDepth)
        }
        for triangle in triangles {
            let corners = [triangle.0, triangle.1, triangle.2]
            guard corners.allSatisfy(\.isFinite) else { continue }
            grid.fill(triangle: corners.map(cell))
        }
        grid.close(radius: closingCells)
        grid.keepLargestPart()
        grid.makeSimple()
        guard let ring = grid.boundary() else { return nil }
        let meters = ring.map { Vec2(x: low.x + Double($0.0) * cellWidth, z: low.z + Double($0.1) * cellDepth) }
        let cellSize = min(cellWidth, cellDepth)
        guard let simplified = simplify(meters, maximumVertices: maximumVertices, startingTolerance: cellSize * 0.75)
        else { return nil }
        return Polygon(vertices: simplified).normalized(collinearTolerance: 1e-9).vertices
    }

    /// `outline`, traced in a model's frame whose x–z bounds are `bounds`, moved and scaled as the export moves and
    /// scales the model onto an item (decision 312): the bounds' center to the origin, and the bounds onto `size`'s
    /// width and depth.
    public static func fitted(_ outline: [Vec2], from bounds: (min: Vec2, max: Vec2), to size: ItemSize) -> [Vec2] {
        let center = (bounds.min + bounds.max) * 0.5
        let width = bounds.max.x - bounds.min.x
        let depth = bounds.max.z - bounds.min.z
        let scaleX = width > 0 ? size.width / width : 1
        let scaleZ = depth > 0 ? size.depth / depth : 1
        return outline.map { Vec2(x: ($0.x - center.x) * scaleX, z: ($0.z - center.z) * scaleZ) }
    }

    /// `outline`, fitted to a piece of `old` size, stretched to a piece of `new` size, as the export stretches the
    /// model (decision 421).
    public static func rescaled(_ outline: [Vec2], from old: ItemSize, to new: ItemSize) -> [Vec2] {
        let scaleX = old.width > 0 ? new.width / old.width : 1
        let scaleZ = old.depth > 0 ? new.depth / old.depth : 1
        return outline.map { Vec2(x: $0.x * scaleX, z: $0.z * scaleZ) }
    }

    /// `outline` of a piece of `pieceSize` placed as `item` is: stretched to the item's width and depth, turned by its
    /// yaw and moved to its position, in room meters.
    public static func placed(_ outline: [Vec2], pieceSize: ItemSize, on item: PlacedItem) -> [Vec2] {
        rescaled(outline, from: pieceSize, to: item.size).map {
            item.position + $0.rotated(byDegrees: item.yawDegrees)
        }
    }

    // MARK: Simplifying

    /// The ring simplified by Douglas–Peucker, the tolerance growing by half each time until at most `maximumVertices`
    /// remain and the ring is simple; `nil` when no tolerance gives that.
    static func simplify(_ ring: [Vec2], maximumVertices: Int, startingTolerance: Double) -> [Vec2]? {
        guard ring.count >= 3 else { return nil }
        let polygon = Polygon(vertices: ring).normalized(collinearTolerance: 1e-9)
        var points = polygon.vertices
        guard points.count >= 3 else { return nil }
        if points.count <= maximumVertices, polygon.isSimple { return points }
        // Start from the vertex farthest from the first, so the ring splits into two open chains.
        let start = 0
        let far = points.indices.max {
            points[$0].distance(to: points[start]) < points[$1].distance(to: points[start])
        }!
        points = Array(points[start...]) + Array(points[..<start])
        var tolerance = max(startingTolerance, 1e-6)
        for _ in 0..<60 {
            let first = douglasPeucker(Array(points[0...far]), tolerance)
            let second = douglasPeucker(Array(points[far...]) + [points[0]], tolerance)
            let result = Array(first.dropLast()) + Array(second.dropLast())
            if result.count >= 3, result.count <= maximumVertices {
                let candidate = Polygon(vertices: result).normalized(collinearTolerance: 1e-9)
                if candidate.vertices.count >= 3, candidate.isSimple { return candidate.vertices }
            }
            tolerance *= 1.5
        }
        return nil
    }

    private static func douglasPeucker(_ chain: [Vec2], _ tolerance: Double) -> [Vec2] {
        guard chain.count > 2 else { return chain }
        var keep = [Bool](repeating: false, count: chain.count)
        keep[0] = true
        keep[chain.count - 1] = true
        var stack = [(0, chain.count - 1)]
        while let (first, last) = stack.popLast() {
            guard last > first + 1 else { continue }
            let segment = Segment(a: chain[first], b: chain[last])
            var farthest = first
            var distance = -1.0
            for index in (first + 1)..<last {
                let d = segment.distance(to: chain[index])
                if d > distance {
                    distance = d
                    farthest = index
                }
            }
            if distance > tolerance {
                keep[farthest] = true
                stack.append((first, farthest))
                stack.append((farthest, last))
            }
        }
        return chain.indices.filter { keep[$0] }.map { chain[$0] }
    }

    // MARK: The grid

    /// Filled cells, `columns` by `rows`, cell (c, r) spanning [c, c + 1] × [r, r + 1] in grid units.
    struct Grid {
        let columns: Int
        let rows: Int
        var cells: [Bool]

        init(columns: Int, rows: Int) {
            self.columns = columns
            self.rows = rows
            cells = [Bool](repeating: false, count: columns * rows)
        }

        subscript(column: Int, row: Int) -> Bool {
            get {
                guard column >= 0, column < columns, row >= 0, row < rows else { return false }
                return cells[row * columns + column]
            }
            set {
                guard column >= 0, column < columns, row >= 0, row < rows else { return }
                cells[row * columns + column] = newValue
            }
        }

        var count: Int { cells.reduce(0) { $0 + ($1 ? 1 : 0) } }

        /// Fills the cells whose centers lie in the triangle, and every cell its edges pass through.
        mutating func fill(triangle: [(Double, Double)]) {
            let xs = triangle.map(\.0)
            let zs = triangle.map(\.1)
            let firstColumn = max(0, Int(floor(xs.min()! - 0.5)))
            let lastColumn = min(columns - 1, Int(ceil(xs.max()! - 0.5)))
            let firstRow = max(0, Int(floor(zs.min()! - 0.5)))
            let lastRow = min(rows - 1, Int(ceil(zs.max()! - 0.5)))
            let (a, b, c) = (triangle[0], triangle[1], triangle[2])
            func side(_ p: (Double, Double), _ q: (Double, Double), _ r: (Double, Double)) -> Double {
                (q.0 - p.0) * (r.1 - p.1) - (q.1 - p.1) * (r.0 - p.0)
            }
            if firstColumn <= lastColumn, firstRow <= lastRow, abs(side(a, b, c)) > 1e-12 {
                for row in firstRow...lastRow {
                    for column in firstColumn...lastColumn {
                        let center = (Double(column) + 0.5, Double(row) + 0.5)
                        let d1 = side(a, b, center)
                        let d2 = side(b, c, center)
                        let d3 = side(c, a, center)
                        let negative = d1 < 0 || d2 < 0 || d3 < 0
                        let positive = d1 > 0 || d2 > 0 || d3 > 0
                        if !(negative && positive) { self[column, row] = true }
                    }
                }
            }
            // A triangle narrower than a cell (a face seen edge-on, a thin leg) may hold no cell's center, so its edges
            // are drawn instead; a wider one's edges are not, since an edge on a cell's border would mark the cell
            // beyond it.
            let longest = [(a, b), (b, c), (c, a)].map { hypot($0.1.0 - $0.0.0, $0.1.1 - $0.0.1) }.max() ?? 0
            let width = longest > 0 ? abs(side(a, b, c)) / longest : 0
            if width < 1 {
                for (p, q) in [(a, b), (b, c), (c, a)] { fill(edgeFrom: p, to: q) }
            }
        }

        /// Marks every cell a segment passes through, sampled at a quarter cell.
        mutating func fill(edgeFrom p: (Double, Double), to q: (Double, Double)) {
            let length = max(abs(q.0 - p.0), abs(q.1 - p.1))
            let steps = max(1, Int(ceil(length * 4)))
            for step in 0...steps {
                let t = Double(step) / Double(steps)
                let x = p.0 + (q.0 - p.0) * t
                let z = p.1 + (q.1 - p.1) * t
                self[min(columns - 1, Int(x)), min(rows - 1, Int(z))] = true
            }
        }

        /// Grows the filled cells by `radius` (a square), then shrinks them by as much, joining parts closer than about
        /// twice the radius. Cells beyond the grid are left out while shrinking, so a part at the grid's edge keeps it.
        mutating func close(radius: Int) {
            guard radius > 0 else { return }
            let grown = morphed(radius: radius, keep: true)
            self = grown.morphed(radius: radius, keep: false)
        }

        /// Dilation (`keep` true: a cell is filled when any cell within `radius` is) or erosion (`keep` false: a cell
        /// stays filled when every cell within `radius` inside the grid is), one axis at a time.
        private func morphed(radius: Int, keep: Bool) -> Grid {
            var horizontal = Grid(columns: columns, rows: rows)
            for row in 0..<rows {
                for column in 0..<columns {
                    var value = !keep
                    for offset in -radius...radius {
                        let other = column + offset
                        guard other >= 0, other < columns else { continue }
                        if keep ? self[other, row] : !self[other, row] {
                            value = keep
                            break
                        }
                    }
                    horizontal[column, row] = value
                }
            }
            var result = Grid(columns: columns, rows: rows)
            for row in 0..<rows {
                for column in 0..<columns {
                    var value = !keep
                    for offset in -radius...radius {
                        let other = row + offset
                        guard other >= 0, other < rows else { continue }
                        if keep ? horizontal[column, other] : !horizontal[column, other] {
                            value = keep
                            break
                        }
                    }
                    result[column, row] = value
                }
            }
            return result
        }

        /// Keeps the largest part of cells joined along their sides.
        mutating func keepLargestPart() {
            var label = [Int](repeating: 0, count: cells.count)
            var sizes: [Int] = [0]
            for start in cells.indices where cells[start] && label[start] == 0 {
                let id = sizes.count
                var size = 0
                var stack = [start]
                label[start] = id
                while let index = stack.popLast() {
                    size += 1
                    let column = index % columns
                    let row = index / columns
                    for (dc, dr) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                        let c = column + dc
                        let r = row + dr
                        guard c >= 0, c < columns, r >= 0, r < rows else { continue }
                        let next = r * columns + c
                        if cells[next], label[next] == 0 {
                            label[next] = id
                            stack.append(next)
                        }
                    }
                }
                sizes.append(size)
            }
            guard sizes.count > 1 else { return }
            let largest = sizes.indices.dropFirst().max { sizes[$0] < sizes[$1] }!
            for index in cells.indices { cells[index] = label[index] == largest }
        }

        /// Fills holes and joins cells that touch only at a corner, until neither is left, so the boundary is one
        /// simple ring.
        mutating func makeSimple() {
            var changed = true
            while changed {
                changed = fillHoles()
                for row in 0..<(rows - 1) {
                    for column in 0..<(columns - 1) {
                        let a = self[column, row]
                        let b = self[column + 1, row]
                        let c = self[column, row + 1]
                        let d = self[column + 1, row + 1]
                        if a && d && !b && !c {
                            self[column + 1, row] = true
                            changed = true
                        } else if b && c && !a && !d {
                            self[column, row] = true
                            changed = true
                        }
                    }
                }
            }
        }

        /// Fills every empty cell not reachable along sides from outside the grid; whether any was filled.
        private mutating func fillHoles() -> Bool {
            var outside = [Bool](repeating: false, count: cells.count)
            var stack: [Int] = []
            for column in 0..<columns {
                for row in [0, rows - 1] where !self[column, row] { stack.append(row * columns + column) }
            }
            for row in 0..<rows {
                for column in [0, columns - 1] where !self[column, row] { stack.append(row * columns + column) }
            }
            while let index = stack.popLast() {
                guard !outside[index] else { continue }
                outside[index] = true
                let column = index % columns
                let row = index / columns
                for (dc, dr) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                    let c = column + dc
                    let r = row + dr
                    guard c >= 0, c < columns, r >= 0, r < rows else { continue }
                    let next = r * columns + c
                    if !cells[next], !outside[next] { stack.append(next) }
                }
            }
            var filled = false
            for index in cells.indices where !cells[index] && !outside[index] {
                cells[index] = true
                filled = true
            }
            return filled
        }

        /// The boundary of the filled cells as one ring of grid corners, `nil` when there is none or it is not one
        /// ring.
        func boundary() -> [(Int, Int)]? {
            // Directed edges with the filled cell on one fixed side; each corner then has one edge leaving it.
            var next: [Int: (Int, Int)] = [:]
            func key(_ c: Int, _ r: Int) -> Int { r * (columns + 1) + c }
            var start: (Int, Int)?
            for row in 0..<rows {
                for column in 0..<columns where self[column, row] {
                    if !self[column, row - 1] { next[key(column, row)] = (column + 1, row) }
                    if !self[column + 1, row] { next[key(column + 1, row)] = (column + 1, row + 1) }
                    if !self[column, row + 1] { next[key(column + 1, row + 1)] = (column, row + 1) }
                    if !self[column - 1, row] { next[key(column, row + 1)] = (column, row) }
                    if start == nil { start = (column, row) }
                }
            }
            guard let start else { return nil }
            var ring: [(Int, Int)] = [start]
            var current = start
            while true {
                guard let following = next[key(current.0, current.1)] else { return nil }
                if following == start { break }
                ring.append(following)
                current = following
                if ring.count > next.count { return nil }
            }
            return ring.count == next.count ? ring : nil
        }
    }
}

/// A piece's plan outline with the size it is fitted to, which the blueprint plan stretches to an item's size and
/// places by its pose (decision 426).
public struct PieceOutline: Sendable, Equatable {
    public var vertices: [Vec2]
    public var size: ItemSize

    public init(vertices: [Vec2], size: ItemSize) {
        self.vertices = vertices
        self.size = size
    }

    /// The piece's outline; `nil` when it has none.
    public init?(piece: Piece) {
        guard let outline = piece.planOutline else { return nil }
        self.init(vertices: outline, size: piece.size)
    }
}
