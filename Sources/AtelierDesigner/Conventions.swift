/// The coordinate conventions every prompt quotes, so no prompt restates them in its own words.
public enum Conventions {
    private static let heading = "Coordinates (meters and degrees):"
    private static let frame = """
        - The plan is seen from above. +x points right and +z points down the page. Positions are (x, z) in meters, \
        measured in the room's own frame, and an item's position is the center of its footprint.
        """
    /// What a yaw is, after its subject: the direct prompt's words.
    private static let yaw = """
        turns an item counterclockwise as seen from above, in [0, 360). An item's front faces its local \
        +z, so yaw 0 faces +z (down the page), yaw 90 faces +x (right), yaw 180 faces -z (up the page) and yaw 270 \
        faces -x (left).
        """
    private static let dimensions = """
        - width runs along the item's local x (its left to right), depth along its local z (back to front), height \
        straight up. elevation is the height of the item's bottom above the floor: 0 for items that stand or lie on \
        the floor.
        """
    private static let identifiers =
        "- Walls, doors, windows and fixed features are referred to by their IDs, never by compass direction."

    /// Spec section 3 in plan terms: the frame, yaw, an item's front and its dimensions.
    public static let promptText = [heading, frame, "- yawDegrees " + yaw, dimensions, identifiers]
        .joined(separator: "\n")

    /// The frame, what a yaw in the room description means, and how the plan names things, without elevation and
    /// dimensions: for a prompt whose model reads the plan but places nothing (the intent path).
    public static let framePromptText = [
        heading, frame, "- A yaw, as the room description gives one, " + yaw, identifiers,
    ].joined(separator: "\n")
}
