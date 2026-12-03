import AtelierCore
import Foundation

/// The next yaw an item turns to with the rotate keys: the nearest allowed yaw either way (decision 258).
///
/// Under a profile that `allowsAngledFurniture` the yaws are `ProfileYaws.yaws(for:zone:in:layout:profile:)`, its 15°
/// steps and focal yaw included. Otherwise they are the room's square yaws (`RoomDirections.squareYaws`), without the
/// 45° steps the solver may also propose, so a key press turns a sofa a quarter turn, square to the walls, as a person
/// expects; a diagonal is still a yaw `EditApplier` accepts.
public enum RotationStep {
    /// The nearest allowed yaw more than `RoomDirections.mergeTolerance` from the item's yaw, counterclockwise when
    /// `counterclockwise`; `nil` when there is none.
    public static func next(
        for item: PlacedItem, in layout: Layout, room: PreparedRoom, profile: DesignProfile?, counterclockwise: Bool
    ) -> Double? {
        let zone = item.zoneID.flatMap(layout.zone)
        let yaws =
            profile?.allowsAngledFurniture == true
            ? ProfileYaws.yaws(for: item, zone: zone, in: room, layout: layout, profile: profile)
            : RoomDirections(room.room).squareYaws
        let tolerance = RoomDirections.mergeTolerance
        let turns = yaws.compactMap { yaw -> (yaw: Double, turn: Double)? in
            // How far counterclockwise the yaw lies from the item's, in [0, 360).
            let ahead = Angle.normalized(yaw - item.yawDegrees)
            let turn = counterclockwise ? ahead : Angle.normalized(360 - ahead)
            guard turn > tolerance, turn < 360 - tolerance else { return nil }
            return (Angle.normalized(yaw), turn)
        }
        return turns.min { $0.turn < $1.turn }?.yaw
    }
}
