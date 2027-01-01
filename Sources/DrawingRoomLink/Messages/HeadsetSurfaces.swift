import AtelierCore
import Foundation

/// What the anchored viewer is sent of a room's and a layout's finishes (decision 1186). The headset never draws the
/// floor and stretches every image it draws, and a headset running an older build refuses a room at version 9 or a
/// layout at version 7 and reads a floor's image as missing; so the Mac sends a copy with every floor image removed and
/// every tiled image removed from its finish, the color kept. The layout's ignored findings, which the headset never
/// reads, are removed too, since they raise a layout to `Layout.ignoredFindingsSchemaVersion` (decision 1403), and a
/// proposed finish of the designer's is sent as a typed hex color, since `designer` raises a layout to
/// `Layout.designerFinishSchemaVersion` and the headset draws both alike (decision 1264). An item's seat height, which
/// raises a layout to `Layout.seatHeightSchemaVersion`, is removed too: each item is sent at its own elevation, so what
/// stands on a seat is drawn where it was (decision 1876).
public enum HeadsetSurfaces {
    /// `room` and `layout` with every floor image removed and every tiled image removed from its finish, its color kept;
    /// a finish whose source was `.image` becomes `.lab` with no color (its kind's default, which the headset does not
    /// paint, `isPainted` false); a proposed finish whose source is `.designer` becomes `.hex`; and the layout's ignored
    /// findings and its items' seat heights are removed. A room's finish keeps the source `.designer`, which validation
    /// then refuses, since no room may hold it. Both are validated again, so their versions fall to the lowest that
    /// holds them. When none of these is there, `changed` is false, and `layout` and the room's surfaces are returned
    /// as given.
    ///
    /// The room never has closets (`HeadsetClosets.stripped`, decision 1320) or cabinetry (`HeadsetCabinetry.stripped`,
    /// decision 1370), and its and the layout's coverings no texture or construction (`HeadsetCoverings.stripped`,
    /// decision 2130), and the room nothing written about it (decision 2152), none of which `changed` counts, since the headset shows the same without them; the layout
    /// keeps the items that stand in the closets.
    public static func stripped(room: Room, layout: Layout) throws(ValidationError) -> (
        room: Room, layout: Layout, changed: Bool
    ) {
        var room = room
        if room.about != nil {
            // No screen of the headset shows it, and an older build refuses a room that has it (decision 2152).
            room.about = nil
            room.schemaVersion = room.lowestSchemaVersion
        }
        let (plainRoom, layout) = HeadsetCoverings.stripped(room: room, layout: layout)
        room = HeadsetCabinetry.stripped(HeadsetClosets.stripped(plainRoom), for: layout)
        var copyRoom = room
        var copyLayout = layout
        var changed = false
        if let surfaces = room.surfaces, let stripped = strip(surfaces) {
            copyRoom.surfaces = stripped
            changed = true
        }
        if let proposed = layout.proposedSurfaces, let stripped = strip(proposed) {
            copyLayout.proposedSurfaces = stripped
            changed = true
        }
        if let proposed = copyLayout.proposedSurfaces, proposed.hasDesignerFinish {
            copyLayout.proposedSurfaces = withDesignerAsHex(proposed)
            changed = true
        }
        if layout.ignoredFindings != nil {
            copyLayout.ignoredFindings = nil
            changed = true
        }
        if copyLayout.items.contains(where: { $0.seatHeight != nil }) {
            copyLayout = copyLayout.withoutSeatHeights()
            changed = true
        }
        guard changed else { return (room, layout, false) }
        let validRoom = try copyRoom.validated()
        let validLayout = try copyLayout.validated(in: validRoom)
        return (validRoom, validLayout, true)
    }

    /// `surfaces` without its floor's image and its tiled images, or nil when it has neither.
    private static func strip(_ surfaces: RoomSurfaces) -> RoomSurfaces? {
        var copy = surfaces
        var changed = false
        if let floor = surfaces.floor, floor.image != nil {
            copy.floor = withoutImage(floor)
            changed = true
        }
        if let walls = surfaces.walls, walls.image?.tile != nil {
            copy.walls = withoutImage(walls)
            changed = true
        }
        for index in copy.wallFinishes.indices where copy.wallFinishes[index].finish.image?.tile != nil {
            copy.wallFinishes[index].finish = withoutImage(copy.wallFinishes[index].finish)
            changed = true
        }
        return changed ? copy : nil
    }

    /// `surfaces` with every finish of the designer's said to be typed as hex, its color and the rest kept.
    private static func withDesignerAsHex(_ surfaces: RoomSurfaces) -> RoomSurfaces {
        var copy = surfaces
        if copy.floor?.source == .designer { copy.floor?.source = .hex }
        if copy.walls?.source == .designer { copy.walls?.source = .hex }
        for index in copy.wallFinishes.indices where copy.wallFinishes[index].finish.source == .designer {
            copy.wallFinishes[index].finish.source = .hex
        }
        return copy
    }

    /// `finish` without its image; a finish that was only its image says its color was typed, and has none.
    private static func withoutImage(_ finish: SurfaceFinish) -> SurfaceFinish {
        var copy = finish
        copy.image = nil
        if copy.source == .image { copy.source = .lab }
        return copy
    }
}
