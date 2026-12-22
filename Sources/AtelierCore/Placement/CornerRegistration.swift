import Foundation

/// How the owner's pinches register a piece (decision 1296).
public enum TouchMethod: String, Codable, Sendable {
    /// Two adjacent corners of the footprint: center and yaw.
    case twoCorners
    /// Two pinches across a round piece's widest part: center, no yaw.
    case across
    /// One pinch at the base: center, no yaw.
    case base
    /// One pinch on the floor under a ceiling piece: center, no yaw.
    case plumb
    /// A wall piece's top-left then bottom-right corner (Task 5).
    case diagonal

    /// 1 for `base` and `plumb`, else 2.
    public var pinchCount: Int {
        switch self {
        case .base, .plumb: 1
        case .twoCorners, .across, .diagonal: 2
        }
    }
}

/// Two adjacent corners, as indices into `OrientedBox.corners` (front-left, front-right, back-right, back-left).
public struct CornerPair: Sendable, Equatable {
    public var first: Int
    public var second: Int

    public init(first: Int, second: Int) {
        self.first = first
        self.second = second
    }

    /// The four adjacent pairs, in the order a tie is broken.
    static let adjacent = [
        CornerPair(first: 0, second: 1), CornerPair(first: 1, second: 2), CornerPair(first: 2, second: 3),
        CornerPair(first: 3, second: 0),
    ]
}

/// What a set of pinches gives: the pose, and whether the owner should check the pinches.
public struct TouchGeometry: Sendable, Equatable {
    public var pose: PlacementPose
    /// The pinched length minus the piece's; nil for one pinch.
    public var lengthDifference: Double?
    /// Whether `|lengthDifference|` is more than `cornerMismatch`.
    public var needsCheck: Bool
    /// Whether the corners look pinched in the wrong order: this pose grades far while the swapped one would not.
    public var orderInDoubt: Bool
    /// How precisely two pinches resolve a wall piece's tilt; wall pieces only.
    public var tiltPrecisionDegrees: Double?

    public init(
        pose: PlacementPose, lengthDifference: Double? = nil, needsCheck: Bool = false, orderInDoubt: Bool = false,
        tiltPrecisionDegrees: Double? = nil
    ) {
        self.pose = pose
        self.lengthDifference = lengthDifference
        self.needsCheck = needsCheck
        self.orderInDoubt = orderInDoubt
        self.tiltPrecisionDegrees = tiltPrecisionDegrees
    }
}

/// Why pinches are refused.
public enum TouchError: Error, Sendable, Equatable {
    /// A pinch with a NaN or infinite coordinate.
    case notFinite
    /// Not as many pinches as the method takes, a pair that names no two corners, or a method another reader owns.
    case wrongCount
    /// Two pinches nearer each other than `minimumPinchSeparation`.
    case pointsTooClose
    /// A pinch farther from the wall than `maximumOffWall` (wall pieces, Task 5).
    case offTheWall
    /// A wall piece whose wall the room lacks (Task 5).
    case noWall
}

/// A piece's pose from pinches on the floor (decision 1296): the method a target takes, the corners it asks for, and
/// the pose the pinches give, their heights already dropped.
public enum CornerRegistration {
    /// `.plumb` for a ceiling piece, `.diagonal` for a wall piece, `.base` for a floor lamp, table lamp or plant,
    /// else `.twoCorners`.
    public static func method(for target: PlacementTarget) -> TouchMethod {
        switch target.placementClass {
        case .ceiling: return .plumb
        case .wall: return .diagonal
        case .floor, .surface:
            switch target.kind {
            case .floorLamp, .tableLamp, .plant: return .base
            default: return .twoCorners
            }
        }
    }

    /// Whether the panel offers `.across`: a floor or surface piece whose width and depth differ by
    /// `roundSizeDifference` or less.
    ///
    /// A piece `method(for:)` reads by one pinch keeps it, and is offered `.across` only when it is a plant or stands
    /// on the floor, and when a pinch at its rim instead of its middle would be out of tolerance: half its width past
    /// `placedSlide`.
    public static func mayBeRound(_ target: PlacementTarget) -> Bool {
        switch method(for: target) {
        case .twoCorners: break
        case .base:
            guard target.kind == .plant || target.placementClass == .floor,
                target.size.width / 2 > PlacementConstants.placedSlide
            else { return false }
        case .plumb, .diagonal, .across: return false
        }
        return abs(target.size.width - target.size.depth) <= PlacementConstants.roundSizeDifference + 1e-12
    }

    /// The adjacent pair whose nearer corner is farthest from every wall and every other floor target's footprint;
    /// on a tie the earliest of (0, 1), (1, 2), (2, 3), (3, 0).
    ///
    /// A corner's clearance is its distance to the nearest wall segment or other floor target's footprint at its
    /// ghost's pose, 0 inside one. A rug is no obstacle: the owner stands and pinches on it. A pair's clearance is the
    /// lesser of its two corners', and pairs within 1e-9 m of each other tie, so a piece in the open takes its front
    /// edge.
    public static func pair(for target: PlacementTarget, among targets: [PlacementTarget], in room: Room) -> CornerPair
    {
        let corners = box(of: target).corners
        let others = targets.filter { $0.itemID != target.itemID && $0.placementClass == .floor && $0.kind != .rug }.map
        {
            box(of: $0).shape
        }
        let walls = room.walls.map(\.segment)
        func clearance(_ point: Vec2) -> Double {
            var nearest = Double.infinity
            for wall in walls { nearest = min(nearest, wall.distance(to: point)) }
            for shape in others {
                if shape.contains(point) { return 0 }
                for edge in shape.edges { nearest = min(nearest, edge.distance(to: point)) }
            }
            return nearest
        }
        let cornerClearance = corners.map(clearance)
        var best = CornerPair.adjacent[0]
        var bestClearance = -Double.infinity
        for pair in CornerPair.adjacent {
            let value = min(cornerClearance[pair.first], cornerClearance[pair.second])
            if value > bestClearance + 1e-9 {
                best = pair
                bestClearance = value
            }
        }
        return best
    }

