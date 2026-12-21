import AtelierCore
import Foundation

/// The next yaw an item turns to with the rotate keys: the nearest allowed yaw either way (decision 258).
///
/// Under a profile that `allowsAngledFurniture` the yaws are `ProfileYaws.yaws(for:zone:in:layout:profile:)`, its 15°
/// steps and focal yaw included. Otherwise they are the room's square yaws (`RoomDirections.squareYaws`), without the
/// 45° steps the solver may also propose, so a key press turns a sofa a quarter turn, square to the walls, as a person
/// expects; a diagonal is still a yaw `EditApplier` accepts.
///
/// Finer turns go around those yaws (decision 1398, amending 258): Option-R and Option-Shift-R turn by
/// `fineStepDegrees` from the item's yaw (`fineStep(from:counterclockwise:)`), and the inspector takes a typed yaw
/// (`typedYaw(_:)`), in any layout and under any profile.
public enum RotationStep {
    /// How far one fine turn goes, in degrees.
    public static let fineStepDegrees = 15.0

    /// The yaw `fineStepDegrees` from `yaw`, counterclockwise when `counterclockwise`, in [0, 360).
    public static func fineStep(from yaw: Double, counterclockwise: Bool) -> Double {
        Angle.normalized(yaw + (counterclockwise ? fineStepDegrees : -fineStepDegrees))
    }

    /// A yaw typed in degrees, a degree sign after it allowed, normalized into [0, 360), so "-15" is 345 and "370" is
    /// 10; `nil` for anything that is not a finite number.
    public static func typedYaw(_ text: String) -> Double? {
        var trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.hasSuffix("°") { trimmed = String(trimmed.dropLast()).trimmingCharacters(in: .whitespaces) }
        guard !trimmed.isEmpty, trimmed.allSatisfy({ $0.isASCII && ($0.isNumber || "+-.".contains($0)) }),
            let degrees = Double(trimmed), degrees.isFinite
        else { return nil }
        return Angle.normalized(degrees)
    }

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
