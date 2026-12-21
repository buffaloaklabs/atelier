import AtelierCore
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

    /// Image files by `SurfaceImage.fileName` (decision 824). A wall or rug whose image is not here is drawn in its
    /// color, with a note.
    public var imageFiles: [String: URL]

    /// Images of the pieces drawn with one, by piece ID: a rug's over its top, wall art's over its front (decisions 824
    /// and 1194). An item naming one of these pieces carries the image; on wall art the image wins over a model.
    public var pieceImages: [String: SurfaceImage]

    public init(
        includeCeiling: Bool = false, wallOpacity: Double = 1.0, pieceModels: [String: URL] = [:],
        imageFiles: [String: URL] = [:], pieceImages: [String: SurfaceImage] = [:]
    ) {
        self.includeCeiling = includeCeiling
        self.wallOpacity = wallOpacity
        self.pieceModels = pieceModels
        self.imageFiles = imageFiles
        self.pieceImages = pieceImages
    }

    /// No ceiling, opaque walls.
    public static let standard = USDExportOptions()
}
