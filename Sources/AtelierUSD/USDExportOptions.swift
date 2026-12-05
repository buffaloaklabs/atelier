import Foundation

/// What `USDExporter` draws besides the room's shell and its items.
public struct USDExportOptions: Sendable, Equatable {
    /// Whether to close the room with a ceiling at `Room.ceilingHeight`. Off by default, so the room can be seen from
    /// above.
    public var includeCeiling: Bool

    /// The walls' opacity, in (0, 1]. Below 1 the walls are translucent; their geometry does not change.
    public var wallOpacity: Double

    /// Model files by piece ID. An item whose `pieceID` is here is drawn as its model, scaled to the item's size, in
    /// place of its box; any other item is drawn as before (decision 312).
    public var pieceModels: [String: URL]

    public init(includeCeiling: Bool = false, wallOpacity: Double = 1.0, pieceModels: [String: URL] = [:]) {
        self.includeCeiling = includeCeiling
        self.wallOpacity = wallOpacity
        self.pieceModels = pieceModels
    }

    /// No ceiling, opaque walls.
    public static let standard = USDExportOptions()
}
