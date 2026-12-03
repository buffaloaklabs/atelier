import Foundation

/// The readings of what a layout's zones face and how they sit apart.
///
/// - `naturalFocalZones`: the conversation and reading zones holding a lounge seat (floor-mounted seating other than
///   desk and dining chairs) whose focal point is a window or a fireplace; `nil` when no conversation or reading zone
///   holds a lounge seat. A zone that names no focal point, or another one, counts toward being measured and not toward
///   the reading. A media zone is not read, so a brief that asks for a TV is not measured by its media zone.
/// - `diningGap`: the least distance between the footprint of a floor-mounted dining table or dining chair and that of
///   a lounge seat, in meters, 0 when they touch or overlap; `nil` unless the layout holds both.
enum ZoneTendencies {
    static func measure(_ input: TendencyInput) -> [(TendencyMeasure, Double?)] {
        [
            (.naturalFocalZones, naturalFocalZones(input)),
            (.diningGap, diningGap(input)),
        ]
    }

    static func naturalFocalZones(_ input: TendencyInput) -> Double? {
        let room = input.room.room
        let purposes: Set<ZonePurpose> = [.conversation, .reading]
        let zones = input.layout.zones.filter { zone in
            purposes.contains(zone.purpose) && input.loungeSeats.contains { $0.zoneID == zone.id }
        }
        guard !zones.isEmpty else { return nil }
        let natural = zones.filter { zone in
            switch zone.focalPoint {
            case .opening(let id): room.opening(id)?.kind == .window
            case .feature(let id): room.fixedFeature(id)?.kind == .fireplace
            default: false
            }
        }
        return Double(natural.count)
    }

    static func diningGap(_ input: TendencyInput) -> Double? {
        let dining = input.floorItems.filter { $0.kind == .diningTable || $0.kind == .diningChair }
        guard !dining.isEmpty, !input.loungeSeats.isEmpty else { return nil }
        var least = Double.infinity
        for a in dining {
            for b in input.loungeSeats { least = min(least, a.footprint.shape.distance(to: b.footprint.shape)) }
        }
        return least
    }
}
