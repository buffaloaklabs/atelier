import Foundation

/// Where a room's plan lies on a real floor: a turn about +y by `yawDegrees` (counterclockwise from above, as every yaw
/// in the frame), then a slide by `translation`, mapping room meters to the world's floor meters (decision 520).
public struct AlignmentTransform: Codable, Sendable, Equatable {
    /// The turn about +y, counterclockwise from above, in [0, 360).
    public var yawDegrees: Double
    /// The world floor point the room's origin lands on (x, z).
    public var translation: Vec2

    public init(yawDegrees: Double, translation: Vec2) {
        self.yawDegrees = Angle.normalized(yawDegrees)
        self.translation = translation
    }

    public static let identity = AlignmentTransform(yawDegrees: 0, translation: .zero)

    /// `roomPoint` turned by the yaw, then slid by the translation.
    public func apply(_ roomPoint: Vec2) -> Vec2 {
        roomPoint.rotated(byDegrees: yawDegrees) + translation
    }

    public func apply(_ segment: Segment) -> Segment {
        Segment(a: apply(segment.a), b: apply(segment.b))
    }

    /// The transform that takes world points back to the room.
    public var inverse: AlignmentTransform {
        AlignmentTransform(yawDegrees: -yawDegrees, translation: (-translation).rotated(byDegrees: -yawDegrees))
    }

    /// This transform followed by a turn of `degrees` about the world point `worldPivot`, which stays where it is.
    public func turned(byDegrees degrees: Double, about worldPivot: Vec2) -> AlignmentTransform {
        AlignmentTransform(
            yawDegrees: yawDegrees + degrees,
            translation: (translation - worldPivot).rotated(byDegrees: degrees) + worldPivot)
    }

    /// This transform followed by a slide of `worldOffset` on the floor.
    public func slid(by worldOffset: Vec2) -> AlignmentTransform {
        AlignmentTransform(yawDegrees: yawDegrees, translation: translation + worldOffset)
    }

    /// How far apart the two transforms put `roomPoint`, and the smaller angle between their yaws, in [0, 180].
    public func distance(to other: AlignmentTransform, at roomPoint: Vec2) -> (meters: Double, degrees: Double) {
        let meters = apply(roomPoint).distance(to: other.apply(roomPoint))
        let difference = Angle.normalized(yawDegrees - other.yawDegrees)
        return (meters, min(difference, 360 - difference))
    }
}

/// A vertical line where two of the room's walls meet: every outline vertex, reflex ones included (decision 520).
public struct PlanCorner: Sendable, Equatable {
    public var vertex: Vec2
    /// The wall ending at the corner, then the wall starting there, in the outline's counterclockwise order.
    public var wallIDs: [String]
    /// Whether the interior angle is over 180°, as at the inner corner of an L-shaped room.
    public var isReflex: Bool

    public init(vertex: Vec2, wallIDs: [String], isReflex: Bool) {
        self.vertex = vertex
        self.wallIDs = wallIDs
        self.isReflex = isReflex
    }
}

/// The transform two corners give, and how far the real room differs from the plan between them.
public struct CornerAlignment: Sendable, Equatable {
    public var transform: AlignmentTransform
    /// The world distance between the two corners minus the plan's, in meters.
    public var distanceDifference: Double
    /// Whether the person is asked to check that they pinched the right corners, in the right order: the distance
    /// differs by more than `RoomAlignment.cornerWarningDifference` either way, or `orderInDoubt`.
    public var needsCheck: Bool
    /// Whether, against the detected walls given, the two corners pinched the other way round fit as well or better:
    /// a pair pinched in the wrong order turns the plan 180° about their middle.
    public var orderInDoubt: Bool

    public init(transform: AlignmentTransform, distanceDifference: Double, needsCheck: Bool, orderInDoubt: Bool = false)
    {
        self.transform = transform
        self.distanceDifference = distanceDifference
        self.needsCheck = needsCheck
        self.orderInDoubt = orderInDoubt
    }
}

public enum CornerAlignmentError: Error, Sendable, Equatable {
    case needTwoCorners
    /// The two corners, on the plan or in the world, are closer than `RoomAlignment.minimumCornerDistance`.
    case tooClose(meters: Double)
    /// A corner is not a finite point within `RoomAlignment.maximumCoordinate` of the origin.
    case invalidPoint
}

/// Placing a room's plan on the real floor (decisions 520 and 521).
public enum RoomAlignment {
    /// One turn of a nudge, in degrees.
    public static let nudgeTurnDegrees = 0.5
    /// One slide of a nudge, in meters.
    public static let nudgeSlide = 0.01
    /// Two corners closer than this, on the plan or between the pinched points, are refused (meters).
    public static let minimumCornerDistance = 1.0
    /// A difference between the world and plan distances of two corners over this asks for a check (meters).
    public static let cornerWarningDifference = 0.10
    /// No point taken in is farther than this from the origin along either axis, as a room's outline (meters).
    public static let maximumCoordinate = 1000.0

