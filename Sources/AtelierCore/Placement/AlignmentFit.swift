import Foundation

/// What the automatic fit compares with detected walls: a validated room's walls, the spans where the room has no wall
/// to see (its openings that run down to the floor, `Opening.reachesFloor`), and its centroid (decision 521). An
/// opening of any kind whose sill is above one stair step, a window or a pass-through, keeps the wall below it, which
/// the headset sees, so it is no gap (decision 690).
public struct AlignmentPlan: Sendable, Equatable {
    public struct PlanWall: Sendable, Equatable {
        public var id: String
        public var segment: Segment

        public init(id: String, segment: Segment) {
            self.id = id
            self.segment = segment
        }
    }

    public var walls: [PlanWall]
    /// The spans of the openings whose sill is at most `maximumSill` above the floor, whatever their kind.
    public var gaps: [Segment]
    public var centroid: Vec2

    /// The plan of a validated room; an opening is a gap when it reaches the floor, its sill at most `maximumSill`
    /// (`RuleConstants.walkableSillMaximum`) above it.
    public init(room: Room, maximumSill: Double = RuleConstants.standard.walkableSillMaximum) {
        walls = room.walls.map { PlanWall(id: $0.id, segment: $0.segment) }
        gaps = room.openings.filter { $0.reachesFloor(maximumSill: maximumSill) }.compactMap { $0.segment(in: room) }
        centroid = room.outlinePolygon.centroid
    }

    init(walls: [PlanWall], gaps: [Segment], centroid: Vec2) {
        self.walls = walls
        self.gaps = gaps
        self.centroid = centroid
    }
}

/// A wall the headset detected, as a segment on the world's floor.
public struct DetectedWall: Sendable, Equatable {
    /// World floor x, z.
    public var segment: Segment

    public init(segment: Segment) {
        self.segment = segment
    }

    /// Points across a wall's line spread at most this much, as a standard deviation (meters).
    public static let maximumSpreadAcross = 0.03

    /// The segment along the points' principal direction, between their extreme projections; nil for fewer than
    /// two points, a spread along it under 0.3 m, or a spread across it over `maximumSpreadAcross`, since the points
    /// then do not lie along a wall.
    public static func fitted(toFloorPoints points: [Vec2]) -> DetectedWall? {
        guard points.count >= 2 else { return nil }
        let count = Double(points.count)
        let mean = points.reduce(Vec2.zero, +) * (1 / count)
        var xx = 0.0
        var xz = 0.0
        var zz = 0.0
        for point in points {
            let offset = point - mean
            xx += offset.x * offset.x
            xz += offset.x * offset.z
            zz += offset.z * offset.z
        }
        // The covariance's principal axis: the angle θ with tan 2θ = 2 xz / (xx − zz), measured from +x.
        let angle = 0.5 * atan2(2 * xz, xx - zz)
        let direction = Vec2(x: cos(angle), z: sin(angle))
        let across = Vec2(x: -direction.z, z: direction.x)
        let spreadAcross = (points.reduce(0) { $0 + pow(($1 - mean).dot(across), 2) } / count).squareRoot()
        guard spreadAcross <= maximumSpreadAcross else { return nil }
        let projections = points.map { ($0 - mean).dot(direction) }
        guard let low = projections.min(), let high = projections.max(), high - low >= 0.3 else { return nil }
        return DetectedWall(segment: Segment(a: mean + direction * low, b: mean + direction * high))
    }
}

/// How much of one plan wall lies on detected walls under a fit.
public struct WallMatch: Sendable, Equatable {
    public var wallID: String
    public var matchedLength: Double
    public var wallLength: Double

    public init(wallID: String, matchedLength: Double, wallLength: Double) {
        self.wallID = wallID
        self.matchedLength = matchedLength
        self.wallLength = wallLength
    }
}

