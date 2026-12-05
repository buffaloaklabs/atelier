import Foundation

/// One wall as a capture saw it: a segment on the world floor plane, with the IDs of the planes or surfaces it came
/// from. An empty `sourceIDs` marks a wall the builder inferred because the capture had none there.
public struct WallObservation: Sendable, Equatable {
    public var segment: Segment
    /// Meters from the floor to the top of the wall.
    public var height: Double
    public var sourceIDs: [String]

    public init(segment: Segment, height: Double, sourceIDs: [String]) {
        self.segment = segment
        self.height = height
        self.sourceIDs = sourceIDs
    }
}

/// A wall observation the extractor set aside, which the loop uses only to close a gap where it would otherwise infer a
/// wall: a wall plane the room anchor does not list, or the room anchor's classified wall geometry.
public struct SetAsideWall: Sendable, Equatable {
    public var observation: WallObservation
    /// What the observation is, for the log, such as `a wall plane the room anchor does not list`.
    public var description: String
    /// The warning logged, with the observation's IDs as its subject, when it is not used; `nil` logs nothing.
    public var unusedMessage: String?

    public init(observation: WallObservation, description: String, unusedMessage: String?) {
        self.observation = observation
        self.description = description
        self.unusedMessage = unusedMessage
    }
}

/// Turns wall observations into a closed room outline.
///
/// Captured walls rarely meet: planes stop short of corners or overshoot them, one wall arrives as several planes, and
/// sometimes a wall is missing altogether. The builder
///
/// 1. merges collinear observations that overlap or nearly touch (within `mergeDistance` and `mergeAngleDegrees`);
/// 2. chains the rest into a loop, starting from the longest, each step taking the cheapest continuation: a collinear
///    piece of the same wall further along (the far side of a doorway), or the wall whose line meets this one's line
///    at a corner ahead of it;
/// 3. joins collinear neighbors into one wall;
/// 4. squares the walls: each wall within `squaringAngleDegrees` of a multiple of 45° from the room's dominant
///    direction is turned about its middle onto that multiple;
/// 5. intersects neighboring walls' lines to find the corners, and closes the loop with an inferred wall when its two
///    ends cannot meet at a corner.
///
/// Before a wall is inferred, the builder tries the observations the extractor set aside, in the order given: the
/// first that lies along a gap (see `liesAlongGap`) joins the observations and the loop is built again, with a
/// warning that names it. Only a gap nothing lies along gets an inferred wall.
///
/// Squaring is what makes a noisy capture's wall lengths accurate: a plane turned by 0.5° moves a corner 2 cm on a
/// 5 m wall, and every real room with walls meant to be square gains from it. A room genuinely out of square by less
/// than the tolerance is squared too, so every turn is logged with its angle; set the tolerance to zero to keep the
/// walls exactly as measured.
///
/// Every merge, turn, corner and inferred wall is logged. A corner that needed a wall extended or trimmed by more than
/// `maximumSilentGap` is logged as a warning, as are an inferred wall and any observation left out of the loop.
public enum WallLoopBuilder {
    public struct Tolerances: Sendable, Equatable {
        /// How far apart two collinear observations may lie, across or along their line, to merge as overlapping.
        public var mergeDistance: Double
        /// The largest angle between two observations that still counts as collinear.
        public var mergeAngleDegrees: Double
        /// The largest extension or trim at a corner that is logged as information rather than a warning.
        public var maximumSilentGap: Double
        /// The farthest a wall may be extended or trimmed to reach a corner; beyond it the corner is not accepted.
        public var maximumCornerReach: Double
        /// The widest gap along one wall between two of its pieces, such as a doorway between two planes.
        public var maximumCollinearGap: Double
        /// Walls within this many degrees of a multiple of 45° from the room's dominant direction are turned onto it;
        /// zero turns nothing.
        public var squaringAngleDegrees: Double

