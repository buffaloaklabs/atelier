import Foundation

/// A door, window, passage or closet door in one wall.
///
/// Capture reports every door as `door`: neither device can tell a closet door from a door, or how a door moves. A
/// person says which doors are closet doors, and how each door moves (`swing`); `Room.annotationGaps` lists every door
/// still without a swing.
public struct Opening: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// A door into the room. Capture reports every door as this kind.
        case door
        case window
        /// An open way in with no door, such as an archway.
        case passage
        /// A door into a closet, as a person says; capture never reports one.
        case closetDoor
    }

    public var id: String
    public var kind: Kind
    public var wallID: String
    /// Meters from the wall's `start` to the opening's near edge.
    public var offset: Double
    public var width: Double
    public var sillHeight: Double
    public var height: Double
    /// How a door moves. Capture never supplies it; a person annotates it.
    public var swing: DoorSwing?
    /// Whether the capture observed this opening, the extractor inferred it, or a person entered or confirmed it;
    /// `nil` when unknown. Nothing that measures reads it.
    public var origin: ElementOrigin?
    /// Whether a door or closet door has glass a covering can go on (decision 881), as a person says through
    /// `RoomAnswer.glazed`; the MagicPlan importer may propose it, never set it. `nil` when nobody has said. Nothing
    /// that measures reads it.
    public var glazed: Bool?
    /// The source's own ID for this opening: for a MagicPlan room, the floor-level `<symbolInstance>`'s `uid`
    /// (decision 881), which joins it to the house project's window board. Nothing that measures reads it.
    public var sourceUID: String?

    public init(
        id: String,
        kind: Kind,
        wallID: String,
        offset: Double,
        width: Double,
        sillHeight: Double,
        height: Double,
        swing: DoorSwing? = nil,
        origin: ElementOrigin? = nil,
        glazed: Bool? = nil,
        sourceUID: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.wallID = wallID
        self.offset = offset
        self.width = width
        self.sillHeight = sillHeight
        self.height = height
        self.swing = swing
        self.origin = origin
        self.glazed = glazed
        self.sourceUID = sourceUID
    }

    /// Whether a covering may go on this opening (decision 881): a window, or a door or closet door with glass.
    public var canTakeCovering: Bool {
        kind == .window || (isDoor && glazed == true)
    }

    /// Whether this opening is a door or a closet door, the kinds that can carry a `swing`.
    public var isDoor: Bool {
        kind == .door || kind == .closetDoor
    }

    /// Whether a person walks through this opening: a door, passage or closet door whose sill is at most `maximumSill`
    /// above the floor (`RuleConstants.walkableSillMaximum`, one stair step). A window never is; a door, passage or
    /// closet door set higher is a pass-through, open above a stretch of wall (decision 631).
    public func isWalkable(maximumSill: Double = RuleConstants.standard.walkableSillMaximum) -> Bool {
        kind != .window && reachesFloor(maximumSill: maximumSill)
    }

    /// Whether this opening, of any kind, runs down to the floor: its sill is at most `maximumSill` above it
    /// (`RuleConstants.walkableSillMaximum`, one stair step), so no wall worth seeing stands under it. A window, door,
    /// passage or closet door set higher keeps a stretch of wall below its sill, as `ShellGeometry` builds it (decisions
    /// 630 and 690).
    public func reachesFloor(maximumSill: Double = RuleConstants.standard.walkableSillMaximum) -> Bool {
        sillHeight <= maximumSill + 1e-9
    }

    /// Whether this opening is a way into the room: a door or passage a person walks through (`isWalkable`). Closet
    /// doors and windows never are.
    public func isWayIn(maximumSill: Double = RuleConstants.standard.walkableSillMaximum) -> Bool {
        (kind == .door || kind == .passage) && isWalkable(maximumSill: maximumSill)
    }

    /// The opening's span along its wall, from the end nearer the wall's `start` to the far end, or `nil` when
    /// `wallID` names no wall of `room` (validation reports that).
    public func segment(in room: Room) -> Segment? {
        guard let wall = room.wall(wallID) else { return nil }
        let start = wall.segment.point(at: offset)
        return Segment(a: start, b: start + wall.segment.direction * width)
    }

    /// The unit normal of the opening's wall that points into the room, or `nil` when `wallID` names no wall.
    public func inwardNormal(in room: Room) -> Vec2? {
        room.wall(wallID)?.inwardNormal
    }

    /// The leaves a hinged door swings on, each the end of the opening its hinge is at and its width, whichever way
    /// the door swings; empty for a window, a passage, and a sliding, pocket or bifold door.
    ///
    /// An annotated hinged door has one leaf as wide as the opening, at its hinge. A hinged pair (`DoorSwing.leaves` is
    /// `pair`: French doors, a pair of closet doors) has two, each half the opening's width, one hinged at each end
    /// (decision 860). A door without an annotation is read as one full-width leaf hinged at either end, so it yields
    /// both readings; so does a hinged single door missing its hinge, which only an unvalidated room can hold.
    public var hingedLeaves: [(hinge: DoorSwing.Hinge, width: Double)] {
        guard isDoor else { return [] }
        guard let swing else { return [(.nearStart, width), (.nearEnd, width)] }
        guard swing.style == .hinged else { return [] }
        if swing.isPair { return [(.nearStart, width / 2), (.nearEnd, width / 2)] }
        return swing.hinge.map { [($0, width)] } ?? [(.nearStart, width), (.nearEnd, width)]
    }

    /// The sectors a hinged, inward-swinging door sweeps across the floor, one per leaf or possible hinge, or `nil` when
    /// `wallID` names no wall.
    ///
    /// An annotated hinged inward door yields one sector hinged at the annotated end, as wide as the opening; a hinged
    /// inward pair yields two, each half the opening's width, one from each end (decision 860); a door without an
    /// annotation is treated as swinging inward from either hinge and yields both full-width sectors. Windows,
    /// passages, and doors that swing outward, slide, pocket or fold yield none. A hinged swing missing its hinge or
    /// direction, which only an unvalidated room can hold, is read as unannotated in the missing field: both hinges, or
    /// inward.
    public func swingSectors(in room: Room) -> [Sector]? {
        guard let span = segment(in: room), let inward = inwardNormal(in: room) else { return nil }
        guard swing?.direction != .outward else { return [] }
        return hingedLeaves.map { hinge, radius in
            let hingePoint = hinge == .nearStart ? span.a : span.b
            let closedDirection = hinge == .nearStart ? span.direction : -span.direction
            // Rotating the closed leaf 90° toward the room: counterclockwise (positive) when that reaches `inward`.
            let sweep = closedDirection.rotated(byDegrees: 90).dot(inward) > 0 ? 90.0 : -90.0
            return Sector(
                center: hingePoint, radius: radius, startDegrees: yawDegrees(of: closedDirection), sweepDegrees: sweep)
        }
    }

    /// The rectangle `depth` meters deep on the room side of the opening, across its full width, or `nil` when
    /// `wallID` names no wall. It is not clipped to the room outline.
    public func approachZone(in room: Room, depth: Double) -> ConvexShape? {
        guard let span = segment(in: room), let normal = inwardNormal(in: room) else { return nil }
        let inward = normal * depth
        return ConvexShape(vertices: [span.a, span.b, span.b + inward, span.a + inward])
    }

    /// `approachZone(in:depth:)` as far as it is floor of `room` in front of the opening: clipped to the room outline,
    /// without what lies beyond a partition that crosses it (decision 1660). `nil` when `wallID` names no wall.
    func approachFloor(in room: Room, depth: Double) -> Polygon? {
        guard let span = segment(in: room), let zone = approachZone(in: room, depth: depth) else { return nil }
        return room.outlinePolygon.clipped(to: zone, reachedFrom: span)
    }

    /// The point 0.3 m inside the room from the opening's center, or `nil` when `wallID` names no wall.
    public func interiorPoint(in room: Room) -> Vec2? {
        guard let span = segment(in: room), let normal = inwardNormal(in: room) else { return nil }
        return span.midpoint + normal * 0.3
    }
}