/// Whether the fit can be shown as found, and if not, why (decision 521).
public enum FitConfidence: Sendable, Equatable {
    case confident
    /// No detected segment of at least `RoomAlignment.secondMinimumLength`.
    case noWallsSeen
    /// Fewer than two plan walls matched over `RoomAlignment.matchedWallLength`.
    case tooFewWalls(matched: Int)
    /// The matched walls all run within `RoomAlignment.nonParallelDegrees` of one another, so the slide along them is
    /// unknown.
    case onlyParallelWalls
    /// A distinct placement scores within `RoomAlignment.marginMeters` of the best: the best first, then each distinct
    /// rival, at most 4 in all.
    case ambiguous(alternatives: [AlignmentTransform])
}

/// The automatic fit of a plan to detected walls.
public struct AlignmentFit: Sendable, Equatable {
    public var best: AlignmentTransform?
    /// One per plan wall, in wall order.
    public var matches: [WallMatch]
    /// Walls with `matchedLength` of at least `RoomAlignment.matchedWallLength`.
    public var matchedWallCount: Int
    public var planWallCount: Int
    /// Matched meters minus the meters of detected wall over the plan's gaps.
    public var score: Double
    public var confidence: FitConfidence
    public var hypothesesScored: Int

    public init(
        best: AlignmentTransform?, matches: [WallMatch], matchedWallCount: Int, planWallCount: Int, score: Double,
        confidence: FitConfidence, hypothesesScored: Int
    ) {
        self.best = best
        self.matches = matches
        self.matchedWallCount = matchedWallCount
        self.planWallCount = planWallCount
        self.score = score
        self.confidence = confidence
        self.hypothesesScored = hypothesesScored
    }
}

extension RoomAlignment {
    /// A plan wall is sampled every this many meters.
    public static let sampleSpacing = 0.05
    /// A sample matches a detected segment within this distance of its line, projecting inside it (meters).
    public static let matchDistance = 0.05
    /// ... and with directions within this many degrees.
    public static let matchDegrees = 2.0
    /// A wall counts as matched with this much of its length matched (meters).
    public static let matchedWallLength = 1.0
    /// Two directions at least this far apart are not parallel (degrees).
    public static let nonParallelDegrees = 30.0
    /// A rival is distinct when it puts the plan's centroid more than this far from the best's (meters) …
    public static let distinctMeters = 0.10
    /// … or turns more than this many degrees from it.
    public static let distinctDegrees = 3.0
    /// The best is clear when every distinct rival scores at least this much less (meters).
    public static let marginMeters = 0.5
    /// Hypotheses are anchored on this many of the longest detected segments …
    public static let anchorSegments = 8
    /// … each at least this long (meters).
    public static let anchorMinimumLength = 0.5
    /// A second pairing uses detected segments at least this long (meters).
    public static let secondMinimumLength = 0.3
    /// The fit keeps at most this many detected segments, the longest, so its work stays bounded.
    public static let maximumDetectedSegments = 128
    /// At most this many hypotheses are scored.
    public static let hypothesisBudget = 5_000
    /// Hypotheses this close at the centroid (meters) and in yaw (degrees) are merged.
    /// The best this many distinct hypotheses, by their unrefined scores, are refined and judged refined.
    public static let refinedLeaders = 16
    static let mergeMeters = 0.01
    static let mergeDegrees = 0.1