        public init(
            mergeDistance: Double,
            mergeAngleDegrees: Double,
            maximumSilentGap: Double,
            maximumCornerReach: Double,
            maximumCollinearGap: Double,
            squaringAngleDegrees: Double
        ) {
            self.mergeDistance = mergeDistance
            self.mergeAngleDegrees = mergeAngleDegrees
            self.maximumSilentGap = maximumSilentGap
            self.maximumCornerReach = maximumCornerReach
            self.maximumCollinearGap = maximumCollinearGap
            self.squaringAngleDegrees = squaringAngleDegrees
        }

        /// 0.10 m and 5° to merge, 0.5 m silently closed at a corner, 1.5 m corner reach, 2.5 m collinear gap, and
        /// squaring within 2°.
        public static let standard = Tolerances(
            mergeDistance: 0.10, mergeAngleDegrees: 5, maximumSilentGap: 0.5, maximumCornerReach: 1.5,
            maximumCollinearGap: 2.5, squaringAngleDegrees: 2)
    }

    /// Builds the closed outline, counterclockwise as seen from above, and one wall per outline edge in order:
    /// `walls[i]` runs from `outline[i]` to `outline[(i + 1) % count]`.
    ///
    /// `setAside` holds observations to use only where a wall would otherwise be inferred, in order of preference.
    public static func build(
        _ observations: [WallObservation],
        setAside: [SetAsideWall] = [],
        tolerances: Tolerances = .standard
    ) throws(CaptureError) -> (
        outline: [Vec2], walls: [WallObservation], log: [ExtractionLog.Entry], squaring: ExtractionLog.Squaring,
        gaps: [(from: Vec2, to: Vec2)]
    ) {
        var used = observations
        var remaining = setAside
        var evidenceLog: [ExtractionLog.Entry] = []
        while true {
            var builder = Builder(tolerances: tolerances)
            let (outline, walls, log) = try builder.build(used)
            let candidate = remaining.firstIndex { wall in
                builder.openGaps.contains {
                    liesAlongGap(wall.observation.segment, from: $0.from, to: $0.to, tolerances)
                }
            }
            if let candidate {
                let wall = remaining.remove(at: candidate)
                used.append(wall.observation)
                evidenceLog.append(
                    .warning(
                        wall.observation.sourceIDs.joined(separator: "+"),
                        "used \(wall.description): it lies along a gap in the outline where a wall would otherwise "
                            + "have been inferred", value: wall.observation.segment.length))
                continue
            }
            for wall in remaining {
                guard let message = wall.unusedMessage else { continue }
                evidenceLog.append(
                    .warning(
                        wall.observation.sourceIDs.joined(separator: "+"), message,
                        value: wall.observation.segment.length))
            }
            return (outline, walls, evidenceLog + log, builder.squaring, builder.gaps)
        }
    }

    /// Whether `segment` lies along the gap from `from` to `to` (the two open ends of the loop): collinear with the line
    /// between them within `mergeAngleDegrees` and `mergeDistance`, as two observations of one wall must be to merge,
    /// and overlapping the gap along that line.
    public static func liesAlongGap(_ segment: Segment, from: Vec2, to: Vec2, _ tolerances: Tolerances) -> Bool {
        let gap = WallPiece(a: from, b: to, height: 0, ids: [])
        let candidate = WallPiece(a: segment.a, b: segment.b, height: 0, ids: [])
        guard gap.length > 1e-9, candidate.length > 1e-9 else { return false }
        guard Builder(tolerances: tolerances).isCollinear(gap, candidate) else { return false }
        let along = [segment.a, segment.b].map { ($0 - from).dot(gap.direction) }
        return min(along.max() ?? 0, gap.length) - max(along.min() ?? 0, 0) > 0
    }

    /// A squaring turn larger than this is logged as a warning: the wall may really be out of square.
    public static let squaringWarningDegrees = 1.0
}

// MARK: - Implementation

/// A directed wall piece during chaining.
private struct WallPiece {
    var a: Vec2
    var b: Vec2
    var height: Double
    var ids: [String]

