import Foundation

/// The yaws an item may take under a design profile.
///
/// With no profile, or one without `allowsAngledFurniture`, they are the room's allowed yaws (`RoomDirections.yaws`),
/// exactly, for every item. Under a profile that allows angled furniture:
///
/// - **Floor furniture with a front** (floor-mounted, `FurnitureKind.hasFront`) may also take a yaw every
///   `RuleConstants.profileYawStep` (15°) from the room's main direction.
/// - **A lounge seat** (seating other than desk and dining chairs, the seats `seatingFacesFocal` and `seatFacesRoom`
///   read) whose zone has a focal point may also take the yaw that turns its front toward the focal point's position,
///   read as `RuleContext.focalPosition(of:)` reads it. A desk or dining chair faces its table, and any other piece
///   (a TV stand beside its TV) would get an arbitrary bearing, so none of them gets it.
/// - **Everything else** keeps the room's yaws: rugs, which turn off them only under `allowsRugsOffDirections`, and
///   wall-mounted and surface items, plants and lamps, which the amendment's "furniture" does not mean.
///
/// Every yaw is normalized to [0, 360). A yaw within `RoomDirections.mergeTolerance` of one already kept, measured
/// round the circle, is left out: the room's own yaws come first, then the steps, then the focal yaw, so a room's yaw is
/// always kept over an added one. The result is ascending. Never a free angle: whatever turns an item under a profile
/// turns it to one of these.
public enum ProfileYaws {
    /// The yaws `item` may take in `room` under `profile`. `zone` is the item's zone and `layout` the layout it stands
    /// in, which locates a focal item; a focal point that names nothing in `layout` or the room, or that stands at the
    /// item's own center, adds no yaw.
    public static func yaws(
        for item: PlacedItem, zone: Zone?, in room: PreparedRoom, layout: Layout, profile: DesignProfile?
    ) -> [Double] {
        yaws(for: item, zone: zone, in: room, layout: layout, angled: profile?.allowsAngledFurniture == true)
    }

    /// `yaws(for:zone:in:layout:profile:)` for a profile whose `allowsAngledFurniture` is `angled`: the set needs
    /// nothing else of the profile, so repair, which is told only whether the profile allows angles
    /// (`RepairOptions.extraYaws`), reads the same set.
    public static func yaws(
        for item: PlacedItem, zone: Zone?, in room: PreparedRoom, layout: Layout, angled: Bool
    ) -> [Double] {
        let directions = room.directions
        guard angled, gainsExtraYaws(item) else { return directions.yaws }

        var added = steps(in: room)
        if let focal = focalYaw(for: item, zone: zone, in: room, layout: layout) { added.append(focal) }

        var kept = directions.yaws
        for yaw in added
        where kept.allSatisfy({
            RoomDirections.difference($0, yaw, period: 360) > RoomDirections.mergeTolerance + 1e-9
        }) {
            kept.append(yaw)
        }
        return kept.sorted()
    }

    /// Whether `item` may take extra yaws under a profile that allows angled furniture: floor furniture with a front.
    public static func gainsExtraYaws(_ item: PlacedItem) -> Bool {
        item.mount == .floor && item.kind.hasFront
    }

    /// Whether an intent item may take extra yaws under such a profile: floor furniture with a front.
    public static func gainsExtraYaws(_ item: ItemIntent) -> Bool {
        item.mount == .floor && item.kind.hasFront
    }

    /// The yaws every `RuleConstants.profileYawStep` from the room's main direction, in step order from it; empty for a
    /// step of 0.
    public static func steps(in room: PreparedRoom) -> [Double] {
        let step = room.constants.profileYawStep
        guard step > 1e-9 else { return [] }
        let count = Int((360 / step).rounded(.up))
        return (0..<count).map { RoomDirections.clean(90 - room.directions.mainDirection + Double($0) * step) }
    }

    /// The yaw that turns a lounge seat's front toward its zone's focal point from where it stands, normalized; `nil`
    /// for any other item, a zone with no focal point, a focal point that names nothing in `layout` or the room, or one
    /// at the item's own center. Whether it is one of the item's yaws depends on the merge with the others
    /// (`yaws(for:zone:in:layout:angled:)`).
    public static func focalYaw(for item: PlacedItem, zone: Zone?, in room: PreparedRoom, layout: Layout) -> Double? {
        guard item.kind.isLoungeSeat, let focal = zone?.focalPoint,
            let target = focalPosition(of: focal, layout: layout, room: room.room)
        else { return nil }
        let toward = target - item.position
        guard toward.length > 1e-9 else { return nil }
        return RoomDirections.clean(yawDegrees(of: toward))
    }

    /// The yaw of `yaws` nearest `yaw` round the circle, the earlier on a tie within 1e-9°; `nil` for none.
    public static func nearest(to yaw: Double, in yaws: [Double]) -> Double? {
        var best: (yaw: Double, difference: Double)?
        for candidate in yaws {
            let difference = RoomDirections.difference(candidate, yaw, period: 360)
            if best.map({ difference < $0.difference - 1e-9 }) ?? true { best = (candidate, difference) }
        }
        return best?.yaw
    }

    /// The nearest of `item`'s yaws without a focal yaw (the room's yaws and the 15° steps, merged, as
    /// `yaws(for:zone:in:layout:angled:)` gives them with no zone) on each side of `yaw` (counterclockwise and
    /// clockwise), each more than `RoomDirections.mergeTolerance` from it: the two steps beside a pose's yaw, from the
    /// same set every other reader checks against, so no step merged away is offered.
    public static func neighboringYaws(of yaw: Double, for item: PlacedItem, in room: PreparedRoom, layout: Layout)
        -> [Double]
    {
        let steps = yaws(for: item, zone: nil, in: room, layout: layout, angled: true)
        var above: (yaw: Double, turn: Double)?
        var below: (yaw: Double, turn: Double)?
        for step in steps {
            var turn = (step - yaw).truncatingRemainder(dividingBy: 360)
            if turn > 180 { turn -= 360 }
            if turn <= -180 { turn += 360 }
            if turn > RoomDirections.mergeTolerance + 1e-9, above.map({ turn < $0.turn - 1e-9 }) ?? true {
                above = (step, turn)
            }
            if turn < -(RoomDirections.mergeTolerance + 1e-9), below.map({ turn > $0.turn + 1e-9 }) ?? true {
                below = (step, turn)
            }
        }
        return [above?.yaw, below?.yaw].compactMap { $0 }
    }
}