    /// The placement of `plan` that best lays its walls on `detected`, and how sure it is (decision 521).
    ///
    /// For each of the longest detected segments (the anchors) and each plan wall, in both directions, the yaw turns
    /// the wall onto the segment and the wall's line onto its line; a second detected segment whose direction under
    /// that yaw lies along a plan wall at least `nonParallelDegrees` from the first fixes the slide. Hypotheses that
    /// agree are merged, and those built from longer segments are scored first. The `refinedLeaders` best distinct ones
    /// are each refined once (its yaw by the length-weighted mean of the matched samples' angle differences, then its
    /// slide by least squares over their lines' offsets) and scored again; the best of those is the fit, and its
    /// refined rivals decide whether it is ambiguous, so the best and its rivals are judged alike. A wall pairing that finds no second line also yields a hypothesis with the two midpoints
    /// together, so one wall seen, or two parallel ones, still say how many matched.
    public static func fit(plan: AlignmentPlan, detected: [DetectedWall]) -> AlignmentFit {
        let usable = Array(
            usableSegments(detected).enumerated()
                .sorted {
                    $0.element.length != $1.element.length
                        ? $0.element.length > $1.element.length : $0.offset < $1.offset
                }
                .prefix(maximumDetectedSegments).map(\.element))
        let planWallCount = plan.walls.count
        let unmatched = plan.walls.map {
            WallMatch(wallID: $0.id, matchedLength: 0, wallLength: $0.segment.length)
        }
        guard !usable.isEmpty else {
            return AlignmentFit(
                best: nil, matches: unmatched, matchedWallCount: 0, planWallCount: planWallCount, score: 0,
                confidence: .noWallsSeen, hypothesesScored: 0)
        }
        let scorer = FitScorer(plan: plan, detected: usable)
        let hypotheses = Array(candidates(plan: plan, detected: usable).prefix(hypothesisBudget))
        guard !hypotheses.isEmpty else {
            return AlignmentFit(
                best: nil, matches: unmatched, matchedWallCount: 0, planWallCount: planWallCount, score: 0,
                confidence: .tooFewWalls(matched: 0), hypothesesScored: 0)
        }
        let judged = screened(
            hypotheses, score: { scorer.score($0).score }, refine: { scorer.refined($0) }, centroid: plan.centroid)
        let best = judged[0].transform
        let evaluation = scorer.score(best)
        let matchedWalls = plan.walls.indices.filter {
            evaluation.matched[$0] >= matchedWallLength - 1e-9
        }
        let matches = plan.walls.indices.map {
            WallMatch(
                wallID: plan.walls[$0].id, matchedLength: evaluation.matched[$0],
                wallLength: plan.walls[$0].segment.length)
        }

        let confidence: FitConfidence
        if matchedWalls.count < 2 {
            confidence = .tooFewWalls(matched: matchedWalls.count)
        } else if !containsNonParallelPair(matchedWalls.map { plan.walls[$0].segment.direction }) {
            confidence = .onlyParallelWalls
        } else {
            var alternatives = [best]
            for rival in judged.dropFirst()
            where alternatives.count < 4 && rival.score > evaluation.score - marginMeters
                && isDistinct(rival.transform, from: alternatives, at: plan.centroid)
            {
                alternatives.append(rival.transform)
            }
            confidence = alternatives.count > 1 ? .ambiguous(alternatives: alternatives) : .confident
        }
        return AlignmentFit(
            best: best, matches: matches, matchedWallCount: matchedWalls.count, planWallCount: planWallCount,
            score: evaluation.score, confidence: confidence, hypothesesScored: hypotheses.count)
    }