    var direction: Vec2 { (b - a).normalized }
    var length: Double { a.distance(to: b) }
    var midpoint: Vec2 { (a + b) * 0.5 }
    var reversed: WallPiece { WallPiece(a: b, b: a, height: height, ids: ids) }
    var label: String { ids.joined(separator: "+") }

    /// Distance from `point` to this piece's infinite line.
    func lineDistance(_ point: Vec2) -> Double {
        abs(direction.cross(point - a))
    }
}

/// How one piece continues into the next.
private enum Junction {
    /// The next piece lies further along the same wall, `gap` meters on (negative when they overlap).
    case collinear(gap: Double)
    /// The two pieces' lines meet at `point`; the first needs `reachA` and the second `reachB` to get there.
    case corner(point: Vec2, reachA: Double, reachB: Double)
    /// Nothing joins them; an inferred wall will.
    case open

    var reversed: Junction {
        switch self {
        case .corner(let point, let reachA, let reachB): .corner(point: point, reachA: reachB, reachB: reachA)
        case .collinear, .open: self
        }
    }

    var isCollinear: Bool {
        if case .collinear = self { return true }
        return false
    }
}

/// One wall of the loop: either fitted from observed pieces, or inferred across a gap.
private struct LoopWall {
    var pieces: [WallPiece]
    /// A point on the fitted line and its unit direction; unused for an inferred wall.
    var point: Vec2
    var direction: Vec2
    /// The height given to an inferred wall.
    var inferredHeight = 0.0
    var isInferred: Bool { pieces.isEmpty }

    var start: Vec2 { pieces.first?.a ?? point }
    var end: Vec2 { pieces.last?.b ?? point }
    var height: Double { pieces.map(\.height).max() ?? inferredHeight }
    var ids: [String] { pieces.flatMap(\.ids) }

    func project(_ point: Vec2) -> Vec2 {
        self.point + direction * (point - self.point).dot(direction)
    }
}

private struct Builder {
    let tolerances: WallLoopBuilder.Tolerances
    var log: [ExtractionLog.Entry] = []
    var squaring: ExtractionLog.Squaring
    /// Where two pieces of one wall were joined across open space: the end of one piece and the start of the next.
    var gaps: [(from: Vec2, to: Vec2)] = []
    /// Where the loop could not be closed at a corner and needs an inferred wall: the end of the piece before the gap
    /// and the start of the piece after it, as observed.
    var openGaps: [(from: Vec2, to: Vec2)] = []

    init(tolerances: WallLoopBuilder.Tolerances) {
        self.tolerances = tolerances
        squaring = ExtractionLog.Squaring(
            toleranceDegrees: max(tolerances.squaringAngleDegrees, 0), turnedWalls: 0, largestTurnDegrees: 0)
    }

    private var sineOfMergeAngle: Double { sin(tolerances.mergeAngleDegrees * .pi / 180) }