    /// Whether `point` is finite and within `maximumCoordinate` on both axes.
    static func isUsable(_ point: Vec2) -> Bool {
        point.isFinite && abs(point.x) <= maximumCoordinate && abs(point.z) <= maximumCoordinate
    }

    /// The yaw that turns `from`'s direction onto `to`'s, counterclockwise from above, in [0, 360).
    public static func yaw(from: Vec2, to: Vec2) -> Double {
        Angle.normalized(heading(of: to) - heading(of: from))
    }

    /// A direction's yaw from +z, counterclockwise from above: (0, 1) is 0 and (1, 0) is 90.
    static func heading(of direction: Vec2) -> Double {
        atan2(direction.x, direction.z) * 180 / .pi
    }

    /// Every corner of a validated room, one per outline vertex, in wall order: each wall's end, where the next wall
    /// starts.
    public static func corners(of room: Room) -> [PlanCorner] {
        let walls = room.walls
        guard walls.count >= 3 else { return [] }
        return walls.indices.map { index in
            let incoming = walls[index]
            let outgoing = walls[(index + 1) % walls.count]
            let turn = incoming.segment.direction.cross(outgoing.segment.direction)
            return PlanCorner(vertex: incoming.end, wallIDs: [incoming.id, outgoing.id], isReflex: turn > 1e-9)
        }
    }

    /// The corners at the two ends of the longest wall (the first, on a tie), start then end; `nil` for a room with
    /// fewer than three walls.
    public static func defaultCornerPair(in room: Room) -> (PlanCorner, PlanCorner)? {
        let corners = corners(of: room)
        guard !corners.isEmpty else { return nil }
        var longest = 0
        for index in room.walls.indices where room.walls[index].length > room.walls[longest].length {
            longest = index
        }
        let count = room.walls.count
        return (corners[(longest + count - 1) % count], corners[longest])
    }

    /// The transform that turns the plan pair's direction onto the world pair's and slides the plan pair's midpoint
    /// onto the world pair's, so a difference in length is split between the two corners. With `walls`, the plan and
    /// the walls detected so far, both orders of the pinched corners are scored as the fit scores a placement, and
    /// `orderInDoubt` is set when the other order fits as well or better.
    public static func fromCorners(
        plan: [Vec2], world: [Vec2], walls: (plan: AlignmentPlan, detected: [DetectedWall])? = nil
    ) throws(CornerAlignmentError) -> CornerAlignment {
        guard plan.count == 2, world.count == 2 else { throw .needTwoCorners }
        guard (plan + world).allSatisfy(isUsable) else { throw .invalidPoint }
        let alignment = try placing(plan: plan, world: world)
        guard let walls else { return alignment }
        let detected = usableSegments(walls.detected)
        guard !detected.isEmpty else { return alignment }
        let scorer = FitScorer(plan: walls.plan, detected: detected)
        let swapped = try placing(plan: plan, world: [world[1], world[0]])
        let given = scorer.score(alignment.transform).score
        guard given > 0 || scorer.score(swapped.transform).score > 0 else { return alignment }
        let inDoubt = scorer.score(swapped.transform).score >= given
        return CornerAlignment(
            transform: alignment.transform, distanceDifference: alignment.distanceDifference,
            needsCheck: alignment.needsCheck || inDoubt, orderInDoubt: inDoubt)
    }

    /// `fromCorners` without the walls.
    static func placing(plan: [Vec2], world: [Vec2]) throws(CornerAlignmentError) -> CornerAlignment {
        let planSpan = plan[1] - plan[0]
        let worldSpan = world[1] - world[0]
        guard planSpan.length >= minimumCornerDistance else { throw .tooClose(meters: planSpan.length) }
        guard worldSpan.length >= minimumCornerDistance else { throw .tooClose(meters: worldSpan.length) }
        let yaw = yaw(from: planSpan, to: worldSpan)
        let planMiddle = (plan[0] + plan[1]) * 0.5
        let worldMiddle = (world[0] + world[1]) * 0.5
        let transform = AlignmentTransform(
            yawDegrees: yaw, translation: worldMiddle - planMiddle.rotated(byDegrees: yaw))
        let difference = worldSpan.length - planSpan.length
        return CornerAlignment(
            transform: transform, distanceDifference: difference,
            needsCheck: abs(difference) > cornerWarningDifference)
    }
}