/// The yaw-convention angle of a direction: `Sector.direction(atDegrees:)` of the result is `direction`.
func yawDegrees(of direction: Vec2) -> Double {
    let degrees = atan2(direction.x, direction.z) * 180 / .pi
    return degrees < 0 ? degrees + 360 : degrees
}

/// How a door moves, as annotated by a person; capture never supplies it.
///
/// `hinge` and `direction` mean something only for a `hinged` door, and validation requires both there, except that a
/// hinged pair needs only `direction` and ignores `hinge` (decision 860). On a sliding, pocket or bifold door either
/// may be absent; when present they are accepted and ignored, except that a bifold door folds out of the room when
/// `direction` is `outward`.
///
/// `leaves` says whether the opening holds one door or a pair; absent, it holds one, so every room written before pairs
/// existed reads and writes the same. A pair is still one opening: one way in, one label.
public struct DoorSwing: Codable, Sendable, Equatable {
    public enum Style: String, Codable, Sendable, CaseIterable {
        case hinged
        case sliding
        case pocket
        case bifold
    }

    /// Which end of the opening the hinge is on, relative to the wall's `start`.
    public enum Hinge: String, Codable, Sendable, CaseIterable {
        case nearStart
        case nearEnd
    }

    public enum Direction: String, Codable, Sendable, CaseIterable {
        case inward
        case outward
    }

    /// One door in the opening, or a pair meeting in the middle (decision 860).
    public enum Leaves: String, Codable, Sendable, CaseIterable {
        case single
        /// Two doors, each half the opening's width: French doors, a pair of closet doors. A hinged pair is hinged at
        /// both ends and both leaves swing in `direction`; a bifold pair sweeps nothing, as a single bifold door does;
        /// a sliding or pocket pair is drawn and measured as a single one.
        case pair
    }

    public var style: Style
    /// Required when `style` is `hinged`, unless the door is a pair; ignored on a pair.
    public var hinge: Hinge?
    /// Required when `style` is `hinged`.
    public var direction: Direction?
    /// `pair` for two doors in one opening; absent, or `single`, for one.
    public var leaves: Leaves?

    public init(style: Style, hinge: Hinge? = nil, direction: Direction? = nil, leaves: Leaves? = nil) {
        self.style = style
        self.hinge = hinge
        self.direction = direction
        self.leaves = leaves
    }

    /// Whether this is a pair of doors in one opening.
    public var isPair: Bool {
        leaves == .pair
    }

    /// Whether a hinged swing names what it needs: a direction, and a hinge unless it is a pair. Any other style always
    /// does.
    public var isComplete: Bool {
        guard style == .hinged else { return true }
        return direction != nil && (isPair || hinge != nil)
    }
}
