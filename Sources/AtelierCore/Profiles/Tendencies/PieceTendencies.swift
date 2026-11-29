import Foundation

/// The readings of which pieces a layout holds and how they are set.
///
/// - `lowness`: 1 − the mean, over the floor-mounted lounge seats, ottomans, coffee tables, side tables and console
///   tables, of each one's height's position in its kind's `typicalSize.height` range, clamped to 0…1; `nil` when the
///   layout has none of them.
/// - `lampsPerTenSquareMeters`: the floor and table lamps per 10 m² of the outline.
/// - `ceilingLightShare`: the ceiling lights over all lights (floor and table lamps and ceiling lights); `nil` with no
///   light.
/// - `rugs`: the number of rugs.
/// - `rugsOffDirections`: the rugs whose yaw is more than `RoomDirections.mergeTolerance` from every one of the room's
///   allowed yaws (`RoomDirections.yaws`).
/// - `plants`: the number of plants.
enum PieceTendencies {
    static func measure(_ input: TendencyInput) -> [(TendencyMeasure, Double?)] {
        let items = input.items
        let lowKinds: Set<FurnitureKind> = [.ottoman, .coffeeTable, .sideTable, .consoleTable]
        let low = items.filter { $0.mount == .floor && ($0.kind.isLoungeSeat || lowKinds.contains($0.kind)) }
        let positions = low.map { item -> Double in
            let range = item.kind.typicalSize.height
            let span = range.upperBound - range.lowerBound
            guard span > 1e-12 else { return 0.5 }
            return min(max((item.size.height - range.lowerBound) / span, 0), 1)
        }
        let lowness = positions.isEmpty ? nil : 1 - positions.reduce(0, +) / Double(positions.count)

        let lamps = items.filter { $0.kind == .floorLamp || $0.kind == .tableLamp }.count
        let ceilingLights = items.filter { $0.kind == .ceilingLight }.count
        let density = input.area > 1e-12 ? Double(lamps) / input.area * 10 : nil

        let directions = input.room.directions
        let rugs = items.filter { $0.kind == .rug }
        let offDirections = rugs.filter {
            directions.nearest(to: $0.yawDegrees).difference > RoomDirections.mergeTolerance + 1e-9
        }

        return [
            (.lowness, lowness),
            (.lampsPerTenSquareMeters, density),
            (.ceilingLightShare, TendencyInput.share(ceilingLights, of: lamps + ceilingLights)),
            (.rugs, Double(rugs.count)),
            (.rugsOffDirections, Double(offDirections.count)),
            (.plants, Double(items.filter { $0.kind == .plant }.count)),
        ]
    }
}