    mutating func build(
        _ observations: [WallObservation]
    ) throws(CaptureError) -> (outline: [Vec2], walls: [WallObservation], log: [ExtractionLog.Entry]) {
        var pieces: [WallPiece] = []
        for observation in observations {
            let piece = WallPiece(
                a: observation.segment.a, b: observation.segment.b, height: observation.height,
                ids: observation.sourceIDs)
            guard piece.a.isFinite, piece.b.isFinite, piece.length >= 0.05 else {
                log.append(
                    .info(
                        piece.label, "wall observation shorter than 5 cm or not finite; not used",
                        value: piece.length.isFinite ? piece.length : nil))
                continue
            }
            pieces.append(piece)
        }
        pieces = mergeOverlapping(pieces)
        guard pieces.count >= 3 else {
            throw .noClosedOutline(found: describe(pieces, prefix: "only \(pieces.count) usable wall observation(s)"))
        }

        let (chain, joins) = chainPieces(pieces)
        let walls = square(try groupIntoWalls(chain: chain, joins: joins, all: pieces))
        let (outline, loopWalls) = corners(of: walls)

        var result = zip(outline.indices, loopWalls).map { index, wall in
            WallObservation(
                segment: Segment(a: outline[index], b: outline[(index + 1) % outline.count]), height: wall.height,
                sourceIDs: wall.ids)
        }
        var vertices = outline
        if shoelaceSum(vertices) > 0 {
            // Clockwise as seen from above: walk the other way, keeping the first vertex. Vertex i of the reversed loop
            // is old vertex (n - i) mod n, so its wall i, from there to old vertex n - 1 - i, is old wall n - 1 - i
            // turned round. Reversing every vertex instead would shift each wall's sources onto its neighbor.
            vertices = [vertices[0]] + vertices.dropFirst().reversed()
            result = result.reversed().map {
                WallObservation(
                    segment: Segment(a: $0.segment.b, b: $0.segment.a), height: $0.height, sourceIDs: $0.sourceIDs)
            }
        }
        guard vertices.count >= 3, Polygon(vertices: vertices).isSimple else {
            throw .noClosedOutline(
                found: describe(
                    pieces,
                    prefix: "\(pieces.count) wall observations chained into \(vertices.count) walls whose outline "
                        + "crosses itself"))
        }
        return (vertices, result, log)
    }

    // MARK: Merging

    /// Whether two pieces lie along one line: within `mergeAngleDegrees`, and each within `mergeDistance` of the
    /// other's line at the ends where they come closest. Measuring there, rather than at the middles, keeps a piece
    /// turned slightly by noise from drifting out of tolerance over a long gap such as a doorway.
    func isCollinear(_ first: WallPiece, _ second: WallPiece) -> Bool {
        guard abs(first.direction.cross(second.direction)) <= sineOfMergeAngle else { return false }
        let pairs = [(first.a, second.a), (first.a, second.b), (first.b, second.a), (first.b, second.b)]
        guard let (near, other) = pairs.min(by: { $0.0.distance(to: $0.1) < $1.0.distance(to: $1.1) }) else {
            return false
        }
        return second.lineDistance(near) <= tolerances.mergeDistance
            && first.lineDistance(other) <= tolerances.mergeDistance
    }

    /// `second` turned to run the same way as `first`.
    private func aligned(_ second: WallPiece, with first: WallPiece) -> WallPiece {
        second.direction.dot(first.direction) < 0 ? second.reversed : second
    }

    /// How far along `first`'s direction `second` starts after `first` ends; negative when they overlap.
    private func gapAlong(_ first: WallPiece, _ second: WallPiece) -> Double {
        let other = aligned(second, with: first)
        let direction = first.direction
        let firstEnd = (first.b - first.a).dot(direction)
        let otherStart = (other.a - first.a).dot(direction)
        let otherEnd = (other.b - first.a).dot(direction)
        return max(otherStart - firstEnd, 0 - otherEnd)
    }

    /// One piece along the length-weighted mean line of `pieces` (all running the same way), spanning all of them.
    private func fit(_ pieces: [WallPiece]) -> (point: Vec2, direction: Vec2) {
        let reference = pieces[0].direction
        var direction = Vec2.zero
        var point = Vec2.zero
        var total = 0.0
        for piece in pieces {
            let pieceDirection = piece.direction.dot(reference) < 0 ? -piece.direction : piece.direction
            direction = direction + pieceDirection * piece.length
            point = point + piece.midpoint * piece.length
            total += piece.length
        }
        return (point * (1 / total), direction.normalized)
    }

