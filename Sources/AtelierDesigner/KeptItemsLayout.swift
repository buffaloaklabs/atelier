import AtelierCore
import Foundation

extension DesignBrief {
    /// A layout of only the brief's kept items, as the person has the room now: for drawing the plan a model sees and
    /// for checking the kept items against the room. Their zone IDs are cleared, since this layout has no zones.
    public func keptItemsLayout(in room: Room) -> Layout {
        Layout(
            id: "kept", roomID: room.id, name: "Kept items",
            items: keptItems.map { item in
                var kept = item
                kept.zoneID = nil
                return kept
            },
            zones: [], provenance: LayoutProvenance(path: .handAuthored, createdAt: Date(timeIntervalSince1970: 0)))
    }
}
