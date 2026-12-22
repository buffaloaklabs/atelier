import Foundation

/// What is left to do to bring a measured piece to its target: each part is target minus measured, in the room's
/// frame (decision 1290).
public struct PlacementError: Sendable, Equatable {
    /// The move on the floor plane from the measured center to the target's.
    public var slide: Vec2
    /// The turn to the target the shorter way, counterclockwise from above as `yawDegrees`; nil when either pose has
    /// no yaw or the piece looks the same at every turn.
    public var turnDegrees: Double?
    /// How far to raise the piece's bottom (negative to lower it); nil unless both poses carry an elevation.
    public var rise: Double?
    /// The tilt to the target the shorter way; nil unless both poses carry one.
    public var tiltDegrees: Double?

    public init(slide: Vec2, turnDegrees: Double? = nil, rise: Double? = nil, tiltDegrees: Double? = nil) {
        self.slide = slide
        self.turnDegrees = turnDegrees
        self.rise = rise
        self.tiltDegrees = tiltDegrees
    }

    /// The slide's length.
    public var distance: Double { slide.length }

    /// The error from `measured` to `target`. Under `symmetry` the measured yaw is taken as the candidate nearest the
    /// target's: a half turn resolves within ±90°, a quarter turn within ±45°.
    public static func between(
        target: PlacementPose, measured: PlacementPose, symmetry: YawSymmetry = .none
    ) -> PlacementError {
        var turn: Double?
        if let targetYaw = target.yawDegrees, let measuredYaw = measured.yawDegrees {
            switch symmetry {
            case .none: turn = shorterTurn(targetYaw - measuredYaw, period: 360)
            case .halfTurn: turn = shorterTurn(targetYaw - measuredYaw, period: 180)
            case .quarterTurn: turn = shorterTurn(targetYaw - measuredYaw, period: 90)
            case .any: turn = nil
            }
        }
        var rise: Double?
        if let targetElevation = target.elevation, let measuredElevation = measured.elevation {
            rise = targetElevation - measuredElevation
        }
        var tilt: Double?
        if let targetTilt = target.tiltDegrees, let measuredTilt = measured.tiltDegrees {
            tilt = shorterTurn(targetTilt - measuredTilt, period: 360)
        }
        return PlacementError(slide: target.center - measured.center, turnDegrees: turn, rise: rise, tiltDegrees: tilt)
    }

    /// The slide along `facing`'s right and along `facing`. Right is `facing` turned 90° clockwise from above, as
    /// `AlignmentSession.nudge` reads it. `facing` is normalized first, so any length gives meters; a zero `facing`
    /// gives zero parts.
    public func components(facing: Vec2) -> (right: Double, away: Double) {
        let unit = facing.normalized
        return (right: slide.dot(unit.rotated(byDegrees: -90)), away: slide.dot(unit))
    }

    /// `degrees` moved into [-period / 2, period / 2]; a non-finite input stays non-finite.
    private static func shorterTurn(_ degrees: Double, period: Double) -> Double {
        let result = degrees.remainder(dividingBy: period)
        return result == 0 ? 0 : result
    }
}

/// How close a piece is to its target: far, near or placed, in that order (decisions 1291 and 1292).
public enum PlacementGrade: String, Codable, Sendable, Comparable {
    case far
    case near
    case placed

    private var rank: Int {
        switch self {
        case .far: 0
        case .near: 1
        case .placed: 2
        }
    }

    public static func < (lhs: PlacementGrade, rhs: PlacementGrade) -> Bool {
        lhs.rank < rhs.rank
    }
}

extension PlacementGrade {
    /// The worst of the slide's, the turn's, the rise's and the tilt's grades; a nil part does not grade. With
    /// `previous == .placed` the leave tolerances stand in for the placed ones. `gradesTilt: false` leaves the tilt
    /// out.
    ///
    /// A floor or surface piece grades its slide and turn, a wall piece its slide (along the wall, projected by the
    /// caller), turn, rise and tilt, and a ceiling piece its slide alone. Any non-finite part grades far.
    public static func of(
        _ error: PlacementError, class placementClass: PlacementClass, previous: PlacementGrade? = nil,
        gradesTilt: Bool = true
    ) -> PlacementGrade {
        let holding = previous == .placed
        var grades = [
            part(
                error.distance, placed: holding ? PlacementConstants.leaveSlide : PlacementConstants.placedSlide,
                near: PlacementConstants.nearSlide)
        ]
        if placementClass != .ceiling, let turn = error.turnDegrees {
            grades.append(
                part(
                    abs(turn),
                    placed: holding ? PlacementConstants.leaveTurnDegrees : PlacementConstants.placedTurnDegrees,
                    near: PlacementConstants.nearTurnDegrees))
        }
        if placementClass == .wall {
            if let rise = error.rise {
                grades.append(
                    part(
                        abs(rise), placed: holding ? PlacementConstants.leaveRise : PlacementConstants.placedRise,
                        near: PlacementConstants.nearRise))
            }
            if gradesTilt, let tilt = error.tiltDegrees {
                grades.append(
                    part(
                        abs(tilt),
                        placed: holding ? PlacementConstants.leaveTiltDegrees : PlacementConstants.placedTiltDegrees,
                        near: PlacementConstants.nearTiltDegrees))
            }
        }
        return grades.min() ?? .far
    }

    /// How far along the way from cold to near a far piece is: the least over the parts `of` grades for the class, so a
    /// piece on its spot but turned away stays cold.
    ///
    /// Each part is 0 at its cold limit (`coldDistance`, `coldTurnDegrees`, `coldRise`, `coldTiltDegrees`) or beyond, 1
    /// at its near limit or nearer, linear between, and 0 when it is not finite; a nil part does not count.
    public static func warmth(
        of error: PlacementError, class placementClass: PlacementClass, gradesTilt: Bool = true
    ) -> Double {
        var least = warmth(
            error.distance, near: PlacementConstants.nearSlide, cold: PlacementConstants.coldDistance)
        if placementClass != .ceiling, let turn = error.turnDegrees {
            least = min(
                least,
                warmth(turn, near: PlacementConstants.nearTurnDegrees, cold: PlacementConstants.coldTurnDegrees))
        }
        if placementClass == .wall {
            if let rise = error.rise {
                least = min(least, warmth(rise, near: PlacementConstants.nearRise, cold: PlacementConstants.coldRise))
            }
            if gradesTilt, let tilt = error.tiltDegrees {
                least = min(
                    least,
                    warmth(tilt, near: PlacementConstants.nearTiltDegrees, cold: PlacementConstants.coldTiltDegrees))
            }
        }
        return least
    }

    /// One part's warmth, whatever its sign.
    private static func warmth(_ part: Double, near: Double, cold: Double) -> Double {
        guard part.isFinite else { return 0 }
        return min(max((cold - abs(part)) / (cold - near), 0), 1)
    }

    /// One part's grade: placed within `placed`, near within `near`, else far; a non-finite magnitude is far.
    private static func part(_ magnitude: Double, placed: Double, near: Double) -> PlacementGrade {
        guard magnitude.isFinite else { return .far }
        if magnitude <= placed { return .placed }
        if magnitude <= near { return .near }
        return .far
    }
}