    private mutating func mergeOverlapping(_ input: [WallPiece]) -> [WallPiece] {
        var pieces = input
        var merged = true
        while merged {
            merged = false
            search: for first in pieces.indices {
                for second in pieces.indices where second > first {
                    let (p, q) = (pieces[first], pieces[second])
                    guard isCollinear(p, q) else { continue }
                    let gap = gapAlong(p, q)
                    guard gap <= tolerances.mergeDistance else { continue }
                    let other = aligned(q, with: p)
                    let line = fit([p, other])
                    let along = [p.a, p.b, other.a, other.b].map { ($0 - line.point).dot(line.direction) }
                    let combined = WallPiece(
                        a: line.point + line.direction * (along.min() ?? 0),
                        b: line.point + line.direction * (along.max() ?? 0),
                        height: max(p.height, q.height), ids: p.ids + q.ids)
                    log.append(
                        .info(
                            combined.label,
                            gap < 0
                                ? String(
                                    format: "merged two overlapping observations of one wall (%.3f m overlap)", -gap)
                                : String(format: "merged two observations of one wall %.3f m apart", gap),
                            value: gap))
                    pieces[first] = combined
                    pieces.remove(at: second)
                    merged = true
                    break search
                }
            }
        }
        return pieces
    }

    // MARK: Chaining

    /// How `next` could follow `current`, with `next` turned the right way, or `nil` when it cannot.
    private func junction(from current: WallPiece, to candidate: WallPiece, allowFlip: Bool) -> (
        WallPiece, Junction, Double
    )? {
        if isCollinear(current, candidate) {
            let next = aligned(candidate, with: current)
            if !allowFlip && next.a != candidate.a { return nil }
            let gap = (next.a - current.b).dot(current.direction)
            guard gap >= -tolerances.mergeDistance, gap <= tolerances.maximumCollinearGap else { return nil }
            return (next, .collinear(gap: gap), max(gap, 0))
        }
        let d = current.direction
        let denominator = d.cross(candidate.direction)
        guard abs(denominator) > sineOfMergeAngle else { return nil }
        let t = (candidate.a - current.a).cross(candidate.direction) / denominator
        let corner = current.a + d * t
        // The corner must lie ahead of the current piece's middle, and the next piece must start at its end nearer the
        // corner.
        guard (corner - current.midpoint).dot(d) > 0 else { return nil }
        var next = candidate
        if next.a.distance(to: corner) > next.b.distance(to: corner) {
            guard allowFlip else { return nil }
            next = next.reversed
        }
        let reachA = current.b.distance(to: corner)
        let reachB = next.a.distance(to: corner)
        guard max(reachA, reachB) <= tolerances.maximumCornerReach else { return nil }
        return (next, .corner(point: corner, reachA: reachA, reachB: reachB), reachA + reachB)
    }

    /// Extends `chain` forward from its last piece until nothing unused can follow.
    private func extend(_ chain: inout [WallPiece], joins: inout [Junction], pieces: [WallPiece], used: inout Set<Int>)
    {
        while let current = chain.last {
            var best: (index: Int, piece: WallPiece, junction: Junction, cost: Double)?
            for index in pieces.indices where !used.contains(index) {
                guard let (next, junction, cost) = junction(from: current, to: pieces[index], allowFlip: true)
                else { continue }
                if best == nil || cost < best!.cost {
                    best = (index, next, junction, cost)
                }
            }
            guard let best else { return }
            used.insert(best.index)
            chain.append(best.piece)
            joins.append(best.junction)
        }
    }

    /// The pieces in loop order, each turned to run along the loop, and the junction after each one; the last
    /// junction closes the loop back to the first piece.
    private mutating func chainPieces(_ pieces: [WallPiece]) -> (chain: [WallPiece], joins: [Junction]) {
        let startIndex = pieces.indices.max { pieces[$0].length < pieces[$1].length }!
        var used: Set<Int> = [startIndex]

        var forward = [pieces[startIndex]]
        var forwardJoins: [Junction] = []
        extend(&forward, joins: &forwardJoins, pieces: pieces, used: &used)

        var backward = [pieces[startIndex].reversed]
        var backwardJoins: [Junction] = []
        extend(&backward, joins: &backwardJoins, pieces: pieces, used: &used)

        let before = backward.dropFirst().reversed().map(\.reversed)
        let chain = before + forward
        var joins = backwardJoins.reversed().map(\.reversed) + forwardJoins

        let closing = chain.count > 1 ? junction(from: chain[chain.count - 1], to: chain[0], allowFlip: false) : nil
        joins.append(closing?.1 ?? .open)

        for index in pieces.indices where !used.contains(index) {
            log.append(
                .warning(
                    pieces[index].label,
                    String(
                        format: "wall observation (%.2f m long) did not join the outline and was discarded",
                        pieces[index].length),
                    value: pieces[index].length))
        }
        return (chain, joins)
    }

