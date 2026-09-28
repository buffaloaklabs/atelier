/// The coordinate conventions every prompt quotes, so no prompt restates them in its own words.
public enum Conventions {
    /// Spec section 3 in plan terms: the frame, yaw, an item's front and its dimensions.
    public static let promptText = """
        Coordinates (meters and degrees):
        - The plan is seen from above. +x points right and +z points down the page. Positions are (x, z) in meters, \
        measured in the room's own frame, and an item's position is the center of its footprint.
        - yawDegrees turns an item counterclockwise as seen from above, in [0, 360). An item's front faces its local \
        +z, so yaw 0 faces +z (down the page), yaw 90 faces +x (right), yaw 180 faces -z (up the page) and yaw 270 \
        faces -x (left).
        - width runs along the item's local x (its left to right), depth along its local z (back to front), height \
        straight up. elevation is the height of the item's bottom above the floor: 0 for items that stand or lie on \
        the floor.
        - Walls, doors, windows and fixed features are referred to by their IDs, never by compass direction.
        """
}