    /// The pose `points` give, their heights already dropped.
    ///
    /// `.twoCorners` reads `points` as the pair's corners in order: the yaw turns the pair's direction in the box onto
    /// the direction from the first point to the second, and the center is the points' midpoint less the pair's
    /// midpoint in the box, turned, which for an edge is half the box's other dimension toward its inside.
    /// `lengthDifference` is the pinched distance less the pair's length in the box. `orderInDoubt` is true when the
    /// pose grades far against the target's ghost while the pose from the points swapped grades near or placed.
    /// `.across` gives the midpoint, compared with `size.width`; `.base` and `.plumb` give the point. `.diagonal`
    /// throws `wrongCount`: it is Task 5's.
    public static func pose(
        from points: [Vec2], method: TouchMethod, pair: CornerPair, target: PlacementTarget
    ) throws -> TouchGeometry {
        guard method != .diagonal, points.count == method.pinchCount else { throw TouchError.wrongCount }
        guard points.allSatisfy(\.isFinite) else { throw TouchError.notFinite }
        if points.count == 2, points[0].distance(to: points[1]) < PlacementConstants.minimumPinchSeparation {
            throw TouchError.pointsTooClose
        }
        switch method {
        case .base, .plumb:
            return TouchGeometry(pose: PlacementPose(center: points[0]))
        case .across:
            let difference = points[0].distance(to: points[1]) - target.size.width
            return TouchGeometry(
                pose: PlacementPose(center: (points[0] + points[1]) * 0.5), lengthDifference: difference,
                needsCheck: mismatched(difference))
        case .twoCorners:
            let first = ((pair.first % 4) + 4) % 4
            let second = ((pair.second % 4) + 4) % 4
            guard first != second else { throw TouchError.wrongCount }
            let local = OrientedBox(center: .zero, width: target.size.width, depth: target.size.depth, yawDegrees: 0)
                .corners
            let pose = twoCornerPose(points[0], points[1], local: (local[first], local[second]))
            let difference = points[0].distance(to: points[1]) - local[first].distance(to: local[second])
            let swapped = twoCornerPose(points[1], points[0], local: (local[first], local[second]))
            let orderInDoubt =
                grade(pose, against: target) == .far && grade(swapped, against: target) >= .near
            return TouchGeometry(
                pose: pose, lengthDifference: difference, needsCheck: mismatched(difference),
                orderInDoubt: orderInDoubt)
        case .diagonal:
            throw TouchError.wrongCount
        }
    }

    /// Where the pair's corners are for `pose`, for tests and for the ghost's marks.
    public static func corners(_ pair: CornerPair, of pose: PlacementPose, size: ItemSize, fallbackYaw: Double)
        -> [Vec2]
    {
        let corners = pose.box(size: size, fallbackYaw: fallbackYaw).corners
        return [corners[((pair.first % 4) + 4) % 4], corners[((pair.second % 4) + 4) % 4]]
    }

    /// The pose that puts the box's `local` corners (at yaw 0, centered on the origin) on `a` then `b`.
    private static func twoCornerPose(_ a: Vec2, _ b: Vec2, local: (Vec2, Vec2)) -> PlacementPose {
        let yaw = Angle.normalized(heading(b - a) - heading(local.1 - local.0))
        let localMidpoint = (local.0 + local.1) * 0.5
        return PlacementPose(center: (a + b) * 0.5 - localMidpoint.rotated(byDegrees: yaw), yawDegrees: yaw)
    }

    /// The yaw that turns +z onto `vector`, counterclockwise from above: (0, 1) is 0 and (1, 0) is 90.
    private static func heading(_ vector: Vec2) -> Double {
        atan2(vector.x, vector.z) * 180 / .pi
    }

    private static func mismatched(_ difference: Double) -> Bool {
        abs(difference) > PlacementConstants.cornerMismatch
    }

    private static func grade(_ pose: PlacementPose, against target: PlacementTarget) -> PlacementGrade {
        PlacementGrade.of(
            PlacementError.between(target: target.pose, measured: pose, symmetry: target.yawSymmetry),
            class: target.placementClass)
    }

    private static func box(of target: PlacementTarget) -> OrientedBox {
        target.pose.box(size: target.size, fallbackYaw: target.designed.yawDegrees ?? 0)
    }
}

/// The part of a target's footprint a measured footprint covers, drawn solid in the grade's color (decision 1296).
public enum PlacementFill {
    /// The part of `target` that `measured` covers; empty when either box has a non-finite corner.
    public static func covered(target: OrientedBox, measured: OrientedBox) -> Polygon {
        let targetCorners = target.corners
        let measuredCorners = measured.corners
        guard (targetCorners + measuredCorners).allSatisfy(\.isFinite) else { return Polygon(vertices: []) }
        return Polygon(vertices: targetCorners).clipped(toConvex: measuredCorners)
    }

    /// Its area over the target's, in 0...1; 0 for a target with no area.
    public static func fraction(target: OrientedBox, measured: OrientedBox) -> Double {
        let area = abs(target.width * target.depth)
        guard area.isFinite, area > 1e-12 else { return 0 }
        let fraction = covered(target: target, measured: measured).area / area
        guard fraction.isFinite else { return 0 }
        return min(max(fraction, 0), 1)
    }
}