    // MARK: Walls and corners

    private mutating func groupIntoWalls(
        chain: [WallPiece],
        joins: [Junction],
        all pieces: [WallPiece]
    ) throws(CaptureError) -> [LoopWall] {
        guard let breakIndex = joins.lastIndex(where: { !$0.isCollinear }) else {
            throw .noClosedOutline(found: describe(pieces, prefix: "every observation lies along one line"))
        }
        // Rotate so the loop starts right after a junction that is not collinear.
        let count = chain.count
        let order = (0..<count).map { (breakIndex + 1 + $0) % count }
        var walls: [LoopWall] = []
        var group: [WallPiece] = []
        for index in order {
            group.append(chain[index])
            let join = joins[index]
            if case .collinear(let gap) = join {
                let next = chain[(index + 1) % count]
                log.append(
                    .info(
                        "\(chain[index].label) / \(next.label)",
                        String(format: "joined two pieces of one wall across a %.3f m gap", gap), value: gap))
                if gap > 0 {
                    gaps.append((chain[index].b, next.a))
                }
                continue
            }
            let line = fit(group)
            walls.append(LoopWall(pieces: group, point: line.point, direction: line.direction))
            group = []
            if case .open = join {
                walls.append(LoopWall(pieces: [], point: .zero, direction: .zero))
                openGaps.append((chain[index].b, chain[(index + 1) % count].a))
            }
        }
        guard walls.filter({ !$0.isInferred }).count >= 2, walls.count >= 3 else {
            throw .noClosedOutline(
                found: describe(pieces, prefix: "the observations form only \(walls.count) wall(s) in a chain"))
        }
        return walls
    }

