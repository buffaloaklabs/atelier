import Foundation

/// One item placed in a layout.
public struct PlacedItem: Codable, Sendable, Equatable {
    public enum PlacedBy: String, Codable, Sendable, CaseIterable {
        case designer
        case solver
        case user
    }

    public var id: String
    public var kind: FurnitureKind
    public var name: String
    public var size: ItemSize
    /// The footprint's center.
    public var position: Vec2
    /// Counterclockwise as seen from above, in [0, 360). The front faces local +z.
    public var yawDegrees: Double
    /// The bottom of the item above the floor; 0 for floor items.
    public var elevation: Double
    public var mount: Mount
    public var locked: Bool
    public var placedBy: PlacedBy
    public var zoneID: String?
    public var rationale: String?
    /// The catalog piece the item stands for (`Piece.id`), whose size it takes; absent for a generic item, so a
    /// layout without pieces encodes as before (decision 305). Whether the house's catalog holds it is the studio's
    /// to judge.
    public var pieceID: String?
    /// How high the seat or mattress is that things stand on, in meters from the item's own bottom (decision 1871).
    /// Written only on a seat or bed something was stood on, or whose seat height the owner typed; absent otherwise, so
    /// a layout without one encodes as before and things stand on the item's top.
    public var seatHeight: Double?

    public init(
        id: String,
        kind: FurnitureKind,
        name: String,
        size: ItemSize,
        position: Vec2,
        yawDegrees: Double,
        elevation: Double = 0,
        mount: Mount = .floor,
        locked: Bool = false,
        placedBy: PlacedBy,
        zoneID: String? = nil,
        rationale: String? = nil,
        pieceID: String? = nil,
        seatHeight: Double? = nil
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.size = size
        self.position = position
        self.yawDegrees = yawDegrees
        self.elevation = elevation
        self.mount = mount
        self.locked = locked
        self.placedBy = placedBy
        self.zoneID = zoneID
        self.rationale = rationale
        self.pieceID = pieceID
        self.seatHeight = seatHeight
    }

    public var footprint: OrientedBox {
        OrientedBox(center: position, width: size.width, depth: size.depth, yawDegrees: yawDegrees)
    }

    /// Whether the item takes up floor: floor-mounted and not a rug.
    public var occupiesFloor: Bool {
        mount == .floor && kind.occupiesFloor
    }
}

/// An item's outer dimensions in meters: `width` along its local x, `depth` along its local z, `height` along y.
public struct ItemSize: Codable, Sendable, Equatable {
    public var width: Double
    public var depth: Double
    public var height: Double

    public init(width: Double, depth: Double, height: Double) {
        self.width = width
        self.depth = depth
        self.height = height
    }
}

/// What an item rests on.
public enum Mount: String, Codable, Sendable, CaseIterable {
    case floor
    case wall
    case surface
}