    /// The screening (decision 521, the review's C1): the hypotheses ranked by their unrefined scores, the order given
    /// breaking ties; the best `refinedLeaders` distinct ones each refined once and scored again; and those sorted by
    /// their refined scores, the rank breaking ties. The fit takes the first as the best and judges its rivals from the
    /// rest, so the best and its rivals are judged alike.
    static func screened(
        _ hypotheses: [AlignmentTransform], score: (AlignmentTransform) -> Double,
        refine: (AlignmentTransform) -> AlignmentTransform, centroid: Vec2
    ) -> [(order: Int, transform: AlignmentTransform, score: Double)] {
        let ranked = hypotheses.enumerated()
            .map { (order: $0.offset, transform: $0.element, score: score($0.element)) }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.order < $1.order }
        var leaders: [AlignmentTransform] = []
        for hypothesis in ranked where leaders.count < refinedLeaders {
            if isDistinct(hypothesis.transform, from: leaders, at: centroid) {
                leaders.append(hypothesis.transform)
            }
        }
        return leaders.enumerated()
            .map { entry -> (order: Int, transform: AlignmentTransform, score: Double) in
                let refined = refine(entry.element)
                return (entry.offset, refined, score(refined))
            }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.order < $1.order }
    }

    /// Whether `transform` is more than `distinctMeters` (at `centroid`) or `distinctDegrees` from each of `others`.
    static func isDistinct(_ transform: AlignmentTransform, from others: [AlignmentTransform], at centroid: Vec2)
        -> Bool
    {
        others.allSatisfy { other in
            let apart = other.distance(to: transform, at: centroid)
            return apart.meters > distinctMeters || apart.degrees > distinctDegrees
        }
    }

    /// The detected segments the fit and the corner check use: finite, within `maximumCoordinate` of the origin, and at
    /// least `secondMinimumLength` long; anything else is a sensor's junk and is left out.
    static func usableSegments(_ detected: [DetectedWall]) -> [Segment] {
        detected.map(\.segment).filter {
            isUsable($0.a) && isUsable($0.b) && $0.length >= secondMinimumLength
        }
    }

    /// Whether two of the directions are at least `nonParallelDegrees` apart, as lines (a direction and its opposite are
    /// the same line).
    static func containsNonParallelPair(_ directions: [Vec2]) -> Bool {
        for i in directions.indices {
            for j in directions.indices where j > i {
                if lineAngle(between: directions[i], and: directions[j]) >= nonParallelDegrees { return true }
            }
        }
        return false
    }

    /// The angle between two lines in degrees, in [0, 90].
    static func lineAngle(between a: Vec2, and b: Vec2) -> Double {
        let difference = Angle.normalized(heading(of: b) - heading(of: a)).truncatingRemainder(dividingBy: 180)
        return min(difference, 180 - difference)
    }

    /// The signed turn from line `a` to line `b` in degrees, in (−90, 90].
    static func signedLineTurn(from a: Vec2, to b: Vec2) -> Double {
        var difference = Angle.normalized(heading(of: b) - heading(of: a)).truncatingRemainder(dividingBy: 180)
        if difference > 90 { difference -= 180 }
        return difference
    }

    /// Every hypothesis, merged, the two-line ones first in order of their segments' length, then the one-line ones.
    static func candidates(plan: AlignmentPlan, detected: [Segment]) -> [AlignmentTransform] {
        let ordered = detected.enumerated().sorted {
            $0.element.length != $1.element.length ? $0.element.length > $1.element.length : $0.offset < $1.offset
        }.map(\.element)
        let anchors = ordered.filter { $0.length >= anchorMinimumLength }.prefix(anchorSegments)
        var merger = HypothesisMerger(centroid: plan.centroid)
        var single: [(transform: AlignmentTransform, priority: Double)] = []
        for anchor in anchors {
            let anchorNormal = Vec2(x: -anchor.direction.z, z: anchor.direction.x)
            for wall in plan.walls {
                for sense in [anchor.direction, -anchor.direction] {
                    let yaw = yaw(from: wall.segment.direction, to: sense)
                    let turnedWall = Segment(
                        a: wall.segment.a.rotated(byDegrees: yaw), b: wall.segment.b.rotated(byDegrees: yaw))
                    single.append(
                        (
                            AlignmentTransform(yawDegrees: yaw, translation: anchor.midpoint - turnedWall.midpoint),
                            anchor.length
                        ))
                    for second in ordered where second != anchor {
                        let secondNormal = Vec2(x: -second.direction.z, z: second.direction.x)
                        for other in plan.walls where other.id != wall.id {
                            guard
                                lineAngle(between: other.segment.direction, and: wall.segment.direction)
                                    >= nonParallelDegrees
                            else { continue }
                            let turnedOther = other.segment.direction.rotated(byDegrees: yaw)
                            guard lineAngle(between: turnedOther, and: second.direction) <= matchDegrees else {
                                continue
                            }
                            // Solve n1·t = n1·(anchor.a − R wall.a) and n2·t = n2·(second.a − R other.a).
                            let otherStart = other.segment.a.rotated(byDegrees: yaw)
                            let b1 = anchorNormal.dot(anchor.a - turnedWall.a)
                            let b2 = secondNormal.dot(second.a - otherStart)
                            let determinant = anchorNormal.x * secondNormal.z - anchorNormal.z * secondNormal.x
                            guard abs(determinant) > 1e-9 else { continue }
                            let translation = Vec2(
                                x: (b1 * secondNormal.z - anchorNormal.z * b2) / determinant,
                                z: (anchorNormal.x * b2 - b1 * secondNormal.x) / determinant)
                            merger.add(
                                AlignmentTransform(yawDegrees: yaw, translation: translation),
                                priority: anchor.length + second.length)
                        }
                    }
                }
            }
        }
        let twoLine = merger.ordered()
        var singleMerger = HypothesisMerger(centroid: plan.centroid)
        for hypothesis in single {
            singleMerger.add(hypothesis.transform, priority: hypothesis.priority)
        }
        return twoLine + singleMerger.ordered()
    }
}

