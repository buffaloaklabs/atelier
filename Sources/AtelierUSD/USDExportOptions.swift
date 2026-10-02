import Foundation

/// What `USDExporter` draws besides the room's shell and its items.
public struct USDExportOptions: Sendable, Equatable {
    /// Whether to close the room with a ceiling at `Room.ceilingHeight`. Off by default, so the room can be seen from
    /// above.
    public var includeCeiling: Bool

    /// The walls' opacity, in (0, 1]. Below 1 the walls are translucent; their geometry does not change.
    public var wallOpacity: Double

    public init(includeCeiling: Bool = false, wallOpacity: Double = 1.0) {
        self.includeCeiling = includeCeiling
        self.wallOpacity = wallOpacity
    }

    /// No ceiling, opaque walls.
    public static let standard = USDExportOptions()
}
