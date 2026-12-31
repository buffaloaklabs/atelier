import AtelierCore
import Foundation

/// The room and layout a headset is sent, without what their window coverings are made of (decision 2130). The headset
/// draws no coverings, and one running an older build refuses a room at `Room.coveringMakeSchemaVersion` or a layout at
/// `Layout.coveringMakeSchemaVersion`.
public enum HeadsetCoverings {
    /// `room` and `layout` with every covering's texture and construction removed, at the versions that hold them;
    /// each as given when it has none.
    public static func stripped(room: Room, layout: Layout) -> (room: Room, layout: Layout) {
        var room = room
        var layout = layout
        if let plain = plain(room.coverings) {
            room.coverings = plain
            room.schemaVersion = room.lowestSchemaVersion
        }
        if let plain = plain(layout.proposedCoverings) {
            layout.proposedCoverings = plain
            layout.schemaVersion = layout.lowestSchemaVersion
        }
        return (room, layout)
    }

    /// `coverings` without textures and constructions, or nil when none has either.
    private static func plain(_ coverings: [OpeningCovering]?) -> [OpeningCovering]? {
        guard let coverings else { return nil }
        let plain = coverings.map { entry in
            var entry = entry
            entry.covering.texture = nil
            entry.covering.construction = nil
            entry.over?.texture = nil
            entry.over?.construction = nil
            return entry
        }
        return plain == coverings ? nil : plain
    }
}