    /// The walls with every one near a multiple of 45° from the dominant direction turned onto it, about its middle.
    ///
    /// Each turn is logged with its angle, as a warning above `squaringWarningDegrees`, and a `squaring` entry sums
    /// them up; `squaring` records the same for the extraction log.
    private mutating func square(_ walls: [LoopWall]) -> [LoopWall] {
        guard tolerances.squaringAngleDegrees > 0 else {
            log.append(.info("squaring", "off: every wall keeps its measured angle", value: 0))
            return walls
        }
        let step = Double.pi / 4
        let limit = tolerances.squaringAngleDegrees * .pi / 180
        func angle(_ wall: LoopWall) -> Double { atan2(wall.direction.z, wall.direction.x) }
        func offGrid(_ wall: LoopWall, from dominant: Double) -> Double {
            Builder.offGrid(angle(wall), from: dominant)
        }
        func length(_ wall: LoopWall) -> Double { wall.start.distance(to: wall.end) }
        let observed = walls.filter { !$0.isInferred }
        let totalLength = observed.map(length).reduce(0, +)
        // The length-weighted mean of 8θ, divided by 8: a mean direction modulo 45°. `nil` when the walls cancel out.
        func meanDirection(of walls: [LoopWall]) -> Double? {
            var sum = Vec2.zero
            for wall in walls {
                sum = sum + Vec2(x: cos(angle(wall) * 8), z: sin(angle(wall) * 8)) * length(wall)
            }
            return sum.length > 1e-9 * totalLength ? atan2(sum.z, sum.x) / 8 : nil
        }
        func agreeing(_ estimate: Double, within window: Double) -> [Int] {
            observed.indices.filter { offGrid(observed[$0], from: estimate) <= window }
        }
        // The dominant direction is an iterated trimmed mean. Start from the mean over every wall and keep the walls
        // within the full tolerance of it. The first trim uses the full tolerance, not half, so that one 3.8 m wall at
        // 6°, which pulls the all-wall mean 1.25° off, still leaves the other walls in.
        //
        // A wall far out of square that is a large share of the wall length can pull the mean more than the full
        // tolerance from every wall, leaving none. Then restart from the wall direction (modulo 45°) that the greatest
        // total wall length agrees with within the tolerance, ties going to the smaller angle in [0°, 45°). When a
        // direction outside the tolerance of that one has as much wall length behind it, as in a room split evenly
        // between two grids, there is no dominant direction.
        //
        // Then repeatedly average the kept walls and keep only those within half the tolerance of that average, until
        // the kept set stops changing (at most `maximumRounds`). A wall genuinely out of square drops out, so it
        // neither tilts the grid nor hides its own turn, and the estimate depends on the walls, not on their order.
        var estimate = meanDirection(of: observed)
        var members = estimate.map { agreeing($0, within: limit) } ?? []
        if members.isEmpty {
            estimate = Builder.strongestDirection(
                angles: observed.map(angle), lengths: observed.map(length), limit: limit)
            members = estimate.map { agreeing($0, within: limit) } ?? []
        }
        let maximumRounds = 10
        var settled = false
        for _ in 0..<maximumRounds {
            guard !members.isEmpty, let next = meanDirection(of: members.map { observed[$0] }) else {
                settled = true
                break
            }
            estimate = next
            let nextMembers = agreeing(next, within: limit / 2)
            if nextMembers == members {
                settled = true
                break
            }
            members = nextMembers
        }
        if !settled {
            log.append(
                .info(
                    "squaring",
                    "the grid estimate was still changing after \(maximumRounds) rounds; used the last one",
                    value: Double(maximumRounds)))
        }
        guard let dominant = estimate, !members.isEmpty else {
            squaring.foundDominantDirection = false
            log.append(
                .info(
                    "squaring",
                    String(
                        format:
                            "no dominant direction: the walls do not agree on a grid within %.1f°; every wall keeps "
                            + "its measured angle", tolerances.squaringAngleDegrees), value: 0))
            return walls
        }
        squaring.foundDominantDirection = true

        var result = walls
        for index in result.indices where !result[index].isInferred {
            let wall = result[index]
            let target = dominant + ((angle(wall) - dominant) / step).rounded() * step
            let turn = target - angle(wall)
            guard abs(turn) <= limit else {
                let degrees = abs(turn * 180 / .pi)
                log.append(
                    .info(
                        wall.ids.joined(separator: "+"),
                        String(
                            format: "left as measured: %.2f° off the room's grid, beyond the %.1f° squaring tolerance",
                            degrees, tolerances.squaringAngleDegrees), value: degrees))
                continue
            }
            guard abs(turn) > 1e-12 else { continue }
            // Turn about the middle of the wall's observed span, so the wall keeps its place.
            let middle = wall.project((wall.start + wall.end) * 0.5)
            result[index].point = middle
            result[index].direction = Vec2(x: cos(target), z: sin(target))
            let degrees = abs(turn * 180 / .pi)
            let message = String(format: "turned %.2f° to square it with the room", degrees)
            let subject = wall.ids.joined(separator: "+")
            log.append(
                degrees > WallLoopBuilder.squaringWarningDegrees
                    ? .warning(subject, message + "; it may really be out of square", value: degrees)
                    : .info(subject, message, value: degrees))
            squaring.turnedWalls += 1
            squaring.largestTurnDegrees = max(squaring.largestTurnDegrees, degrees)
        }
        let summary = String(
            format: "within %.1f°: turned %d of %d walls, largest turn %.2f°", tolerances.squaringAngleDegrees,
            squaring.turnedWalls, observed.count, squaring.largestTurnDegrees)
        log.append(
            squaring.largestTurnDegrees > WallLoopBuilder.squaringWarningDegrees
                ? .warning("squaring", summary, value: squaring.largestTurnDegrees)
                : .info("squaring", summary, value: squaring.largestTurnDegrees))
        return result
    }

