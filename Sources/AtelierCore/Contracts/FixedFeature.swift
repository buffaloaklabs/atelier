import Foundation

/// Something built into the room that a layout must work around, such as a fireplace or a column. Capture never supplies
/// one; a person adds it.
public struct FixedFeature: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case fireplace
        case radiator
        case builtIn
        case column
        case closet
        case vent
        case outlet
        case other
    }

    public var id: String
    public var kind: Kind
    /// The feature's footprint. Its front (local +z) matters only for a fireplace, where it is the face that opens into
    /// the room. A closet's doors are not its front: they are a `closetDoor` opening in the wall they are in (decision
    /// 51 in `docs/decisions.md`).
    public var footprint: OrientedBox
    public var height: Double
    /// Whether floor items must stay off the footprint.
    public var blocksFloor: Bool
    /// Whether a person entered or confirmed this feature, or where else it came from; `nil` when unknown. Nothing that
    /// measures reads it.
    public var origin: ElementOrigin?

    public init(
        id: String, kind: Kind, footprint: OrientedBox, height: Double, blocksFloor: Bool,
        origin: ElementOrigin? = nil
    ) {
        self.id = id
        self.kind = kind
        self.footprint = footprint
        self.height = height
        self.blocksFloor = blocksFloor
        self.origin = origin
    }
}