/// Hypotheses merged when they agree within `RoomAlignment.mergeMeters` at the centroid and `mergeDegrees` in yaw,
/// each keeping the first transform and the highest priority, through a grid of cells that size.
struct HypothesisMerger {
    struct Cell: Hashable {
        var yaw: Int
        var x: Int
        var z: Int
    }

    let centroid: Vec2
    private var entries: [(transform: AlignmentTransform, priority: Double, order: Int)] = []
    private var cells: [Cell: [Int]] = [:]
    private static let yawCells = Int((360 / RoomAlignment.mergeDegrees).rounded())

    init(centroid: Vec2) {
        self.centroid = centroid
    }

    private func cell(of transform: AlignmentTransform) -> Cell {
        let point = transform.apply(centroid)
        return Cell(
            yaw: Int((transform.yawDegrees / RoomAlignment.mergeDegrees).rounded(.down)) % Self.yawCells,
            x: Int((point.x / RoomAlignment.mergeMeters).rounded(.down)),
            z: Int((point.z / RoomAlignment.mergeMeters).rounded(.down)))
    }

    mutating func add(_ transform: AlignmentTransform, priority: Double) {
        guard transform.yawDegrees.isFinite, transform.translation.isFinite else { return }
        let home = cell(of: transform)
        for dy in -1...1 {
            for dx in -1...1 {
                for dz in -1...1 {
                    let neighbor = Cell(
                        yaw: (home.yaw + dy + Self.yawCells) % Self.yawCells, x: home.x + dx, z: home.z + dz)
                    for index in cells[neighbor] ?? [] {
                        let apart = entries[index].transform.distance(to: transform, at: centroid)
                        if apart.meters <= RoomAlignment.mergeMeters && apart.degrees <= RoomAlignment.mergeDegrees {
                            entries[index].priority = max(entries[index].priority, priority)
                            return
                        }
                    }
                }
            }
        }
        cells[home, default: []].append(entries.count)
        entries.append((transform, priority, entries.count))
    }

    /// The merged hypotheses, highest priority first, then in the order first seen.
    func ordered() -> [AlignmentTransform] {
        entries.sorted { $0.priority != $1.priority ? $0.priority > $1.priority : $0.order < $1.order }.map(\.transform)
    }
}

/// Scores hypotheses against one set of detected segments.
struct FitScorer {
    struct Sample {
        var point: Vec2
        var weight: Double
    }

    struct Evaluation {
        /// Matched meters per plan wall, in wall order.
        var matched: [Double]
        var contradicted: Double
        var score: Double
        /// Each matched sample: its plan wall's index, its room point, its weight and the detected segment it lies on.
        var pairs: [(wall: Int, point: Vec2, weight: Double, detected: Int)]
    }

    let plan: AlignmentPlan
    let detected: [Segment]
    private let wallSamples: [[Sample]]
    private let gapSamples: [[Sample]]

    init(plan: AlignmentPlan, detected: [Segment]) {
        self.plan = plan
        self.detected = detected
        wallSamples = plan.walls.map { Self.samples(along: $0.segment) }
        gapSamples = plan.gaps.map { Self.samples(along: $0) }
    }

    /// Points at the middles of equal pieces of `segment` no longer than `RoomAlignment.sampleSpacing`.
    static func samples(along segment: Segment) -> [Sample] {
        let length = segment.length
        guard length > 0, length.isFinite else { return [] }
        let count = max(1, Int((length / RoomAlignment.sampleSpacing).rounded(.up)))
        let weight = length / Double(count)
        return (0..<count).map { Sample(point: segment.point(at: (Double($0) + 0.5) * weight), weight: weight) }
    }

