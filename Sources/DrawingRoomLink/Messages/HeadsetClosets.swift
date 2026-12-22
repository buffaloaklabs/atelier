import AtelierCore

/// What the anchored viewer is sent of a room's closets: nothing (decision 1320). The headset draws over the real room,
/// where the real closet already stands, so it has nothing to draw for one, and a headset running an older build refuses
/// a room at version 10. The items standing in a closet are the layout's, which is sent whole.
public enum HeadsetClosets {
    /// `room` without its closets, at the lowest version that then holds it; its closet doors keep their kind. A room
    /// that has no closets is returned as given.
    public static func stripped(_ room: Room) -> Room {
        guard room.closets != nil else { return room }
        var copy = room
        copy.closets = nil
        copy.schemaVersion = copy.lowestSchemaVersion
        return copy
    }
}
