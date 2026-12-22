import Foundation

/// A wall piece's front face in its wall's plane: `s` along the viewer's right, `h` above the floor (decision 1297).
///
/// The plane is vertical, runs along the wall and passes through the target's center; the viewer faces the wall, so
/// faces `-forward` of the target's box, and their right is that direction turned 90° clockwise from above.
public struct WallPieceFace: Sendable, Equatable {
    /// The plan point where s = 0: the target's center.
    public var origin: Vec2
    /// The unit vector along `s`: the viewer's right as they face the piece.
    public var viewerRight: Vec2
    /// The unit vector out of the wall, the target box's `forward`.
    var outward: Vec2
    /// From the plane out to the piece's front: half its depth.
    var frontOffset: Double

    /// From `target.pose`'s yaw, else the designed yaw.
    public init(target: PlacementTarget) {
        let forward = target.pose.box(size: target.size, fallbackYaw: target.designed.yawDegrees ?? 0).forward
        origin = target.pose.center
        outward = forward
        frontOffset = target.size.depth / 2
        viewerRight = (forward * -1).rotated(byDegrees: -90)
    }

    /// The face of `pose` as a box in (s, h): center (s, elevation + height / 2), `width` along s, `depth` the height,
    /// turned by the tilt, so its corners are the face's. `OrientedBox` turns clockwise in (s, h) with h up, so its yaw
    /// is the tilt negated; a pose with no elevation or tilt takes 0.
    public func box(of pose: PlacementPose, size: ItemSize) -> OrientedBox {
        OrientedBox(
            center: Vec2(x: s(of: pose.center), z: (pose.elevation ?? 0) + size.height / 2), width: size.width,
            depth: size.height, yawDegrees: -(pose.tiltDegrees ?? 0))
    }

    /// A point of the plane in the room, (x, h, z), in the plane through the target's center.
    public func point(s: Double, h: Double) -> SIMD3<Double> {
        let plan = origin + viewerRight * s
        return SIMD3(plan.x, h, plan.z)
    }

    /// A point of the plane moved out to the piece's front, where the headset draws it (decision 1302); a pinch is read
    /// in the plane itself.
    public func onFront(_ point: SIMD3<Double>) -> SIMD3<Double> {
        point + SIMD3(outward.x, 0, outward.z) * frontOffset
    }

    /// A plan point's `s`.
    func s(of plan: Vec2) -> Double {
        (plan - origin).dot(viewerRight)
    }

    /// A plan point's distance out of the plane, positive into the room.
    func depth(of plan: Vec2) -> Double {
        (plan - origin).dot(outward)
    }
}

/// A wall piece's pose from two pinches on its corners, top-left then bottom-right as seen facing it (decision 1297).
public enum WallRegistration {
    /// The top-left and bottom-right corners of `pose`'s face, in the room, in its wall's plane through the target's
    /// center. A pose with no elevation takes the target's, with no tilt 0.
    public static func corners(of pose: PlacementPose, target: PlacementTarget) -> [SIMD3<Double>] {
        let face = WallPieceFace(target: target)
        let center = face.s(of: pose.center)
        let middle = (pose.elevation ?? target.pose.elevation ?? 0) + target.size.height / 2
        let radians = (pose.tiltDegrees ?? 0) * .pi / 180
        let halfWidth = target.size.width / 2
        let halfHeight = target.size.height / 2
        // Top-left is (-w/2, +h/2) in (s, h); bottom-right is its opposite. Counterclockwise as seen facing it.
        let ds = -halfWidth * cos(radians) - halfHeight * sin(radians)
        let dh = -halfWidth * sin(radians) + halfHeight * cos(radians)
        return [
            face.point(s: center + ds, h: middle + dh),
            face.point(s: center - ds, h: middle - dh),
        ]
    }

