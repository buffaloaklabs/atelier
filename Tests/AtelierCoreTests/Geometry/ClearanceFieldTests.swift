import Testing

@testable import AtelierCore

struct ClearanceFieldTests {
    private func box(_ minX: Double, _ minZ: Double, _ maxX: Double, _ maxZ: Double) -> ConvexShape {
        OrientedBox(
            center: Vec2(x: (minX + maxX) / 2, z: (minZ + maxZ) / 2), width: maxX - minX, depth: maxZ - minZ,
            yawDegrees: 0
        ).shape
    }

    /// A 4 × 4 room split across the middle by a 0.1 m wall with a gap from x = `left` to `left + width`.
    private func splitRoom(left: Double = 1.65, width: Double = 0.70) -> ClearanceField {
        ClearanceField(
            outline: rectangle(width: 4, depth: 4),
            obstacles: [box(0, 1.95, left, 2.05), box(left + width, 1.95, 4, 2.05)])
    }

    private let above = Vec2(x: 2, z: 1)
    private let below = Vec2(x: 2, z: 3)

    @Test func gapConnectsAt61CentimetersButNot91() {
        let width = splitRoom().widestPath(from: above, to: below, snapRadius: 0)
        #expect(width >= 0.61 && width < 0.91)
        #expect(isClose(width, 0.70, within: 0.025))
    }