    /// The detected segments lying along `direction` (world), within `RoomAlignment.matchDegrees` as lines.
    private func alongside(_ direction: Vec2) -> [Int] {
        detected.indices.filter {
            RoomAlignment.lineAngle(between: detected[$0].direction, and: direction) <= RoomAlignment.matchDegrees
        }
    }

    /// The detected segment among `candidates` that `point` lies on: within `matchDistance` of its line and projecting
    /// inside it; the nearest such line.
    private func segment(under point: Vec2, among candidates: [Int]) -> Int? {
        var found: Int?
        var nearest = Double.infinity
        for index in candidates {
            let segment = detected[index]
            let direction = segment.direction
            let offset = point - segment.a
            let along = offset.dot(direction)
            guard along >= 0, along <= segment.length else { continue }
            let across = abs(offset.cross(direction))
            if across <= RoomAlignment.matchDistance && across < nearest {
                nearest = across
                found = index
            }
        }
        return found
    }

    func score(_ transform: AlignmentTransform) -> Evaluation {
        var matched = [Double](repeating: 0, count: plan.walls.count)
        var pairs: [(wall: Int, point: Vec2, weight: Double, detected: Int)] = []
        for (wallIndex, wall) in plan.walls.enumerated() {
            let candidates = alongside(wall.segment.direction.rotated(byDegrees: transform.yawDegrees))
            guard !candidates.isEmpty else { continue }
            for sample in wallSamples[wallIndex] {
                if let index = segment(under: transform.apply(sample.point), among: candidates) {
                    matched[wallIndex] += sample.weight
                    pairs.append((wallIndex, sample.point, sample.weight, index))
                }
            }
        }
        var contradicted = 0.0
        for (gapIndex, gap) in plan.gaps.enumerated() {
            let candidates = alongside(gap.direction.rotated(byDegrees: transform.yawDegrees))
            guard !candidates.isEmpty else { continue }
            for sample in gapSamples[gapIndex]
            where segment(under: transform.apply(sample.point), among: candidates) != nil {
                contradicted += sample.weight
            }
        }
        return Evaluation(
            matched: matched, contradicted: contradicted, score: matched.reduce(0, +) - contradicted, pairs: pairs)
    }

    /// One refinement (ruling 4 of the plan, decision 521): the yaw moves by the weighted mean of the matched samples'
    /// turns onto their detected lines, then the slide solves the matched lines' offsets by least squares. When the
    /// matched lines are all parallel the slide along them is unknown, so the transform is returned as it was: a new
    /// yaw with the old slide would swing the plan about the room's origin.
    func refined(_ transform: AlignmentTransform) -> AlignmentTransform {
        let pairs = score(transform).pairs
        guard !pairs.isEmpty else { return transform }
        var turn = 0.0
        var total = 0.0
        for pair in pairs {
            let planDirection = plan.walls[pair.wall].segment.direction.rotated(byDegrees: transform.yawDegrees)
            turn +=
                pair.weight * RoomAlignment.signedLineTurn(from: planDirection, to: detected[pair.detected].direction)
            total += pair.weight
        }
        let yaw = transform.yawDegrees + turn / total
        // Least squares for t in n·(R p + t) = n·a over every matched sample.
        var a11 = 0.0
        var a12 = 0.0
        var a22 = 0.0
        var b1 = 0.0
        var b2 = 0.0
        for pair in pairs {
            let line = detected[pair.detected]
            let normal = Vec2(x: -line.direction.z, z: line.direction.x)
            let target = normal.dot(line.a - pair.point.rotated(byDegrees: yaw))
            a11 += pair.weight * normal.x * normal.x
            a12 += pair.weight * normal.x * normal.z
            a22 += pair.weight * normal.z * normal.z
            b1 += pair.weight * normal.x * target
            b2 += pair.weight * normal.z * target
        }
        let determinant = a11 * a22 - a12 * a12
        let scale = max(a11 + a22, 1e-12)
        guard determinant / (scale * scale) > 1e-6 else { return transform }
        let translation = Vec2(x: (b1 * a22 - a12 * b2) / determinant, z: (a11 * b2 - a12 * b1) / determinant)
        return AlignmentTransform(yawDegrees: yaw, translation: translation)
    }
}