    /// The pose two pinches give: top-left first, then bottom-right. The center along the wall is the pinches'
    /// mean `s`, the elevation their mean height less half the piece's height, the tilt the pinched diagonal's
    /// angle less the piece's own. The measured center stays in the target's wall plane. Throws `noWall` for a
    /// target with no `wallID`, `offTheWall` when either pinch is more than `maximumOffWall` from the plane.
    ///
    /// Refusals come in this order: not two pinches (`wrongCount`), a non-finite coordinate (`notFinite`), `noWall`,
    /// `offTheWall`, and two pinches nearer each other in the plane than `minimumPinchSeparation` (`pointsTooClose`).
    /// Each pinch's depth out of the plane is then dropped. The yaw is the target's: the piece hangs on its wall.
    /// `lengthDifference` is the pinched distance in the plane less the piece's diagonal, and `needsCheck` is true
    /// past `cornerMismatch`. `orderInDoubt` is true when the tilt is past `orderTiltDegrees`, as it is with the
    /// corners swapped or the other diagonal pinched. `tiltPrecisionDegrees` is `tiltPrecisionDegrees(size:)`.
    public static func pose(from points: [SIMD3<Double>], target: PlacementTarget) throws -> TouchGeometry {
        guard points.count == 2 else { throw TouchError.wrongCount }
        guard points.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }) else {
            throw TouchError.notFinite
        }
        guard target.wallID != nil else { throw TouchError.noWall }
        let face = WallPieceFace(target: target)
        guard face.origin.isFinite, face.viewerRight.isFinite else { throw TouchError.notFinite }
        let plan = points.map { Vec2(x: $0.x, z: $0.z) }
        guard plan.allSatisfy({ abs(face.depth(of: $0)) <= PlacementConstants.maximumOffWall + 1e-12 }) else {
            throw TouchError.offTheWall
        }
        let first = Vec2(x: face.s(of: plan[0]), z: points[0].y)
        let second = Vec2(x: face.s(of: plan[1]), z: points[1].y)
        let pinched = first.distance(to: second)
        guard pinched >= PlacementConstants.minimumPinchSeparation else { throw TouchError.pointsTooClose }

        let size = target.size
        let along = (first.x + second.x) / 2
        let middle = (first.z + second.z) / 2
        let pinchedAngle = atan2(second.z - first.z, second.x - first.x) * 180 / .pi
        let ownAngle = atan2(-size.height, size.width) * 180 / .pi
        var tilt = (pinchedAngle - ownAngle).remainder(dividingBy: 360)
        if tilt == 0 { tilt = 0 }
        let pose = PlacementPose(
            center: face.origin + face.viewerRight * along, yawDegrees: target.pose.yawDegrees,
            elevation: middle - size.height / 2, tiltDegrees: tilt)
        let difference = pinched - (size.width * size.width + size.height * size.height).squareRoot()
        return TouchGeometry(
            pose: pose, lengthDifference: difference,
            needsCheck: abs(difference) > PlacementConstants.cornerMismatch,
            orderInDoubt: abs(tilt) > PlacementConstants.orderTiltDegrees,
            tiltPrecisionDegrees: tiltPrecisionDegrees(size: size))
    }

    /// `atan(√2 × touchPrecision / diagonal)` in degrees: what two pinches can resolve.
    ///
    /// Two pinches each off by `touchPrecision` at right angles to the diagonal turn it by at most that. The diagonal
    /// is the face's, `√(width² + height²)`.
    public static func tiltPrecisionDegrees(size: ItemSize) -> Double {
        let diagonal = (size.width * size.width + size.height * size.height).squareRoot()
        return atan(2.0.squareRoot() * PlacementConstants.touchPrecision / diagonal) * 180 / .pi
    }

    /// Whether two pinches on a piece this size resolve its tilt to `placedTiltDegrees`; when they do not, the tilt
    /// does not grade.
    public static func resolvesTilt(size: ItemSize) -> Bool {
        tiltPrecisionDegrees(size: size) <= PlacementConstants.placedTiltDegrees
    }
}
