import Foundation

/// A zone's focal axis: the line `symmetry` and `focalAxisOffset` read (`ARCHITECTURE.md`, "Profile fit"), and the
/// search under a profile that seeks it (`DesignProfile.seeksAxis`) places the main group about.
///
/// The axis passes through the focal point's position, read as `focalPosition(of:layout:room:)` reads it, along the
/// focal item's facing, a feature's front normal, or the inward normal of an opening's or a wall point's wall.
/// `normal` is `direction` turned a quarter, `(−z, x)`, so a lateral offset is signed: positive on the side `normal`
/// points to.
public struct FocalAxis: Sendable, Equatable {
    /// The focal point's position.
    public var origin: Vec2
    /// The axis's unit direction.
    public var direction: Vec2

    public init(origin: Vec2, direction: Vec2) {
        self.origin = origin
        self.direction = direction
    }

    /// The axis's unit perpendicular, `(−z, x)` of `direction`.
    public var normal: Vec2 { Vec2(x: -direction.z, z: direction.x) }

    /// The farthest a balancing pose or move takes a piece from where it was proposed or stands, sideways: 1.0 m.
    /// Source: interpretation (decision 341): about the depth of a sofa and its legroom, so a pose stays near the
    /// relation that offered it.
    public static let balanceReach = 1.0

    /// The axis of `focal` in `layout` and `room`; `nil` when the focal point names nothing placed or known, or its
    /// direction has zero length.
    public static func of(_ focal: FocalPoint, layout: Layout, room: Room) -> FocalAxis? {
        guard let origin = focalPosition(of: focal, layout: layout, room: room),
            let axis = direction(of: focal, layout: layout, room: room), axis.length > 1e-9
        else { return nil }
        return FocalAxis(origin: origin, direction: axis.normalized)
    }

    /// The direction of a focal point's axis, not normalized: an item's facing, a feature's front normal, or the
    /// inward normal of the wall an opening or a wall point is on.
    static func direction(of focal: FocalPoint, layout: Layout, room: Room) -> Vec2? {
        switch focal {
        case .item(let id): layout.item(id)?.footprint.forward
        case .feature(let id): room.fixedFeature(id)?.footprint.forward
        case .opening(let id): room.opening(id).flatMap { room.wall($0.wallID) }?.inwardNormal
        case .wallPoint(let wallID, _): room.wall(wallID)?.inwardNormal
        }
    }

    /// The signed distance of `point` from the axis along `normal`.
    public func lateral(of point: Vec2) -> Double {
        (point - origin).dot(normal)
    }

    /// `point`'s mirror image across the axis.
    public func mirror(_ point: Vec2) -> Vec2 {
        let offset = point - origin
        return origin + direction * (2 * offset.dot(direction)) - offset
    }

    /// The yaw whose facing is `yawDegrees`'s facing mirrored across the axis, in [0, 360): a chair facing the axis
    /// from one side faces it from the other.
    public func mirror(yawDegrees: Double) -> Double {
        let radians = yawDegrees * .pi / 180
        let forward = Vec2(x: sin(radians), z: cos(radians))
        let mirrored = direction * (2 * forward.dot(direction)) - forward
        let yaw = atan2(mirrored.x, mirrored.z) * 180 / .pi
        // A facing on or across the axis comes back within rounding of a whole degree; it is returned clean.
        let clean = (yaw * 1e6).rounded() / 1e6
        return Angle.normalized(clean)
    }

    /// The pieces `focalAxisOffset` reads: lounge seats, coffee tables and ottomans.
    public static func isGroupPiece(_ item: PlacedItem) -> Bool {
        item.kind.isLoungeSeat || item.kind == .coffeeTable || item.kind == .ottoman
    }

    /// The area-weighted lateral offset of `pieces` from the axis, Σ Aᵢ lᵢ / Σ Aᵢ with A the footprint area (width ×
    /// depth): `focalAxisOffset` with its sign; `nil` when they have no area.
    public func signedOffset(of pieces: [PlacedItem]) -> Double? {
        var weighted = 0.0
        var area = 0.0
        for piece in pieces {
            let pieceArea = piece.size.width * piece.size.depth
            weighted += pieceArea * lateral(of: piece.position)
            area += pieceArea
        }
        return area > 1e-12 ? weighted / area : nil
    }

    /// The lateral position at which a piece of footprint `area` zeros the area-weighted lateral offset of `pieces`
    /// with it: −Σ Aᵢ lᵢ / `area`; `nil` when `area` is not above zero.
    public func balancingLateral(of pieces: [PlacedItem], addingArea area: Double) -> Double? {
        guard area > 1e-12 else { return nil }
        let weighted = pieces.reduce(0.0) { $0 + $1.size.width * $1.size.depth * lateral(of: $1.position) }
        return -weighted / area
    }
}