    @Test(arguments: [0.58, 0.60, 0.62, 0.68, 0.90, 0.925], [0.0, 0.01, 0.02, 0.03, 0.04])
    func corridorWidthIsMeasuredWithinHalfACell(trueWidth: Double, offset: Double) {
        let field = splitRoom(left: 1.5 + offset, width: trueWidth)
        let measured = field.widestPath(from: above, to: below, snapRadius: 0)
        #expect(abs(measured - trueWidth) <= 0.025, "measured \(measured)")
        if trueWidth >= 0.62 { #expect(measured >= 0.61) }
        if trueWidth <= 0.58 { #expect(measured < 0.61) }
    }

    @Test func diagonalCorridorIsMeasuredWithinHalfACell() {
        // Two long boxes turned 45° leave a diagonal corridor 0.70 m wide.
        let offset = 0.70 / 2 + 0.25
        let direction = Vec2(x: 1, z: 1).normalized
        let across = Vec2(x: 1, z: -1).normalized
        let center = Vec2(x: 2, z: 2)
        let walls = [1.0, -1.0].map { side in
            OrientedBox(center: center + across * (side * offset), width: 0.5, depth: 6, yawDegrees: 45).shape
        }
        let field = ClearanceField(outline: rectangle(width: 4, depth: 4), obstacles: walls)
        let measured = field.widestPath(
            from: center - direction * 1.2, to: center + direction * 1.2, snapRadius: 0)
        #expect(abs(measured - 0.70) <= 0.025, "measured \(measured)")
    }

    @Test func clearanceIsTheExactDistanceToTheNearestObstacle() {
        let field = ClearanceField(outline: rectangle(width: 4, depth: 3), obstacles: [box(3, 0, 4, 1)])
        #expect(isClose(field.clearance(at: Vec2(x: 0.26, z: 1.5)), 0.275, within: 1e-9))
        #expect(isClose(field.clearance(at: Vec2(x: 2.51, z: 1.51)), 0.5 * 2.squareRoot(), within: 0.04))
        #expect(field.clearance(at: Vec2(x: 3.5, z: 0.5)) == 0)
    }

    @Test func cellsOutsideTheOutlineHaveNoClearance() {
        let field = ClearanceField(outline: lShapedOutline, obstacles: [])
        #expect(field.clearance(at: Vec2(x: 5, z: 1)) == 0)
        #expect(field.clearance(at: Vec2(x: 5, z: 3)) > 0.5)
    }

    @Test func fullyEnclosedPocketIsUnreachable() {
        let ring = [
            box(2.45, 2.45, 3.55, 2.55), box(2.45, 3.45, 3.55, 3.55), box(2.45, 2.45, 2.55, 3.55),
            box(3.45, 2.45, 3.55, 3.55),
        ]
        let field = ClearanceField(outline: rectangle(width: 4, depth: 4), obstacles: ring)
        #expect(field.widestPath(from: Vec2(x: 0.5, z: 0.5), to: Vec2(x: 3, z: 3), snapRadius: 0) < 0.1)
        #expect(field.widestPath(from: Vec2(x: 0.5, z: 0.5), to: Vec2(x: 3.5, z: 0.5), snapRadius: 0) > 0.9)
    }

    @Test func largestEmptyDiscInAnEmptyRoomTouchesTheShortWalls() {
        let disc = ClearanceField(outline: rectangle(width: 4, depth: 3), obstacles: []).largestEmptyDisc()
        #expect(isClose(disc.radius, 1.5, within: 0.03))
        #expect(isClose(disc.center.z, 1.5, within: 0.03))
    }

    @Test func obstacleThinnerThanACellStillDisconnectsTheRoom() {
        // 3 cm wide, between the cell centers at x 2.025 and 2.075, running the full depth of the room.
        let field = ClearanceField(outline: rectangle(width: 4, depth: 4), obstacles: [box(2.03, 0, 2.06, 4)])
        let width = field.widestPath(from: Vec2(x: 1, z: 2), to: Vec2(x: 3, z: 2), snapRadius: 0)
        #expect(width < 0.15)
    }

    @Test func diagonalBarrierOneCellThickIsNotJumped() {
        let barrier = OrientedBox(center: Vec2(x: 1, z: 1), width: 0.02, depth: 3, yawDegrees: 45).shape
        let field = ClearanceField(outline: rectangle(width: 2, depth: 2), obstacles: [barrier])
        let width = field.widestPath(from: Vec2(x: 0.4, z: 0.4), to: Vec2(x: 1.6, z: 1.6), snapRadius: 0)
        #expect(width < 0.15)
    }

    @Test func snappingPicksTheWidestCellNearThePoint() {
        let field = ClearanceField(outline: rectangle(width: 4, depth: 4), obstacles: [])
        // From a corner, the widest cell within 0.3 m is 0.3 m out along the diagonal, not the corner cell.
        let near = field.widestPath(from: Vec2(x: 0.02, z: 0.02), to: Vec2(x: 2, z: 2), snapRadius: 0.3)
        let far = field.widestPath(from: Vec2(x: 0.02, z: 0.02), to: Vec2(x: 2, z: 2), snapRadius: 0)
        #expect(near > 0.4)
        #expect(far <= 0.1)
    }

    @Test func routeRunsThroughTheGapAndStaysWideEnough() throws {
        let field = splitRoom()
        let route = try #require(field.route(from: above, to: below, minimumWidth: 0.61, snapRadius: 0))
        #expect(isClose(try #require(route.first), above, within: 0.05))
        #expect(isClose(try #require(route.last), below, within: 0.05))
        for (from, to) in zip(route, route.dropFirst()) where (from.z - 2) * (to.z - 2) <= 0 && from.z != to.z {
            let x = from.x + (to.x - from.x) * (2 - from.z) / (to.z - from.z)
            #expect(x > 1.65 && x < 2.35)
        }
        #expect(route.count <= 4)
        #expect(field.route(from: above, to: below, minimumWidth: 0.91, snapRadius: 0) == nil)
    }

    @Test func passableOpeningsAreNotWalls() {
        let door = Segment(a: Vec2(x: 1.5, z: 0), b: Vec2(x: 2.5, z: 0))
        let closed = ClearanceField(outline: rectangle(width: 4, depth: 4), obstacles: [])
        let open = ClearanceField(outline: rectangle(width: 4, depth: 4), obstacles: [], openings: [door])
        #expect(closed.clearance(at: Vec2(x: 2, z: 0.07)) < 0.08)
        #expect(open.clearance(at: Vec2(x: 2, z: 0.07)) > 0.45)
    }

    @Test func nonPositiveCellSizeStops() async {
        await #expect(processExitsWith: .failure) {
            _ = ClearanceField(outline: rectangle(width: 4, depth: 4), obstacles: [], cellSize: 0)
        }
    }

    // MARK: Diagonal saddles (review round 2, I-1)

    /// Two blocks whose corners face each other across a diagonal gap of `trueGap`, centered on (2, 2) + `shift`.
    private func saddle(trueGap: Double, shift: Vec2) -> ClearanceField {
        let reach = trueGap / 2 / 2.squareRoot()
        let a = 2 + reach
        let b = 2 - reach
        return ClearanceField(
            outline: rectangle(width: 4, depth: 4),
            obstacles: [
                box(a + shift.x, 0, 4, b + shift.z), box(0, a + shift.z, b + shift.x, 4),
            ])
    }

    @Test(arguments: [
        (0.585, Vec2(x: 0, z: 0)), (0.585, Vec2(x: 0.013, z: 0.027)), (0.585, Vec2(x: 0.025, z: 0.025)),
        (0.315, Vec2(x: 0, z: 0)), (0.315, Vec2(x: 0.013, z: 0.027)), (0.315, Vec2(x: 0.025, z: 0.025)),
    ])
    func gapBetweenCornersIsMeasuredWithinHalfACell(trueGap: Double, shift: Vec2) {
        let field = saddle(trueGap: trueGap, shift: shift)
        let measured = field.widestPath(
            from: Vec2(x: 1, z: 1) + shift, to: Vec2(x: 3, z: 3) + shift, snapRadius: 0)
        #expect(abs(measured - trueGap) <= 0.025, "measured \(measured)")
        let requirement = trueGap > 0.5 ? 0.61 : 0.35
        #expect(measured < requirement, "measured \(measured)")
    }

    @Test func diagonalCorridorOfSixtyTwoCentimetersIsMeasuredWithinHalfACell() {
        let offset = 0.62 / 2 + 0.25
        let direction = Vec2(x: 1, z: 1).normalized
        let across = Vec2(x: 1, z: -1).normalized
        let center = Vec2(x: 2, z: 2)
        let walls = [1.0, -1.0].map { side in
            OrientedBox(center: center + across * (side * offset), width: 0.5, depth: 6, yawDegrees: 45).shape
        }
        let field = ClearanceField(outline: rectangle(width: 4, depth: 4), obstacles: walls)
        let measured = field.widestPath(
            from: center - direction * 1.2, to: center + direction * 1.2, snapRadius: 0)
        #expect(abs(measured - 0.62) <= 0.025, "measured \(measured)")
    }

    // MARK: Obstacle index (review round 3, finding 1)

    @Test func clearanceFarFromTheOnlyObstacleIsExact() {
        // A 7 × 6 m room with one ottoman near the left wall: the point is outside the obstacles' bounding box.
        let field = ClearanceField(outline: rectangle(width: 7, depth: 6), obstacles: [box(0.8, 2.8, 1.2, 3.2)])
        #expect(isClose(field.exactClearance(at: Vec2(x: 3.8, z: 3.0)), 2.60, within: 0.001))
        #expect(isClose(field.largestEmptyDisc().radius, 2.875, within: 0.03))
    }

    /// 200 seeded layouts in four parallel chunks of 50, each checked at 500 points.
    @Test(arguments: 0..<4)
    func indexedClearanceMatchesBruteForce(chunk: Int) {
        var random = SeededRandom(seed: 20_260_928 + UInt64(chunk))
        var checked = 0
        for _ in 0..<50 {
            let width = random.next(in: 3...10)
            let depth = random.next(in: 3...10)
            let outline = rectangle(width: width, depth: depth)
            let obstacles = (0..<Int(random.next(in: 1...12.999))).map { _ in
                OrientedBox(
                    center: Vec2(x: random.next(in: 0.2...(width - 0.2)), z: random.next(in: 0.2...(depth - 0.2))),
                    width: random.next(in: 0.1...1.5), depth: random.next(in: 0.1...1.5),
                    yawDegrees: random.next(in: 0...359)
                ).shape
            }
            let field = ClearanceField(outline: outline, obstacles: obstacles, cellSize: 0.25)
            for _ in 0..<500 {
                let point = Vec2(
                    x: random.next(in: 0.001...(width - 0.001)), z: random.next(in: 0.001...(depth - 0.001)))
                var brute = outline.edges.map { $0.distance(to: point) }.min() ?? 0
                for obstacle in obstacles {
                    brute =
                        obstacle.contains(point)
                        ? 0 : min(brute, obstacle.edges.map { $0.distance(to: point) }.min() ?? brute)
                }
                if abs(field.exactClearance(at: point) - brute) > 1e-9 {
                    Issue.record(
                        "\(point) in a \(width) × \(depth) room: \(field.exactClearance(at: point)) vs \(brute)")
                    return
                }
                checked += 1
            }
        }
        #expect(checked == 25_000)
    }

    // MARK: Doorways (final review, finding 14)

    /// `point` of a 4 × 4 m room turned about the room's center by `quarters` quarter turns, which maps the top wall
    /// (z = 0) onto the left, bottom and right walls in turn and the grid onto itself.
    private func turned(_ point: Vec2, _ quarters: Int) -> Vec2 {
        var turned = point
        for _ in 0..<quarters { turned = Vec2(x: 4 - turned.z, z: turned.x) }
        return turned
    }

    /// A doorway from x = 1.25 to 2.75 on the top wall, and a block in front of it `depth` inside the room, all turned
    /// onto another wall; the widest route along the channel between them, from one side of the doorway to the other.
    private func doorwayChannel(depth: Double, quarters: Int) -> Double {
        let door = Segment(a: turned(Vec2(x: 1.25, z: 0), quarters), b: turned(Vec2(x: 2.75, z: 0), quarters))
        let block = ConvexShape(
            vertices: [Vec2(x: 1, z: depth), Vec2(x: 3, z: depth), Vec2(x: 3, z: 0.8), Vec2(x: 1, z: 0.8)].map {
                turned($0, quarters)
            })
        let field = ClearanceField(outline: rectangle(width: 4, depth: 4), obstacles: [block], openings: [door])
        return field.widestPath(
            from: turned(Vec2(x: 1.6, z: 0.02), quarters), to: turned(Vec2(x: 2.4, z: 0.02), quarters),
            snapRadius: 0)
    }

    /// Before the crossing skip (commit 5518527) the top and left walls measured 0.19, 0.35 and 0.61 m; the right and
    /// bottom walls read grid points on the doorway line as outside the room and measured 5 cm less.
    @Test(arguments: [(0.12, 0.19), (0.20, 0.35), (0.33, 0.61)])
    func aDoorwayChannelMeasuresTheSameOnEveryWall(depth: Double, before: Double) {
        let widths = (0..<4).map { doorwayChannel(depth: depth, quarters: $0) }
        for width in widths {
            #expect(abs(width - before) <= 0.005, "widths on the four walls: \(widths)")
        }
    }

    @Test func aPointOnTheDoorwayLineIsOpenFloorOnEveryWall() {
        for quarters in 0..<4 {
            let door = Segment(a: turned(Vec2(x: 1.5, z: 0), quarters), b: turned(Vec2(x: 2.5, z: 0), quarters))
            let field = ClearanceField(outline: rectangle(width: 4, depth: 4), obstacles: [], openings: [door])
            #expect(isClose(field.exactClearance(at: turned(Vec2(x: 2, z: 0), quarters)), 0.5), "quarters \(quarters)")
            #expect(field.exactClearance(at: turned(Vec2(x: 2, z: -0.01), quarters)) == 0)
        }
    }

    /// 200 seeded layouts with a doorway on every wall, in four parallel chunks of 50: every cell's widest route from
    /// the doorways is the same whether the search skips crossings or computes every one.
    @Test(arguments: 0..<4)
    func skippingCrossingsNeverChangesAWidth(chunk: Int) {
        var random = SeededRandom(seed: 5_518_527 + UInt64(chunk))
        for _ in 0..<50 {
            let width = random.next(in: 3...4)
            let depth = random.next(in: 3...4)
            let doors = [
                Segment(a: Vec2(x: 0, z: random.next(in: 0.2...1.5)), b: Vec2(x: 0, z: random.next(in: 1.6...2.8))),
                Segment(
                    a: Vec2(x: width, z: random.next(in: 0.2...1.5)), b: Vec2(x: width, z: random.next(in: 1.6...2.8))),
                Segment(a: Vec2(x: random.next(in: 0.2...1.5), z: 0), b: Vec2(x: random.next(in: 1.6...2.8), z: 0)),
                Segment(
                    a: Vec2(x: random.next(in: 0.2...1.5), z: depth), b: Vec2(x: random.next(in: 1.6...2.8), z: depth)),
            ]
            let obstacles = (0..<Int(random.next(in: 2...8.999))).map { _ in
                OrientedBox(
                    center: Vec2(x: random.next(in: 0.1...(width - 0.1)), z: random.next(in: 0.1...(depth - 0.1))),
                    width: random.next(in: 0.2...1.2), depth: random.next(in: 0.2...1.2),
                    yawDegrees: random.next(in: 0...1) < 0.5 ? 0 : random.next(in: 0...359)
                ).shape
            }
            let skipping = ClearanceField(
                outline: rectangle(width: width, depth: depth), obstacles: obstacles, openings: doors, cellSize: 0.1)
            var exhaustive = skipping
            exhaustive.skipsCrossings = false
            // One search seeded just inside every doorway reaches the cells along all four.
            let seeds = doors.compactMap { door -> (index: Int, value: Double)? in
                let start = door.midpoint + (Vec2(x: width / 2, z: depth / 2) - door.midpoint).normalized * 0.02
                return skipping.index(of: start).map { ($0, skipping.width(ofCell: $0) / 2) }
            }
            let fast = skipping.bottleneck(from: seeds)
            let full = exhaustive.bottleneck(from: seeds)
            guard let mismatch = fast.indices.first(where: { abs(fast[$0] - full[$0]) > 1e-12 }) else { continue }
            let message =
                "\(skipping.center(of: mismatch)) in a \(width) × \(depth) room: \(fast[mismatch]) skipping, "
                + "\(full[mismatch]) computing every crossing"
            Issue.record(Comment(rawValue: message))
            return
        }
    }
}

/// A small deterministic generator (SplitMix64) so the property test's layouts are the same on every run.
struct SeededRandom {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }

    mutating func next(in range: ClosedRange<Double>) -> Double {
        range.lowerBound + Double(next() >> 11) / Double(1 << 53) * (range.upperBound - range.lowerBound)
    }
}