    /// How far `angle` is from the nearest multiple of 45° from `grid`, in radians.
    private static func offGrid(_ angle: Double, from grid: Double) -> Double {
        let step = Double.pi / 4
        let turns = (angle - grid) / step
        return abs(turns - turns.rounded()) * step
    }

    /// The wall direction, modulo 45° and in [0°, 45°), that the greatest total wall length lies within `limit` of,
    /// ties going to the smaller angle; `nil` when a direction more than `limit` from it has as much length behind it.
    /// `angles` and `lengths` are the walls' directions in radians and their lengths.
    private static func strongestDirection(angles: [Double], lengths: [Double], limit: Double) -> Double? {
        let step = Double.pi / 4
        let candidates = angles.map { angle -> (direction: Double, support: Double) in
            let direction = angle - (angle / step).rounded(.down) * step
            let support = zip(angles, lengths).filter { offGrid($0.0, from: direction) <= limit }.map(\.1)
                .reduce(0, +)
            return (direction, support)
        }
        let same = 1e-9 * lengths.reduce(0, +)
        guard
            let best = candidates.min(by: {
                abs($0.support - $1.support) > same ? $0.support > $1.support : $0.direction < $1.direction
            })
        else { return nil }
        let hasRival = candidates.contains {
            $0.support >= best.support - same && offGrid($0.direction, from: best.direction) > limit
        }
        return hasRival ? nil : best.direction
    }

    /// The outline vertex at the start of each wall, and the walls in the same order.
    private mutating func corners(of walls: [LoopWall]) -> ([Vec2], [LoopWall]) {
        let count = walls.count
        var vertices: [Vec2] = []
        for index in walls.indices {
            let previous = walls[(index + count - 1) % count]
            let current = walls[index]
            if previous.isInferred {
                vertices.append(current.project(current.start))
                continue
            }
            if current.isInferred {
                vertices.append(previous.project(previous.end))
                continue
            }
            let denominator = previous.direction.cross(current.direction)
            let corner: Vec2
            if abs(denominator) < 1e-9 {
                corner = (previous.project(previous.end) + current.project(current.start)) * 0.5
            } else {
                let t = (current.point - previous.point).cross(current.direction) / denominator
                corner = previous.point + previous.direction * t
            }
            vertices.append(corner)
            let reach = max(previous.end.distance(to: corner), current.start.distance(to: corner))
            let subject = "\(previous.pieces.last!.label) / \(current.pieces.first!.label)"
            let message = String(format: "extended or trimmed the walls by up to %.3f m to meet at a corner", reach)
            log.append(
                reach > tolerances.maximumSilentGap
                    ? .warning(
                        subject, message + " (more than the \(tolerances.maximumSilentGap) m closed silently)",
                        value: reach)
                    : .info(subject, message, value: reach))
        }
        for index in walls.indices where walls[index].isInferred {
            let start = vertices[index]
            let end = vertices[(index + 1) % count]
            log.append(
                .warning(
                    "outline",
                    String(
                        format: "no wall was observed from (%.2f, %.2f) to (%.2f, %.2f); closed the outline with an "
                            + "inferred %.2f m wall", start.x, start.z, end.x, end.z, start.distance(to: end)),
                    value: start.distance(to: end)))
        }
        var result = walls
        for index in result.indices where result[index].isInferred {
            // An inferred wall is as tall as its taller neighbor.
            let neighbors = [walls[(index + count - 1) % count], walls[(index + 1) % count]]
            let height = neighbors.map(\.height).max() ?? 0
            result[index].point = vertices[index]
            result[index].direction = (vertices[(index + 1) % count] - vertices[index]).normalized
            result[index].inferredHeight = height
        }
        return (vertices, result)
    }

    private func describe(_ pieces: [WallPiece], prefix: String) -> String {
        let list = pieces.map { "\($0.label) (\(String(format: "%.2f", $0.length)) m)" }.joined(separator: ", ")
        return pieces.isEmpty ? prefix : "\(prefix): \(list)"
    }
}
